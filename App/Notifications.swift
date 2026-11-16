import SwiftUI
import UserNotifications

final class NotificationRouter: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static let sharedRoute = RouteInbox()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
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
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let value = response.notification.request.content.userInfo["taskID"] as? String,
              let id = UUID(uuidString: value) else { return }
        await MainActor.run { Self.sharedRoute.route = .task(id) }
    }
}

@MainActor
final class RouteInbox: ObservableObject {
    @Published var route: AppRoute?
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
        let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.title) })
        let reminders = allowed ? tasks.flatMap { $0.reminders(after: now) }
            .sorted { $0.date < $1.date } : []
        // Keep one slot available for the explicitly requested test notification.
        let desired = Array(reminders.prefix(63))
        let identifiers = Set(desired.map(\.identifier))
        let ordinary = pending.filter {
            $0.identifier.hasPrefix(TaskReminder.prefix) && !$0.identifier.hasSuffix(".test")
        }
        let obsolete = ordinary.map(\.identifier).filter { !identifiers.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        center.removeDeliveredNotifications(withIdentifiers: tasks.filter { $0.phase == .completed || !$0.important }
            .flatMap { task in
                [TaskReminder.Kind.start, .due, .test].map {
                    TaskReminder(task: task.id, kind: $0, date: now).identifier
                }
            })
        let invalidTestIDs = tasks.filter { $0.phase == .completed || !$0.important }.map {
            TaskReminder(task: $0.id, kind: .test, date: now).identifier
        }
        center.removePendingNotificationRequests(withIdentifiers: invalidTestIDs)
        for reminder in desired {
            guard revision == latestRevision else { return false }
            try await schedule(reminder, title: titles[reminder.task] ?? "")
        }
        return reminders.count > desired.count
    }

    func test(_ task: TaskItem) async throws {
        let pending = await center.pendingNotificationRequests()
        let testIDs = pending.map(\.identifier).filter {
            $0.hasPrefix(TaskReminder.prefix) && $0.hasSuffix(".test")
        }
        center.removePendingNotificationRequests(withIdentifiers: testIDs)
        try await schedule(.init(task: task.id, kind: .test, date: .now.addingTimeInterval(10)), title: task.title)
    }

    private func schedule(_ reminder: TaskReminder, title: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = reminder.kind.title
        content.body = title
        content.sound = .default
        content.userInfo = ["taskID": reminder.task.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, reminder.date.timeIntervalSinceNow), repeats: false
        )
        try await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }
}

