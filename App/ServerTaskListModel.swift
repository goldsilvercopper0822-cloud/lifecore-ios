import SwiftUI

@MainActor
final class ServerTaskListModel: ObservableObject {
    @Published private(set) var tasks: [ServerTask] = []
    @Published private(set) var loading = false
    @Published private(set) var uploading: UUID?
    @Published private(set) var message: String?
    @Published private(set) var transferMessage: String?
    @Published private(set) var nextOffset: Int?
    @Published private(set) var links: [UUID: Int] = [:]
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

    func refresh() async {
        await load(offset: 0)
    }

    func loadMore() async {
        guard let nextOffset else { return }
        await load(offset: nextOffset)
    }

    private func load(offset: Int) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await ServerTasks.page(offset: offset, details: true)
            if let next = page.nextOffset, next <= offset { throw ServerTasks.Failure.invalidResponse }
            var existing = offset == 0 ? [] : tasks
            var seen = Set(existing.map(\.id))
            existing.append(contentsOf: page.tasks.filter { seen.insert($0.id).inserted })
            tasks = existing
            nextOffset = page.nextOffset
            message = nil
        } catch is CancellationError {
            return
        } catch {
            message = error.localizedDescription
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
            await refresh()
        } catch {
            transferMessage = error.localizedDescription
        }
    }

    private func persist(links: [UUID: Int], drafts: [UUID: ServerTasks.Draft]) throws {
        let encoded = try JSONEncoder().encode(Transfers(links: links, drafts: drafts))
        UserDefaults.standard.set(encoded, forKey: storageKey)
        self.links = links
        self.drafts = drafts
    }
}
