import AppIntents
import SwiftUI
import WidgetKit

struct RecordAction: AppIntent {
    static var title: LocalizedStringResource = "行動を操作"
    @Parameter(title: "表示状態") var revision: String
    init() {}
    init(_ state: Settings) {
        revision = state.revision.uuidString
    }
    func perform() async throws -> some IntentResult {
        try Recorder.start(revision: revision)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct FinishActivity: AppIntent {
    static var title: LocalizedStringResource = "計測を終了"
    @Parameter(title: "計測ID") var sessionID: String
    init() {}
    init(_ id: UUID) { sessionID = id.uuidString }

    func perform() async throws -> some IntentResult {
        try Recorder.finish(sessionID: sessionID)
        WidgetCenter.shared.reloadTimelines(ofKind: Recorder.widgetKind)
        return .result()
    }
}

struct SelectActivity: AppIntent {
    static var title: LocalizedStringResource = "行動を選択"
    @Parameter(title: "行動名") var name: String
    init() {}
    init(_ name: String) { self.name = name }
    func perform() async throws -> some IntentResult {
        try Recorder.select(name)
        WidgetCenter.shared.reloadTimelines(ofKind: Recorder.widgetKind)
        return .result()
    }
}

#if AGOTEMPO_APP
extension RecordAction: ForegroundContinuableIntent {}
extension FinishActivity: ForegroundContinuableIntent {}
#endif
