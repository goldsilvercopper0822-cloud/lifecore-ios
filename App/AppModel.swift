import ActivityKit
import SwiftUI
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var schedule: [ScheduleItem] = WidgetSchedule.read()
    @Published private(set) var connecting = false
    @Published private(set) var connected = UserDefaults.standard.bool(forKey: AppModel.calendarConnectedKey)
        || CalendarToken.read() != nil
    @Published private(set) var calendarStatus = ""
    @Published private(set) var notificationStatus = ""
    @Published var alert: String?
    @Published private(set) var captures: [SharedCapture] = []
    private static let calendarConnectedKey = "calendar-connected-v1"
    private let notifier = ImportantNotifications()
    private let watchSync = PhoneWatchSync()
    private var calendarFetchedAt = UserDefaults.standard.object(forKey: WatchSnapshot.calendarTimestampKey) as? Date
    private let tasksKey = "tasks.v1"
    private var reminderRevision = 0
    private var scheduling = false
    private var testInProgress = false
    @Published private(set) var sharedTimer: HomeData.Timer?
    private(set) var sharedTimerObservedAt = Date.now
    private var watchServerFocus: WatchSnapshot.Focus?

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_TASK_DETAIL_FIXTURE"] == "1" {
            let fixtureID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
            tasks = [TaskItem(id: fixtureID, title: "詳細表示のテストタスク")]
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: tasksKey) {
            do {
                tasks = try JSONDecoder().decode([TaskItem].self, from: data)
            } catch {
                alert = "端末内のタスクを読み込めませんでした。"
            }
        }
        watchSync.handleTaskCommand = { [weak self] action in
            guard let self, let task = tasks.first(where: { $0.id == action.id }) else { return false }
            if action.command == .complete, !task.criteria.isEmpty, action.confirmedCriteria != task.criteria {
                return false
            }
            return applyTaskCommand(action.command, id: action.id)
        }
        watchSync.handleRefresh = { [weak self] in
            guard let self else { return }
            if self.connected { _ = await self.refreshCalendar() }
            self.syncWatch()
        }
        refreshCaptures()
        syncWatch()
    }

    func refreshCaptures() {
        captures = SharedCapture.pending(excluding: Set(tasks.compactMap(\.attachmentID)))
    }

    func discardCapture(_ id: UUID) {
        SharedCapture.remove(id)
        refreshCaptures()
    }

    func syncWatch() {
        let now = Date.now
        let local = tasks.first { $0.phase == .started && $0.focusUntil != nil }
        let localFocus = local.flatMap { task in
            task.focusUntil.map {
                WatchSnapshot.Focus(title: task.title, remaining: 0,
                                    runningSince: $0.addingTimeInterval(-1500), elapsed: 0)
            }
        }
        let defaults = UserDefaults.standard
        let reference = defaults.double(forKey: "serverFocusEnd")
        let detailFocus = defaults.integer(forKey: "serverFocusTaskID") > 0 && reference > 0
            ? WatchSnapshot.Focus(title: defaults.string(forKey: "serverFocusTitle") ?? "作業中のタスク",
                                  remaining: 0, runningSince: Date(timeIntervalSince1970: reference - 1500), elapsed: 0)
            : nil
        watchSync.publish(schedule: schedule, fetchedAt: connected ? calendarFetchedAt : nil, tasks: tasks,
                          focus: watchServerFocus ?? detailFocus ?? localFocus)
    }

    func updateWatchFocus(_ timer: HomeData.Timer?) {
        if sharedTimer?.id != timer?.id || sharedTimer?.revision != timer?.revision ||
            sharedTimer?.workSeconds != timer?.workSeconds || sharedTimer?.status != timer?.status {
            sharedTimerObservedAt = .now
            sharedTimer = timer
        }
        watchServerFocus = timer.flatMap {
            guard ["running", "paused", "break"].contains($0.status) else { return nil }
            return WatchSnapshot.Focus(title: $0.taskTitle, remaining: 0,
                                runningSince: $0.status == "running" ? .now : nil, elapsed: max(0, $0.workSeconds))
        }
        syncWatch()
        syncServerFocusActivity(timer)
    }

    private func syncServerFocusActivity(_ timer: HomeData.Timer?) {
        let activities = Activity<FocusActivity>.activities.filter { $0.attributes.sessionID != nil }
        let current = activities.first { $0.attributes.sessionID == timer?.id }
        for activity in activities where activity.id != current?.id {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        guard let timer, ["running", "paused", "break"].contains(timer.status),
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date.now
        let elapsed = max(0, timer.workSeconds)
        let start = now.addingTimeInterval(-Double(elapsed))
        let state = FocusActivity.ContentState(startedAt: start, endsAt: now,
                                               revision: timer.revision,
                                               pausedElapsed: timer.status == "running" ? nil : elapsed)
        let content = ActivityContent(state: state, staleDate: nil)
        if let current {
            Task { await current.update(content) }
        } else {
            _ = try? Activity.request(
                attributes: FocusActivity(taskID: UUID(), title: timer.taskTitle,
                                          serverTaskID: timer.taskId, sessionID: timer.id),
                content: content, pushType: nil
            )
        }
    }

    func publishDetailFocus() {
        syncWatch()
        syncFocusActivity()
    }

    func save(_ task: TaskItem) {
        storeTask(task)
    }

    @discardableResult
    func storeTask(_ task: TaskItem) -> Bool {
        var updated = tasks
        if let index = updated.firstIndex(where: { $0.id == task.id }) {
            updated[index] = task
        } else {
            updated.append(task)
        }
        return replaceTasks(updated)
    }

    @discardableResult
    func applyTaskCommand(_ command: TaskCommand, id: UUID, now: Date = .now) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].phase != .completed else { return false }
        var updated = tasks
        switch command {
        case .start:
            if updated[index].phase == .started { return true }
            for item in updated.indices {
                updated[item].focusUntil = nil
            }
            updated[index].phase = .started
            updated[index].startedAt = now
            updated[index].focusUntil = now.addingTimeInterval(25 * 60)
            updated[index].snoozedUntil = nil
        case .complete:
            updated[index].phase = .completed
            updated[index].focusUntil = nil
            updated[index].snoozedUntil = nil
        case .snooze:
            guard updated[index].important else { return false }
            updated[index].snoozedUntil = now.addingTimeInterval(10 * 60)
        }
        guard replaceTasks(updated) else { return false }
        if #available(iOS 26.0, *), updated[index].phase == .completed {
            TaskAlarmSection.cancelAfterCompletion(taskKey: "device-\(id)")
        }
        return true
    }

    private func replaceTasks(_ updated: [TaskItem]) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_TASK_DETAIL_FIXTURE"] == "1" {
            tasks = updated
            return true
        }
        #endif
        do {
            let data = try JSONEncoder().encode(updated)
            UserDefaults.standard.set(data, forKey: tasksKey)
            tasks = updated
            refreshCaptures()
            syncWatch()
            reconcileReminders()
            syncFocusActivity()
            return true
        } catch {
            alert = "タスクを保存できませんでした。"
            return false
        }
    }

    func syncFocusActivity(now: Date = .now) {
        syncDetailActivity()
        let current = tasks.first { $0.phase == .started && $0.focusUntil != nil }
        for activity in Activity<FocusActivity>.activities
        where activity.attributes.sessionID == nil && activity.attributes.serverTaskID == nil &&
              activity.attributes.taskID != current?.id {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        guard let current, let start = current.startedAt, let end = current.focusUntil,
              ActivityAuthorizationInfo().areActivitiesEnabled,
              !Activity<FocusActivity>.activities.contains(where: { $0.attributes.taskID == current.id }) else { return }
        let state = FocusActivity.ContentState(startedAt: start, endsAt: end)
        do {
            _ = try Activity.request(attributes: FocusActivity(taskID: current.id, title: current.title),
                                     content: ActivityContent(state: state, staleDate: nil), pushType: nil)
        } catch {
            // The countdown remains saved even if iOS cannot present a Live Activity in this context.
        }
    }

    private func syncDetailActivity() {
        let defaults = UserDefaults.standard
        let id = defaults.integer(forKey: "serverFocusTaskID")
        let reference = defaults.double(forKey: "serverFocusEnd")
        let activities = Activity<FocusActivity>.activities.filter {
            $0.attributes.serverTaskID != nil && $0.attributes.sessionID == nil
        }
        let start = Date(timeIntervalSince1970: reference - 1500)
        let existing = activities.first { $0.attributes.serverTaskID == id && $0.content.state.startedAt == start }
        for activity in activities where activity.id != existing?.id {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        guard id > 0, reference > 0, existing == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let title = defaults.string(forKey: "serverFocusTitle") ?? "作業中のタスク"
        let state = FocusActivity.ContentState(startedAt: start, endsAt: start)
        _ = try? Activity.request(
            attributes: FocusActivity(taskID: UUID(), title: title, serverTaskID: id),
            content: ActivityContent(state: state, staleDate: nil), pushType: nil
        )
    }

    func authorize() async {
        do {
            let allowed = try await notifier.requestPermission()
            notificationStatus = allowed ? "通知が許可されています。" : "端末の設定でLIFECOREの通知を許可してください。"
            if allowed { reconcileReminders() }
        } catch {
            alert = "通知の許可を確認できませんでした。"
        }
    }

    func test(_ task: TaskItem) async {
        guard !testInProgress else { return }
        testInProgress = true
        defer { testInProgress = false }
        do {
            guard try await notifier.requestPermission() else {
                alert = "端末の設定でLIFECOREの通知を許可してください。"
                return
            }
            guard let current = tasks.first(where: { $0.id == task.id && $0.important && $0.phase != .completed })
            else { return }
            try await notifier.test(current)
            alert = "約10秒後に通知します。タップするとこのタスクが開きます。"
            reconcileReminders()
        } catch {
            alert = "テスト通知を設定できませんでした。"
        }
    }

    func reconcileReminders() {
        reminderRevision += 1
        guard !scheduling else { return }
        scheduling = true
        Task {
            defer { scheduling = false }
            var submitted = 0
            while submitted != reminderRevision {
                submitted = reminderRevision
                do {
                    let limited = try await notifier.sync(tasks, revision: submitted)
                    if limited { notificationStatus = "通知枠の上限により、時刻が近いものから登録しています。" }
                } catch {
                    notificationStatus = "一部の通知を登録できませんでした。アプリを開き直すと再確認します。"
                }
            }
        }
    }

    @discardableResult
    func refreshCalendar(newToken: String? = nil) async -> Bool {
        guard !connecting else { return false }
        let token: String?
        if let newToken {
            let value = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
            token = value.isEmpty ? nil : value
        } else {
            token = CalendarToken.read()
        }
        connecting = true
        defer { connecting = false }
        do {
            let fetchedAt = Date()
            let primary = try await CalendarConnection.fetch(token: token, now: fetchedAt)
            let events: [ScheduleItem]
            if let day = JapanTime.calendar.dateInterval(of: .day, for: fetchedAt),
               let end = JapanTime.calendar.date(byAdding: .day, value: 1, to: day.end) {
                let range = DateInterval(start: day.start, end: end)
                async let local = try? TaskPlanning.events(in: range)
                async let planner = try? TaskPlanning.plannerEvents(in: range)
                let (localFeed, plannerFeed) = await (local, planner)
                let groups = [(localFeed?.calendarItems(in: range), "lifecore-"), (plannerFeed, "planner-")]
                let supplementary = groups.flatMap { items, prefix in
                    items ?? schedule.filter {
                        ($0.id.hasPrefix(prefix) || (prefix == "lifecore-" && $0.isDeadline == true))
                            && $0.end > range.start && $0.start < range.end
                    }
                }
                var seen = Set<String>()
                events = (primary + supplementary).filter { seen.insert($0.id).inserted }
            } else {
                events = primary
            }
            try Task.checkCancellation()
            if newToken != nil {
                if let token {
                    try CalendarToken.save(token)
                } else {
                    try CalendarToken.delete()
                }
            }
            UserDefaults.standard.set(true, forKey: Self.calendarConnectedKey)
            connected = true
            schedule = events
            let shared = WidgetSchedule.write(events)
            calendarFetchedAt = fetchedAt
            if shared {
                UserDefaults.standard.set(fetchedAt, forKey: WatchSnapshot.calendarTimestampKey)
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSchedule.kind)
            } else {
                UserDefaults.standard.removeObject(forKey: WatchSnapshot.calendarTimestampKey)
            }
            syncWatch()
            calendarStatus = shared
                ? "取得時刻 \(JapanTime.clock(.now))（日本時間）"
                : "アプリ内の予定を更新しました。ウィジェットへの共有を確認してください。"
            return true
        } catch is CancellationError {
            return false
        } catch let error as CalendarConnection.Failure {
            calendarStatus = error.localizedDescription
        } catch {
            calendarStatus = "LIFECOREに接続できません。端末のTailscale接続を確認してください。"
        }
        return false
    }

    func disconnect() {
        guard !connecting else { return }
        do {
            try CalendarToken.delete()
            UserDefaults.standard.removeObject(forKey: Self.calendarConnectedKey)
            connected = false
            schedule = []
            calendarFetchedAt = nil
            UserDefaults.standard.removeObject(forKey: WatchSnapshot.calendarTimestampKey)
            WidgetSchedule.write([])
            CalendarWidgetCache.clear()
            syncWatch()
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSchedule.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: CalendarWidgetCache.nextKind)
            WidgetCenter.shared.reloadTimelines(ofKind: CalendarWidgetCache.tasksKind)
            calendarStatus = "接続を解除しました。"
        } catch {
            alert = error.localizedDescription
        }
    }
}

