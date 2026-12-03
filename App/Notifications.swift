import SwiftUI
import UserNotifications

final class NotificationRouter: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static let sharedRoute = RouteInbox()
    nonisolated static let importantCategory = "lifecore.important-task"
    nonisolated static let confirmedCategory = "lifecore.important-task.review"
    private nonisolated static let attentionCategory = "LIFECORE_TASK_ATTENTION_V1"
    private nonisolated static let attentionStart = "lifecore.attention.start"
    private nonisolated static let attentionSnooze = "lifecore.attention.snooze15"
    private nonisolated static let attentionOpen = "lifecore.attention.open"
    private static let reviewCompletionAction = "lifecore.task.review-completion"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let start = UNNotificationAction(identifier: TaskCommand.start.rawValue, title: "今すぐ始める",
                                         options: [.foreground])
        let snooze = UNNotificationAction(identifier: TaskCommand.snooze.rawValue, title: "10分後に再通知")
        let complete = UNNotificationAction(identifier: TaskCommand.complete.rawValue, title: "完了にする")
        let review = UNNotificationAction(identifier: Self.reviewCompletionAction, title: "完了を確認",
                                          options: [.foreground])
        let attentionActions = [
            UNNotificationAction(identifier: Self.attentionStart, title: "着手する", options: [.foreground]),
            UNNotificationAction(identifier: Self.attentionSnooze, title: "15分後に延期", options: [.foreground]),
            UNNotificationAction(identifier: Self.attentionOpen, title: "タスクを開く", options: [.foreground])
        ]
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.attentionCategory, actions: attentionActions,
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.importantCategory, actions: [start, snooze, complete],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.confirmedCategory, actions: [start, snooze, review],
                                   intentIdentifiers: [])
        ])
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await NativePush.shared.receivedToken(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            NativePush.shared.status = "Appleへの端末登録ができませんでした。通信状態を確認して再試行してください。"
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let payload = response.notification.request.content.userInfo
        if response.notification.request.content.categoryIdentifier == Self.attentionCategory {
            guard response.actionIdentifier != UNNotificationDismissActionIdentifier,
                  let tap = payload["tap"] as? [String: Any], tap["screen"] as? String == "now_action",
                  let taskID = tap["task_id"] as? Int, taskID > 0 else { return }
            let action = response.actionIdentifier
            if let stage = tap["stage"] as? String, ["start1", "start2", "start3", "start4"].contains(stage),
               let series = tap["series_id"] as? String, let fingerprint = tap["fingerprint"] as? String,
               [Self.attentionStart, Self.attentionSnooze].contains(action) {
                await NativePush.shared.respondToAttention(taskID: taskID, seriesID: series,
                    fingerprint: fingerprint, action: action == Self.attentionStart ? "start" : "snooze15")
            }
            await MainActor.run { Self.sharedRoute.alarmTaskKey = "server-\(taskID)" }
            return
        }
        if let taskID = ServerImportantNotifications.target(in: payload) {
            await MainActor.run { Self.sharedRoute.alarmTaskKey = "server-\(taskID)" }
            return
        }
        if let notificationID = payload["notification_id"] as? String, !notificationID.isEmpty {
            await MainActor.run { Self.sharedRoute.notificationID = notificationID }
            return
        }
        guard let value = response.notification.request.content.userInfo["taskID"] as? String,
              let id = UUID(uuidString: value) else { return }
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case TaskCommand.start.rawValue:
                AppModel.shared.applyTaskCommand(.start, id: id)
                Self.sharedRoute.route = .task(id)
            case TaskCommand.snooze.rawValue:
                AppModel.shared.applyTaskCommand(.snooze, id: id)
            case TaskCommand.complete.rawValue:
                if let task = AppModel.shared.tasks.first(where: { $0.id == id }), task.criteria.isEmpty {
                    AppModel.shared.applyTaskCommand(.complete, id: id)
                }
            case Self.reviewCompletionAction, UNNotificationDefaultActionIdentifier:
                Self.sharedRoute.route = .task(id)
            default:
                break
            }
        }
    }
}

@MainActor
final class RouteInbox: ObservableObject {
    @Published var route: AppRoute?
    @Published var notificationID: String?
    @Published var alarmTaskKey: String?
}

actor ImportantNotifications {
    private let center = UNUserNotificationCenter.current()
    private var latestRevision = 0

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func sync(_ tasks: [TaskItem], revision: Int) async throws -> Bool {
        guard revision > latestRevision else { return false }
        latestRevision = revision
        let settings = await center.notificationSettings()
        let pending = await center.pendingNotificationRequests()
        guard revision == latestRevision else { return false }
        let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let now = Date()
        let items = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let reminders = allowed ? items.values.flatMap { $0.reminders(after: now) }
            .sorted { $0.date < $1.date } : []
        // Keep one slot available for the explicitly requested test notification.
        let desired = Array(reminders.prefix(63))
        let identifiers = Set(desired.map(\.identifier))
        let ordinary = pending.filter {
            $0.identifier.hasPrefix(TaskReminder.prefix) && !$0.identifier.hasSuffix(".test")
        }
        let obsolete = ordinary.map(\.identifier).filter { !identifiers.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        center.removeDeliveredNotifications(withIdentifiers: items.values.filter { $0.phase == .completed || !$0.important }
            .flatMap { task in
                [TaskReminder.Kind.start, .due, .snooze, .test].map {
                    TaskReminder(task: task.id, kind: $0, date: now).identifier
                }
            })
        let invalidTestIDs = items.values.filter { $0.phase == .completed || !$0.important }.map {
            TaskReminder(task: $0.id, kind: .test, date: now).identifier
        }
        center.removePendingNotificationRequests(withIdentifiers: invalidTestIDs)
        for reminder in desired {
            guard revision == latestRevision else { return false }
            guard let task = items[reminder.task] else { continue }
            try await schedule(reminder, task: task)
        }
        return reminders.count > desired.count
    }

    func test(_ task: TaskItem) async throws {
        let pending = await center.pendingNotificationRequests()
        let testIDs = pending.map(\.identifier).filter {
            $0.hasPrefix(TaskReminder.prefix) && $0.hasSuffix(".test")
        }
        center.removePendingNotificationRequests(withIdentifiers: testIDs)
        try await schedule(.init(task: task.id, kind: .test, date: .now.addingTimeInterval(10)), task: task)
    }

    private func schedule(_ reminder: TaskReminder, task: TaskItem) async throws {
        let content = UNMutableNotificationContent()
        content.title = reminder.kind.title
        content.body = task.title
        content.sound = .default
        if reminder.kind != .test {
            content.categoryIdentifier = task.criteria.isEmpty
                ? NotificationRouter.importantCategory : NotificationRouter.confirmedCategory
        }
        content.userInfo = ["taskID": reminder.task.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, reminder.date.timeIntervalSinceNow), repeats: false
        )
        try await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }
}


enum ServerImportantNotifications {
    private struct Active: Decodable {
        struct Item: Decodable {
            let notifications: [Notice]
        }
        struct Notice: Decodable {
            let id: String
        }
        let complete: Bool
        let deliveryEnabled: Bool
        let nativeCleanupScope: String
        let items: [Item]
    }

    static func target(in payload: [AnyHashable: Any]) -> Int? {
        let tap = payload["tap"] as? [String: Any] ?? [:]
        guard tap["screen"] as? String == "calendar",
              let stage = tap["stage"] as? String, ["start", "end", "followup"].contains(stage),
              let fingerprint = tap["fingerprint"] as? String, !fingerprint.isEmpty,
              let id = tap["task_id"] as? Int, id > 0 else { return nil }
        return id
    }

    static func reconcile() async {
        let center = UNUserNotificationCenter.current()
        guard let active: Active = try? await ServerTasks.send(path: "/api/task-notifications/active"),
              active.complete, active.deliveryEnabled, active.nativeCleanupScope == "important_task",
              !Task.isCancelled else { return }
        let valid = Set(active.items.flatMap { $0.notifications.map(\.id) })
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        guard !Task.isCancelled else { return }
        func obsolete(_ request: UNNotificationRequest) -> Bool {
            let payload = request.content.userInfo
            guard target(in: payload) != nil,
                  let id = payload["notification_id"] as? String else { return false }
            return !valid.contains(id)
        }
        center.removePendingNotificationRequests(withIdentifiers: pending.filter(obsolete).map(\.identifier))
        center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request).filter(obsolete).map(\.identifier))
    }
}
