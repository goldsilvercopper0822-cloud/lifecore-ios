import SwiftUI

@MainActor
final class ServerTaskListModel: ObservableObject {
    struct TaskPage {
        var tasks: [ServerTask] = []
        var message: String?
        var nextOffset: Int?
        var hasLoaded = false
        fileprivate var filter = ServerTasks.Filter()
        fileprivate var requestID: UUID?

        var loading: Bool { requestID != nil }
    }

    @Published private var pages: [TaskListScope: TaskPage] = [:]
    @Published private(set) var uploading: UUID?
    @Published private(set) var transferMessage: String?
    @Published private(set) var links: [UUID: Int] = [:]
    @Published private(set) var completing: Int?
    private var drafts: [UUID: ServerTasks.Draft] = [:]
    private var canWriteTransfers = true
    private let storageKey = "server-task-transfers.v1"

    private struct Transfers: Codable {
        var links: [UUID: Int]
        var drafts: [UUID: ServerTasks.Draft]
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey) {
            if let transfers = try? JSONDecoder().decode(Transfers.self, from: data) {
                links = transfers.links
                drafts = transfers.drafts
            } else {
                canWriteTransfers = false
                transferMessage = "移行記録を読み込めませんでした。"
            }
        }
    }

    func page(for scope: TaskListScope, filter: ServerTasks.Filter = .init()) -> TaskPage {
        guard let page = pages[scope], page.filter == filter else { return TaskPage() }
        return page
    }

    func refresh(_ scope: TaskListScope, filter: ServerTasks.Filter = .init()) async {
        await load(scope, offset: 0, filter: filter)
    }

    func loadMore(_ scope: TaskListScope, filter: ServerTasks.Filter = .init()) async {
        let page = page(for: scope, filter: filter)
        guard !page.loading, let nextOffset = page.nextOffset else { return }
        await load(scope, offset: nextOffset, filter: filter)
    }

    private func load(_ scope: TaskListScope, offset: Int, filter: ServerTasks.Filter) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_BOARD_FIXTURE"] == "1" {
            let tasks = ServerWorkState.allCases.filter { $0 != .completed }.enumerated().map { index, state in
                ServerTask(id: index + 1, title: "ボードの確認タスク", priority: nil, owner: nil,
                           effectiveWorkState: state.rawValue, dueDay: nil, deadlineLabel: nil,
                           isOverdue: nil, description: nil, workRevision: nil, category: nil)
            }
            var page = TaskPage(tasks: tasks)
            page.hasLoaded = true
            page.filter = filter
            pages[scope] = page
            return
        }
        #endif
        let requestID = UUID()
        var current = page(for: scope, filter: filter)
        current.filter = filter
        current.requestID = requestID
        pages[scope] = current
        defer {
            if pages[scope]?.requestID == requestID { pages[scope]?.requestID = nil }
        }
        do {
            let result = try await ServerTasks.page(offset: offset, search: filter.search, details: true,
                                                    state: scope, category: filter.category, project: filter.project)
            try Task.checkCancellation()
            guard pages[scope]?.requestID == requestID else { return }
            if let next = result.nextOffset, next <= offset { throw ServerTasks.Failure.invalidResponse }
            var existing = offset == 0 ? [] : current.tasks
            var seen = Set(existing.map(\.id))
            existing.append(contentsOf: result.tasks.filter {
                scope.includes(completed: $0.completed) && seen.insert($0.id).inserted
            })
            current.tasks = existing
            current.nextOffset = result.nextOffset
            current.hasLoaded = true
            current.message = nil
            pages[scope] = current
        } catch {
            guard !Task.isCancelled, pages[scope]?.requestID == requestID else { return }
            pages[scope]?.message = error.localizedDescription
        }
    }

    func upload(_ task: TaskItem) async {
        guard canWriteTransfers, uploading == nil, links[task.id] == nil else { return }
        transferMessage = nil
        uploading = task.id
        defer { uploading = nil }
        do {
            let draft: ServerTasks.Draft
            if let pending = drafts[task.id] {
                draft = pending
            } else {
                try await ServerTasks.checkDuplicate(task.title)
                draft = ServerTasks.Draft(task)
                var staged = drafts
                staged[task.id] = draft
                try persist(links: links, drafts: staged)
            }
            let id = try await ServerTasks.create(draft)
            var committed = links
            var staged = drafts
            committed[task.id] = id
            staged.removeValue(forKey: task.id)
            try persist(links: committed, drafts: staged)
            transferMessage = "LIFECOREに保存しました。"
            if pages[.open]?.loading != true {
                await refresh(.open, filter: pages[.open]?.filter ?? .init())
            }
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    func complete(_ task: ServerTask) async throws {
        guard !task.completed, completing == nil, let revision = task.workRevision else { return }
        completing = task.id
        defer { completing = nil }
        let update = TaskPlanning.WorkUpdate(
            expectedRevision: revision, state: ServerWorkState.completed.rawValue,
            waitingReason: nil, waitingFor: nil, followUpDate: nil, holdReason: nil, reviewDate: nil
        )
        do {
            try await TaskPlanning.changeState(task.id, update: update)
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure, let filter = pages[.open]?.filter {
                await refresh(.open, filter: filter)
            }
            throw failure
        }
        // Refetch the open window from zero so removing this row does not skip the next task.
        pages[.open]?.tasks.removeAll { $0.id == task.id }
        if let filter = pages[.open]?.filter {
            await refresh(.open, filter: filter)
        }
        if let filter = pages[.completed]?.filter {
            await refresh(.completed, filter: filter)
        }
    }

    private func persist(links: [UUID: Int], drafts: [UUID: ServerTasks.Draft]) throws {
        let encoded = try JSONEncoder().encode(Transfers(links: links, drafts: drafts))
        UserDefaults.standard.set(encoded, forKey: storageKey)
        self.links = links
        self.drafts = drafts
    }
}
