import SwiftUI

struct CalendarLinkedTaskEditor: View {
    let taskID: Int
    let didSave: () -> Void
    @State private var task: ServerTask?
    @State private var taxonomy: ServerTasks.Taxonomy?
    @State private var error: String?
    @State private var stateTask: ServerTask?

    var body: some View {
        List {
            if let task {
                Section {
                    if task.workRevision != nil {
                        Button { stateTask = task } label: {
                            LabeledContent("状態", value: task.stateLabel)
                        }
                    } else {
                        LabeledContent("状態", value: task.stateLabel)
                    }
                    if let owner = task.owner, !owner.isEmpty {
                        LabeledContent("担当", value: owner)
                    }
                }
                SavedTaskEditor(task: task, taxonomy: taxonomy) {
                    await load()
                    didSave()
                }
            }
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("再読み込み") { Task { await load() } }
            } else if task == nil {
                ProgressView()
            }
        }
        .sheet(item: $stateTask) { task in
            TaskStateEditor(task: task) { _ in
                await load()
                didSave()
            }
        }
        .navigationTitle("タスク詳細")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: taskID) { await load() }
    }

    private func load() async {
        async let taskTaxonomy = ServerTasks.taxonomy()
        do {
            let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(taskID)")
            guard current.id == taskID else { throw ServerTasks.Failure.invalidResponse }
            task = current
            taxonomy = try await taskTaxonomy
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SavedTaskEditor: View {
    let task: ServerTask
    let taxonomy: ServerTasks.Taxonomy?
    let didSave: () async -> Void

    @State private var snapshot: Snapshot?
    @State private var planning: TaskPlanning.Detail?
    @State private var draft = Draft()
    @State private var original = Draft()
    @State private var loading = true
    @State private var saving = false
    @State private var needsReload = false
    @State private var showReload = false
    @State private var error: String?
    @State private var requestID = UUID()

    enum Field { case title, description, deadline, priority, category, project }
    @State private var field: Field?

    private var canEdit: Bool {
        !loading && !saving && !needsReload && snapshot?.task.approved == true &&
            snapshot?.restoreValidationOnly != true
    }

    var body: some View {
        Section {
            fieldRow(.title, "タスク名", value: snapshot == nil ? task.title : original.title) {
                TextField("タスク名", text: $draft.title)
            }
            fieldRow(.description, "説明", value: snapshot == nil ? task.description : original.description) {
                TextField("説明", text: $draft.description, axis: .vertical).lineLimit(3...8)
            }
        }
        Section {
            fieldRow(.deadline, "期限", value: deadlineLabel) {
                Toggle("期限を設定", isOn: $draft.hasDeadline)
                if draft.hasDeadline {
                    HStack {
                        deadlineShortcut("今日", icon: "sun.max", days: 0)
                        deadlineShortcut("明日", icon: "sun.horizon", days: 1)
                        deadlineShortcut("7日後", icon: "calendar.badge.clock", days: 7)
                    }
                    .buttonStyle(.borderless)
                    DatePicker("日付", selection: $draft.due, displayedComponents: .date)
                    Toggle("時刻も設定", isOn: $draft.hasClock)
                    if draft.hasClock { DatePicker("時刻", selection: $draft.due, displayedComponents: .hourAndMinute) }
                }
            }
            QuickImportantButton(taskID: task.id) {
                await didSave()
                await load()
            }
            fieldRow(.priority, "重要度", value: snapshot == nil ? task.priority : original.priority) {
                Picker("重要度", selection: $draft.priority) {
                    ForEach(["未設定", "低", "中", "高"], id: \.self) { Text($0).tag($0) }
                }
            }
            if let taxonomy, let snapshot {
                fieldRow(.category, "カテゴリ", value: original.category) {
                    Picker("カテゴリ", selection: $draft.category) {
                            ForEach(Array(Set(taxonomy.categories + [original.category, ""])).sorted(), id: \.self) {
                                Text($0.isEmpty ? "未設定" : $0).tag($0)
                        }
                    }
                }
                if snapshot.task.businessLink?.projectId == nil {
                    fieldRow(.project, "事業・案件", value: original.project) { projectPicker(taxonomy) }
                } else {
                    LabeledContent("登録済み案件", value: original.project)
                }
            } else {
                LabeledContent("カテゴリ", value: (snapshot == nil ? task.category : original.category).flatMap {
                    $0.isEmpty ? nil : $0
                } ?? "未設定")
                if !original.project.isEmpty { LabeledContent("案件", value: original.project) }
            }
        }
        TaskTagsSection(task: task)
        if snapshot?.task.approved == true && snapshot?.restoreValidationOnly != true && !task.completed {
            TaskAttentionSettings(taskID: task.id).id(task.id)
        }
        if #available(iOS 26.0, *) {
            let currentPlanning = planning?.id == task.id ? planning : nil
            TaskAlarmSection(taskKey: "server-\(task.id)", title: snapshot == nil ? task.title : original.title,
                             start: alarmStart(currentPlanning?.scheduleAt), completed: task.completed,
                             startKnown: currentPlanning != nil)
                .id(task.id)
        }
        Section {
            if loading || saving { ProgressView(saving ? "保存中" : "タスクを取得中") }
            if let error { Text(error).foregroundStyle(.secondary) }
            if !loading && (snapshot == nil || needsReload) {
                Button("再読み込み") {
                    if draft != original && snapshot != nil { showReload = true }
                    else { Task { await load() } }
                }
            }
            if let snapshot, !snapshot.task.approved || snapshot.restoreValidationOnly == true {
                Text("このタスクは現在編集できません。").foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("入力した変更を破棄して再読み込みしますか？", isPresented: $showReload) {
            Button("再読み込み", role: .destructive) { Task { await load() } }
            Button("キャンセル", role: .cancel) {}
        }
        .onChange(of: draft) { _, _ in requestID = UUID() }
        .task(id: task.id) { await load() }
        .task(id: task) {
            guard #available(iOS 26.0, *) else { return }
            planning = try? await TaskPlanning.detail(task.id)
        }
    }

    private func deadlineShortcut(_ title: String, icon: String, days: Int) -> some View {
        Button {
            let calendar = JapanTime.calendar
            guard let day = calendar.date(byAdding: .day, value: days, to: .now) else { return }
            let time = calendar.dateComponents([.hour, .minute], from: draft.due)
            draft.due = calendar.date(
                bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day
            ) ?? day
        } label: {
            Label(title, systemImage: icon).font(.caption)
        }
    }

    private func alarmStart(_ value: String?) -> Date? {
        guard let value else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        return iso.date(from: value)
    }

    private var deadlineLabel: String? {
        guard snapshot != nil else { return task.deadlineLabel }
        guard original.hasDeadline else { return nil }
        return JapanTime.date(original.due) + (original.hasClock ? " " + JapanTime.clock(original.due) : "")
    }

    @ViewBuilder
    private func fieldRow<Content: View>(
        _ target: Field, _ title: String, value: String?, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        Button {
            draft = original
            error = nil
            field = target
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "未設定")
                    .foregroundStyle(.secondary)
                    .lineLimit(target == .description ? 3 : 2)
                    .multilineTextAlignment(.trailing)
                if canEdit {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEdit || field != nil)
        .accessibilityIdentifier("task-field-\(target)")
        .sheet(isPresented: Binding(
            get: { field == target },
            set: { if !$0 && field == target { cancelEdit() } }
        )) {
            NavigationStack {
                Form {
                    Section { content().disabled(saving || needsReload) }
                    if saving { ProgressView("保存中") }
                    if let error { Text(error).foregroundStyle(.secondary) }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("キャンセル", action: cancelEdit).disabled(saving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { Task { await save() } }
                            .disabled(!canEdit || draft == original ||
                                      draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func cancelEdit() {
        draft = original
        field = nil
        if !needsReload { error = nil }
    }

    private func projectPicker(_ taxonomy: ServerTasks.Taxonomy) -> some View {
        let businesses = Dictionary(grouping: taxonomy.projects, by: \.businessName)
        return Menu {
            Button("未設定") { draft.project = ""; draft.projectID = nil }
            ForEach(businesses.keys.sorted(), id: \.self) { business in
                Menu(business) {
                    ForEach(businesses[business] ?? []) { item in
                        Button(item.title + "（" + item.clientName + "）") {
                            draft.project = item.title
                            draft.projectID = item.id
                        }
                    }
                }
            }
            if !taxonomy.legacyProjects.isEmpty {
                Menu("以前の案件") {
                    ForEach(taxonomy.legacyProjects, id: \.self) { name in
                        Button(name) { draft.project = name; draft.projectID = nil }
                    }
                }
            }
        } label: {
            LabeledContent("事業・案件", value: draft.project.isEmpty ? "未設定" : draft.project)
        }
    }

    private var endpoint: String { "/api/tasks/\(task.id)/editor" }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result: Snapshot = try await ServerTasks.send(path: endpoint)
            guard result.task.id == task.id else { throw ServerTasks.Failure.invalidResponse }
            let date = result.task.dueAt.flatMap { CalendarConnection.Boundary(date: nil, dateTime: $0).parsed() }
            let day = result.task.dueDate.flatMap(JapanTime.day)
            let value = Draft(title: result.task.title, description: result.description,
                              priority: result.plan.priority, category: result.plan.category, project: result.plan.project,
                              hasDeadline: date != nil || day != nil, hasClock: date != nil, due: date ?? day ?? .now)
            snapshot = result
            draft = value
            original = value
            field = nil
            needsReload = false
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func save() async {
        guard let snapshot, !saving, !needsReload, snapshot.task.approved,
              snapshot.restoreValidationOnly != true, draft != original else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let deadline: [String: Any]
            let unchanged = original.hasDeadline == draft.hasDeadline &&
                (!draft.hasDeadline || (draft.hasClock == original.hasClock && draft.due == original.due))
            if unchanged { deadline = ["mode": "keep"] }
            else if draft.hasDeadline {
                var confirmed: [String: Any] = ["mode": "confirm", "day": TaskPlanning.dayString(draft.due), "acknowledged": true]
                if draft.hasClock {
                    let parts = JapanTime.calendar.dateComponents([.hour, .minute], from: draft.due)
                    confirmed["clock"] = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
                }
                deadline = confirmed
            } else { deadline = ["mode": "none"] }

            let task = snapshot.task
            var body: [String: Any] = [
                "request_id": requestID.uuidString, "expected_signature": snapshot.signature,
                "title": draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                "description": draft.description, "priority": draft.priority, "category": draft.category,
                "project": draft.project, "state": task.effectiveWorkState, "deadline": deadline
            ]
            body["owner"] = task.owner
            body["waiting_reason"] = task.waitingReason
            body["waiting_for"] = task.waitingFor
            body["follow_up_date"] = task.followUpDate
            body["estimated_minutes"] = snapshot.plan.estimatedMinutes
            body["project_id"] = draft.projectID
            struct Receipt: Decodable { let id: Int }
            let receipt: Receipt = try await ServerTasks.send(
                path: endpoint, method: "PATCH", body: JSONSerialization.data(withJSONObject: body)
            )
            guard receipt.id == self.task.id else { throw ServerTasks.Failure.invalidResponse }
            await didSave()
            field = nil
            self.snapshot = nil
            await load()
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure { needsReload = true }
            error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private struct Draft: Equatable {
        var title = ""
        var description = ""
        var priority = "未設定"
        var category = ""
        var project = ""
        var projectID: String?
        var hasDeadline = false
        var hasClock = false
        var due = Date.now
    }

    struct Snapshot: Decodable {
        struct Task: Decodable {
            struct BusinessLink: Decodable { let projectId: String? }
            let id: Int
            let title: String
            let approved: Bool
            let effectiveWorkState: String
            let owner: String?
            let waitingReason: String?
            let waitingFor: String?
            let waitingForProfileId: String?
            let holdReason: String?
            let reviewDate: String?
            let followUpDate: String?
            let dueDate: String?
            let dueAt: String?
            let businessLink: BusinessLink?
        }
        struct Plan: Decodable {
            let priority: String
            let category: String
            let project: String
            let estimatedMinutes: Int?
        }
        let task: Task
        let plan: Plan
        let description: String
        let signature: String
        let restoreValidationOnly: Bool?
    }
}

struct ImportantTaskTitle: View {
    let title: String
    let important: Bool
    var completed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if completed {
                Text("完了")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
                    .background(.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
            }
            if important {
                Text("重要")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 3)
                    .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
            }
            Text(important && title.hasPrefix("【重要】") ? String(title.dropFirst(4)).trimmingCharacters(in: .whitespaces) : title)
        }
        .accessibilityElement(children: .combine)
    }
}

struct QuickImportantButton: View {
    let taskID: Int
    let didSave: () async -> Void
    private struct Importance: Decodable {
        let task_id: Int
        let important: Bool
        let revision: Int
    }

    private struct Update: Encodable {
        let expected_revision: Int
        let important: Bool
        let request_id: String
    }

    @State private var snapshot: Importance?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Group {
            Button {
                Task { await toggle() }
            } label: {
                let important = snapshot?.important == true
                Label(important ? "重要を解除" : "重要にする",
                      systemImage: important ? "flag.fill" : "flag")
                    .foregroundStyle(important ? Color.red : Color.accentColor)
            }
            .disabled(saving || snapshot?.task_id != taskID)
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: taskID) { await load() }
    }

    private var endpoint: String { "/api/tasks/\(taskID)/importance" }

    private func load() async {
        do {
            let value: Importance = try await ServerTasks.send(path: endpoint)
            guard !Task.isCancelled, value.task_id == taskID else { return }
            snapshot = value
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func toggle() async {
        guard let snapshot, snapshot.task_id == taskID, !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let update = Update(expected_revision: snapshot.revision, important: !snapshot.important,
                                request_id: UUID().uuidString.lowercased())
            let saved: Importance = try await ServerTasks.send(path: endpoint, method: "PATCH",
                body: JSONEncoder().encode(update))
            guard saved.task_id == taskID, saved.important == update.important else {
                throw ServerTasks.Failure.invalidResponse
            }
            self.snapshot = saved
            await didSave()
        } catch {
            self.error = error.localizedDescription
            await load()
        }
    }
}
