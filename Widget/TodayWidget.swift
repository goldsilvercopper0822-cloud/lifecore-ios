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
        completion(TodayEntry(date: now, items: ScheduleItem.today(CalendarWidgetCache.events().filter { $0.isDeadline != true }, on: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let values = CalendarWidgetCache.events().filter { $0.isDeadline != true }
        let midnight = JapanTime.calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(3600)
        let boundaries = Set(values.map(\.end).filter { $0 > now && $0 < midnight }).sorted().prefix(16)
        let dates = [now] + Array(boundaries) + [midnight]
        let entries = dates.map { TodayEntry(date: $0, items: ScheduleItem.today(values, on: $0)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct TodayWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let limit = family == .systemLarge ? 6 : family == .systemSmall ? 2 : 3
        let upcoming = entry.items.filter { $0.allDay || $0.end > entry.date }
        VStack(alignment: .leading, spacing: 7) {
            Label("今日の予定", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(JapanTime.date(entry.date))
                .font(.caption)
                .foregroundStyle(.secondary)
            if family == .systemLarge, let day = JapanTime.calendar.dateInterval(of: .day, for: entry.date) {
                WidgetDayOccupancy(items: entry.items, day: day)
            }
            if upcoming.isEmpty {
                Text("今後の予定はありません").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(upcoming.prefix(limit)) { item in
                Link(destination: AppRoute.calendarEvent(id: item.id, day: JapanTime.dayString(entry.date)).url) {
                    HStack(spacing: 6) {
                        Text(item.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(item.title).font(.caption.weight(.medium)).lineLimit(1).privacySensitive()
                    }
                }
            }
            if upcoming.count > limit {
                Text("ほか \(upcoming.count - limit) 件").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(AppRoute.calendar.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct WidgetDayOccupancy: View {
    let items: [ScheduleItem]
    let day: DateInterval

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    ForEach(items.filter { !$0.allDay }) { item in
                        let start = max(day.start, item.start).timeIntervalSince(day.start) / day.duration
                        let end = min(day.end, item.end).timeIntervalSince(day.start) / day.duration
                        Capsule().fill(.indigo)
                            .frame(width: max(1, width * CGFloat(end - start)))
                            .offset(x: width * CGFloat(start))
                    }
                }
            }
            .frame(height: 7)
            HStack {
                Text("0時")
                Spacer()
                Text("12時")
                Spacer()
                Text("24時")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel("今日の時間の埋まり方")
    }
}

@main
struct Widgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextCalendarWidget()
        TodayWorkWidget()
        CalendarQuickAddWidget()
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

