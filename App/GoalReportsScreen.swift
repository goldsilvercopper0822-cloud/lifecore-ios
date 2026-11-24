import SwiftUI

struct GoalReportsScreen: View {
    struct Goal: Codable, Identifiable {
        var id = UUID()
        var title: String
        var sourceID: String?
        var reports: [Report] = []

        var recordedToday: Bool { reports.contains { $0.day == TaskPlanning.dayString(.now) } }
    }

    struct Report: Codable, Identifiable {
        var id = UUID()
        var day: String
        var isPlan: Bool
        var attempt: String
        var result: String
        var next: String
    }

    struct RegisteredGoal: Decodable, Identifiable {
        let id: String
        let title: String
    }

    private struct Growth: Decodable { let goals: [RegisteredGoal] }

    @Environment(\.dismiss) private var dismiss
    @State private var goals: [Goal] = []
    @State private var loaded = false
    @State private var loadError = false
    @State private var error: String?
    @State private var showAdd = false
    @State private var title = ""
    @State private var showRegistered = false
    @State private var registered: [RegisteredGoal]?
    @State private var connectionError = false

    var body: some View {
        NavigationStack {
            List {
                if loadError {
                    Button("保存した目標を再読み込み", action: load)
                } else if loaded {
                    if goals.isEmpty {
                        Text("目標を追加すると、その目標の失敗報告書を書けます。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(goals) { goal in
                        NavigationLink {
                            goalDetail(goal.id)
                        } label: {
                            HStack {
                                Text(goal.title)
                                if goal.recordedToday {
                                    Spacer()
                                    Label("今日の記録あり", systemImage: "checkmark.circle")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Section {
                        Button("登録済みの目標を選ぶ", systemImage: "link") {
                            showRegistered = true
                        }
                    } footer: {
                        Text("このリストと報告書はこの端末に保存されます。")
                    }
                }
            }
            .navigationTitle("目標リスト")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("目標を追加", systemImage: "plus") { showAdd = true }.disabled(!loaded)
                }
            }
            .alert("目標を追加", isPresented: $showAdd) {
                TextField("目標名", text: $title)
                Button("追加") { add(title); title = "" }.disabled(title.trimmed.isEmpty)
                Button("キャンセル", role: .cancel) { title = "" }
            }
            .alert("目標リスト", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .sheet(isPresented: $showRegistered) { registeredSheet }
            .task { if !loaded { load() } }
        }
    }

    @ViewBuilder
    private func goalDetail(_ id: UUID) -> some View {
        if let goal = goals.first(where: { $0.id == id }) {
            GoalReportDetail(goal: goal) { report in
                guard let index = goals.firstIndex(where: { $0.id == id }) else { return false }
                var updated = goals
                updated[index].reports.insert(report, at: 0)
                return save(updated)
            }
        }
    }

    private var registeredSheet: some View {
        NavigationStack {
            List {
                if let registered {
                    if registered.isEmpty { Text("登録済みの目標はありません。") }
                    ForEach(registered) { goal in
                        Button(goal.title) {
                            if add(goal.title, sourceID: goal.id) { showRegistered = false }
                        }
                        .disabled(goals.contains { $0.sourceID == goal.id })
                    }
                } else if connectionError {
                    Button("取得できませんでした。再試行") { Task { await fetchRegistered() } }
                } else {
                    ProgressView("目標を取得中")
                }
            }
            .navigationTitle("登録済みの目標")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { showRegistered = false }
                }
            }
            .task { await fetchRegistered() }
        }
    }

    private func fetchRegistered() async {
        connectionError = false
        do {
            let growth: Growth = try await ServerTasks.send(path: "/api/growth")
            registered = growth.goals
        } catch {
            if !Task.isCancelled { connectionError = true }
        }
    }

    @discardableResult
    private func add(_ name: String, sourceID: String? = nil) -> Bool {
        guard loaded, !name.trimmed.isEmpty,
              sourceID == nil || !goals.contains(where: { $0.sourceID == sourceID }) else { return false }
        let saved = save(goals + [Goal(title: name.trimmed, sourceID: sourceID)])
        if !saved { error = "目標を保存できませんでした。" }
        return saved
    }

    private func load() {
        do {
            let url = try Self.storageURL()
            if FileManager.default.fileExists(atPath: url.path) {
                goals = try JSONDecoder().decode([Goal].self, from: Data(contentsOf: url))
            }
            loaded = true
            loadError = false
        } catch {
            loadError = true
            self.error = "保存した目標を読み込めませんでした。"
        }
    }

    private func save(_ updated: [Goal]) -> Bool {
        do {
            try JSONEncoder().encode(updated).write(to: Self.storageURL(), options: .atomic)
            goals = updated
            return true
        } catch { return false }
    }

    private static func storageURL() throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        return folder.appendingPathComponent("goal-reports-v1.json")
    }
}

private struct GoalReportDetail: View {
    let goal: GoalReportsScreen.Goal
    let save: (GoalReportsScreen.Report) -> Bool
    @State private var editor: Editor?

    private enum Editor: String, Identifiable {
        case report, tomorrow
        var id: Self { self }
    }

    var body: some View {
        List {
            Section {
                Button("今日の失敗報告を書く", systemImage: "square.and.pencil") { editor = .report }
                Button("明日試すことを書く", systemImage: "arrow.right.circle") { editor = .tomorrow }
            }
            Section("過去の記録") {
                if goal.reports.isEmpty { Text("まだ記録がありません。").foregroundStyle(.secondary) }
                ForEach(goal.reports) { report in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(report.day + (report.isPlan ? "・明日試すこと" : "・失敗報告"))
                            .font(.caption).foregroundStyle(.secondary)
                        if !report.isPlan {
                            reportField("今日試したこと", report.attempt)
                            reportField("結果", report.result)
                        }
                        reportField(report.isPlan ? "明日試すこと" : "次に変えること", report.next)
                    }
                }
            }
        }
        .navigationTitle(goal.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { kind in
            GoalReportEditor(goalTitle: goal.title, isPlan: kind == .tomorrow, save: save)
        }
    }

    private func reportField(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.semibold))
            Text(value)
        }
    }
}

private struct GoalReportEditor: View {
    let goalTitle: String
    let isPlan: Bool
    let save: (GoalReportsScreen.Report) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var day = TaskPlanning.dayString(.now)
    @State private var attempt = ""
    @State private var result = ""
    @State private var next = ""
    @State private var error = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("目標", value: goalTitle)
                    LabeledContent("記録日", value: day)
                }
                if !isPlan {
                    field("今日試したこと", text: $attempt)
                    field("結果", text: $result)
                }
                field(isPlan ? "明日試すこと" : "次に変えること", text: $next)
                if error {
                    Text("保存できませんでした。入力内容を保持しています。").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(isPlan ? "明日試すこと" : "失敗報告書")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: submit)
                        .disabled(next.trimmed.isEmpty || (!isPlan && (attempt.trimmed.isEmpty || result.trimmed.isEmpty)))
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        Section(label) {
            TextField("入力", text: text, axis: .vertical).lineLimit(3...8)
                .accessibilityLabel(label)
        }
    }

    private func submit() {
        let report = GoalReportsScreen.Report(day: day, isPlan: isPlan, attempt: attempt.trimmed,
                                               result: result.trimmed, next: next.trimmed)
        if save(report) { dismiss() } else { error = true }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
