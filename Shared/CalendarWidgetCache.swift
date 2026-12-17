
import Foundation

enum CalendarWidgetCache {
    static let nextKind = "LIFECORE.NextCalendarEvent"
    static let tasksKind = "LIFECORE.TodayWork"
    private static let agendaKey = "calendar-widget-agenda-v1"
    private static let tasksKey = "calendar-widget-tasks-v1"

    struct Work: Codable, Equatable, Identifiable {
        let id: Int
        let title: String
    }

    private struct Agenda: Codable, Equatable {
        var fixed: [ScheduleItem] = []
        var google: [ScheduleItem] = []
        var work: [ScheduleItem] = []
    }

    private struct Workday: Codable, Equatable {
        let day: Date
        let tasks: [Work]
    }

    static func events() -> [ScheduleItem] {
        guard let agenda: Agenda = read(agendaKey) else { return WidgetSchedule.read() }
        return agenda.fixed + agenda.google + agenda.work
    }

    static func tasks(on date: Date) -> [Work] {
        guard let value: Workday = read(tasksKey), JapanTime.calendar.isDate(value.day, inSameDayAs: date) else {
            return []
        }
        return value.tasks
    }

    static func saveTasks(_ tasks: [Work], now: Date) -> Bool {
        let value = Workday(day: JapanTime.calendar.startOfDay(for: now), tasks: tasks)
        return saveIfChanged(value, key: tasksKey)
    }

    static func update(_ covered: DateInterval, fixed: [ScheduleItem]?, google: [ScheduleItem]?,
                       work: [ScheduleItem]?, now: Date = .now) -> Bool {
        guard fixed != nil || google != nil || work != nil else { return false }
        let calendar = JapanTime.calendar
        let today = calendar.startOfDay(for: now)
        guard let horizon = calendar.date(byAdding: .day, value: 2, to: today),
              covered.start < horizon, covered.end > today else { return false }
        func overlaps(_ item: ScheduleItem, _ interval: DateInterval) -> Bool {
            item.start < interval.end && item.end > interval.start
        }

        func updated(_ current: [ScheduleItem], with replacement: [ScheduleItem]?) -> [ScheduleItem] {
            let visible = DateInterval(start: today, end: horizon)
            let merged = replacement.map { next in
                current.filter { !overlaps($0, covered) } + next
            } ?? current
            var seen = Set<String>()
            return merged.filter { overlaps($0, visible) && seen.insert($0.id).inserted }
                .sorted { lhs, rhs in
                    lhs.start == rhs.start ? lhs.id < rhs.id : lhs.start < rhs.start
                }
        }

        let existing: Agenda = read(agendaKey) ?? .init()
        let next = Agenda(fixed: updated(existing.fixed, with: fixed),
                          google: updated(existing.google, with: google),
                          work: updated(existing.work, with: work))
        return saveIfChanged(next, key: agendaKey)
    }

    static func clear() {
        let defaults = UserDefaults(suiteName: WidgetSchedule.group)
        defaults?.removeObject(forKey: agendaKey)
        defaults?.removeObject(forKey: tasksKey)
    }

    private static func read<Value: Decodable>(_ key: String) -> Value? {
        guard let data = UserDefaults(suiteName: WidgetSchedule.group)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private static func saveIfChanged<Value: Codable & Equatable>(_ value: Value, key: String) -> Bool {
        let previous: Value? = read(key)
        guard value != previous, let defaults = UserDefaults(suiteName: WidgetSchedule.group),
              let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}
