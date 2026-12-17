import SwiftUI
import WidgetKit

enum HomeData {
    static func taskScheduleID(for item: ScheduleItem) -> Int? {
        item.isDeadline == true ? nil : item.linkedTaskID
    }

    static func scheduleLabel(for items: [ScheduleItem]) -> String? {
        guard let first = items.first else { return nil }
        let time = first.allDay ? "終日" : "\(JapanTime.clock(first.start))〜\(JapanTime.clock(first.end))"
        return items.count == 1 ? time : "\(time) ほか\(items.count - 1)件"
    }

    struct Task: Decodable, Identifiable {
        let taskId: Int
        let title: String
        let dueDay: String?
        let dueClock: String?
        let stateLabel: String?
        let signature: String?
        let reasons: [String]?
        var important: Bool? = nil
        var id: Int { taskId }
    }

    struct Timer: Decodable {
        let id: String
        let taskId: Int
        let taskTitle: String
        let status: String
        let revision: Int
        let workSeconds: Int
    }

    struct Deadlines: Decodable {
        let items: [Task]
        let overdueItems: [Task]
    }

    struct Snapshot: Decodable {
        let tasks: [Task]
        let queueCount: Int
        let timer: Timer?
        let timerEditable: Bool
        let todayDeadlines50: Deadlines?
    }

    struct Inbox: Decodable {
        struct Notice: Decodable, Identifiable {
            let id: String
            let title: String
            let message: String?
            let read: Bool
            let taskId: Int?
        }

        let items: [Notice]
        let unread: Int
    }

    enum WorkAction: String {
        case pause, resume, finish
    }

    static func snapshot() async throws -> Snapshot {
        try await ServerTasks.send(path: "/api/now-action/state")
    }

    static func inbox() async throws -> Inbox {
        try await ServerTasks.send(path: "/api/notification-inbox")
    }

    static func start(_ task: Task, requestID: UUID) async throws -> Timer {
        guard let signature = task.signature else { throw ServerTasks.Failure.invalidResponse }
        return try await ServerTasks.send(
            path: "/api/now-action/start", method: "POST",
            body: JSONSerialization.data(withJSONObject: [
                "request_id": requestID.uuidString, "task_id": task.id, "expected_signature": signature
            ])
        )
    }

    static func startExplicit(taskID: Int, title: String) async throws -> Timer {
        struct Context: Decodable {
            let signature: String?
            let canStart: Bool
            struct Session: Decodable {
                let id: String
                let taskId: Int
                let status: String
                let revision: Int
                let workSeconds: Int
            }

            let currentSession: Session?
        }
        let context: Context = try await ServerTasks.send(path: "/api/now-action/tasks/\(taskID)/start-context")
        if let existing = context.currentSession, existing.taskId == taskID,
           ["running", "paused", "break"].contains(existing.status) {
            return Timer(id: existing.id, taskId: existing.taskId, taskTitle: title,
                         status: existing.status, revision: existing.revision, workSeconds: existing.workSeconds)
        }
        guard context.canStart, let signature = context.signature else {
            throw TaskPlanning.PlanningFailure.taskUpdated
        }
        return try await ServerTasks.send(path: "/api/now-action/start", method: "POST",
            query: [.init(name: "entry", value: "explicit")],
            body: JSONSerialization.data(withJSONObject: [
                "request_id": UUID().uuidString.lowercased(),
                "task_id": taskID, "expected_signature": signature
            ]))
    }

    static func change(_ timer: Timer, action: WorkAction, requestID: UUID) async throws -> Timer {
        try await ServerTasks.send(
            path: "/api/now-action/change", method: "POST",
            body: JSONSerialization.data(withJSONObject: [
                "request_id": requestID.uuidString, "session_id": timer.id,
                "expected_revision": timer.revision, "action": action.rawValue, "result": "continue"
            ])
        )
    }
}

struct NativeHome: View {
    let active: Bool
    let openTask: (Int) -> Void
    let openTasks: () -> Void
    let openCalendar: () -> Void
    let addTask: () -> Void
    let openWeb: (MainWebPage) -> Void

    @State private var snapshot: HomeData.Snapshot?
    @State private var inbox: HomeData.Inbox?
    @State private var loading = false
    @State private var inboxLoading = false
    @State private var loadError: String?
    @State private var inboxError: String?
    @State private var actionError: String?
    @State private var showInbox = false
    @ObservedObject private var pushRoute = NotificationRouter.sharedRoute
    @State private var working = false
    @State private var requestIDs: [String: UUID] = [:]
    @State private var confirmFinish = false
    @State private var showOverdue = false
    @State private var showCandidates = false
    @State private var scheduleDay: Date?
    @State private var scheduleRequest = UUID()
    @State private var googleSchedule: [ScheduleItem] = []
    @State private var plannerSchedule: [ScheduleItem] = []
    @State private var localSchedule: [ScheduleItem] = []

    private var schedule: [ScheduleItem] {
        ScheduleItem.today(googleSchedule + plannerSchedule + localSchedule)
    }
    @State private var scheduleUnavailable = false
    @State private var taskScheduleConfirmed = false
    @State private var taskDetails: TaskDetails?
    @State private var timePlacement: TaskPlanning.UnscheduledTask?
    @State private var todayTasks: [HomeData.Task] = []
    @State private var todayTasksError: String?
    @State private var todayTasksRequest = UUID()
    @StateObject private var taskChanges = ServerTaskListModel()

    private struct TaskDetails: Identifiable { let id: Int }

    var body: some View {
        GeometryReader { viewport in
            let wide = viewport.size.width >= 650
            HStack(alignment: .top, spacing: 0) {
                homeList(includesSchedule: !wide)
                if wide {
                    Divider()
                    List { scheduleSection }
                        .listStyle(.insetGrouped)
                        .frame(width: max(210, viewport.size.width * 0.3))
                }
            }
        }
        .accessibilityIdentifier("native-home")
        .navigationTitle("今の行動")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showInbox = true } label: {
                    Label(inbox.map { "通知 \($0.unread)件" } ?? "通知", systemImage: "bell")
                }
                .accessibilityIdentifier("native-home-inbox")
            }
            ToolbarItemGroup(placement: .secondaryAction) {
                Button("タスクを追加", systemImage: "plus.circle", action: addTask)
                Button("タスク一覧", systemImage: "checklist", action: openTasks)
                Button("入力する（Web版）", systemImage: "square.and.pencil") { openWeb(.input) }
                if let snapshot {
                    Button("確認待ち \(snapshot.queueCount)件（Web版）", systemImage: "tray") { openWeb(.review) }
                }
                Button("更新", systemImage: "arrow.clockwise") { Task { await refresh() } }
            }
        }
        .refreshable { await refresh() }
        .task(id: active) { if active { await refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .init("LIFECOREFocusTimerChanged"))) { _ in
            if active { Task { await refresh() } }
        }
        .onChange(of: snapshot?.timer.map { "\($0.id):\($0.revision):\($0.workSeconds):\($0.status)" }, initial: true) { _, _ in
            if let snapshot { AppModel.shared.updateWatchFocus(snapshot.timer) }
        }
        .sheet(isPresented: $showInbox) { inboxSheet }
        .onChange(of: pushRoute.notificationID, initial: true) { _, identifier in
            if active, identifier != nil {
                showInbox = true
                pushRoute.notificationID = nil
            }
        }
        .onChange(of: active) { _, current in
            if current, pushRoute.notificationID != nil {
                showInbox = true
                pushRoute.notificationID = nil
            }
        }
        .sheet(item: $taskDetails) { selection in
            NavigationStack {
                CalendarLinkedTaskEditor(taskID: selection.id) {
                    Task {
                        async let today: Void = refreshTodayTasks()
                        async let agenda: Void = refreshSchedule()
                        await refreshSnapshot()
                        _ = await (today, agenda)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { taskDetails = nil }
                    }
                }
            }
            .environment(\.timeZone, JapanTime.zone)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $timePlacement) { task in
            NavigationStack {
                let now = JapanTime.calendar.dateInterval(of: .minute, for: .now)?.start ?? .now
                SchedulePlacement(task: task, day: JapanTime.calendar.startOfDay(for: now),
                                  proposedStart: now, allowsRescheduling: true) { _ in
                    timePlacement = nil
                    Task { await refreshSchedule() }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { timePlacement = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }

    }

    private func homeList(includesSchedule: Bool) -> some View {
        let scheduleByTask = Dictionary(grouping: schedule.compactMap { item in
            HomeData.taskScheduleID(for: item).map { (id: $0, item: item) }
        }, by: { $0.id })
        return List {
            Section("今日進めるタスク") {
                if let todayTasksError {
                    Text(todayTasksError).font(.footnote).foregroundStyle(.secondary)
                    Button("再読み込み") { Task { await refreshTodayTasks() } }
                } else if todayTasks.isEmpty {
                    Text("今日進めるタスクはありません").foregroundStyle(.secondary)
                }
                ForEach(todayTasks) { task in
                    todayTaskRow(task, items: scheduleByTask[task.id, default: []].map { $0.item })
                }
            }
            if includesSchedule { scheduleSection }
            if let snapshot {
                if let timer = snapshot.timer {
                    Section("ポモドーロ") {
                        HomeFocusBoard(timer: timer) { openTask(timer.taskId) }
                        if snapshot.timerEditable && !working {
                            if timer.status == "running" {
                                Button("一時停止", systemImage: "pause.fill") { updateTimer(timer, .pause) }
                            } else if timer.status == "paused" || timer.status == "break" {
                                Button("再開", systemImage: "play") { updateTimer(timer, .resume) }
                            }
                            Button("計測を終了", systemImage: "stop.circle") { confirmFinish = true }
                                .confirmationDialog("計測を終了しますか？", isPresented: $confirmFinish) {
                                    Button("タスクは未完了のまま計測を終了") {
                                        updateTimer(timer, .finish)
                                    }
                                }
                        }
                    }
                } else {
                    Section("今すぐ始める") {
                        if let first = snapshot.tasks.first {
                            VStack(alignment: .leading, spacing: 12) {
                                completableTaskRow(first)
                                if first.signature?.isEmpty == false {
                                    Button("作業を始める", systemImage: "play.fill") { start(first) }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(working || loadError != nil)
                                }
                            }
                            .padding(.vertical, 4)
                            if snapshot.tasks.count > 1 {
                                DisclosureGroup("ほかの開始候補", isExpanded: $showCandidates) {
                                    ForEach(snapshot.tasks.dropFirst()) { candidate in
                                        completableTaskRow(candidate)
                                        if candidate.signature?.isEmpty == false {
                                            Button("作業を始める", systemImage: "play.fill") { start(candidate) }
                                                .disabled(working || loadError != nil)
                                        }
                                    }
                                }
                            }
                        } else {
                            Text("今すぐ始められるタスクはありません").foregroundStyle(.secondary)
                        }
                    }
                }
                if let deadlines = snapshot.todayDeadlines50 {
                    Section("今日中に終える") {
                        if deadlines.items.isEmpty { Text("今日が期限のタスクはありません").foregroundStyle(.secondary) }
                        ForEach(deadlines.items) { task in
                            completableTaskRow(task)
                        }
                    }
                    if !deadlines.overdueItems.isEmpty {
                        Section {
                            DisclosureGroup(isExpanded: $showOverdue) {
                                ForEach(deadlines.overdueItems) { completableTaskRow($0) }
                            } label: {
                                Label("期限超過 \(deadlines.overdueItems.count)件", systemImage: "clock")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            if loading || working { ProgressView(working ? "保存中" : "読み込み中") }
            if let loadError {
                Section {
                    Text(loadError).foregroundStyle(.secondary)
                    Button("再読み込み", systemImage: "arrow.clockwise") { Task { await refresh() } }
                }
            }
            if let actionError { Section { Text(actionError).foregroundStyle(.red) } }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.custom(24))
    }

    private var scheduleSection: some View {
        let todayIDs = Set(todayTasks.map(\.id))
        return Section("今日の時間割") {
            ForEach(schedule) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ImportantTaskTitle(title: item.calendarDisplayTitle, important: item.calendarImportant)
                            .font(.subheadline)
                        if HomeData.taskScheduleID(for: item).map(todayIDs.contains) == true {
                            Text("今日進める").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                        }
                    }
                }
            }
            if scheduleUnavailable {
                Text("取得できなかった予定があります").font(.footnote).foregroundStyle(.secondary)
            } else if schedule.isEmpty {
                Text("予定はありません").foregroundStyle(.secondary)
            }
            Button("カレンダーを開く", systemImage: "calendar", action: openCalendar)
        }
    }

    private func complete(_ task: HomeData.Task) {
        guard !working else { return }
        working = true
        actionError = nil
        Task {
            defer { working = false }
            do {
                let current: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(task.id)")
                guard current.id == task.id, current.completed || current.workRevision != nil else {
                    throw ServerTasks.Failure.invalidResponse
                }
                if !current.completed { try await taskChanges.complete(current) }
            } catch {
                actionError = error.localizedDescription
            }
            await refreshSnapshot()
            await refreshTodayTasks()
            await refreshSchedule()
        }
    }

    private func todayTaskRow(_ task: HomeData.Task, items: [ScheduleItem]) -> some View {
        let time = HomeData.scheduleLabel(for: items)
        return HStack(spacing: 10) {
            HomeTaskCompletion(task: task, disabled: working) { complete(task) }
            Button { taskDetails = .init(id: task.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    ImportantTaskTitle(title: task.title, important: task.important == true)
                    if let time {
                        Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else if taskScheduleConfirmed {
                        Text("時間未設定").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("native-home-task-\(task.id)")
            if time == nil, taskScheduleConfirmed {
                Button("時間を確保", systemImage: "calendar.badge.plus") {
                    timePlacement = .init(taskId: task.id, summary: task.title, deadlineDate: task.dueDay)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("時間を確保")
            }
        }
    }

    private func completableTaskRow(_ task: HomeData.Task) -> some View {
        HStack {
            HomeTaskCompletion(task: task, disabled: working) { complete(task) }
            taskRow(task)
        }
    }

    private func taskRow(_ task: HomeData.Task) -> some View {
        Button { taskDetails = .init(id: task.id) } label: {
            HStack {
                ImportantTaskTitle(title: task.title, important: task.important == true).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if task.important == true {
                    Text("重要").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                Spacer(minLength: 6)
                Text(task.dueClock ?? task.dueDay ?? "時刻なし")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-home-task-\(task.id)")
    }

    private var inboxSheet: some View {
        NavigationStack {
            List {
                if let inbox {
                    if inbox.items.isEmpty { Text("通知はありません").foregroundStyle(.secondary) }
                    ForEach(inbox.items) { notice in
                        if let id = notice.taskId, id > 0 {
                            Button {
                                showInbox = false
                                openTask(id)
                            } label: { noticeRow(notice) }
                            .buttonStyle(.plain)
                        } else {
                            noticeRow(notice)
                        }
                    }
                }
                if inboxLoading { ProgressView("通知を取得中") }
                if let inboxError {
                    Text(inboxError).foregroundStyle(.secondary)
                    Button("再読み込み") { Task { await refreshInbox() } }
                }
            }
            .navigationTitle("通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { showInbox = false } }
            }
            .refreshable { await refreshInbox() }
            .task { await refreshInbox() }
        }
    }

    private func noticeRow(_ notice: HomeData.Inbox.Notice) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(notice.title, systemImage: notice.read ? "bell" : "bell.badge")
                .foregroundStyle(.primary)
            if let message = notice.message, !message.isEmpty {
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func refresh() async {
        async let notices: Void = refreshInbox()
        async let agenda: Void = refreshSchedule()
        async let today: Void = refreshTodayTasks()
        await refreshSnapshot()
        _ = await (notices, agenda, today)
    }

    private func refreshTodayTasks() async {
        struct Feed: Decodable {
            let todayItems: [HomeData.Task]
            let todayComplete: Bool?
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_NATIVE_HOME_FIXTURE"] == "1" { return }
        #endif
        let request = UUID()
        todayTasksRequest = request
        do {
            let feed: Feed = try await ServerTasks.send(path: "/api/task-attention/state")
            try Task.checkCancellation()
            guard todayTasksRequest == request else { return }
            todayTasks = feed.todayItems
            let widgetTasks = todayTasks.filter { $0.stateLabel != "完了" }.prefix(6).map {
                CalendarWidgetCache.Work(id: $0.id, title: $0.title)
            }
            if feed.todayComplete != false, CalendarWidgetCache.saveTasks(widgetTasks, now: .now) {
                WidgetCenter.shared.reloadTimelines(ofKind: CalendarWidgetCache.tasksKind)
            }
            todayTasksError = nil
        } catch {
            if !Task.isCancelled, todayTasksRequest == request {
                todayTasksError = "今日進めるタスクを取得できませんでした。"
            }
        }
    }

    private func refreshSchedule() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_NATIVE_HOME_FIXTURE"] == "1" { return }
        #endif
        guard let interval = JapanTime.calendar.dateInterval(of: .day, for: .now) else { return }
        if scheduleDay != interval.start {
            scheduleDay = interval.start
            taskScheduleConfirmed = false
            googleSchedule = []
            plannerSchedule = []
            localSchedule = []
        }
        let request = UUID()
        scheduleRequest = request
        let end = JapanTime.calendar.date(byAdding: .day, value: 1, to: interval.end) ?? interval.end
        let widgetRange = DateInterval(start: interval.start, end: end)
        async let google: [ScheduleItem]? = {
            do { return try await CalendarConnection.fetchAll(in: widgetRange) }
            catch CalendarConnection.Failure.googleReconnect { return [] }
            catch { return nil }
        }()
        async let planner = try? TaskPlanning.plannerEvents(in: widgetRange)
        async let local = try? TaskPlanning.events(in: widgetRange)
        let (events, frames, feed) = await (google, planner, local)
        guard !Task.isCancelled, scheduleRequest == request else { return }
        if let events { googleSchedule = events }
        if let frames { plannerSchedule = frames }
        if let feed { localSchedule = feed.items.compactMap(\.item) }
        scheduleUnavailable = events == nil || frames == nil || feed == nil
        taskScheduleConfirmed = frames != nil && feed != nil
        if CalendarWidgetCache.update(widgetRange, fixed: frames, google: events,
                                      work: feed?.calendarItems(in: widgetRange)) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSchedule.kind)
            WidgetCenter.shared.reloadTimelines(ofKind: CalendarWidgetCache.nextKind)
        }
    }

    private func refreshSnapshot() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_NATIVE_HOME_FIXTURE"] == "1" {
            let example = HomeData.Task(taskId: 42, title: "ネイティブの確認タスク", dueDay: nil, dueClock: "18:00",
                                        stateLabel: "未着手", signature: nil, reasons: nil)
            snapshot = .init(tasks: [], queueCount: 2, timer: nil, timerEditable: false,
                             todayDeadlines50: .init(items: [example], overdueItems: []))
            return
        }
        #endif
        do {
            let data = try await HomeData.snapshot()
            try Task.checkCancellation()
            snapshot = data
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    private func refreshInbox() async {
        guard !inboxLoading else { return }
        inboxLoading = true
        defer { inboxLoading = false }
        #if DEBUG
        if ProcessInfo.processInfo.environment["LIFECORE_NATIVE_HOME_FIXTURE"] == "1" {
            inbox = .init(items: [.init(id: "fixture", title: "ネイティブの確認通知", message: nil,
                                        read: false, taskId: nil)], unread: 1)
            return
        }
        #endif
        do {
            let data = try await HomeData.inbox()
            try Task.checkCancellation()
            inbox = data
            inboxError = nil
        } catch {
            if !Task.isCancelled { inboxError = error.localizedDescription }
        }
    }

    private func start(_ task: HomeData.Task) {
        let key = "start:\(task.id):\(task.signature ?? "")"
        perform(key: key) { try await HomeData.start(task, requestID: $0) }
    }

    private func updateTimer(_ timer: HomeData.Timer, _ action: HomeData.WorkAction) {
        let key = "\(timer.id):\(timer.revision):\(action.rawValue)"
        perform(key: key) { try await HomeData.change(timer, action: action, requestID: $0) }
    }

    private func perform(key: String, _ operation: @escaping (UUID) async throws -> HomeData.Timer) {
        guard !working else { return }
        working = true
        actionError = nil
        let requestID = requestIDs[key] ?? UUID()
        requestIDs[key] = requestID
        Task {
            defer { working = false }
            do {
                let timer = try await operation(requestID)
                requestIDs.removeValue(forKey: key)
                // Show the accepted result even if refreshing unrelated data fails.
                if let current = snapshot {
                    snapshot = .init(tasks: current.tasks, queueCount: current.queueCount,
                                     timer: timer.status == "finished" ? nil : timer,
                                     timerEditable: true, todayDeadlines50: current.todayDeadlines50)
                }
            } catch {
                actionError = error.localizedDescription
            }
            await refreshSnapshot()
        }
    }
}

private struct HomeTaskCompletion: View {
    let task: HomeData.Task
    let disabled: Bool
    let complete: () -> Void
    @State private var confirming = false

    var body: some View {
        Button { confirming = true } label: {
            Image(systemName: "square")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("完了にする")
        .accessibilityIdentifier("native-home-complete-\(task.id)")
        .disabled(disabled)
        .popover(isPresented: $confirming, attachmentAnchor: .rect(.bounds)) {
            VStack(alignment: .leading, spacing: 12) {
                Text("タスクを完了しますか？").font(.headline)
                ImportantTaskTitle(title: task.title, important: task.important == true)
                    .fixedSize(horizontal: false, vertical: true)
                Button("完了にする") {
                    confirming = false
                    complete()
                }
                .buttonStyle(.borderedProminent)
                .disabled(disabled)
                .accessibilityIdentifier("native-home-confirm-completion")
                Button("キャンセル") { confirming = false }
            }
            .padding(16)
            .frame(idealWidth: 240, maxWidth: 280, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }
}
