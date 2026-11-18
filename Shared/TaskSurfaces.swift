import Foundation

enum TaskCommand: String, Codable {
    case start, complete, snooze
}

struct WatchTaskCommand: Codable {
    let id: UUID
    let command: TaskCommand
    var confirmedCriteria: String? = nil
}

#if os(iOS)
import ActivityKit

struct FocusActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let startedAt: Date
        let endsAt: Date
        var pausedRemaining: Int? = nil
        var revision: Int? = nil
        var pausedElapsed: Int? = nil
    }

    let taskID: UUID
    let title: String
    var serverTaskID: Int? = nil
    var sessionID: String? = nil
}
#endif
