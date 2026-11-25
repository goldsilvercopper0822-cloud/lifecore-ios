import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    let date: Date
    let items: [ScheduleItem]
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        let now = Date()
        return TodayEntry(date: now, items: [
            .init(id: "example-meeting", title: "打ち合わせ", start: now, end: now.addingTimeInterval(1800), allDay: false)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        let now = Date()
        completion(TodayEntry(date: now, items: ScheduleItem.today(WidgetSchedule.read(), on: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let values = WidgetSchedule.read()
        let entry = TodayEntry(date: now, items: ScheduleItem.today(values, on: now))
        let midnight = JapanTime.calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(3600)
        let nextDay = TodayEntry(date: midnight, items: ScheduleItem.today(values, on: midnight))
        completion(Timeline(entries: [entry, nextDay], policy: .atEnd))
    }
}

struct TodayWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let limit = family == .systemLarge ? 8 : family == .systemSmall ? 2 : 3
        VStack(alignment: .leading, spacing: 7) {
            Label("今日の予定", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(JapanTime.date(entry.date))
                .font(.caption)
                .foregroundStyle(.secondary)
            if entry.items.isEmpty {
                Text("今日の予定を開く").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entry.items.prefix(limit)) { item in
                HStack(spacing: 6) {
                    Text(item.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(item.title).font(.caption.weight(.medium)).lineLimit(1)
                        .privacySensitive()
                }
            }
            if entry.items.count > limit {
                Text("ほか \(entry.items.count - limit) 件").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(AppRoute.today.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct Widgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextImportantTaskWidget()
        TaskFocusWidget()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSchedule.kind, provider: TodayProvider()) {
            TodayWidgetView(entry: $0)
        }
        .configurationDisplayName("今日の予定")
        .description("LIFECOREで取得した今日の予定を日本時間で表示します。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

