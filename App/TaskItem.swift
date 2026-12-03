import Foundation

struct TaskItem: Codable, Identifiable, Equatable {
    enum Phase: String, Codable {
        case open, started, completed

        var label: String {
            switch self {
            case .open: return "未着手"
            case .started: return "作業中"
            case .completed: return "完了"
            }
        }
    }

    let id: UUID
    var title: String
    var criteria: String
    var due: Date?
    var scheduled: Date?
    var important: Bool
    var phase: Phase
    var startedAt: Date?
    var focusUntil: Date?
    var snoozedUntil: Date?
    var attachmentID: UUID?
    var category: String?
    var project: String?
    var projectID: String?
    var todayDay: String?

    init(id: UUID = UUID(), title: String = "", criteria: String = "",
         due: Date? = nil, scheduled: Date? = nil, important: Bool = false, phase: Phase = .open) {
        self.id = id
        self.title = title
        self.criteria = criteria
        self.due = due
        self.scheduled = scheduled
        self.important = important
        self.phase = phase
    }

    func reminders(after now: Date) -> [TaskReminder] {
        guard important, phase != .completed else { return [] }
        var values: [TaskReminder] = []
        if let snoozedUntil, snoozedUntil > now {
            values.append(.init(task: id, kind: .snooze, date: snoozedUntil))
        }
        if phase == .open, let scheduled, scheduled > now, scheduled != snoozedUntil {
            values.append(.init(task: id, kind: .start, date: scheduled))
        }
        if let due, due > now, due != snoozedUntil, due != scheduled || phase == .started {
            values.append(.init(task: id, kind: .due, date: due))
        }
        return values
    }
}

struct TaskReminder: Equatable {
    enum Kind: String {
        case start, due, snooze, test

        var title: String {
            switch self {
            case .start: return "重要タスクの作業開始時刻です"
            case .due: return "重要タスクの期限です"
            case .snooze: return "重要タスクの再通知です"
            case .test: return "LIFECOREのテスト通知"
            }
        }
    }

    let task: UUID
    let kind: Kind
    let date: Date
    static let prefix = "lifecore.task."

    var identifier: String { "\(Self.prefix)\(task.uuidString).\(kind.rawValue)" }
}

