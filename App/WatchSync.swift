import Foundation
import WatchConnectivity
import WidgetKit

@MainActor
final class PhoneWatchSync: NSObject, WCSessionDelegate {
    private var current: WatchSnapshot?
    var handleTaskCommand: ((WatchTaskCommand) -> Bool)?
    var handleRefresh: (() async -> Void)?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func publish(schedule: [ScheduleItem], fetchedAt: Date?, tasks: [TaskItem],
                 focus: WatchSnapshot.Focus?, now: Date = .now) {
        let today = JapanTime.calendar.startOfDay(for: now)
        let events = schedule.filter { $0.end > today }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            .prefix(48)
            .map { ScheduleItem(id: $0.id, title: String($0.calendarTitle.prefix(160)), start: $0.start,
                                end: $0.end, allDay: $0.allDay) }

        let important = tasks.filter { $0.important && $0.phase != .completed }
            .map { WatchTask(id: $0.id, title: String($0.title.prefix(160)), due: $0.due,
                             scheduled: $0.scheduled, started: $0.phase == .started,
                             criteria: $0.criteria.isEmpty ? nil : $0.criteria) }
            .sorted { ($0.nextDate ?? .distantFuture, $0.id.uuidString) <
                ($1.nextDate ?? .distantFuture, $1.id.uuidString) }

        let snapshot = WatchSnapshot(schedule: fetchedAt == nil ? [] : events, calendarFetchedAt: fetchedAt,
                                     tasks: Array(important.prefix(32)), syncedAt: now, focus: focus)
        if (current?.tasks != snapshot.tasks || current?.schedule != snapshot.schedule), let data = try? JSONEncoder().encode(snapshot),
           WatchSnapshot.save(data) {
            WidgetCenter.shared.reloadTimelines(ofKind: "LIFECORE.NextImportantTask")
        }
        current = snapshot
        sendLatest()
    }

    private func sendLatest() {
        guard WCSession.isSupported(), let current else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(current) else { return }
        do {
            try session.updateApplicationContext([WatchSnapshot.contextKey: data])
        } catch {
            // The latest snapshot remains available for the next app activation or data refresh.
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.sendLatest() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.sendLatest() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[WatchSnapshot.requestKey] as? Bool == true else {
            replyHandler([:])
            return
        }
        Task { @MainActor in
            if let current = self.current, let data = try? JSONEncoder().encode(current) {
                replyHandler([WatchSnapshot.contextKey: data])
            } else {
                replyHandler([:])
            }
            await self.handleRefresh?()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        guard let action = try? JSONDecoder().decode(WatchTaskCommand.self, from: messageData),
              action.command == .start || action.command == .complete else {
            replyHandler(Data())
            return
        }
        Task { @MainActor in
            let result: Data
            if self.handleTaskCommand?(action) == true, let current = self.current {
                result = (try? JSONEncoder().encode(current)) ?? Data()
            } else {
                result = Data()
            }
            replyHandler(result)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in WCSession.default.activate() }
    }
}
