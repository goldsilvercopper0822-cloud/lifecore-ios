import SwiftUI

struct CalendarLinkedTaskEditor: View {
    let taskID: Int
    let didSave: () -> Void
    @State private var task: ServerTask?
    @State private var taxonomy: ServerTasks.Taxonomy?
    @State private var error: String?

    var body: some View {
        List {
            if let task {
                SavedTaskEditor(task: task, taxonomy: taxonomy) { _ in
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
    let didSave: (ServerWorkState?) async -> Void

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
    @State private var submittedDraft: Draft?
    @State private var work = TaskWorkStateDraft(state: .notStarted)
    @State private var savedState: ServerWorkState?

    enum Field { case state, title, description, deadline, priority, category, project }
    @State private var field: Field?

    private var canEdit: Bool {
        !loading && !saving && !needsReload && snapshot?.task.approved == true &&
            snapshot?.restoreValidationOnly != true
    }

    private var currentState: ServerWorkState {
        savedState ?? snapshot.flatMap { ServerWorkState(rawValue: $0.task.effectiveWorkState) } ?? task.workState
    }

    private var workRevision: Int? { snapshot?.task.workRevision ?? task.workRevision }

    private var canEditState: Bool {
        workRevision != nil && !loading && !saving && !needsReload && snapshot?.task.approved != false &&
            snapshot?.restoreValidationOnly != true
    }

    var body: some View {
        Section {
            if let owner = snapshot?.task.owner ?? task.owner, !owner.isEmpty {
                LabeledContent("担当", value: owner)
            }
            stateRow
        }
        .task(id: task.id) { await load() }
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
                await load()
                await didSave(nil)
            }
            .disabled(field != nil)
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
        if snapshot?.task.approved == true && snapshot?.restoreValidationOnly != true && currentState != .completed {
            TaskAttentionSettings(taskID: task.id).id(task.id)
        }
        if #available(iOS 26.0, *) {
            let currentPlanning = planning?.id == task.id ? planning : nil
            TaskAlarmSection(taskKey: "server-\(task.id)", title: snapshot == nil ? task.title : original.title,
                             start: alarmStart(currentPlanning?.scheduleAt), completed: currentState == .completed,
                             startKnown: currentPlanning != nil)
                .id(task.id)
        }
        Section {
            if field == nil {
                if loading { ProgressView("タスクを取得中") }
                if let error { Text(error).foregroundStyle(.secondary) }
                if !loading && (snapshot == nil || needsReload) { reloadButton }
                if let snapshot, !snapshot.task.approved || snapshot.restoreValidationOnly == true {
                    Text("このタスクは現在編集できません。").foregroundStyle(.secondary)
                }
            }
        }
        .task(id: task) {
            guard #available(iOS 26.0, *) else { return }
            planning = try? await TaskPlanning.detail(task.id)
        }
        .interactiveDismissDisabled(saving)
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
    private var stateRow: some View {
        Picker("状態", selection: Binding(
            get: { field == .state ? work.state : currentState },
            set: { selected in
                guard canEditState, field == nil || field == .state else { return }
                if field == nil {
                    work = .init(state: selected)
                    error = nil
                    field = .state
                } else {
                    work.state = selected
                }
            }
        )) {
            ForEach(ServerWorkState.allCases) { state in Text(state.title).tag(state) }
        }
        .pickerStyle(.menu)
        .disabled(!canEditState || (field != nil && field != .state))
        .accessibilityIdentifier("task-field-state")

        if field == .state {
            TaskWorkStateNotes(current: currentState, draft: $work)
                .environment(\.timeZone, JapanTime.zone)
                .disabled(saving || needsReload)
            editControls(canSave: canEditState && work.state != currentState, save: saveState)
        }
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
                if canEdit || field == target {
                    Image(systemName: field == target ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEdit || field != nil)
        .accessibilityIdentifier("task-field-\(target)")
        if field == target {
            content()
                .disabled(saving || needsReload)
                .environment(\.timeZone, JapanTime.zone)
            editControls(canSave: canEdit && draft != original &&
                !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, save: save)
        }
    }

    @ViewBuilder
    private func editControls(canSave: Bool, save: @escaping () async -> Void) -> some View {
        HStack {
            Button("キャンセル", action: cancelEdit).disabled(saving)
            Spacer()
            Button("保存") { Task { await save() } }
                .disabled(!canSave)
                .accessibilityIdentifier("task-field-save")
        }
        .buttonStyle(.borderless)
        if saving { ProgressView("保存中") }
        if let error { Text(error).foregroundStyle(.secondary) }
        if needsReload { reloadButton }
    }

    private var reloadButton: some View {
        Button("再読み込み") {
            if field != nil && (draft != original || work.state != currentState) { showReload = true }
            else { Task { await load() } }
        }
        .disabled(loading || saving)
        .confirmationDialog("入力した変更を破棄して再読み込みしますか？", isPresented: $showReload) {
            Button("再読み込み", role: .destructive) { Task { await load() } }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func cancelEdit() {
        draft = original
        work = .init(state: currentState)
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
            try Task.checkCancellation()
            let date = result.task.dueAt.flatMap { CalendarConnection.Boundary(date: nil, dateTime: $0).parsed() }
            let day = result.task.dueDate.flatMap(JapanTime.day)
            let value = Draft(title: result.task.title, description: result.description,
                              priority: result.plan.priority, category: result.plan.category, project: result.plan.project,
                              hasDeadline: date != nil || day != nil, hasClock: date != nil, due: date ?? day ?? .now)
            snapshot = result
            savedState = nil
            draft = value
            original = value
            submittedDraft = nil
            field = nil
            needsReload = false
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func saveState() async {
        guard canEditState, let revision = workRevision, work.state != currentState else { return }
        saving = true
        error = nil
        defer { saving = false }
        let target = work.state
        do {
            try await TaskPlanning.changeState(task.id, update: work.update(revision: revision))
            await reloadAfterSave(state: target)
        } catch let failure as ServerTasks.Failure {
            if case .conflict = failure { needsReload = true }
            error = failure.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func reloadAfterSave(state: ServerWorkState? = nil) async {
        field = nil
        savedState = state
        needsReload = true
        await load()
        await didSave(state)
    }

    private func save() async {
        guard let snapshot, !saving, !needsReload, snapshot.task.approved,
              snapshot.restoreValidationOnly != true, draft != original else { return }
        saving = true
        error = nil
        defer { saving = false }
        if submittedDraft != draft {
            submittedDraft = draft
            requestID = UUID()
        }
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
            await reloadAfterSave()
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
            let workRevision: Int?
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
    struct Importance: Decodable {
        let taskId: Int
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
            .disabled(saving || snapshot?.taskId != taskID)
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: taskID) { await load() }
    }

    private var endpoint: String { "/api/tasks/\(taskID)/importance" }

    private func load() async {
        do {
            let value: Importance = try await ServerTasks.send(path: endpoint)
            try Task.checkCancellation()
            guard value.taskId == taskID else { throw ServerTasks.Failure.invalidResponse }
            snapshot = value
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func toggle() async {
        guard let snapshot, snapshot.taskId == taskID, !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let update = Update(expected_revision: snapshot.revision, important: !snapshot.important,
                                request_id: UUID().uuidString.lowercased())
            let saved: Importance = try await ServerTasks.send(path: endpoint, method: "PATCH",
                body: JSONEncoder().encode(update))
            guard saved.taskId == taskID, saved.important == update.important else {
                throw ServerTasks.Failure.invalidResponse
            }
            self.snapshot = saved
            await didSave()
        } catch {
            await load()
            self.error = error.localizedDescription
        }
    }
}
