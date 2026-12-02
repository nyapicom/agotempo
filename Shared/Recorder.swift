import Foundation
import EventKit
import Darwin

struct Session: Equatable, Codable {
    var id = UUID()
    let name: String
    let start: Date
    var end: Date?
    var calendarBacked: Bool?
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
        #if os(iOS)
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        #else
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw failure("共有領域を開けません。App Groups の署名設定を確認してください。") }
        #endif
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
        let previous = state.session
        reconcile(&state)
        if previous != state.session {
            state.revision = UUID()
            state.message = nil
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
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

    static func start(revision: String) throws {
        try access { s, save in
            guard s.revision.uuidString == revision, s.session == nil else { return }
            s.revision = UUID()
            s.message = nil
            if s.names.isEmpty {
                s.message = "アプリで行動を登録してください。"
            } else if s.calendarID != nil {
                let run = Session(name: s.selected, start: Date(), calendarBacked: true)
                do {
                    try write(run, calendarID: s.calendarID)
                    s.session = run
                } catch { s.message = error.localizedDescription }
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
        let nearby = events(store, calendar, from: run.start.addingTimeInterval(-2),
                            to: run.start.addingTimeInterval(2))
        let finished = marker(run.id, active: false)
        if nearby.contains(where: { sessionMarker($0) == finished }) { return }
        let existing = nearby.first { sessionMarker($0) == marker(run.id, active: true) }
        if run.calendarBacked == true, run.end != nil, existing == nil {
            throw failure("計測中の予定が見つかりません。カレンダーの同期を確認してください。")
        }
        let event = existing ?? EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = run.end == nil ? prefix + run.name : run.name
        event.startDate = run.start
        event.endDate = max(run.start, run.end ?? run.start.addingTimeInterval(60))
        let url = marker(run.id, active: run.end == nil)
        // Calendar providers can drop custom URL fields. Keep the same identity
        // in ordinary event notes, including after completion.
        var lines = (event.notes ?? "").components(separatedBy: .newlines)
        lines.removeAll { noteMarker($0) != nil }
        if lines == [""] { lines = [] }
        lines.append(notePrefix + url.absoluteString)
        event.notes = lines.joined(separator: "\n")
        event.url = url
        try store.save(event, span: .thisEvent)
    }

    private static let prefix = "計測中 · "

    private static func marker(_ id: UUID, active: Bool) -> URL {
        URL(string: "agotempo://" + (active ? "running/" : "session/") + id.uuidString)!
    }

    private static let notePrefix = "Agotempo: "

    private static func noteMarker(_ line: String) -> URL? {
        guard line.hasPrefix(notePrefix),
              let url = URL(string: String(line.dropFirst(notePrefix.count))),
              url.scheme == "agotempo", ["running", "session"].contains(url.host),
              UUID(uuidString: url.lastPathComponent) != nil else { return nil }
        return url
    }

    private static func sessionMarker(_ event: EKEvent) -> URL? {
        if let notes = event.notes {
            for line in notes.components(separatedBy: .newlines) {
                if let url = noteMarker(line) { return url }
            }
        }
        return event.url
    }

    private static func events(_ store: EKEventStore, _ calendar: EKCalendar,
                               from: Date, to: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: [calendar]))
    }

    private static func reconcile(_ state: inout Settings) {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let calendarID = state.calendarID else { return }
        let store = EKEventStore()
        guard let calendar = store.calendar(withIdentifier: calendarID) else { return }
        if let run = state.session {
            let matches = events(store, calendar, from: run.start.addingTimeInterval(-2),
                                 to: run.start.addingTimeInterval(2))
            if matches.contains(where: { sessionMarker($0) == marker(run.id, active: false) }) {
                state.session = nil
            } else if run.calendarBacked == true, run.end == nil,
                      !matches.contains(where: { sessionMarker($0) == marker(run.id, active: true) }) {
                state.session = nil
            }
            return
        }
        let now = Date()
        let candidates = events(store, calendar, from: now.addingTimeInterval(-366 * 86400),
                                to: now.addingTimeInterval(86400))
        for event in candidates.sorted(by: { $0.startDate < $1.startDate }) {
            guard let url = sessionMarker(event), url.scheme == "agotempo", url.host == "running",
                  let id = UUID(uuidString: url.lastPathComponent) else { continue }
            let title = event.title ?? ""
            let name = title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
            state.session = Session(id: id, name: name, start: event.startDate, calendarBacked: true)
            return
        }
    }
}
