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
        try Recorder.act(revision: revision)
        WidgetCenter.shared.reloadAllTimelines()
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
        WidgetCenter.shared.reloadTimelines(ofKind: "AgotempoRecorder")
        return .result()
    }
}

#if AGOTEMPO_APP
extension RecordAction: ForegroundContinuableIntent {}
#endif
