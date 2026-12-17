import Foundation

struct ScheduleItem: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    var googleCalendar: String? = nil
    var googleETag: String? = nil
    var googleEventId: String? = nil
    var googleColorCalendar: String? = nil
    var plannerEventId: String? = nil
    var taskImportant: Bool? = nil
    var linkedTaskID: Int? = nil
    var taskCategory: String? = nil
    var isDeadline: Bool? = nil
    var fixedPlannerEdit: FixedPlannerEdit? = nil
    var taskCompleted: Bool? = nil
    var fixedPlannerTitleEdit: FixedPlannerEdit? = nil
    var plannerKind: String? = nil
    var travelLocation: String? = nil
    var alarmSeries: String? = nil

    struct FixedPlannerEdit: Codable, Equatable {
        let revision: Int
        let sourceHash: String
        var pastTimeCorrection: Bool? = nil
    }

    static func today(_ items: [Self], on date: Date = .now) -> [Self] {
        guard let day = JapanTime.calendar.dateInterval(of: .day, for: date) else { return [] }
        return items
            .filter { $0.start < day.end && $0.end > day.start }
            .sorted {
                if $0.allDay != $1.allDay { return $0.allDay }
                if $0.start != $1.start { return $0.start < $1.start }
                return $0.id < $1.id
            }
    }

    var calendarImportant: Bool { taskImportant == true || title.hasPrefix("【重要】") }

    var calendarTitle: String { isDeadline == true ? "期限｜" + title : title }

    var calendarDisplayTitle: String {
        let displayTitle = title.hasPrefix("【重要】") ? String(title.dropFirst(4)).trimmingCharacters(in: .whitespaces) : title
        return isDeadline == true ? "期限｜" + displayTitle : displayTitle
    }

    var timeLabel: String { allDay ? "終日" : JapanTime.clock(start) }

    enum CalendarSource {
        case fixed, google, work

        var title: String {
            switch self {
            case .fixed: return "LIFECOREの固定予定"
            case .google: return "Googleカレンダー"
            case .work: return "作業予定"
            }
        }

        var icon: String {
            switch self {
            case .fixed: return "pin"
            case .google: return "globe"
            case .work: return "checklist"
            }
        }
    }

    var calendarSource: CalendarSource? {
        if googleColorCalendar != nil || googleCalendar != nil { return .google }
        if linkedTaskID != nil, isDeadline != true { return .work }
        if plannerKind == "fixed" || fixedPlannerTitleEdit != nil { return .fixed }
        return nil
    }
}

enum JapanTime {
    static let zone = TimeZone(identifier: "Asia/Tokyo")!
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = zone
        return value
    }

    static func clock(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP"), timeZone: zone)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP"), timeZone: zone)
            .month(.defaultDigits).day(.defaultDigits).weekday(.abbreviated))
    }

    static func dayString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func day(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return nil }
        return date
    }
}

enum AppRoute: Hashable {
    case today
    case calendar
    case addEvent
    case addTask
    case calendarEvent(id: String, day: String)
    case task(UUID)
    case serverTask(Int)

    init?(url: URL) {
        guard url.scheme == "lifecore", url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil else { return nil }
        if url.host == "calendar-event" {
            guard url.path.isEmpty,
                  let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  fields.count == 2,
                  let id = fields.first(where: { $0.name == "id" })?.value,
                  !id.isEmpty, id.utf8.count <= 2048,
                  let day = fields.first(where: { $0.name == "day" })?.value,
                  JapanTime.day(day) != nil else { return nil }
            self = .calendarEvent(id: id, day: day)
            return
        }
        guard url.query == nil else { return nil }
        switch url.host {
        case "today" where url.path.isEmpty:
            self = .today
        case "calendar" where url.path.isEmpty:
            self = .calendar
        case "add-event" where url.path.isEmpty:
            self = .addEvent
        case "add-task" where url.path.isEmpty:
            self = .addTask
        case "task":
            guard url.pathComponents.count == 2,
                  let id = UUID(uuidString: url.pathComponents[1]) else { return nil }
            self = .task(id)
        case "server-task":
            guard url.pathComponents.count == 2,
                  let id = Int(url.pathComponents[1]), id > 0 else { return nil }
            self = .serverTask(id)
        default: return nil
        }
    }

    var url: URL {
        switch self {
        case .today: return URL(string: "lifecore://today")!
        case .calendar: return URL(string: "lifecore://calendar")!
        case .addEvent: return URL(string: "lifecore://add-event")!
        case .addTask: return URL(string: "lifecore://add-task")!
        case .calendarEvent(let id, let day):
            var address = URLComponents()
            address.scheme = "lifecore"
            address.host = "calendar-event"
            address.queryItems = [.init(name: "id", value: id), .init(name: "day", value: day)]
            return address.url!
        case .task(let id): return URL(string: "lifecore://task/\(id.uuidString)")!
        case .serverTask(let id): return URL(string: "lifecore://server-task/\(id)")!
        }
    }
}

enum WidgetSchedule {
    static let group = "group.com.yutakaueno.lifecore"
    static let kind = "LIFECORE.Today"
    private static let key = "today-snapshot-v1"

    static func read() -> [ScheduleItem] {
        guard let data = UserDefaults(suiteName: group)?.data(forKey: key),
              let items = try? JSONDecoder().decode([ScheduleItem].self, from: data) else { return [] }
        return items
    }

    @discardableResult
    static func write(_ items: [ScheduleItem]) -> Bool {
        guard let defaults = UserDefaults(suiteName: group),
              let data = try? JSONEncoder().encode(items) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}
