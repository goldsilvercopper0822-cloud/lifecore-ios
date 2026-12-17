import Foundation

enum TaskPlanning {
    struct FixedEventDraft: Encodable {
        let expectedRevision: Int
        let requestID: UUID
        let title: String
        let start: String
        let end: String
        let kind = "fixed"
        var alarms: EventAlarmRule? = nil

        enum CodingKeys: String, CodingKey {
            case expectedRevision = "expected_revision"
            case requestID = "request_id"
            case title, start, end, kind, alarms
        }
    }

    static func fixedEventDraft(title: String, start: Date, end: Date) async throws -> FixedEventDraft {
        struct Status: Decodable { let revision: Int }
        let status: Status = try await ServerTasks.send(path: "/api/day-planner/status")
        let formatter = ISO8601DateFormatter()
        return FixedEventDraft(expectedRevision: status.revision, requestID: UUID(), title: title,
                               start: formatter.string(from: start), end: formatter.string(from: end))
    }

    @discardableResult
    static func createFixedEvent(_ draft: FixedEventDraft) async throws -> String {
        struct Receipt: Decodable { let blockId: String }
        let receipt: Receipt = try await ServerTasks.send(path: "/api/day-planner/fixed", method: "POST",
                                                          body: JSONEncoder().encode(draft))
        guard !receipt.blockId.isEmpty else { throw ServerTasks.Failure.invalidResponse }
        return receipt.blockId
    }

    static let defaultPlacementDuration: TimeInterval = 30 * 60

    static func plannedDay(after days: Int, relativeTo reference: Date) -> String? {
        JapanTime.calendar.date(byAdding: .day, value: days, to: reference).map(dayString)
    }

    struct UnscheduledTask: Decodable, Identifiable, Hashable {
        let taskId: Int
        let summary: String
        let deadlineDate: String?
        var deadlineAt: String? = nil
        var category: String? = nil
        var priority: String? = nil
        var completed: Bool? = nil
        var isOverdue: Bool? = nil
        var workState: String? = nil

        var id: Int { taskId }
    }

    enum CalendarTaskFilter: String, CaseIterable, Identifiable {
        case active = "返答待ちを除く"
        case videoReview = "動画チェック"
        case dueSoon = "期限間近"
        case overdue = "期限切れ"
        case waiting = "返答待ち"

        var id: Self { self }
    }

    struct CalendarTaskChoice: Identifiable {
        let task: UnscheduledTask
        var allowsRescheduling = false
        var id: Int { task.id }
    }

    static func isVideoReview(title: String, category: String?) -> Bool {
        category?.contains("動画チェック") == true || title.contains("動画チェック")
            || title.contains("社内確認・受領確認")
    }

    static func calendarTaskChoices(_ unplaced: [UnscheduledTask], listed: [ServerTask],
                                    pastEvents: [DayFeed.Event], hidden: Set<Int>,
                                    filter: CalendarTaskFilter, now: Date) -> [CalendarTaskChoice] {
        var seen = hidden
        let primary = unplaced.compactMap { task -> CalendarTaskChoice? in
            guard task.completed != true, seen.insert(task.id).inserted else { return nil }
            return .init(task: task)
        }
        let additional = additionalCalendarTasks(listed, pastEvents: pastEvents, excluding: seen)
            .map { CalendarTaskChoice(task: $0, allowsRescheduling: true) }
        let listedStates = Dictionary(listed.compactMap { task in
            task.effectiveWorkState.map { (task.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let calendar = JapanTime.calendar
        let today = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: 4, to: today) ?? today

        return (primary + additional).enumerated().compactMap { index, choice -> (Int, Date, Int, CalendarTaskChoice)? in
            let task = choice.task
            let waiting = (task.workState ?? listedStates[task.id]) == ServerWorkState.waiting.rawValue
            guard waiting == (filter == .waiting) else { return nil }
            let exact = CalendarConnection.Boundary(date: nil, dateTime: task.deadlineAt).parsed()
            let day = task.deadlineDate.flatMap(JapanTime.day)
            let deadline = exact ?? day
            let overdue = exact.map { $0 < now } ?? (task.isOverdue == true || day.map { $0 < today } == true)
            let dueSoon = !overdue && deadline.map { $0 < cutoff } == true
            let video = isVideoReview(title: task.summary, category: task.category)
            switch filter {
            case .active, .waiting: break
            case .videoReview: guard video else { return nil }
            case .dueSoon: guard dueSoon else { return nil }
            case .overdue: guard overdue else { return nil }
            }
            let priority = overdue ? 0 : dueSoon ? 1 : video ? 2 : 3
            return (priority, deadline ?? .distantFuture, index, choice)
        }.sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map { $0.3 }
    }

    static func additionalCalendarTasks(_ tasks: [ServerTask], pastEvents: [DayFeed.Event] = [],
                                        excluding excluded: Set<Int>) -> [UnscheduledTask] {
        var seen = excluded.union(tasks.filter(\.completed).map(\.id))
        let listed = tasks.compactMap { task -> UnscheduledTask? in
            guard seen.insert(task.id).inserted else { return nil }
            return UnscheduledTask(taskId: task.id, summary: task.title, deadlineDate: task.dueDay,
                                   category: task.category, priority: task.priority, isOverdue: task.isOverdue,
                                   workState: task.effectiveWorkState)
        }
        let returned = pastEvents.compactMap { event -> UnscheduledTask? in
            guard let id = event.taskId, seen.insert(id).inserted else { return nil }
            return UnscheduledTask(taskId: id, summary: event.summary, deadlineDate: event.deadlineDate,
                                   deadlineAt: event.deadlineAt, category: event.category, priority: event.priority,
                                   workState: event.workState)
        }
        return listed + returned
    }

    // Visible time blocks provide an exact end when the task list only has a date.
    static func calendarScheduleEnds(tasks: [ServerTask], events: [ScheduleItem], saved: [Int: Date]) -> [Int: Date] {
        var ends: [Int: Date] = [:]
        for task in tasks where !task.completed {
            if let end = CalendarConnection.Boundary(date: nil, dateTime: task.scheduleEndAt).parsed() {
                ends[task.id] = end
            } else if let value = task.scheduleEndDay ?? task.scheduleDay, let day = JapanTime.day(value) {
                ends[task.id] = JapanTime.calendar.date(byAdding: .day, value: 1, to: day)
            }
        }
        let rendered = events.compactMap { item -> (Int, Date)? in
            guard item.isDeadline != true, let id = item.linkedTaskID else { return nil }
            return (id, item.end)
        }
        ends.merge(Dictionary(rendered, uniquingKeysWith: max)) { _, end in end }
        ends.merge(saved) { _, updated in updated }
        return ends
    }

    static func hiddenCalendarTasks(ends: [Int: Date], completed: Set<Int>, at now: Date) -> Set<Int> {
        completed.union(ends.compactMap { $0.value > now ? $0.key : nil })
    }

    struct DayFeed: Decodable {
        struct Event: Decodable {
            let id: String
            let summary: String
            let start: CalendarConnection.Boundary
            let end: CalendarConnection.Boundary
            let marker: Bool
            let taskId: Int?
            let category: String?
            let deadlineDate: String?
            let deadlineAt: String?
            let priority: String?
            var completed: Bool? = nil
            var workState: String? = nil

            var item: ScheduleItem? {
                guard let startDate = start.parsed() else { return nil }
                let endDate: Date
                if marker {
                    endDate = start.date != nil
                        ? JapanTime.calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86400)
                        : startDate.addingTimeInterval(1)
                } else {
                    endDate = end.parsed() ?? startDate
                }
                guard endDate > startDate else { return nil }
                return ScheduleItem(id: "lifecore-" + id, title: summary, start: startDate,
                                    end: endDate, allDay: start.date != nil, taskImportant: priority == "高",
                                    linkedTaskID: taskId, taskCategory: category, isDeadline: marker,
                                    taskCompleted: completed ?? workState.map { $0 == "completed" })
            }
        }

        let items: [Event]
        let unscheduled: [UnscheduledTask]
        let unscheduledCount: Int

        func calendarItems(in interval: DateInterval) -> [ScheduleItem] {
            let visible = items.compactMap(\.item)
            var marked = Set(visible.filter { $0.isDeadline == true }.compactMap(\.linkedTaskID))
            var deadlines: [ScheduleItem] = []

            func addDeadline(id: Int?, title: String, date: String?, time: String?, category: String?, priority: String?, completed: Bool?) {
                guard let id, !marked.contains(id) else { return }
                let timed = CalendarConnection.Boundary(date: nil, dateTime: time).parsed()
                guard let start = timed ?? date.flatMap(JapanTime.day), interval.contains(start), start < interval.end else { return }
                marked.insert(id)
                let end = timed == nil
                    ? JapanTime.calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
                    : start.addingTimeInterval(1)
                deadlines.append(.init(id: "deadline-\(id)", title: title, start: start, end: end,
                                       allDay: timed == nil, taskImportant: priority == "高", linkedTaskID: id,
                                       taskCategory: category, isDeadline: true, taskCompleted: completed))
            }

            for item in items where !item.marker {
                addDeadline(id: item.taskId, title: item.summary, date: item.deadlineDate, time: item.deadlineAt,
                            category: item.category, priority: item.priority,
                            completed: item.completed ?? item.workState.map { $0 == "completed" })
            }
            for task in unscheduled {
                addDeadline(id: task.id, title: task.summary, date: task.deadlineDate, time: task.deadlineAt,
                            category: task.category, priority: task.priority, completed: task.completed)
            }
            return visible + deadlines
        }
    }

    static func plannerEvents(in interval: DateInterval) async throws -> [ScheduleItem] {
        struct Feed: Decodable {
            struct Event: Decodable {
                let id: String
                let summary: String
                let start: CalendarConnection.Boundary
                let end: CalendarConnection.Boundary

                let editable: Bool?
                let taskId: Int?
                let priority: String?
                let editKind: String?
                let kind: String?
                let plannerSource: String?
                let pastTimeEditable: Bool?
                let completed: Bool?
                let workState: String?

                func item(fixedEdit: ScheduleItem.FixedPlannerEdit?) -> ScheduleItem? {
                    guard let startDate = start.parsed(), let endDate = end.parsed(),
                          endDate > startDate else { return nil }
                    let standaloneFixed = taskId == nil && kind == "fixed" && plannerSource == "user"
                    var timeEdit: ScheduleItem.FixedPlannerEdit? = nil
                    if standaloneFixed, pastTimeEditable == true, var correction = fixedEdit {
                        correction.pastTimeCorrection = true
                        timeEdit = correction
                    } else if editable == true && (editKind == "fixed" || editKind == "work") {
                        timeEdit = fixedEdit
                    }
                    return ScheduleItem(id: "planner-" + id, title: summary, start: startDate,
                                        end: endDate, allDay: start.date != nil, plannerEventId: id,
                                        taskImportant: priority == "高", linkedTaskID: taskId,
                                        fixedPlannerEdit: timeEdit,
                                        taskCompleted: completed ?? workState.map { $0 == "completed" },
                                        fixedPlannerTitleEdit: standaloneFixed ? fixedEdit : nil,
                                        plannerKind: kind)
                }
            }
            let items: [Event]
            let revision: Int?
            let sourceHash: String?
        }

        do {
            let feed: Feed = try await ServerTasks.send(path: "/api/calendar-app/planner-events", query: [
                .init(name: "start", value: dayString(interval.start)),
                .init(name: "end", value: dayString(interval.end))
            ])
            let fixedEdit: ScheduleItem.FixedPlannerEdit?
            if let revision = feed.revision, let hash = feed.sourceHash, !hash.isEmpty {
                fixedEdit = .init(revision: revision, sourceHash: hash)
            } else {
                fixedEdit = nil
            }
            return feed.items.compactMap { $0.item(fixedEdit: fixedEdit) }
        } catch ServerTasks.Failure.http(404) {
            // Older servers do not expose the planner feed.
            return []
        }
    }

    struct Detail: Decodable {
        let id: Int
        let approved: Bool
        let effectiveWorkState: String
        let scheduleMode: String
        let scheduleRevision: Int
        let scheduleAt: String?
        let scheduleEndAt: String?

        var canSchedule: Bool {
            approved && scheduleMode == "unscheduled" && effectiveWorkState != "completed"
        }
    }

    struct ScheduleUpdate: Encodable {
        let expectedRevision: Int
        let mode = "timed"
        let day: String
        let clock: String
        let endDay: String
        let endClock: String
        let acknowledged = true

        enum CodingKeys: String, CodingKey {
            case expectedRevision = "expected_revision"
            case mode, day, clock, acknowledged
            case endDay = "end_day", endClock = "end_clock"
        }

        init(revision: Int, start: Date, end: Date) throws {
            let calendar = JapanTime.calendar
            let startMinute = calendar.dateInterval(of: .minute, for: start)?.start ?? start
            let endMinute = calendar.dateInterval(of: .minute, for: end)?.start ?? end
            guard endMinute > startMinute else { throw PlanningFailure.invalidTimes }
            expectedRevision = revision
            day = TaskPlanning.dayString(startMinute)
            endDay = TaskPlanning.dayString(endMinute)
            let formatter = TaskPlanning.formatter("HH:mm")
            clock = formatter.string(from: startMinute)
            endClock = formatter.string(from: endMinute)
        }
    }

    struct WorkUpdate: Encodable {
        let expectedRevision: Int
        let state: ServerWorkState.RawValue
        let waitingReason: String?
        let waitingFor: String?
        let followUpDate: String?
        let holdReason: String?
        let reviewDate: String?

        enum CodingKeys: String, CodingKey {
            case expectedRevision = "expected_revision"
            case state
            case waitingReason = "waiting_reason", waitingFor = "waiting_for", followUpDate = "follow_up_date"
            case holdReason = "hold_reason", reviewDate = "review_date"
        }
    }

    enum PlanningFailure: LocalizedError {
        case invalidTimes, taskUpdated

        var errorDescription: String? {
            switch self {
            case .invalidTimes: return "終了時刻は開始時刻より後にしてください。"
            case .taskUpdated: return "タスクの予定または状態が変わりました。やることを開き直してください。"
            }
        }
    }

    static func dayString(_ day: Date) -> String {
        formatter("yyyy-MM-dd").string(from: day)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = JapanTime.calendar
        formatter.timeZone = JapanTime.zone
        formatter.dateFormat = format
        return formatter
    }

    static func day(_ date: Date) async throws -> DayFeed {
        guard let interval = JapanTime.calendar.dateInterval(of: .day, for: date) else {
            throw ServerTasks.Failure.invalidResponse
        }
        return try await events(in: interval)
    }

    static func events(in interval: DateInterval) async throws -> DayFeed {
        return try await ServerTasks.send(
            path: "/api/local-calendar/events",
            query: [URLQueryItem(name: "start", value: dayString(interval.start)),
                    URLQueryItem(name: "end", value: dayString(interval.end))]
        )
    }

    static func detail(_ id: Int) async throws -> Detail {
        #if DEBUG
        if id == 424242, ProcessInfo.processInfo.environment["LIFECORE_CALENDAR_LAYOUT_FIXTURE"] == "1" {
            return .init(id: id, approved: true, effectiveWorkState: "not_started", scheduleMode: "unscheduled",
                         scheduleRevision: 0, scheduleAt: nil, scheduleEndAt: nil)
        }
        #endif
        let result: Detail = try await ServerTasks.send(path: "/api/tasks/\(id)")
        guard result.id == id else { throw ServerTasks.Failure.invalidResponse }
        return result
    }

    static func schedule(_ id: Int, update: ScheduleUpdate) async throws {
        let receipt: MutationReceipt = try await ServerTasks.send(
            path: "/api/tasks/\(id)/schedule", method: "PATCH", body: JSONEncoder().encode(update)
        )
        guard receipt.id == id else { throw ServerTasks.Failure.invalidResponse }
    }

    static func changeState(_ id: Int, update: WorkUpdate) async throws {
        let receipt: MutationReceipt = try await ServerTasks.send(
            path: "/api/tasks/\(id)/work", method: "PATCH", body: JSONEncoder().encode(update)
        )
        guard receipt.id == id else { throw ServerTasks.Failure.invalidResponse }
        if #available(iOS 26.0, *), update.state == ServerWorkState.completed.rawValue {
            await TaskAlarmSection.cancelAfterCompletion(taskKey: "server-\(id)")
        }
    }

    private struct MutationReceipt: Decodable { let id: Int }
}
