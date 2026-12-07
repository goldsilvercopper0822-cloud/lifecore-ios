import SwiftUI

struct NativeGanttScreen: View {
    private struct Row: Decodable, Identifiable {
        struct Tree: Decodable {
            let depth: Int?
        }

        let id: Int
        let title: String
        let scheduleAt: String?
        let scheduleEndAt: String?
        let dueDay: String?
        let effectiveWorkState: String?
        let tree: Tree?

        var state: ServerWorkState {
            effectiveWorkState.flatMap(ServerWorkState.init(rawValue:)) ?? .notStarted
        }
    }

    private struct Page: Decodable {
        let tasks: [Row]
        let ganttExpandableIds: [Int]?
        let nextOffset: Int?
    }

    private struct Query: Encodable {
        let view = "gantt"
        let action = "page"
        let sort = "deadline"
        let scope = "all"
        let limit = 50
        let offset: Int
        let expanded: [Int]
        let project: String
    }

    @State private var anchor = JapanTime.calendar.startOfDay(for: .now)
    @State private var rows: [Row] = []
    @State private var expanded: [Int] = []
    @State private var nextOffset: Int?
    @State private var loading = false
    @State private var error: String?
    @State private var taxonomy: ServerTasks.Taxonomy?
    @State private var project = ""
    @State private var projectTitle = ""
    @State private var editing: ServerTask?
    @State private var request = UUID()

    init(initialProjectID: String? = nil, projectTitle: String = "") {
        _project = State(initialValue: initialProjectID.map { "id:" + $0 } ?? "")
        _projectTitle = State(initialValue: projectTitle)
    }

    private let dayCount = 14
    private let cell: CGFloat = 37
    private let rowHeight: CGFloat = 48

    private var days: [Date] {
        (0..<dayCount).compactMap { JapanTime.calendar.date(byAdding: .day, value: $0, to: anchor) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("前の2週間", systemImage: "chevron.left") { shift(-dayCount) }.labelStyle(.iconOnly)
                Button("今日") { anchor = JapanTime.calendar.startOfDay(for: .now) }
                Button("次の2週間", systemImage: "chevron.right") { shift(dayCount) }.labelStyle(.iconOnly)
                Spacer()
                Menu {
                    Button("すべてのプロジェクト") { project = ""; projectTitle = "" }
                    ForEach(taxonomy?.projects ?? []) { item in
                        Button(item.title + "（" + item.businessName + "）") {
                            project = "id:" + item.id
                            projectTitle = item.title
                        }
                    }
                    ForEach(taxonomy?.legacyProjects ?? [], id: \.self) { name in
                        Button(name) { project = "legacy:" + name; projectTitle = name }
                    }
                } label: {
                    Label(projectTitle.isEmpty ? "プロジェクト" : projectTitle, systemImage: "folder").lineLimit(1)
                }
                Button("更新", systemImage: "arrow.clockwise") { Task { await load() } }.labelStyle(.iconOnly)
            }
            .padding(12)
            Divider()
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary).padding(10)
            }
            GeometryReader { viewport in
                let labelWidth = min(240, max(135, viewport.size.width * 0.38))
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            Text("タスク").frame(width: labelWidth, alignment: .leading)
                            ForEach(days, id: \.self) { day in
                                Text(String(JapanTime.calendar.component(.day, from: day)))
                                    .frame(width: cell)
                                    .foregroundStyle(JapanTime.calendar.isDateInToday(day) ? Color.accentColor : Color.primary)
                                    .accessibilityLabel(JapanTime.date(day))
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(height: 34)
                        .padding(.leading, 10)
                        .background(.bar)
                        ForEach(rows) { row in
                            HStack(spacing: 0) {
                                Button { Task { await open(row) } } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.title).lineLimit(2)
                                        Text(row.state.title).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .font(.caption)
                                    .padding(.leading, CGFloat(min(4, max(0, row.tree?.depth ?? 0))) * 10)
                                    .frame(width: labelWidth, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                track(row)
                            }
                            .padding(.leading, 10)
                            .frame(height: rowHeight)
                            Divider()
                        }
                        if let nextOffset {
                            Button("さらに表示") { Task { await load(offset: nextOffset) } }
                                .disabled(loading).padding(12)
                        }
                    }
                }
            }
            if loading { ProgressView().frame(maxWidth: .infinity).padding(8) }
            else if rows.isEmpty && error == nil { Text("表示するタスクはありません").padding(12) }
        }
        .task {
            taxonomy = try? await ServerTasks.taxonomy()
        }
        .task(id: project) {
            rows = []
            nextOffset = nil
            await load()
        }
        .sheet(item: $editing) { task in
            NavigationStack {
                List {
                    SavedTaskEditor(task: task, taxonomy: taxonomy) { _ in await load() }
                }
                .navigationTitle("タスク詳細")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("閉じる") { editing = nil } }
                }
            }
        }
    }

    private func track(_ row: Row) -> some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    Rectangle().fill(JapanTime.calendar.isDateInToday(day) ? Color.accentColor.opacity(0.1) : Color.clear)
                        .frame(width: cell)
                        .overlay(alignment: .leading) { Rectangle().fill(.secondary.opacity(0.2)).frame(width: 1) }
                }
            }
            if let start = CalendarConnection.Boundary(date: nil, dateTime: row.scheduleAt).parsed(),
               let end = CalendarConnection.Boundary(date: nil, dateTime: row.scheduleEndAt).parsed() {
                let left = max(0, position(start))
                let right = min(CGFloat(dayCount) * cell, position(end))
                if right > left {
                    Capsule().fill(row.state == .completed ? Color.green : Color.accentColor)
                        .frame(width: max(3, right - left), height: 14)
                        .offset(x: left)
                        .accessibilityLabel("予定 (JapanTime.date(start))〜(JapanTime.date(end))")
                }
            }
            if let due = row.dueDay.flatMap(JapanTime.day) {
                let x = position(due)
                if x >= 0, x < CGFloat(dayCount) * cell {
                    Image(systemName: "diamond.fill").font(.caption2).foregroundStyle(.orange)
                        .offset(x: x + 6, y: 13)
                        .accessibilityLabel("期限 (JapanTime.date(due))")
                }
            }
        }
        .frame(width: CGFloat(dayCount) * cell, height: rowHeight)
    }

    private func position(_ date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(anchor) / 86400) * cell
    }

    private func shift(_ amount: Int) {
        if let date = JapanTime.calendar.date(byAdding: .day, value: amount, to: anchor) { anchor = date }
    }

    private func load(offset: Int = 0) async {
        let selected = project
        let id = UUID()
        request = id
        loading = true
        error = nil
        defer { if request == id { loading = false } }
        do {
            var opened = offset == 0 ? [] : expanded
            var result = try await fetch(project: selected, offset: offset, expanded: opened)
            if offset == 0, let parents = result.ganttExpandableIds, !parents.isEmpty {
                opened = Array(parents.prefix(500))
                result = try await fetch(project: selected, offset: 0, expanded: opened)
            }
            guard request == id, project == selected, !Task.isCancelled else { return }
            expanded = opened
            let existing = Set(rows.map(\.id))
            rows = offset == 0 ? result.tasks : rows + result.tasks.filter { !existing.contains($0.id) }
            nextOffset = result.nextOffset
        } catch {
            if request == id, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func fetch(project: String, offset: Int, expanded: [Int]) async throws -> Page {
        let query = Query(offset: offset, expanded: expanded, project: project)
        let json = String(decoding: try JSONEncoder().encode(query), as: UTF8.self)
        return try await ServerTasks.send(path: "/api/task-views", query: [
            .init(name: "screen", value: "true"), .init(name: "pending", value: "false"),
            .init(name: "window", value: json)
        ])
    }

    private func open(_ row: Row) async {
        do {
            let task: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(row.id)")
            guard task.id == row.id else { throw ServerTasks.Failure.invalidResponse }
            editing = task
        } catch {
            self.error = error.localizedDescription
        }
    }
}
