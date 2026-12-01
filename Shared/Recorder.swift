import Foundation
import EventKit
import Darwin

struct Session: Codable {
    var id = UUID()
    let name: String
    let start: Date
    var end: Date?
}
struct Settings: Codable {
    var names = ["読書"]
    var selected = "読書"
    var calendarID: String?
    var session: Session?
    var revision = UUID()
    var message: String?
}

enum Recorder {
    static let widgetKind = "AgotempoRecorder"

    static func failure(_ message: String) -> NSError {
        NSError(domain: "Agotempo", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // Serialize the app and extension, including EventKit writes.
    static func access<T>(_ body: (inout Settings, (Settings) throws -> Void) throws -> T) throws -> T {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw failure("共有領域を開けません。App Groups の署名設定を確認してください。") }
        let lock = open(folder.appendingPathComponent("record.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw failure("共有領域にアクセスできません。") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw failure("共有領域をロックできません。") }
        defer { flock(lock, LOCK_UN) }
        let file = folder.appendingPathComponent("settings.json")
        var state: Settings
        do { state = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            state = Settings()
        }
        return try body(&state) { try JSONEncoder().encode($0).write(to: file, options: .atomic) }
    }
    static func read() throws -> Settings { try access { state, _ in state } }
    static func edit(_ change: (inout Settings) throws -> Void) throws {
        try access { state, save in
            try change(&state)
            state.revision = UUID()
            try save(state)
        }
    }
    static func select(_ name: String) throws {
        try access { state, save in
            guard state.session == nil, state.names.contains(name), state.selected != name else { return }
            state.selected = name
            state.message = nil
            state.revision = UUID()
            try save(state)
        }
    }

    static func act(revision: String) throws {
        try access { s, save in
            guard s.revision.uuidString == revision else { return }
            // Older widget snapshots may still send this intent for an active session.
            if let run = s.session {
                try persistEnd(run, state: &s, save: save)
                return
            }
            s.revision = UUID()
            s.message = nil
            if s.names.isEmpty {
                s.message = "アプリで行動を登録してください。"
            } else if s.calendarID != nil {
                s.session = Session(name: s.selected, start: Date())
            } else { s.message = "アプリで記録先を選んでください。" }
            try save(s)
        }
    }
    static func finish(sessionID: String) throws {
        try access { state, save in
            guard let run = state.session, run.id.uuidString == sessionID else { return }
            try persistEnd(run, state: &state, save: save)
        }
    }

    private static func persistEnd(_ session: Session, state: inout Settings,
                                   save: (Settings) throws -> Void) throws {
        var run = session
        if run.end == nil { run.end = Date() }
        state.session = run
        state.revision = UUID()
        state.message = nil
        try save(state)
        do {
            try write(run, calendarID: state.calendarID)
            state.session = nil
        } catch { state.message = error.localizedDescription }
        try save(state)
    }

    private static func write(_ run: Session, calendarID: String?) throws {
        let store = EKEventStore()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw failure("カレンダーのフルアクセスを確認してください。")
        }
        guard let id = calendarID, let calendar = store.calendar(withIdentifier: id), calendar.allowsContentModifications else {
            throw failure("アプリで書き込み可能な記録先を選んでください。")
        }
        guard let end = run.end, end >= run.start else { throw failure("終了日時が開始日時より前です。") }
        let marker = URL(string: "agotempo://session/" + run.id.uuidString)!
        let predicate = store.predicateForEvents(withStart: run.start.addingTimeInterval(-1),
                                                 end: run.start.addingTimeInterval(1), calendars: [calendar])
        if store.events(matching: predicate).contains(where: { $0.url == marker }) { return }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = run.name
        event.startDate = run.start
        event.endDate = end
        event.url = marker
        try store.save(event, span: .thisEvent)
    }
}
