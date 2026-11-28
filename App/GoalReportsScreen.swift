import SwiftUI

struct GoalReportsScreen: View {
    @Environment(\.scenePhase) private var scenePhase

    struct Goal: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        var sourceID: String?
        var criteria: String?
        var editedAt: Date?
        var reports: [Report] = []

        var recordedToday: Bool { reports.contains { $0.day == TaskPlanning.dayString(.now) } }
    }

    struct Report: Codable, Identifiable, Equatable {
        var id = UUID()
        var day: String
        var isPlan: Bool
        var attempt: String
        var result: String
        var next: String
        var cause: String?
    }

    struct RegisteredGoal: Decodable, Identifiable {
        let id: String
        let title: String
    }

    private struct Growth: Decodable { let goals: [RegisteredGoal] }

    @State private var goals: [Goal] = []
    @State private var loaded = false
    @State private var loadError = false
    @State private var error: String?
    @State private var showAdd = false
    @State private var selectedGoalID: UUID?
    @State private var editingGoal: Goal?
    @State private var showRegistered = false
    @State private var registered: [RegisteredGoal]?
    @State private var connectionError = false
    @State private var syncNotice: String?
    private let cloud = NSUbiquitousKeyValueStore.default
    private static let cloudKey = "goal-reports-v1"
    private static let identityKey = "goal-reports-icloud-identity"

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 600
            HStack(spacing: 0) {
                NavigationStack {
                    goalList(wide: wide)
                }
                .frame(width: wide ? min(300, geometry.size.width * 0.4) : nil)
                if wide {
                    Divider()
                    NavigationStack {
                        if let selectedGoalID {
                            goalDetail(selectedGoalID)
                        } else {
                            ContentUnavailableView("目標を選択", systemImage: "target")
                        }
                    }
                    .id(selectedGoalID)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            GoalCriteriaEditor(title: "", criteria: "") { name, criteria in
                add(name, criteria: criteria)
            }
        }
        .sheet(item: $editingGoal) { goal in
            GoalCriteriaEditor(title: goal.title, criteria: goal.criteria ?? "") { name, criteria in
                updateGoal(goal.id, name: name, criteria: criteria)
            }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { synchronizeGoals() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                        object: cloud)) { notification in
            let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
                syncNotice = "iCloudの容量上限に達しました。目標と報告書は端末に保存されています。"
            } else {
                synchronizeGoals()
            }
        }
    }

    private func goalList(wide: Bool) -> some View {
        List {
            if loadError {
                Button("保存した目標を再読み込み", action: load)
            } else if loaded {
                if goals.isEmpty {
                    Text("目標を追加すると、その目標の失敗報告書を書けます。")
                        .foregroundStyle(.secondary)
                }
                ForEach(goals) { goal in
                    Group {
                        if wide {
                            Button { selectedGoalID = goal.id } label: { goalRow(goal) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selectedGoalID == goal.id ? .isSelected : [])
                        } else {
                            NavigationLink { goalDetail(goal.id) } label: { goalRow(goal) }
                        }
                    }
                    .listRowBackground(wide && selectedGoalID == goal.id ? Color.accentColor.opacity(0.14) : nil)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("編集", systemImage: "pencil") { editingGoal = goal }
                            .tint(.accentColor)
                    }
                }
                Section {
                    Button("登録済みの目標を選ぶ", systemImage: "link") { showRegistered = true }
                } footer: {
                    Text(syncNotice ?? "目標と報告書は、同じApple Accountの端末間で同期します。")
                }
            }
        }
        .navigationTitle("目標リスト")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("目標を追加", systemImage: "plus") { showAdd = true }.disabled(!loaded)
            }
        }
    }

    private func goalRow(_ goal: Goal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(goal.title)
            if goal.recordedToday {
                Label("今日の記録あり", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func goalDetail(_ id: UUID) -> some View {
        if let goal = goals.first(where: { $0.id == id }) {
            GoalReportDetail(goal: goal, saveCriteria: { name, criteria in
                updateGoal(id, name: name, criteria: criteria)
            }) { report in
                guard let index = goals.firstIndex(where: { $0.id == id }) else { return false }
                var updated = goals
                updated[index].reports.insert(report, at: 0)
                return save(updated)
            }
        }
    }

    private func updateGoal(_ id: UUID, name: String, criteria: String) -> Bool {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return false }
        var updated = goals
        updated[index].title = name
        updated[index].criteria = criteria
        updated[index].editedAt = .now
        return save(updated)
    }

    private var registeredSheet: some View {
        NavigationStack {
            List {
                if let registered {
                    if registered.isEmpty { Text("登録済みの目標はありません。") }
                    ForEach(registered) { goal in
                        NavigationLink(goal.title) {
                            GoalCriteriaEditor(title: goal.title, criteria: "", embedded: true) { name, criteria in
                                guard add(name, criteria: criteria, sourceID: goal.id) else { return false }
                                showRegistered = false
                                return true
                            }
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
    private func add(_ name: String, criteria: String, sourceID: String? = nil) -> Bool {
        guard loaded, !name.trimmed.isEmpty, !criteria.trimmed.isEmpty,
              sourceID == nil || !goals.contains(where: { $0.sourceID == sourceID }) else { return false }
        let goal = Goal(title: name.trimmed, sourceID: sourceID, criteria: criteria.trimmed, editedAt: .now)
        guard save(goals + [goal]) else { return false }
        selectedGoalID = goal.id
        return true
    }

    private func load() {
        do {
            let url = try Self.storageURL()
            if FileManager.default.fileExists(atPath: url.path) {
                goals = try JSONDecoder().decode([Goal].self, from: Data(contentsOf: url))
            }
            loaded = true
            loadError = false
            synchronizeGoals()
        } catch {
            loadError = true
            self.error = "保存した目標を読み込めませんでした。"
        }
    }

    private func save(_ updated: [Goal]) -> Bool {
        do {
            try JSONEncoder().encode(updated).write(to: Self.storageURL(), options: .atomic)
            goals = updated
            synchronizeGoals()
            return true
        } catch { return false }
    }

    private func synchronizeGoals() {
        guard loaded, !loadError else { return }
        guard let accountToken = FileManager.default.ubiquityIdentityToken else {
            syncNotice = "iCloudに接続すると、同じApple Accountの端末間で同期できます。"
            return
        }
        guard let identity = accountToken as? NSObject else {
            syncNotice = "iCloud同期を確認できませんでした。目標と報告書は端末で使えます。"
            return
        }
        do {
            let defaults = UserDefaults.standard
            if let saved = defaults.data(forKey: Self.identityKey) {
                let classes: [AnyClass] = [type(of: identity), NSData.self, NSString.self, NSNumber.self]
                let previous = try NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: saved) as? NSObject
                guard previous?.isEqual(identity) == true else {
                    syncNotice = "Apple Accountが変わったため、この端末の目標の同期を停止しています。"
                    return
                }
            } else {
                let archived = try NSKeyedArchiver.archivedData(withRootObject: identity, requiringSecureCoding: true)
                defaults.set(archived, forKey: Self.identityKey)
            }

            guard cloud.synchronize() else {
                syncNotice = "iCloud同期を利用できません。目標と報告書は端末に保存されています。"
                return
            }
            let remoteData = cloud.data(forKey: Self.cloudKey)
            let remote = try remoteData.map { try JSONDecoder().decode([Goal].self, from: $0) } ?? []
            let merged = Self.mergeGoals(goals, remote)
            let encoded = try JSONEncoder().encode(merged)
            if merged != goals {
                try encoded.write(to: Self.storageURL(), options: .atomic)
                goals = merged
            }
            guard encoded.count <= 1_000_000 else {
                syncNotice = "iCloudの容量上限を超えました。目標と報告書は端末に保存されています。"
                return
            }
            // Compare decoded records so JSON key ordering cannot trigger repeat writes.
            if !merged.isEmpty, merged != remote {
                cloud.set(encoded, forKey: Self.cloudKey)
            }
            syncNotice = nil
        } catch {
            syncNotice = "iCloud同期を確認できませんでした。目標と報告書は端末で使えます。"
        }
    }

    static func mergeGoals(_ local: [Goal], _ remote: [Goal]) -> [Goal] {
        var result: [UUID: Goal] = [:]
        for goal in local + remote {
            guard let previous = result[goal.id] else {
                result[goal.id] = goal
                continue
            }
            let currentDate = goal.editedAt ?? .distantPast
            let previousDate = previous.editedAt ?? .distantPast
            let currentFields = [goal.title, goal.criteria ?? "", goal.sourceID ?? ""]
            let previousFields = [previous.title, previous.criteria ?? "", previous.sourceID ?? ""]
            var merged = currentDate > previousDate ||
                (currentDate == previousDate && previousFields.lexicographicallyPrecedes(currentFields))
                ? goal : previous
            var seen = Set<UUID>()
            merged.reports = (previous.reports + goal.reports).filter { seen.insert($0.id).inserted }
                .sorted { $0.day == $1.day ? $0.id.uuidString < $1.id.uuidString : $0.day > $1.day }
            result[goal.id] = merged
        }
        return result.values.sorted {
            let first = $0.editedAt ?? .distantPast
            let second = $1.editedAt ?? .distantPast
            return first == second ? $0.id.uuidString < $1.id.uuidString : first > second
        }
    }

    private static func storageURL() throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        return folder.appendingPathComponent("goal-reports-v1.json")
    }
}

private struct GoalReportDetail: View {
    let goal: GoalReportsScreen.Goal
    let saveCriteria: (String, String) -> Bool
    let save: (GoalReportsScreen.Report) -> Bool
    @State private var editor: Editor?

    private enum Editor: String, Identifiable {
        case report, tomorrow, criteria
        var id: Self { self }
    }

    var body: some View {
        List {
            Section("達成条件") {
                Text(goal.criteria ?? "未設定").foregroundStyle(goal.criteria == nil ? Color.secondary : Color.primary)
                Button("目標・達成条件を編集", systemImage: "pencil") { editor = .criteria }
            }
            Section {
                Button("今日の失敗報告を書く", systemImage: "square.and.pencil") { editor = .report }
                Button("明日試すことを書く", systemImage: "arrow.right.circle") { editor = .tomorrow }
            }
            Section("試したこと・失敗理由") {
                let reports = goal.reports.filter { !$0.isPlan }
                if reports.isEmpty { Text("まだ失敗報告がありません。").foregroundStyle(.secondary) }
                ForEach(reports) { report in
                    NavigationLink {
                        reportDetail(report)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(report.attempt).lineLimit(2)
                            Text(report.cause ?? report.result).lineLimit(1)
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(report.day).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            let plans = goal.reports.filter(\.isPlan)
            if !plans.isEmpty {
                Section("明日試すこと") {
                    ForEach(plans) { report in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(report.next)
                            Text(report.day).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(goal.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { kind in
            if kind == .criteria {
                GoalCriteriaEditor(title: goal.title, criteria: goal.criteria ?? "", save: saveCriteria)
            } else {
                GoalReportEditor(goalTitle: goal.title, isPlan: kind == .tomorrow, save: save)
            }
        }
    }

    private func reportDetail(_ report: GoalReportsScreen.Report) -> some View {
        List {
            Section { LabeledContent("記録日", value: report.day) }
            if let cause = report.cause {
                Section("本件の概要") { Text(report.result) }
                Section("発生理由・背景") { Text(cause) }
                Section("現在実行している対応策") { Text(report.attempt) }
                Section("再発防止策") { Text(report.next) }
            } else {
                Section("今日試したこと") { Text(report.attempt) }
                Section("結果") { Text(report.result) }
                Section("次に変えること") { Text(report.next) }
            }
        }
        .textSelection(.enabled)
        .navigationTitle("失敗報告書")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GoalCriteriaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var criteria: String
    let embedded: Bool
    let save: (String, String) -> Bool
    @State private var failed = false

    init(title: String, criteria: String, embedded: Bool = false, save: @escaping (String, String) -> Bool) {
        _title = State(initialValue: title)
        _criteria = State(initialValue: criteria)
        self.embedded = embedded
        self.save = save
    }

    var body: some View {
        if embedded {
            form
        } else {
            NavigationStack { form }
        }
    }

    private var form: some View {
        Form {
            TextField("目標名", text: $title)
            Section("達成条件") {
                TextField("何ができたら達成か", text: $criteria, axis: .vertical)
                    .lineLimit(3...8)
            }
            if failed { Text("保存できませんでした。入力内容を保持しています。") }
        }
        .navigationTitle("目標・達成条件")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if save(title.trimmed, criteria.trimmed) {
                        if !embedded { dismiss() }
                    } else {
                        failed = true
                    }
                }
                .disabled(title.trimmed.isEmpty || criteria.trimmed.isEmpty)
            }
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
    @State private var cause = ""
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
                    field("本件の概要", text: $result)
                    field("発生理由・背景", text: $cause)
                    field("現在実行している対応策", text: $attempt)
                }
                field(isPlan ? "明日試すこと" : "再発防止策", text: $next)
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
                        .disabled(next.trimmed.isEmpty || (!isPlan && (attempt.trimmed.isEmpty || result.trimmed.isEmpty || cause.trimmed.isEmpty)))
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
                                               result: result.trimmed, next: next.trimmed,
                                               cause: isPlan ? nil : cause.trimmed)
        if save(report) { dismiss() } else { error = true }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
