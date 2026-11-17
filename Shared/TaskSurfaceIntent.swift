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
#endif
