import SwiftUI

struct TaskList: View {
    @ObservedObject var model: AppModel
    @State private var editing: TaskItem?
    @State private var importantOnly = false

    var body: some View {
        let tasks = model.tasks.filter { !importantOnly || $0.important }
        let active = tasks.filter { $0.phase != .completed }.sorted {
            if $0.important != $1.important { return $0.important }
            return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
        }
        let completed = tasks.filter { $0.phase == .completed }
        List {
            Section {
                Toggle("重要だけ表示", isOn: $importantOnly)
            } footer: {
                Text("このiPhoneに保存したタスク")
            }
            Section("進行中・未着手") {
                if active.isEmpty { Text("表示するタスクはありません").foregroundStyle(.secondary) }
                ForEach(active) { row($0) }
            }
            if !completed.isEmpty {
                Section("完了") {
                    ForEach(completed) { row($0) }
                }
            }
            Section {
                Button("通知を許可", systemImage: "bell") { Task { await model.authorize() } }
            } footer: {
                Text(model.notificationStatus)
            }
        }
        .navigationTitle("タスク")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("タスクを追加", systemImage: "plus") { editing = TaskItem() }
            }
        }
        .sheet(item: $editing) { task in
            TaskEditor(initial: task, isNew: true, save: model.save)
        }
    }

    private func row(_ task: TaskItem) -> some View {
        NavigationLink(value: task.id) {
            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                HStack {
                    if task.important {
                        Label("重要", systemImage: "flag.fill").foregroundStyle(.orange)
                    }
                    if let due = task.due { Text("期限 " + JapanTime.date(due) + " " + JapanTime.clock(due)) }
                    if task.phase == .started { Text("作業中") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
    }
}

struct TaskDetail: View {
    @ObservedObject var model: AppModel
    let id: UUID
    @State private var editing: TaskItem?

    var body: some View {
        Group {
            if let task = model.tasks.first(where: { $0.id == id }) {
                List {
                    Section {
                        Text(task.title).font(.title2.weight(.semibold))
                        if task.important { Label("重要", systemImage: "flag.fill").foregroundStyle(.orange) }
                        LabeledContent("状態", value: task.phase.label)
                        if let start = task.scheduled { timeRow("作業開始", date: start) }
                        if let due = task.due { timeRow("期限", date: due) }
                    }
                    if !task.criteria.isEmpty {
                        Section("完了条件") { Text(task.criteria).textSelection(.enabled) }
                    }
                    if task.phase != .completed {
                        Section {
                            if task.phase == .open {
                                Button("今すぐ始める", systemImage: "play.fill") { update(task, to: .started) }
                            }
                            Button("完了にする", systemImage: "checkmark.circle") { update(task, to: .completed) }
                        }
                    }
                    if task.important && task.phase != .completed {
                        Section {
                            Button("テスト通知を鳴らす", systemImage: "bell.badge") {
                                Task { await model.test(task) }
                            }
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { Button("編集") { editing = task } }
                }
            } else {
                ContentUnavailableView("タスクが見つかりません", systemImage: "checklist")
            }
        }
        .navigationTitle("タスク詳細")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { task in
            TaskEditor(initial: task, isNew: false, save: model.save)
        }
    }

    private func update(_ task: TaskItem, to phase: TaskItem.Phase) {
        var updated = task
        updated.phase = phase
        model.save(updated)
    }

    private func timeRow(_ label: String, date: Date) -> some View {
        LabeledContent(label, value: JapanTime.date(date) + " " + JapanTime.clock(date))
    }
}

private struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TaskItem
    let isNew: Bool
    let save: (TaskItem) -> Void

    init(initial: TaskItem, isNew: Bool, save: @escaping (TaskItem) -> Void) {
        _draft = State(initialValue: initial)
        self.isNew = isNew
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("タスク名", text: $draft.title)
                    Toggle("重要", isOn: $draft.important)
                }
                Section("完了条件") {
                    TextField("例：資料を送付して送信済みを確認", text: $draft.criteria, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section {
                    dateFields("作業開始時刻", value: $draft.scheduled)
                    dateFields("期限", value: $draft.due)
                } footer: {
                    if draft.important { Text("重要タスクは、未来の作業開始時刻と期限に通知します。時刻は日本時間です。") }
                }
            }
            .navigationTitle(isNew ? "タスクを追加" : "タスクを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        save(draft)
                        dismiss()
                    }
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private func dateFields(_ label: String, value: Binding<Date?>) -> some View {
        Toggle(label + "を設定", isOn: Binding(
            get: { value.wrappedValue != nil },
            set: { value.wrappedValue = $0 ? Date().addingTimeInterval(3600) : nil }
        ))
        if let selection = Binding(value) {
            DatePicker(label, selection: selection)
        }
    }
}

