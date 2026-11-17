import AppIntents
import Foundation

struct AddLIFECORETask: AppIntent {
    static let title: LocalizedStringResource = "LIFECOREにタスクを追加"
    static let openAppWhenRun = true

    @Parameter(title: "タスク名", requestValueDialog: "どんなタスクを追加しますか？")
    var taskTitle: String

    @Parameter(title: "期限")
    var due: Date?

    @Parameter(title: "重要", default: true)
    var important: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("タスク \(\.$taskTitle) を追加") {
            \.$due
            \.$important
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .result(dialog: "タスク名を入力してください。") }
        let item = TaskItem(title: title, due: due, important: important)
        guard AppModel.shared.storeTask(item) else { return .result(dialog: "タスクを保存できませんでした。") }
        NotificationRouter.sharedRoute.route = .task(item.id)
        return .result(dialog: "タスクを追加しました。")
    }
}

struct LIFECOREShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddLIFECORETask(),
            phrases: ["\(.applicationName)にタスクを追加", "\(.applicationName)に重要タスクを登録"],
            shortTitle: "タスクを追加",
            systemImageName: "plus.circle"
        )
    }
}
