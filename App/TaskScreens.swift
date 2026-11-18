import SwiftUI

struct TaskList: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ObservedObject var model: AppModel
    let active: Bool
    @StateObject private var server = ServerTaskListModel()
    @State private var editing: TaskItem?
    @State private var importantOnly = false
    @State private var scope: TaskListScope = .open
    @State private var search = ""
    @State private var category = ""
    @State private var project = ""
    @State private var projectTitle = ""
    @State private var priorityGroup: PriorityGroup?
    @State private var taxonomy: ServerTasks.Taxonomy?
    @State private var taxonomyUnavailable = false
    @State private var completionError: String?
    @State private var scheduling: ServerTask?

    private struct Query: Hashable {
        let scope: TaskListScope
        let filter: ServerTasks.Filter
    }

    var body: some View {
        let searchTerm = String(search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        let filter = ServerTasks.Filter(search: searchTerm,
                                        category: category, project: project)
        let query = Query(scope: scope, filter: filter)
        let page = server.page(for: scope, filter: filter)
        let calendar = JapanTime.calendar
        let today = calendar.startOfDay(for: .now)
        let urgentBefore = calendar.date(byAdding: .day, value: 2, to: today) ?? today
        let usesPriority = scope == .open && UIDevice.current.userInterfaceIdiom == .phone
        let tasks = page.tasks.filter { !importantOnly || $0.important }
        let groups = Dictionary(grouping: tasks) {
            PriorityGroup(task: $0, urgentBefore: urgentBefore)
        }
        let serverTasks = (usesPriority ? priorityGroup : nil).map { groups[$0] ?? [] } ?? tasks
        let remaining = model.tasks.filter { task in
            let taskProject = task.projectID.map { "id:" + $0 } ?? task.project.map { "legacy:" + $0 }
            return scope.includes(completed: task.phase == .completed)
                && (!importantOnly || task.important)
                && server.links[task.id] == nil
                && (filter.category.isEmpty || filter.category == task.category)
                && (filter.project.isEmpty || filter.project == taskProject)
                && (filter.search.isEmpty || [task.title, task.category, task.project]
                    .compactMap { $0 }.contains { $0.localizedStandardContains(filter.search) })
                && (!usesPriority || priorityGroup == nil || priorityGroup == PriorityGroup(
                    important: task.important, urgent: task.due.map { $0 < urgentBefore } ?? false
                ))
        }.sorted {
            if $0.important != $1.important { return $0.important }
            return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
        }
        List {
            Section {
                Picker("表示するタスク", selection: $scope) {
                    ForEach(TaskListScope.allCases, id: \.self) { entry in
                        Text(entry.title).tag(entry)
                    }
                }
                .pickerStyle(.segmented)
                if usesPriority {
                    Picker("優先度で絞る", selection: $priorityGroup) {
                        Text("すべて").tag(nil as PriorityGroup?)
                        ForEach(PriorityGroup.allCases) { group in
                            Text(group.rawValue).tag(Optional(group))
                        }
                    }
                } else {
                    Toggle("重要だけ表示", isOn: $importantOnly)
                }
                if let taxonomy { taxonomyFilters(taxonomy) }
                if taxonomyUnavailable {
                    Button("分類を再読み込み", systemImage: "arrow.clockwise") { Task { await loadTaxonomy() } }
                }
                if server.uploading != nil { ProgressView("LIFECOREに保存中") }
                if let status = server.transferMessage { Text(status).font(.footnote) }
            }
            Section {
                if page.loading && page.tasks.isEmpty { ProgressView("LIFECOREから取得中") }
                if let message = page.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("LIFECOREを再読み込み", systemImage: "arrow.clockwise") {
                        Task { await server.refresh(query.scope, filter: query.filter) }
                    }
                }
                if scope == .completed || UIDevice.current.userInterfaceIdiom != .phone {
                    ForEach(serverTasks) { serverRow($0) }
                }
                if page.hasLoaded, page.message == nil, !page.loading, page.nextOffset == nil,
                   serverTasks.isEmpty, remaining.isEmpty {
                    Text(filter != .init() || (usesPriority && priorityGroup != nil) ? "条件に合うタスクはありません" :
                         importantOnly ? "該当する重要タスクはありません" : scope.emptyMessage)
                        .foregroundStyle(.secondary)
                }
            }
            if usesPriority {
                ForEach(PriorityGroup.allCases) { group in
                    if (priorityGroup == nil || priorityGroup == group), let tasks = groups[group], !tasks.isEmpty {
                        Section(group.rawValue) { ForEach(tasks) { serverRow($0) } }
                    }
                }
            }
            if page.nextOffset != nil {
                Button("さらに表示") { Task { await server.loadMore(query.scope, filter: query.filter) } }.disabled(page.loading)
            }
            if scope == .open, !model.captures.isEmpty {
                Section("共有から追加") {
                    ForEach(model.captures) { capture in
                        Button {
                            var draft = TaskItem(title: capture.suggestedTitle)
                            draft.attachmentID = capture.id
                            editing = draft
                        } label: {
                            Label(capture.suggestedTitle, systemImage: capture.image == nil ? "link" : "photo")
                        }
                        .swipeActions {
                            Button("破棄", role: .destructive) { model.discardCapture(capture.id) }
                        }
                    }
                }
            }
            if !remaining.isEmpty {
                Section {
                    ForEach(remaining) { task in
                        row(task)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("LIFECOREに保存", systemImage: "icloud.and.arrow.up") {
                                    Task { await server.upload(task) }
                                }
                                .disabled(server.uploading != nil)
                                .tint(.indigo)
                            }
                    }
                } header: {
                    Text("端末に保存済み")
                } footer: {
                    Text("タスクを左にスワイプすると、LIFECOREに保存できます。共有画像は端末に残ります。")
                }
            }
            if scope == .open {
                Section {
                    Button("通知を許可", systemImage: "bell") { Task { await model.authorize() } }
                } footer: {
                    Text(model.notificationStatus)
                }
            }
        }
        .navigationTitle("タスク")
        .searchable(text: $search, prompt: "タスク名・案件・カテゴリを検索")
        .task(id: active ? query : nil) {
            guard active else { return }
            if !query.filter.search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
            }
            await server.refresh(query.scope, filter: query.filter)
        }
        .task(id: active) { if active { await loadTaxonomy() } }
        .refreshable {
            async let choices: Void = loadTaxonomy()
            await server.refresh(query.scope, filter: query.filter)
            await choices
        }
        .navigationDestination(for: ServerTask.self) { task in
            serverDetail(task, filter: filter)
        }
        .alert("完了にできませんでした", isPresented: Binding(
            get: { completionError != nil },
            set: { if !$0 { completionError = nil } }
        )) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text(completionError ?? "")
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("タスクを追加", systemImage: "plus") { editing = TaskItem() }
            }
        }
        .sheet(item: $editing) { task in
            TaskEditor(initial: task, isNew: true, taxonomy: taxonomy) { draft in
                if model.storeTask(draft) {
                    scope = .open
                    Task { await server.upload(draft) }
                }
            }
        }
        .sheet(item: $scheduling) { task in
            NavigationStack {
                SchedulePlacement(task: .init(taskId: task.id, summary: task.title, deadlineDate: task.dueDay),
                                  day: JapanTime.calendar.startOfDay(for: .now)) { _ in
                    scheduling = nil
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { scheduling = nil }
                    }
                }
            }
        }
    }

    private func loadTaxonomy() async {
        do {
            let result = try await ServerTasks.taxonomy()
            guard !Task.isCancelled else { return }
            taxonomy = result
            taxonomyUnavailable = false
        } catch {
            if !Task.isCancelled { taxonomyUnavailable = true }
        }
    }

    @ViewBuilder
    private func taxonomyFilters(_ taxonomy: ServerTasks.Taxonomy) -> some View {
        Picker("カテゴリ", selection: $category) {
            Text("すべて").tag("")
            ForEach(taxonomy.categories, id: \.self) { Text($0).tag($0) }
        }
        let businesses = Dictionary(grouping: taxonomy.projects, by: \.businessName)
        Menu {
            Button("すべての案件") { project = ""; projectTitle = "" }
            ForEach(businesses.keys.sorted(), id: \.self) { business in
                Menu(business) {
                    ForEach(businesses[business] ?? []) { item in
                        Button(item.title + "（" + item.clientName + "）") {
                            project = "id:" + item.id
                            projectTitle = item.title
                        }
                    }
                }
            }
            if !taxonomy.legacyProjects.isEmpty {
                Menu("以前の案件") {
                    ForEach(taxonomy.legacyProjects, id: \.self) { name in
                        Button(name) { project = "legacy:" + name; projectTitle = name }
                    }
                }
            }
        } label: {
            LabeledContent("事業・案件", value: projectTitle.isEmpty ? "すべて" : projectTitle)
        }
    }

    private enum PriorityGroup: String, CaseIterable, Identifiable {
        case importantAndUrgent = "重要・緊急"
        case important = "重要・緊急ではない"
        case urgent = "重要ではない・緊急"
        case neither = "どちらでもない"

        var id: String { rawValue }

        init(task: ServerTask, urgentBefore: Date) {
            let deadline = task.dueDay.flatMap(JapanTime.day)
            let urgent = task.isOverdue == true || (deadline.map { $0 < urgentBefore } ?? false)
            self.init(important: task.important, urgent: urgent)
        }

        init(important: Bool, urgent: Bool) {
            switch (important, urgent) {
            case (true, true): self = .importantAndUrgent
            case (true, false): self = .important
            case (false, true): self = .urgent
            case (false, false): self = .neither
            }
        }
    }

    private func serverRow(_ task: ServerTask) -> some View {
        NavigationLink(value: task) {
            if horizontalSizeClass == .regular && !dynamicType.isAccessibilitySize {
                HStack(spacing: 16) {
                    taskTitle(task)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let owner = task.owner, !owner.isEmpty {
                        Text(owner)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 128, alignment: .leading)
                    }
                    deadlineLabel(task)
                        .frame(width: 170, alignment: .leading)
                }
                .padding(.vertical, 3)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    taskTitle(task)
                    HStack(spacing: 8) {
                        if let owner = task.owner, !owner.isEmpty { Text(owner).font(.caption).foregroundStyle(.secondary) }
                        deadlineLabel(task)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !task.completed, task.workRevision != nil {
                Button("完了", systemImage: "checkmark") {
                    Task {
                        do { try await server.complete(task) }
                        catch { completionError = error.localizedDescription }
                    }
                }
                .tint(.green)
                .disabled(server.completing != nil)
            }
        }
    }

    private func taskTitle(_ task: ServerTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.title)
            HStack {
                if task.important {
                    Label("重要", systemImage: "flag.fill").foregroundStyle(.orange)
                }
                if !task.completed && task.effectiveWorkState != "not_started" { Text(task.stateLabel) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func deadlineLabel(_ task: ServerTask) -> some View {
        if let deadline = task.deadlineLabel, !deadline.isEmpty {
            Text(deadline)
                .font(.caption)
                .foregroundStyle(task.isOverdue == true && !task.completed ? Color.red : Color.secondary)
        }
    }

    private func serverDetail(_ snapshot: ServerTask, filter: ServerTasks.Filter) -> some View {
        let snapshotScope: TaskListScope = snapshot.completed ? .completed : .open
        let task = server.page(for: snapshotScope, filter: filter).tasks.first { $0.id == snapshot.id } ?? snapshot
        return List {
            Section {
                Text(task.title).font(.title2.weight(.semibold))
                if task.important { Label("重要", systemImage: "flag.fill").foregroundStyle(.orange) }
                LabeledContent("状態", value: task.stateLabel)
                if let category = task.category, !category.isEmpty { LabeledContent("カテゴリ", value: category) }
                if let owner = task.owner, !owner.isEmpty { LabeledContent("担当", value: owner) }
                if let day = task.dueDay { LabeledContent("期限", value: day) }
            }
            if let description = task.description, !description.isEmpty {
                Section("内容") { Text(description).textSelection(.enabled) }
            }
            if !task.completed {
                Button("空き時間を探して予定に入れる", systemImage: "calendar.badge.plus") { scheduling = task }
            }
            SavedTaskEditButton(taskID: task.id, taxonomy: taxonomy) {
                await server.refresh(snapshotScope, filter: filter)
            }
            if let local = server.links.first(where: { $0.value == task.id })?.key {
                NavigationLink("端末の通知・作業設定", value: local)
            }
            Link("PC版と同じタスク管理を開く", destination: LIFECOREWebAddress.tasks)
        }
        .navigationTitle("タスク詳細")
        .navigationBarTitleDisplayMode(.inline)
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

private struct SavedTaskEditButton: View {
    let taskID: Int
    let taxonomy: ServerTasks.Taxonomy?
    let didSave: () async -> Void
    @Environment(\.dismiss) private var back
    @State private var showing = false
    @State private var saved = false

    var body: some View {
        Button("編集", systemImage: "pencil") { showing = true }
            .sheet(isPresented: $showing, onDismiss: {
                if saved { back() }
            }) {
                SavedTaskEditor(taskID: taskID, taxonomy: taxonomy) {
                    await didSave()
                    saved = true
                }
            }
    }
}

struct TaskDetail: View {
    @ObservedObject var model: AppModel
    let id: UUID
    @State private var editing: TaskItem?
    @State private var confirming = false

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
                    if let id = task.attachmentID, let capture = SharedCapture.read(id) {
                        Section("共有した内容") { CaptureContent(capture: capture) }
                    }
                    if let started = task.startedAt, let end = task.focusUntil, end > started {
                        Section("作業タイマー") {
                            Text(timerInterval: started...end, countsDown: true).monospacedDigit()
                        }
                    }
                    if task.phase != .completed {
                        Section {
                            if task.phase == .open {
                                Button("今すぐ始める", systemImage: "play.fill") {
                                    model.applyTaskCommand(.start, id: task.id)
                                }
                            }
                            Button("完了にする", systemImage: "checkmark.circle") {
                                if task.criteria.isEmpty {
                                    model.applyTaskCommand(.complete, id: task.id)
                                } else {
                                    confirming = true
                                }
                            }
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
                .confirmationDialog("完了条件を満たしましたか？", isPresented: $confirming, titleVisibility: .visible) {
                    Button("確認して完了") { model.applyTaskCommand(.complete, id: task.id) }
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    Text(task.criteria)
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

    private func timeRow(_ label: String, date: Date) -> some View {
        LabeledContent(label, value: JapanTime.date(date) + " " + JapanTime.clock(date))
    }
}

private struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TaskItem
    @State private var showDetails = false
    let isNew: Bool
    let taxonomy: ServerTasks.Taxonomy?
    let save: (TaskItem) -> Void

    init(initial: TaskItem, isNew: Bool, taxonomy: ServerTasks.Taxonomy? = nil, save: @escaping (TaskItem) -> Void) {
        _draft = State(initialValue: initial)
        self.isNew = isNew
        self.taxonomy = taxonomy
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("タスク名", text: $draft.title)
                }
                if let id = draft.attachmentID, let capture = SharedCapture.read(id) {
                    Section("共有した内容") { CaptureContent(capture: capture) }
                }
                Section {
                    if isNew {
                        DisclosureGroup("詳細を追加", isExpanded: $showDetails) { details }
                    } else {
                        details
                    }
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
    private var details: some View {
        Toggle("重要", isOn: $draft.important)
        dateFields("期限", value: $draft.due)
        if let taxonomy {
            Picker("カテゴリ", selection: $draft.category) {
                Text("未設定").tag(nil as String?)
                ForEach(taxonomy.categories, id: \.self) { Text($0).tag(Optional($0)) }
            }
            let businesses = Dictionary(grouping: taxonomy.projects, by: \.businessName)
            Menu {
                Button("未設定") { draft.project = nil; draft.projectID = nil }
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
            } label: {
                LabeledContent("事業・案件", value: draft.project ?? "未設定")
            }
        }
        dateFields("作業開始時刻", value: $draft.scheduled)
        TextField("完了条件", text: $draft.criteria, axis: .vertical).lineLimit(2...5)
        if draft.important {
            Text("作業開始時刻と期限に通知します。時刻は日本時間です。")
                .font(.footnote).foregroundStyle(.secondary)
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


private struct CaptureContent: View {
    let capture: SharedCapture

    var body: some View {
        if !capture.text.isEmpty {
            Text(capture.text).textSelection(.enabled)
        }
        if let url = capture.link {
            Link(url.absoluteString, destination: url).lineLimit(2)
        }
        if let data = capture.image, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityLabel("添付画像")
        }
    }
}
