#if os(iOS)
import AppIntents
import Foundation

struct StartImportantTask: LiveActivityIntent {
    static let title: LocalizedStringResource = "重要タスクを始める"

    @Parameter(title: "タスクID") var taskID: String

    init() {}
    init(id: UUID) { taskID = id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !LIFECORE_WIDGET
        if let id = UUID(uuidString: taskID) {
            AppModel.shared.applyTaskCommand(.start, id: id)
        }
        #endif
        return .result()
    }
}

struct FinishImportantTask: LiveActivityIntent {
    static let title: LocalizedStringResource = "重要タスクを完了する"

    @Parameter(title: "タスクID") var taskID: String

    init() {}
    init(id: UUID) { taskID = id.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !LIFECORE_WIDGET
        if let id = UUID(uuidString: taskID),
           let task = AppModel.shared.tasks.first(where: { $0.id == id }), task.criteria.isEmpty {
            AppModel.shared.applyTaskCommand(.complete, id: id)
        }
        #endif
        return .result()
    }
}
struct ChangeFocusTimer: LiveActivityIntent {
    static let title: LocalizedStringResource = "作業タイマーを操作"

    @Parameter(title: "計測ID") var sessionID: String
    @Parameter(title: "再開") var resume: Bool
    @Parameter(title: "版") var revision: Int

    init() {}
    init(sessionID: String, resume: Bool, revision: Int) {
        self.sessionID = sessionID
        self.resume = resume
        self.revision = revision
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !LIFECORE_WIDGET
        let snapshot = try await HomeData.snapshot()
        if let timer = snapshot.timer, timer.id == sessionID, timer.revision == revision,
           snapshot.timerEditable,
           resume ? ["paused", "break"].contains(timer.status) : timer.status == "running" {
            let updated = try await HomeData.change(timer, action: resume ? .resume : .pause, requestID: UUID())
            AppModel.shared.updateWatchFocus(updated)
        } else {
            AppModel.shared.updateWatchFocus(snapshot.timer)
        }
        NotificationCenter.default.post(name: .init("LIFECOREFocusTimerChanged"), object: nil)
        #endif
        return .result()
    }
}
struct FinishFocusTimer: LiveActivityIntent {
    static let title: LocalizedStringResource = "計測を終了"

    @Parameter(title: "計測ID") var sessionID: String
    @Parameter(title: "版") var revision: Int

    init() {}

    init(sessionID: String, revision: Int) {
        self.sessionID = sessionID
        self.revision = revision
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !LIFECORE_WIDGET
        let snapshot = try await HomeData.snapshot()
        if let timer = snapshot.timer, timer.id == sessionID, timer.revision == revision,
           snapshot.timerEditable {
            let saved = try await HomeData.change(timer, action: .finish, requestID: UUID())
            AppModel.shared.updateWatchFocus(saved)
        } else {
            AppModel.shared.updateWatchFocus(snapshot.timer)
        }
        NotificationCenter.default.post(name: .init("LIFECOREFocusTimerChanged"), object: nil)
        #endif
        return .result()
    }
}
#endif
