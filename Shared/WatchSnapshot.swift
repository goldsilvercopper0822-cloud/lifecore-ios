import Foundation

struct WatchTask: Codable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let due: Date?
    let scheduled: Date?
    let started: Bool
    var criteria: String? = nil

    var nextDate: Date? { started ? due : scheduled ?? due }
}

struct WatchSnapshot: Codable, Equatable {
    struct Focus: Codable, Equatable {
        let title: String
        let remaining: Int
        let runningSince: Date?
        var elapsed: Int? = nil
    }

    static let contextKey = "lifecoreWatchSnapshotV1"
    static let requestKey = "lifecoreRequestWatchSnapshot"
    static let calendarTimestampKey = "calendar-fetched-at-for-watch"
    static let widgetKind = "LIFECORE.WatchNextEvent"

    let schedule: [ScheduleItem]
    let calendarFetchedAt: Date?
    let tasks: [WatchTask]
    let syncedAt: Date
    var focus: Focus? = nil

    var calendarExpiry: Date? {
        calendarFetchedAt.flatMap {
            JapanTime.calendar.date(byAdding: .day, value: 2, to: JapanTime.calendar.startOfDay(for: $0))
        }
    }

    func hasCalendar(on date: Date) -> Bool {
        guard let calendarFetchedAt, let calendarExpiry else { return false }
        return date >= JapanTime.calendar.startOfDay(for: calendarFetchedAt) && date < calendarExpiry
    }

    func today(on date: Date) -> [ScheduleItem] {
        hasCalendar(on: date) ? ScheduleItem.today(schedule, on: date) : []
    }

    func nextEvent(on date: Date) -> ScheduleItem? {
        today(on: date)
            .first { !$0.allDay && $0.start > date }
    }

    func widgetDates(from date: Date) -> [Date] {
        guard let calendarExpiry, hasCalendar(on: date),
              let midnight = JapanTime.calendar.dateInterval(of: .day, for: date)?.end else {
            return [date]
        }
        let starts = schedule.filter { !$0.allDay && $0.start > date && $0.start < calendarExpiry }.map(\.start)
        return Array(Set([date, midnight, calendarExpiry] + starts)).sorted()
    }

    static func read() -> Self? {
        guard let data = UserDefaults(suiteName: WidgetSchedule.group)?.data(forKey: contextKey) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    @discardableResult
    static func save(_ data: Data) -> Bool {
        guard let defaults = UserDefaults(suiteName: WidgetSchedule.group) else { return false }
        defaults.set(data, forKey: contextKey)
        return true
    }
}
