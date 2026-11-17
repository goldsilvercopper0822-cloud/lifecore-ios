import SwiftUI
import WidgetKit

struct NextEventEntry: TimelineEntry {
    let date: Date
    let event: ScheduleItem?
    let hasCalendar: Bool
}

struct NextEventProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextEventEntry {
        let now = Date()
        let event = ScheduleItem(id: "example", title: "打ち合わせ", start: now.addingTimeInterval(3600),
                                 end: now.addingTimeInterval(5400), allDay: false)
        return NextEventEntry(date: now, event: event, hasCalendar: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextEventEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        completion(entry(from: WatchSnapshot.read(), at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextEventEntry>) -> Void) {
        let now = Date()
        let snapshot = WatchSnapshot.read()
        let dates = snapshot?.widgetDates(from: now) ?? [now]
        completion(Timeline(entries: dates.map { entry(from: snapshot, at: $0) }, policy: .never))
    }

    private func entry(from snapshot: WatchSnapshot?, at date: Date) -> NextEventEntry {
        NextEventEntry(date: date, event: snapshot?.nextEvent(on: date),
                       hasCalendar: snapshot?.hasCalendar(on: date) ?? false)
    }
}

@main
struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchSnapshot.widgetKind, provider: NextEventProvider()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Label("次の予定", systemImage: "calendar")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                if let event = entry.event {
                    Text("\(event.timeLabel) \(event.title)")
                        .lineLimit(2)
                        .privacySensitive()
                } else {
                    Text(entry.hasCalendar ? "次の予定なし" : "同期が必要")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("LIFECOREの次の予定")
        .description("今日の次の予定を表示します。")
        .supportedFamilies([.accessoryRectangular])
    }
}
