import SwiftUI

struct NativeTaskBoard: View {
    let active: Bool

    @StateObject private var server = ServerTaskListModel()
    @State private var expanded: Set<ServerWorkState> = [.notStarted, .inProgress]
    @State private var editing: ServerTask?

    var body: some View {
        let page = server.page(for: .open)
        List {
            if let message = page.message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("再読み込み") { Task { await server.refresh(.open) } }
                }
            }
            if page.loading && page.tasks.isEmpty {
                ProgressView("LIFECOREから取得中")
            }
            ForEach(ServerWorkState.allCases.filter { $0 != .completed }) { state in
                let tasks = page.tasks.filter { $0.workState == state }
                Section {
                    DisclosureGroup(isExpanded: expansion(for: state)) {
                        if tasks.isEmpty && !page.loading && page.message == nil {
                            Text("タスクはありません").font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(tasks) { task in
                            VStack(alignment: .leading, spacing: 6) {
                                NavigationLink(value: task) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title)
                                        if let deadline = task.deadlineLabel, !deadline.isEmpty {
                                            Text(deadline).font(.caption)
                                                .foregroundStyle(task.isOverdue == true ? Color.red : Color.secondary)
                                        }
                                    }
                                }
                                if task.workRevision != nil {
                                    Button("状態を変更", systemImage: "arrow.triangle.2.circlepath") { editing = task }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.bordered)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } label: {
                        Text(state.title).font(.headline)
                    }
                }
            }
            if page.nextOffset != nil {
                Button("さらに表示") { Task { await server.loadMore(.open) } }
                    .disabled(page.loading)
            }
        }
        .navigationTitle("ボード")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Link(destination: LIFECOREWebAddress.tasks) {
                    Label("Web版のタスクを開く", systemImage: "safari")
                }
            }
        }
        .navigationDestination(for: ServerTask.self) { task in
            List {
                Section {
                    Text(task.title).font(.headline)
                    LabeledContent("状態", value: task.stateLabel)
                    if let owner = task.owner, !owner.isEmpty { LabeledContent("担当", value: owner) }
                    if let deadline = task.deadlineLabel, !deadline.isEmpty { LabeledContent("期限", value: deadline) }
                }
                if let description = task.description, !description.isEmpty {
                    Section("内容") { Text(description).textSelection(.enabled) }
                }
            }
            .navigationTitle("タスク詳細")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: active) { if active { await server.refresh(.open) } }
        .refreshable { await server.refresh(.open) }
        .sheet(item: $editing) { task in
            TaskStateEditor(task: task) { state in
                if state != .completed { expanded.insert(state) }
                await server.refresh(.open)
            }
        }
    }

    private func expansion(for state: ServerWorkState) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(state) },
            set: { open in
                if open { expanded.insert(state) }
                else { expanded.remove(state) }
            }
        )
    }
}

private struct TaskStateEditor: View {
    let task: ServerTask
    let didSave: (ServerWorkState) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var state: ServerWorkState
    @State private var reason = ""
    @State private var person = ""
    @State private var hasReviewDate = false
    @State private var reviewDate = Date.now
    @State private var saving = false
    @State private var needsReload = false
    @State private var error: String?

    init(task: ServerTask, didSave: @escaping (ServerWorkState) async -> Void) {
        self.task = task
        self.didSave = didSave
        _state = State(initialValue: task.workState)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(task.title).font(.headline)
                Picker("状態", selection: $state) {
                    ForEach(ServerWorkState.allCases) { state in Text(state.title).tag(state) }
                }
                if state != task.workState {
                    if state == .waiting { TextField("返答を待っている相手", text: $person) }
                    if state == .waiting || state == .onHold {
                        TextField(state == .waiting ? "返答待ちの理由" : "作業保留の理由", text: $reason)
                        Toggle("確認日を指定", isOn: $hasReviewDate)
                        if hasReviewDate { DatePicker("確認日", selection: $reviewDate, displayedComponents: .date) }
                    }
                    if state == .completed {
                        Text("内容を確認して完了にしてください。").font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if let error { Text(error).foregroundStyle(.secondary) }
                if saving { ProgressView("保存中") }
            }
            .navigationTitle("状態を変更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(saving || needsReload || task.workRevision == nil || state == task.workState)
                }
            }
        }
        .environment(\.timeZone, JapanTime.zone)
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        guard let revision = task.workRevision, !saving, !needsReload, state != task.workState else { return }
        saving = true
        error = nil
        defer { saving = false }
        let target = state
        let review = hasReviewDate ? TaskPlanning.dayString(reviewDate) : nil
        let update = TaskPlanning.WorkUpdate(
            expectedRevision: revision, state: target.rawValue,
            waitingReason: target == .waiting ? reason : nil,
            waitingFor: target == .waiting ? person : nil,
            followUpDate: target == .waiting ? review : nil,
            holdReason: target == .onHold ? reason : nil,
            reviewDate: target == .onHold ? review : nil
        )
        do {
            try await TaskPlanning.changeState(task.id, update: update)
            await didSave(target)
            dismiss()
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure { needsReload = true }
            error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}
