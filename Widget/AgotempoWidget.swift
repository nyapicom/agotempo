import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    var date = Date()
    let state: Settings
    var error: String?
}
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(state: Settings()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : load())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let current = load()
        // Re-read the shared file on refresh. Never queue future entries carrying a
        // session that may already have finished when WidgetKit presents them.
        var refresh = current.date.addingTimeInterval(300)
        if let run = current.state.session, run.end == nil {
            for seconds in [600.0, 3600.0, 36000.0] {
                let boundary = run.start.addingTimeInterval(seconds)
                if boundary > current.date { refresh = min(refresh, boundary) }
            }
        }
        completion(Timeline(entries: [current], policy: .after(refresh)))
    }
    func load() -> Entry {
        do { return Entry(state: try Recorder.read()) }
        catch { return Entry(state: Settings(), error: error.localizedDescription) }
    }
}
private func elapsedText(from start: Date, to date: Date) -> String {
    let seconds = Int(max(0, date.timeIntervalSince(start)))
    return String(format: "%02ld:%02ld:%02ld", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

struct Controls: View {
    let entry: Entry
    var body: some View {
        let s = entry.state
        VStack(spacing: 6) {
            if let error = entry.error { Text(error) }
            else {
                if let run = s.session {
                    Text(run.end == nil ? "計測中 · \(run.name)" : "保存待ち · \(run.name)")
                        .bold().lineLimit(1)
                    Group {
                        if let end = run.end {
                            Text(verbatim: "経過 " + elapsedText(from: run.start, to: end))
                        } else {
                            let seconds = entry.date.timeIntervalSince(run.start)
                            let padding = seconds < 600 ? "00:0" : seconds < 3600 ? "00:" : seconds < 36000 ? "0" : ""
                            Text("経過 \(padding)\(run.start, style: .timer)")
                        }
                    }
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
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
                Group {
                    if let run = s.session {
                        Button(intent: FinishActivity(run.id)) {
                            Label(run.end == nil ? "終了" : "再試行", systemImage: run.end == nil ? "stop.fill" : "arrow.clockwise")
                                .frame(minWidth: 110, minHeight: 32)
                        }
                    } else {
                        Button(intent: RecordAction(s)) {
                            Label("開始", systemImage: "play.fill")
                                .frame(minWidth: 110, minHeight: 32)
                        }.disabled(s.calendarID == nil || s.names.isEmpty)
                    }
                }
                .labelStyle(.titleAndIcon)
                .font(.title2.bold())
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
        StaticConfiguration(kind: Recorder.widgetKind, provider: Provider()) { Controls(entry: $0) }
            .configurationDisplayName("Agotempo 行動タイマー").description("行動時間をカレンダーに記録します。")
            .supportedFamilies([.systemMedium])
    }
}
