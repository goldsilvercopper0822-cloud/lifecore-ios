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
    }

    let taskID: UUID
    let title: String
}
#endif
