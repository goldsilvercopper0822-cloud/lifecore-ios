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

enum SpokenTaskState: String, AppEnum {
    case open, started, completed

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "タスクの状態"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .open: "未着手", .started: "作業中", .completed: "完了"
    ]

    var serverState: ServerWorkState {
        switch self {
        case .open: return .notStarted
        case .started: return .inProgress
        case .completed: return .completed
        }
    }
}

struct ChangeLIFECORETaskState: AppIntent {
    static let title: LocalizedStringResource = "LIFECOREのタスクの状態を変更"
    static let openAppWhenRun = true

    @Parameter(title: "タスク名", requestValueDialog: "どのタスクを変更しますか？")
    var taskTitle: String

    @Parameter(title: "変更後の状態", requestValueDialog: "未着手、作業中、完了のどれにしますか？")
    var state: SpokenTaskState

    static var parameterSummary: some ParameterSummary {
        Summary("タスク \(\.$taskTitle) を \(\.$state) に変更")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = normalized(taskTitle)
        guard !name.isEmpty else { return .result(dialog: "タスク名を入力してください。") }
        var matches: [ServerTask] = []
        var offset: Int? = 0
        while let currentOffset = offset {
            let page = try await ServerTasks.page(offset: currentOffset, search: taskTitle)
            matches += page.tasks.filter { normalized($0.title) == name }
            if matches.count > 1 { return .result(dialog: "同じ名前のタスクがあります。アプリで選んでください。") }
            offset = page.nextOffset.flatMap { $0 > currentOffset ? $0 : nil }
        }
        let model = AppModel.shared
        let local = model.tasks.filter { normalized($0.title) == name }
        guard matches.count + local.count == 1 else {
            return .result(dialog: "タスクを一つに特定できませんでした。正確なタスク名を指定してください。")
        }
        if let task = matches.first {
            let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(task.id)")
            guard current.id == task.id, let revision = current.workRevision else {
                return .result(dialog: "タスクの状態を確認できませんでした。")
            }
            if current.workState != state.serverState {
                try await TaskPlanning.changeState(task.id, update: .init(
                    expectedRevision: revision, state: state.serverState.rawValue,
                    waitingReason: nil, waitingFor: nil, followUpDate: nil, holdReason: nil, reviewDate: nil
                ))
            }
            NotificationRouter.sharedRoute.route = .serverTask(task.id)
        } else if var task = local.first {
            if state == .completed && task.phase != .completed && !task.criteria.isEmpty {
                NotificationRouter.sharedRoute.route = .task(task.id)
                return .result(dialog: "完了条件をアプリで確認してください。")
            }
            let saved: Bool
            switch state {
            case .open:
                task.phase = .open
                task.startedAt = nil
                task.focusUntil = nil
                task.snoozedUntil = nil
                saved = model.storeTask(task)
            case .started:
                saved = model.applyTaskCommand(.start, id: task.id)
            case .completed:
                saved = task.phase == .completed || model.applyTaskCommand(.complete, id: task.id)
            }
            guard saved else { return .result(dialog: "タスクの状態を変更できませんでした。") }
            NotificationRouter.sharedRoute.route = .task(task.id)
        }
        return .result(dialog: "タスクの状態を変更しました。")
    }

    private func normalized(_ title: String) -> String {
        title.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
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
        AppShortcut(
            intent: ChangeLIFECORETaskState(),
            phrases: ["\(.applicationName)でタスクの状態を変更"],
            shortTitle: "タスクの状態を変更",
            systemImageName: "checkmark.circle"
        )
    }
}
