import SwiftUI
import EventKit
import WidgetKit

@main struct Agotempo: App {
    var body: some Scene { WindowGroup("Agotempo") { Setup() } }
}

struct Setup: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = SetupModel()
    var body: some View {
        Form {
            Section("計測") {
                if let run = model.state.session {
                    Text(run.name).font(.headline)
                    if let end = run.end {
                        Text(end, style: .time)
                    } else {
                        Text(run.start, style: .timer).monospacedDigit()
                    }
                    DisclosureGroup("計測の詳細") {
                        Text(run.id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Button(run.end == nil ? "終了" : "保存を再試行") {
                        model.record { try Recorder.finish(sessionID: run.id.uuidString) }
                    }
                } else {
                    Picker("行動", selection: Binding(get: { model.state.selected }, set: { name in
                        model.record { try Recorder.select(name) }
                    })) {
                        ForEach(model.state.names, id: \.self) { Text($0).tag($0) }
                    }
                    Button("開始") {
                        model.record { try Recorder.start(revision: model.state.revision.uuidString) }
                    }.disabled(!model.authorized || model.state.calendarID == nil || model.state.names.isEmpty)
                }
                if let message = model.state.message { Text(message).foregroundStyle(.red) }
            }
            Section("記録先") {
                if model.authorized {
                    Picker("カレンダー", selection: Binding(get: {
                        model.calendars.contains { $0.calendarIdentifier == model.state.calendarID } ? model.state.calendarID ?? "" : ""
                    }, set: { id in model.update { $0.calendarID = id.isEmpty ? nil : id } })) {
                        Text("選択してください").tag("")
                        ForEach(model.calendars, id: \.calendarIdentifier) { c in
                            Text("\(c.source.title) ／ \(c.title)").tag(c.calendarIdentifier)
                        }
                    }.disabled(model.state.session?.calendarBacked == true)
                    if model.calendars.first(where: { $0.calendarIdentifier == model.state.calendarID })?.type == .local {
                        Text("このカレンダーは端末内に保存されます。引き継ぐには両端末で同じ同期カレンダーを選んでください。")
                            .font(.callout)
                    }
                } else {
                    Button("カレンダーへのアクセスを許可") {
                        Task { do {
                            let granted = try await model.store.requestFullAccessToEvents()
                            model.message = granted ? "" : "システム設定の「プライバシーとセキュリティ」→「カレンダー」でフルアクセスを許可してください。"
                        } catch { model.message = error.localizedDescription }; model.refresh() }
                    }
                }
            }
            Section("行動") {
                HStack {
                    TextField("例：散歩", text: $model.name)
                        .labelsHidden()
                        .accessibilityLabel("新しい行動名")
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.register() }
                    Button("登録") { model.register() }
                        .buttonStyle(.borderedProminent)
                }
                if !model.confirmation.isEmpty { Text(model.confirmation).font(.callout) }
                ForEach(model.state.names, id: \.self) { activity in
                    HStack {
                        if model.editing == activity {
                            TextField("行動名", text: $model.draft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { model.rename(activity) }
                            Button("保存") { model.rename(activity) }
                            Button("取消") { model.editing = nil }
                        } else {
                            Text(activity)
                            Spacer()
                            Button("編集") {
                                model.editing = activity
                                model.draft = activity
                                model.confirmation = ""
                            }
                            Button("削除", role: .destructive) { model.deleting = activity }
                        }
                    }.buttonStyle(.bordered)
                }
            }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red) }
        }.formStyle(.grouped)
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 300)
        #endif
        .alert("「\(model.deleting ?? "")」を削除しますか？", isPresented: Binding(
            get: { model.deleting != nil },
            set: { if !$0 { model.deleting = nil } }
        ), presenting: model.deleting) { activity in
            Button("削除", role: .destructive) { model.remove(activity) }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            model.refresh()
            WidgetCenter.shared.reloadTimelines(ofKind: Recorder.widgetKind)
        }.onChange(of: phase) {
            if phase == .active { model.store.refreshSourcesIfNecessary() }
            model.refresh()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                model.refreshCalendarState()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
            model.refreshCalendarState()
        }
    }
}

@MainActor final class SetupModel: ObservableObject {
    @Published var state = Settings()
    let store = EKEventStore()
    @Published var calendars: [EKCalendar] = []
    @Published var name = ""
    @Published var message = ""
    @Published var authorized = false

    @Published var confirmation = ""

    @Published var editing: String?
    @Published var deleting: String?
    @Published var draft = ""

    func rename(_ original: String) {
        confirmation = ""
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        update { s in
            guard let index = s.names.firstIndex(of: original) else { throw Recorder.failure("行動一覧が更新されました。") }
            guard !value.isEmpty else { throw Recorder.failure("行動名を入力してください。") }
            guard value == original || !s.names.contains(value) else { throw Recorder.failure("この行動は登録済みです。") }
            s.names[index] = value
            if s.selected == original { s.selected = value }
        }
        if message.isEmpty { editing = nil }
    }

    func remove(_ activity: String) {
        confirmation = ""
        update { s in
            s.names.removeAll { $0 == activity }
            if s.selected == activity { s.selected = s.names.first ?? "" }
        }
    }

    func register() {
        confirmation = ""
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update { settings in
            guard !value.isEmpty else { throw Recorder.failure("行動名を入力してください。") }
            guard !settings.names.contains(value) else { throw Recorder.failure("この行動は登録済みです。") }
            if settings.names.isEmpty { settings.selected = value }
            settings.names.append(value)
        }
        if message.isEmpty {
            confirmation = "「\(value)」を登録しました。"
            name = ""
        }
    }

    func record(_ action: () throws -> Void) {
        do { try action(); message = "" } catch { message = error.localizedDescription }
        refresh()
        WidgetCenter.shared.reloadTimelines(ofKind: Recorder.widgetKind)
    }

    func refreshCalendarState() {
        let revision = state.revision
        refresh()
        if state.revision != revision { WidgetCenter.shared.reloadTimelines(ofKind: Recorder.widgetKind) }
    }

    func refresh() {
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        calendars = authorized ? store.calendars(for: .event).filter(\.allowsContentModifications) : []
        do { state = try Recorder.read() } catch { message = error.localizedDescription }
    }
    func update(_ block: (inout Settings) throws -> Void) {
        do { try Recorder.edit(block); message = ""; WidgetCenter.shared.reloadAllTimelines() }
        catch { message = error.localizedDescription }
        refresh()
    }
}
