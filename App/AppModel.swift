import SwiftUI
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var schedule: [ScheduleItem] = WidgetSchedule.read()
    @Published private(set) var connecting = false
    @Published private(set) var connected = UserDefaults.standard.bool(forKey: AppModel.calendarConnectedKey)
        || CalendarToken.read() != nil
    @Published private(set) var calendarStatus = ""
    @Published private(set) var notificationStatus = ""
    @Published var alert: String?
    private static let calendarConnectedKey = "calendar-connected-v1"
    private let notifier = ImportantNotifications()
    private let watchSync = PhoneWatchSync()
    private var calendarFetchedAt = UserDefaults.standard.object(forKey: WatchSnapshot.calendarTimestampKey) as? Date
    private let tasksKey = "tasks.v1"
    private var reminderRevision = 0
    private var scheduling = false
    private var testInProgress = false

    init() {
        if let data = UserDefaults.standard.data(forKey: tasksKey) {
            do {
                tasks = try JSONDecoder().decode([TaskItem].self, from: data)
            } catch {
                alert = "端末内のタスクを読み込めませんでした。"
            }
        }
        syncWatch()
    }

    func syncWatch() {
        watchSync.publish(schedule: schedule, fetchedAt: connected ? calendarFetchedAt : nil, tasks: tasks)
    }

    func save(_ task: TaskItem) {
        var updated = tasks
        if let index = updated.firstIndex(where: { $0.id == task.id }) {
            updated[index] = task
        } else {
            updated.append(task)
        }
        do {
            let data = try JSONEncoder().encode(updated)
            UserDefaults.standard.set(data, forKey: tasksKey)
            tasks = updated
            syncWatch()
            reconcileReminders()
        } catch {
            alert = "タスクを保存できませんでした。"
        }
    }

    func authorize() async {
        do {
            let allowed = try await notifier.requestPermission()
            notificationStatus = allowed ? "通知が許可されています。" : "iPhoneの設定でLIFECOREの通知を許可してください。"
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
                alert = "iPhoneの設定でLIFECOREの通知を許可してください。"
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
            let events = try await CalendarConnection.fetch(token: token, now: fetchedAt)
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
            calendarStatus = "LIFECOREに接続できません。iPhoneのTailscale接続を確認してください。"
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
            syncWatch()
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSchedule.kind)
            calendarStatus = "接続を解除しました。"
        } catch {
            alert = error.localizedDescription
        }
    }
}

