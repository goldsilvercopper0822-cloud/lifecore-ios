
import AppIntents
import SwiftUI
import WidgetKit

struct NextCalendarOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "次の予定"

    @Parameter(title: "ロック画面で予定名を表示", default: false)
    var showLockScreenTitle: Bool
}

struct NextCalendarEntry: TimelineEntry {
    let date: Date
    let item: ScheduleItem?
    let showLockScreenTitle: Bool
}

struct NextCalendarProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NextCalendarEntry {
        let now = Date.now
        let item = ScheduleItem(id: "example-next", title: "打ち合わせ", start: now.addingTimeInterval(600),
                                end: now.addingTimeInterval(2400), allDay: false)
        return .init(date: now, item: item, showLockScreenTitle: false)
    }

    func snapshot(for configuration: NextCalendarOptions, in context: Context) async -> NextCalendarEntry {
        if context.isPreview { return placeholder(in: context) }
        return entry(for: .now, events: timedEvents, configuration: configuration)
    }

    func timeline(for configuration: NextCalendarOptions, in context: Context) async -> Timeline<NextCalendarEntry> {
        let now = Date.now
        let events = timedEvents
        let boundaries = Set(events.map(\.start).filter { $0 > now }).sorted().prefix(12)
        let entries = ([now] + Array(boundaries)).map { entry(for: $0, events: events, configuration: configuration) }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private var timedEvents: [ScheduleItem] {
        CalendarWidgetCache.events()
            .filter { !$0.allDay && $0.isDeadline != true }
            .sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }

    private func entry(for date: Date, events: [ScheduleItem], configuration: NextCalendarOptions) -> NextCalendarEntry {
        .init(date: date, item: events.first { $0.start > date }, showLockScreenTitle: configuration.showLockScreenTitle)
    }
}

struct NextCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: CalendarWidgetCache.nextKind, intent: NextCalendarOptions.self,
                               provider: NextCalendarProvider()) { entry in
            NextCalendarWidgetView(entry: entry)
        }
        .configurationDisplayName("次の予定")
        .description("次の開始時刻と、開始までの時間を確認します。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct NextCalendarWidgetView: View {
    let entry: NextCalendarEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("次の予定", systemImage: "calendar").font(.caption.weight(.semibold))
            if let item = entry.item {
                let locked = family == .accessoryRectangular
                if !locked || entry.showLockScreenTitle {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1).privacySensitive()
                }
                let time = JapanTime.clock(item.start)
                Text(JapanTime.calendar.isDate(item.start, inSameDayAs: entry.date)
                     ? time : JapanTime.date(item.start) + " " + time)
                    .font(.caption.weight(.medium))
                if !locked || entry.showLockScreenTitle {
                    Text(timerInterval: entry.date...item.start, countsDown: true)
                        .font(.caption2.monospacedDigit())
                        .accessibilityLabel("開始までの残り時間")
                }
            } else {
                Text("次の予定はありません").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(entry.item.map { AppRoute.calendarEvent(id: $0.id, day: JapanTime.dayString($0.start)).url }
                   ?? AppRoute.calendar.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct TodayWorkProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
        let tasks: [CalendarWidgetCache.Work]
    }

    func placeholder(in context: Context) -> Entry {
        .init(date: .now, tasks: [.init(id: 1, title: "資料をまとめる")])
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(on: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date.now
        let midnight = JapanTime.calendar.dateInterval(of: .day, for: now)!.end
        completion(Timeline(entries: [entry(on: now), entry(on: midnight)], policy: .atEnd))
    }

    private func entry(on day: Date) -> Entry {
        .init(date: day, tasks: CalendarWidgetCache.tasks(on: day))
    }
}

struct TodayWorkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CalendarWidgetCache.tasksKind, provider: TodayWorkProvider()) { entry in
            TodayWorkWidgetView(entry: entry)
        }
        .configurationDisplayName("今日やる")
        .description("今日やる未完了タスクから、タスク詳細を開きます。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TodayWorkWidgetView: View {
    let entry: TodayWorkProvider.Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("今日やる", systemImage: "checklist").font(.caption.weight(.semibold))
            if entry.tasks.isEmpty {
                Text("アプリで今日やるタスクを確認").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entry.tasks.prefix(family == .systemSmall ? 2 : 4)) { task in
                Link(destination: AppRoute.serverTask(task.id).url) {
                    Text(task.title).font(.caption).lineLimit(1).privacySensitive()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct CalendarQuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LIFECORE.CalendarQuickAdd", provider: TodayWorkProvider()) { _ in
            VStack(alignment: .leading, spacing: 10) {
                Link(destination: AppRoute.addEvent.url) {
                    Label("予定を追加", systemImage: "calendar.badge.plus")
                }
                Link(destination: AppRoute.addTask.url) {
                    Label("タスクを追加", systemImage: "plus.circle")
                }
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("クイック追加")
        .description("予定とタスクの入力画面を直接開きます。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
