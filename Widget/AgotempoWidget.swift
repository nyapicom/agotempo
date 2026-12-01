import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date = Date()
    let state: Settings
    var error: String?
}
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(state: Settings()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(load()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .never))
    }
    func load() -> Entry {
        do { return Entry(state: try Recorder.read()) }
        catch { return Entry(state: Settings(), error: error.localizedDescription) }
    }
}
struct Controls: View {
    let entry: Entry
    var body: some View {
        let s = entry.state
        VStack(spacing: 6) {
            if let error = entry.error { Text(error) }
            else {
                if let run = s.session {
                    Text(run.end == nil ? "計測中 · \(run.name)" : "保存待ち · \(run.name)").bold().lineLimit(1)
                    Group {
                        if let end = run.end {
                            Text(Duration.seconds(max(0, end.timeIntervalSince(run.start))).formatted(.time(pattern: .hourMinuteSecond)))
                        } else {
                            Text(timerInterval: run.start...Date.distantFuture, countsDown: false)
                        }
                    }
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .accessibilityLabel(Text("経過時間"))
                } else if s.names.isEmpty {
                    Text("アプリで行動を登録してください")
                } else {
                    let index = s.names.firstIndex(of: s.selected) ?? 0
                    HStack {
                        if s.names.count > 1 {
                            Button(intent: SelectActivity(s.names[(index + s.names.count - 1) % s.names.count])) {
                                Image(systemName: "chevron.left").frame(width: 32, height: 24)
                            }.accessibilityLabel("前の行動")
                        }
                        Text(s.selected).bold().lineLimit(1)
                        if s.names.count > 1 {
                            Button(intent: SelectActivity(s.names[(index + 1) % s.names.count])) {
                                Image(systemName: "chevron.right").frame(width: 32, height: 24)
                            }.accessibilityLabel("次の行動")
                        }
                    }
                }
                Button(intent: RecordAction(s)) {
                    Text(s.session == nil ? "開始" : s.session?.end == nil ? "終了" : "再試行")
                        .font(.title.bold()).frame(minWidth: 110)
                }.buttonStyle(.borderedProminent).tint(s.session == nil ? .teal : .indigo)
                .disabled(s.session == nil && (s.calendarID == nil || s.names.isEmpty))
                if let hint = s.message ?? (s.calendarID == nil ? "アプリで記録先を選んでください" : nil) {
                    Text(hint).font(.caption).lineLimit(2)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}
@main struct AgotempoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AgotempoRecorder", provider: Provider()) { Controls(entry: $0) }
            .configurationDisplayName("Agotempo").description("行動時間をカレンダーに記録します。")
            .supportedFamilies([.systemMedium])
    }
}
