import SwiftUI

struct TaskList: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ObservedObject var model: AppModel
    let active: Bool
    @Binding var requestedTask: ServerTask?
    @Binding var requestedNewTask: Bool
    let openFullTaskScreen: () -> Void
    @StateObject private var server = ServerTaskListModel()
    @State private var editing: TaskItem?
    @State private var showShoppingList = false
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
    @State private var stateEditing: ServerTask?
    @State private var revisedDetails: [Int: ServerTask] = [:]
    @State private var scheduling: ServerTask?
    @State private var selected: Selection?
    @State private var navigatedRequest: ServerTask?

    private enum Selection: Hashable {
        case server(ServerTask)
        case local(UUID)
    }

    private var showsSideDetail: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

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
        let list = List {
            Section {
                Picker("表示するタスク", selection: $scope) {
                    ForEach(TaskListScope.allCases, id: \.self) { entry in
                        Label(entry.title, systemImage: entry == .open ? "circle" : "checkmark.circle").tag(entry)
                    }
                }
                .pickerStyle(.segmented)
                if usesPriority {
                    Picker("優先度で絞る", selection: $priorityGroup) {
                        Label("すべて", systemImage: "line.3.horizontal.decrease").tag(nil as PriorityGroup?)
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
        }
        .refreshable {
            async let choices: Void = loadTaxonomy()
            await server.refresh(query.scope, filter: query.filter)
            await choices
        }

        return Group {
            if showsSideDetail {
                GeometryReader { viewport in
                    HStack(spacing: 0) {
                        list.frame(width: min(410, viewport.size.width * 0.43))
                        Divider()
                        switch selected {
                        case .server(let task):
                            serverDetail(task, filter: filter).id(task.id)
                        case .local(let id):
                            TaskDetail(model: model, id: id).id(id)
                        case nil:
                            ContentUnavailableView("タスクを選択", systemImage: "checklist")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            } else {
                list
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
        .navigationDestination(for: ServerTask.self) { task in
            serverDetail(task, filter: filter)
        }
        .navigationDestination(item: $navigatedRequest) { task in
            serverDetail(task, filter: filter)
        }
        .onChange(of: requestedTask, initial: true) { _, newTask in
            guard let newTask else { return }
            if showsSideDetail { selected = .server(newTask) }
            else { navigatedRequest = newTask }
            requestedTask = nil
        }
        .onChange(of: requestedNewTask, initial: true) { _, requested in
            if requested {
                requestedNewTask = false
                editing = TaskItem()
            }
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
            ToolbarItem(placement: .secondaryAction) {
                Button("タスク管理", systemImage: "list.bullet.rectangle", action: openFullTaskScreen)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("買い物リスト", systemImage: "cart") { showShoppingList = true }
                    .accessibilityIdentifier("task-shopping-list")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("タスクを追加", systemImage: "plus") { editing = TaskItem() }
            }
        }
        .sheet(isPresented: $showShoppingList) { ShoppingList() }
        .sheet(item: $editing) { task in
            TaskEditor(initial: task, taxonomy: taxonomy) { draft in
                if model.storeTask(draft) {
                    scope = .open
                    Task { await server.upload(draft) }
                }
            }
        }
        .sheet(item: $stateEditing) { task in
            TaskStateEditor(task: task) { updated in
                do {
                    let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(task.id)")
                    guard current.id == task.id else { throw ServerTasks.Failure.invalidResponse }
                    revisedDetails[task.id] = current
                } catch {
                    completionError = "状態は保存されました。詳細を再取得できなかったため、画面を更新してください。"
                }
                await server.refresh(task.completed ? .completed : .open, filter: filter)
                if task.completed != (updated == .completed) {
                    await server.refresh(updated == .completed ? .completed : .open, filter: filter)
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
        taskLink(.server(task), value: task) {
            if !showsSideDetail && horizontalSizeClass == .regular && !dynamicType.isAccessibilitySize {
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

    @ViewBuilder
    private func taskLink<Value: Hashable, Label: View>(
        _ selection: Selection, value: Value, @ViewBuilder label: () -> Label
    ) -> some View {
        if showsSideDetail {
            Button { selected = selection } label: {
                label().frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(isSelected(selection) ? Color.accentColor.opacity(0.14) : nil)
            .accessibilityAddTraits(isSelected(selection) ? .isSelected : [])
        } else {
            NavigationLink(value: value, label: label)
        }
    }

    private func isSelected(_ selection: Selection) -> Bool {
        switch (selected, selection) {
        case (.server(let current)?, .server(let next)): return current.id == next.id
        case (.local(let current)?, .local(let next)): return current == next
        default: return false
        }
    }

    private func taskTitle(_ task: ServerTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ImportantTaskTitle(title: task.title, important: task.important)
            HStack {
                if task.important {
                    Label("重要", systemImage: "flag.fill").foregroundStyle(.orange)
                }
                if !task.completed && task.effectiveWorkState != "not_started" {
                    Label(task.stateLabel, systemImage: "circle.dotted")
                }
                if let category = task.category, !category.isEmpty {
                    Label(category, systemImage: "folder").lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func deadlineLabel(_ task: ServerTask) -> some View {
        if let deadline = task.deadlineLabel, !deadline.isEmpty {
            Label(deadline, systemImage: "calendar")
                .font(.caption)
                .foregroundStyle(task.isOverdue == true && !task.completed ? Color.red : Color.secondary)
        }
    }

    private func serverDetail(_ snapshot: ServerTask, filter: ServerTasks.Filter) -> some View {
        let baseline = revisedDetails[snapshot.id] ?? snapshot
        let snapshotScope: TaskListScope = baseline.completed ? .completed : .open
        let task = server.page(for: snapshotScope, filter: filter).tasks.first { $0.id == snapshot.id } ?? baseline
        return List {
            Section {
                if task.workRevision != nil {
                    Button { stateEditing = task } label: {
                        HStack {
                            LabeledContent("状態", value: task.stateLabel)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("task-field-state")
                } else {
                    LabeledContent("状態", value: task.stateLabel)
                }
                if let owner = task.owner, !owner.isEmpty { LabeledContent("担当", value: owner) }
            }
            SavedTaskEditor(task: task, taxonomy: taxonomy) {
                await server.refresh(snapshotScope, filter: filter)
            }
            if !task.completed {
                ServerTaskFocusSection(task: task) {
                    await server.refresh(snapshotScope, filter: filter)
                }
                Button("空き時間を探して予定に入れる", systemImage: "calendar.badge.plus") { scheduling = task }
            }
            if let local = server.links.first(where: { $0.value == task.id })?.key {
                taskLink(.local(local), value: local) { Text("端末の通知・作業設定") }
            }
            Link("PC版と同じタスク管理を開く", destination: LIFECOREWebAddress.tasks)
        }
        .navigationTitle("タスク詳細")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, JapanTime.zone)
    }

    private func row(_ task: TaskItem) -> some View {
        taskLink(.local(task.id), value: task.id) {
            VStack(alignment: .leading, spacing: 5) {
                ImportantTaskTitle(title: task.title, important: task.important)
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
        .accessibilityIdentifier("task-device-list-\(task.id)")
    }
}

struct TaskDetail: View {
    @ObservedObject var model: AppModel
    let id: UUID
    private enum Field { case title, criteria, deadline, start, important }
    @State private var field: Field?
    @State private var draft = TaskItem()
    @State private var confirming = false

    var body: some View {
        Group {
            if let task = model.tasks.first(where: { $0.id == id }) {
                List {
                    Section {
                        fieldRow(.title, "タスク名", task.title, task: task) {
                            TextField("タスク名", text: $draft.title)
                        }
                        LabeledContent("状態", value: task.phase.label)
                        fieldRow(.important, "重要", task.important ? "オン" : "オフ", task: task) {
                            Toggle("重要", isOn: $draft.important)
                        }
                        fieldRow(.start, "作業開始", timeLabel(task.scheduled), task: task) {
                            editableDate("作業開始", value: $draft.scheduled)
                        }
                        fieldRow(.deadline, "期限", timeLabel(task.due), task: task) {
                            editableDate("期限", value: $draft.due)
                        }
                        fieldRow(.criteria, "完了条件", task.criteria, task: task) {
                            TextField("完了条件", text: $draft.criteria, axis: .vertical).lineLimit(2...5)
                        }
                    }
                    if #available(iOS 26.0, *) {
                        TaskAlarmSection(taskKey: "device-\(task.id)", title: task.title,
                                         start: task.scheduled, completed: task.phase == .completed)
                            .id(task.id)
                    }
                    if let id = task.attachmentID, let capture = SharedCapture.read(id) {
                        Section("共有した内容") { CaptureContent(capture: capture) }
                    }
                    if let end = task.focusUntil {
                        Section {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                FocusReadout(title: task.title, elapsed: max(0, Int(context.date.timeIntervalSince(end.addingTimeInterval(-1500)))))
                            }
                        }
                    }
                    if task.phase != .completed {
                        Section {
                            if task.phase == .open {
                                Button {
                                    model.applyTaskCommand(.start, id: task.id)
                                } label: {
                                    HStack(alignment: .center, spacing: 7) {
                                        Image(systemName: "play.fill")
                                        Text("着手する")
                                    }
                                    .frame(minHeight: 28)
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
            } else {
                ContentUnavailableView("タスクが見つかりません", systemImage: "checklist")
            }
        }
        .navigationTitle("タスク詳細")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.timeZone, JapanTime.zone)
    }

    private func timeLabel(_ date: Date?) -> String {
        date.map { JapanTime.date($0) + " " + JapanTime.clock($0) } ?? "未設定"
    }

    @ViewBuilder
    private func fieldRow<Content: View>(_ target: Field, _ title: String, _ value: String, task: TaskItem,
                                         @ViewBuilder content: () -> Content) -> some View {
        Button {
            draft = task
            field = target
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(value.isEmpty ? "未設定" : value).foregroundStyle(.secondary).lineLimit(3)
                Image(systemName: field == target ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(field != nil)
        .accessibilityIdentifier("task-device-field-\(target)")
        if field == target {
            content()
            HStack {
                Button("キャンセル") { field = nil }
                Spacer()
                Button("保存") { commit(target) }.fontWeight(.semibold)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .buttonStyle(.borderless)
        }
    }

    private func commit(_ target: Field) {
        guard var task = model.tasks.first(where: { $0.id == id }) else { return }
        switch target {
        case .title: task.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        case .criteria: task.criteria = draft.criteria
        case .deadline: task.due = draft.due
        case .start: task.scheduled = draft.scheduled
        case .important: task.important = draft.important
        }
        model.save(task)
        field = nil
    }

    @ViewBuilder
    private func editableDate(_ title: String, value: Binding<Date?>) -> some View {
        Toggle(title + "を設定", isOn: Binding(
            get: { value.wrappedValue != nil },
            set: { value.wrappedValue = $0 ? Date.now.addingTimeInterval(3600) : nil }
        ))
        if let date = Binding(value) { DatePicker(title, selection: date) }
    }
}

private struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TaskItem
    @State private var showDetails = true
    @State private var planningReference = Date.now
    let taxonomy: ServerTasks.Taxonomy?
    let save: (TaskItem) -> Void

    init(initial: TaskItem, taxonomy: ServerTasks.Taxonomy? = nil, save: @escaping (TaskItem) -> Void) {
        _draft = State(initialValue: initial)
        self.taxonomy = taxonomy
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("タスク名", text: $draft.title)
                    Picker("やる日", selection: $draft.todayDay) {
                        Text("未設定").tag(nil as String?)
                        ForEach([0, 1, 4], id: \.self) { offset in
                            let title = offset == 0 ? "今日やる" : offset == 1 ? "明日やる" : "4日後やる"
                            Text(title).tag(TaskPlanning.plannedDay(after: offset, relativeTo: planningReference))
                        }
                        if let day = draft.todayDay,
                           ![0, 1, 4].contains(where: { TaskPlanning.plannedDay(after: $0, relativeTo: planningReference) == day }) {
                            Text(day).tag(Optional(day))
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("task-creation-planned-day")
                }
                if let id = draft.attachmentID, let capture = SharedCapture.read(id) {
                    Section("共有した内容") { CaptureContent(capture: capture) }
                }
                Section {
                    DisclosureGroup("詳細を追加", isExpanded: $showDetails) { details }
                }
            }
            .navigationTitle("タスクを追加")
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

private struct ShoppingList: View {
    private struct Item: Codable, Identifiable {
        var id = UUID()
        let name: String
        var purchased = false
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage("lifecore.shopping-list.v1") private var stored = Data()
    @State private var name = ""

    private var items: [Item] {
        (try? JSONDecoder().decode([Item].self, from: stored)) ?? []
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                HStack {
                    TextField("買うもの", text: $name)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("追加", systemImage: "plus", action: add)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(trimmedName.isEmpty)
                }
                Section("買うもの") {
                    let remaining = items.filter { !$0.purchased }
                    if remaining.isEmpty {
                        Text("買うものはありません").foregroundStyle(.secondary)
                    }
                    ForEach(remaining, content: row)
                }
                let purchased = items.filter { $0.purchased }
                if !purchased.isEmpty {
                    Section("購入済み") { ForEach(purchased, content: row) }
                }
            }
            .navigationTitle("買い物リスト")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func row(_ item: Item) -> some View {
        Button {
            save(items.map { current in
                guard current.id == item.id else { return current }
                var updated = current
                updated.purchased.toggle()
                return updated
            })
        } label: {
            Label(item.name, systemImage: item.purchased ? "checkmark.circle.fill" : "circle")
                .strikethrough(item.purchased)
        }
        .accessibilityHint(item.purchased ? "買うものに戻す" : "購入済みにする")
        .swipeActions {
            Button("削除", role: .destructive) { save(items.filter { $0.id != item.id }) }
        }
    }

    private func add() {
        guard !trimmedName.isEmpty else { return }
        save(items + [Item(name: trimmedName)])
        name = ""
    }

    private func save(_ items: [Item]) {
        if let data = try? JSONEncoder().encode(items) { stored = data }
    }
}
