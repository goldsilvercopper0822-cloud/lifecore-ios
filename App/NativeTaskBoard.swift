import SwiftUI
import UIKit

struct NativeTaskBoard: View {
    let active: Bool
    let openWebTasks: () -> Void

    @StateObject private var server = ServerTaskListModel()
    @State private var editing: ServerTask?
    @State private var detailTask: ServerTask?
    @State private var detailStateTask: ServerTask?
    @State private var taxonomy: ServerTasks.Taxonomy?
    @State private var proposedState: ServerWorkState?
    @State private var dropTarget: ServerWorkState?
    @State private var moving = false
    @State private var moveError: String?
    @State private var showSettings = false
    @AppStorage("lifecore.board.settings") private var storedSettings = Data()

    private var settings: BoardSettings {
        (try? JSONDecoder().decode(BoardSettings.self, from: storedSettings)) ?? .init()
    }

    var body: some View {
        let page = server.page(for: .open)
        VStack(spacing: 12) {
            if moving { ProgressView("タスクを移動中") }
            if let moveError { Text(moveError).font(.footnote).foregroundStyle(.secondary) }
            if let message = page.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                Button("再読み込み") { Task { await server.refresh(.open) } }
            }
            if page.loading && page.tasks.isEmpty {
                ProgressView("LIFECOREから取得中")
            }
            GeometryReader { viewport in
                let width = max(220, (viewport.size.width - 60) / 4)
                ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(settings.visibleColumns) { state in
                        let tasks = settings.cards(page.tasks.filter { $0.workState == state })
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(state.title).font(.headline).accessibilityAddTraits(.isHeader)
                                Spacer()
                                Text(String(tasks.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    if tasks.isEmpty && !page.loading && page.message == nil {
                                        Text("タスクはありません").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    ForEach(tasks) { task in
                                        taskCard(task)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(BoardScrollDirectionLock())
                            }
                        }
                        .padding(12)
                        .frame(width: width, height: max(1, viewport.size.height))
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                        .overlay {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(Color.accentColor, lineWidth: dropTarget == state ? 2 : 0)
                                .allowsHitTesting(false)
                        }
                        .dropDestination(for: String.self) { values, _ in
                            guard values.count == 1, let value = values.first,
                                  value.hasPrefix("lifecore-board:"),
                                  let id = Int(value.dropFirst("lifecore-board:".count)),
                                  let task = page.tasks.first(where: { $0.id == id }) else { return false }
                            return move(task, to: state)
                        } isTargeted: { targeted in
                            if targeted { dropTarget = state }
                            else if dropTarget == state { dropTarget = nil }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(BoardScrollDirectionLock())
            }
                .accessibilityIdentifier("native-board-columns")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if page.nextOffset != nil {
                Button("さらに表示") { Task { await server.loadMore(.open) } }
                    .disabled(page.loading)
            }
        }
        .padding(.vertical, 8)
        .navigationTitle("ボード")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("ボード設定", systemImage: "slider.horizontal.3") { showSettings = true }
                    .accessibilityIdentifier("native-board-settings")
                Button("Web版のタスクを開く", systemImage: "safari", action: openWebTasks)
                    .accessibilityIdentifier("native-board-web")
            }
        }
        .task(id: active) {
            guard active else { return }
            async let refreshed: Void = server.refresh(.open)
            taxonomy = try? await ServerTasks.taxonomy()
            await refreshed
        }
        .sheet(item: $detailTask) { snapshot in
            let task = server.page(for: .open).tasks.first { $0.id == snapshot.id } ?? snapshot
            NavigationStack {
                List {
                    if let owner = task.owner, !owner.isEmpty {
                        LabeledContent("担当", value: owner)
                    }
                    if task.workRevision != nil {
                        Button { detailStateTask = task } label: {
                            LabeledContent("状態", value: task.stateLabel)
                        }
                    }
                    SavedTaskEditor(task: task, taxonomy: taxonomy) {
                        await server.refresh(.open)
                    }
                }
                .sheet(item: $detailStateTask) { stateTask in
                    TaskStateEditor(task: stateTask) { _ in
                        await server.refresh(.open)
                    }
                }
                .navigationTitle("タスク詳細")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { detailTask = nil }
                    }
                }
            }
        }
        .refreshable { await server.refresh(.open) }
        .sheet(isPresented: $showSettings) {
            BoardSettingsSheet(initial: settings) { updated in
                storedSettings = (try? JSONEncoder().encode(updated)) ?? storedSettings
            }
        }
        .sheet(item: $editing) { task in
            TaskStateEditor(task: task, initialState: proposedState) { _ in
                await server.refresh(.open)
            }
        }
    }

    private func move(_ task: ServerTask, to state: ServerWorkState) -> Bool {
        guard !moving, editing == nil, state != task.workState, let revision = task.workRevision else { return false }
        moveError = nil
        if state == .waiting || state == .onHold {
            proposedState = state
            editing = task
            return true
        }
        moving = true
        Task {
            defer { moving = false }
            do {
                try await TaskPlanning.changeState(task.id, update: .init(
                    expectedRevision: revision, state: state.rawValue, waitingReason: nil,
                    waitingFor: nil, followUpDate: nil, holdReason: nil, reviewDate: nil
                ))
            } catch {
                moveError = error.localizedDescription
            }
            await server.refresh(.open)
        }
        return true
    }

    private func taskCard(_ task: ServerTask) -> some View {
        Button { detailTask = task } label: {
            VStack(alignment: .leading, spacing: 4) {
                ImportantTaskTitle(title: task.title, important: task.important).font(.subheadline.weight(.semibold))
                if let deadline = task.deadlineLabel, !deadline.isEmpty {
                    Text(deadline).font(.caption)
                        .foregroundStyle(task.isOverdue == true ? Color.red : Color.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(10)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10))
        .modifier(BoardCardDrag(task: task))
        .accessibilityIdentifier("board-task-\(task.id)")
    }
}

private struct BoardCardDrag: ViewModifier {
    let task: ServerTask

    func body(content: Content) -> some View {
        if task.workRevision != nil {
            content.draggable("lifecore-board:\(task.id)") {
                Label(task.title, systemImage: "rectangle.stack")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .padding(12)
                    .frame(width: 208, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
        } else {
            content
        }
    }
}

private struct BoardScrollDirectionLock: UIViewRepresentable {
    func makeUIView(context: Context) -> ScrollMarker { ScrollMarker() }

    func updateUIView(_ uiView: ScrollMarker, context: Context) {
        uiView.lockDirection()
    }

    final class ScrollMarker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            lockDirection()
        }

        func lockDirection() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    scrollView.isDirectionalLockEnabled = true
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

private struct BoardSettings: Codable {
    static let available = ServerWorkState.allCases.filter { $0 != .completed }

    enum CardOrder: String, CaseIterable, Codable {
        case deadline = "期限順"
        case important = "重要を先頭に"
        case title = "タスク名順"
    }

    var columnIDs = BoardSettings.available.map(\.rawValue)
    var hidden: Set<String> = []
    var order: CardOrder = .deadline

    var columns: [ServerWorkState] {
        var seen = Set<ServerWorkState>()
        return (columnIDs.compactMap(ServerWorkState.init(rawValue:)) + Self.available)
            .filter { Self.available.contains($0) && seen.insert($0).inserted }
    }

    var visibleColumns: [ServerWorkState] {
        let visible = columns.filter { !hidden.contains($0.rawValue) }
        return visible.isEmpty ? columns : visible
    }

    func cards(_ tasks: [ServerTask]) -> [ServerTask] {
        switch order {
        case .deadline: return tasks
        case .important: return tasks.filter(\.important) + tasks.filter { !$0.important }
        case .title:
            return tasks.sorted {
                let comparison = $0.title.localizedStandardCompare($1.title)
                return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
            }
        }
    }
}

private struct BoardSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BoardSettings
    let save: (BoardSettings) -> Void

    init(initial: BoardSettings, save: @escaping (BoardSettings) -> Void) {
        _draft = State(initialValue: initial)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(draft.columns) { column in
                        Toggle(column.title, isOn: Binding(
                            get: { !draft.hidden.contains(column.rawValue) },
                            set: { shown in
                                if shown { draft.hidden.remove(column.rawValue) }
                                else { draft.hidden.insert(column.rawValue) }
                            }
                        ))
                        .disabled(draft.visibleColumns.count == 1 && draft.visibleColumns.contains(column))
                    }
                    .onMove { offsets, destination in
                        var columns = draft.columns
                        columns.move(fromOffsets: offsets, toOffset: destination)
                        draft.columnIDs = columns.map(\.rawValue)
                    }
                } header: { Text("表示する列") }
                footer: { Text("「編集」を押すと列を並べ替えられます。") }
                Picker("カードの並べ方", selection: $draft.order) {
                    ForEach(BoardSettings.CardOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                Button("初期設定に戻す") { draft = .init() }
            }
            .navigationTitle("ボード設定")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save(draft)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct TaskStateEditor: View {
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

    init(task: ServerTask, initialState: ServerWorkState? = nil, didSave: @escaping (ServerWorkState) async -> Void) {
        self.task = task
        self.didSave = didSave
        _state = State(initialValue: initialState ?? task.workState)
    }

    var body: some View {
        NavigationStack {
            Form {
                ImportantTaskTitle(title: task.title, important: task.important).font(.headline)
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
