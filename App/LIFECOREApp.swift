import SwiftUI

@main
@MainActor
struct LIFECOREApp: App {
    @UIApplicationDelegateAdaptor(NotificationRouter.self) private var delegate
    @StateObject private var model = AppModel.shared
    @ObservedObject private var inbox = NotificationRouter.sharedRoute
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab: CaseIterable, Hashable {
        case home, today, tasks, board

        var title: String {
            switch self {
            case .home: return "今の行動"
            case .today: return "カレンダー"
            case .tasks: return "一覧"
            case .board: return "ボード"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house"
            case .today: return "calendar"
            case .tasks: return "checklist"
            case .board: return "rectangle.grid.1x2"
            }
        }
    }

    @State private var service: LIFECOREService = .main
    @State private var visitedServices: Set<LIFECOREService> = [.main]
    @State private var destinations: [LIFECOREService: LIFECOREWebDestination] = [:]
    @State private var tab: Tab = .home
    @State private var visitedTabs: Set<Tab> = [.home]
    @State private var taskPath = NavigationPath()
    @State private var showSchedule = false
    @State private var showSidebar = true
    @State private var showMenu = false
    @State private var showFocusTimer = false
    @State private var finishingFocus = false
    @State private var finishFocusError: String?
    @State private var finishRequestID = UUID()
    @State private var showNotificationSettings = false
    @State private var openNotificationSettingsAfterMenu = false
    @State private var availableWidth: CGFloat = 0
    private enum UtilityPage {
        case goals, notes, gantt, projects
    }

    @State private var utilityPage: UtilityPage?
    @State private var mainWeb: LIFECOREWebDestination?
    @State private var mainWebPage: MainWebPage?
    @State private var unreadMessagePeople: Int?
    @State private var requestedTask: ServerTask?
    @State private var requestedNewTask = false
    @State private var calendarRequest: CalendarOpenRequest?
    @State private var loadingTaskID: Int?
    @AppStorage("serverFocusTaskID") private var focusTaskID = 0
    @AppStorage("serverFocusEnd") private var focusReference = 0.0
    @AppStorage("serverFocusTitle") private var focusTitle = ""

    init() {
        LIFECOREShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                if service == .main {
                    HStack(spacing: 0) {
                        Button {
                            if canShowSidebar { showSidebar.toggle() }
                            else { showMenu = true }
                        } label: {
                            Label("メニュー", systemImage: "sidebar.left").labelStyle(.iconOnly)
                                .frame(width: 44, height: 44)
                        }
                        .padding(.leading, 4)
                        if mainWeb != nil || utilityPage != nil {
                            Button { mainWeb = nil; utilityPage = nil } label: {
                                Label("戻る", systemImage: "chevron.left")
                            }
                            .accessibilityIdentifier("main-web-back")
                            Spacer()
                            Text(utilityPage == .goals ? "目標リスト" : utilityPage == .notes ? "即時メモ" : utilityPage == .gantt ? "ガントチャート" : utilityPage == .projects ? "プロジェクト" : mainWebPage?.title ?? "LIFECORE Web版").font(.headline).lineLimit(1)
                            Spacer()
                        } else {
                            Spacer()
                        }
                        Button { openWebPage(.messages) } label: {
                            Image(systemName: "bubble.left")
                                .frame(width: 44, height: 44)
                                .overlay(alignment: .topTrailing) {
                                    if let unreadMessagePeople, unreadMessagePeople > 0 {
                                        MessageUnreadBadge(count: unreadMessagePeople)
                                            .padding(.top, 2)
                                    }
                                }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(unreadMessagePeople.map { "メッセージ、未読の相手 \($0)件" } ?? "メッセージ")
                        Button { openChecks() } label: {
                            Image(systemName: "checkmark.circle")
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("チェック一覧")
                        .padding(.trailing, 6)
                    }
                    .background(.bar)
                }

                ZStack {
                    ForEach(LIFECOREService.allCases, id: \.self) { entry in
                        if entry == service || visitedServices.contains(entry) {
                            serviceContent(entry)
                                .zIndex(entry == service ? 1 : 0)
                                .opacity(entry == service ? 1 : 0)
                                .allowsHitTesting(entry == service)
                                .accessibilityHidden(entry != service)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if activeSharedTimer != nil || (focusTaskID > 0 && focusReference > 0) {
                    Button { showFocusTimer = true } label: {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            FocusDial(elapsed: detailFocusElapsed(at: context.date))
                                .frame(width: 62, height: 62)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("作業タイマーを開く")
                }
                HStack {
                    dockButton("LIFECORE", icon: "house.fill", selected: service == .main && tab == .home && mainWeb == nil && utilityPage == nil) {
                        service = .main
                        mainWeb = nil
                        utilityPage = nil
                        tab = .home
                    }
                    dockButton("タスク", icon: "checklist", selected: service == .main && tab == .tasks && mainWeb == nil && utilityPage == nil) {
                        service = .main
                        openSection(.tasks)
                    }
                    dockButton("カレンダー", icon: "calendar", selected: service == .main && tab == .today && mainWeb == nil && utilityPage == nil) {
                        service = .main
                        openSection(.calendar)
                    }
                    dockButton("動画", icon: "play.rectangle.fill", selected: service == .business && destinations[.business]?.url == LIFECOREService.businessWork) {
                        service = .business
                        destinations[.business] = LIFECOREWebDestination(url: LIFECOREService.businessWork)
                    }
                    dockButton("Business", icon: "briefcase.fill", selected: service == .business && destinations[.business]?.url != LIFECOREService.businessWork) {
                        destinations[.business] = LIFECOREWebDestination(url: LIFECOREService.business.home)
                        service = .business
                    }
                    dockButton("Study", icon: "book.fill", selected: service == .study) { service = .study }
                    dockButton("Health", icon: "heart.fill", selected: service == .helth) { service = .helth }
                }
                .background(.bar)
            }
            .onChange(of: service) { _, current in
                visitedServices.insert(current)
            }
            .onChange(of: tab) { _, current in
                visitedTabs.insert(current)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
            .sheet(isPresented: $showSchedule) {
                NavigationStack {
                    TodayScreen(model: model)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("閉じる") { showSchedule = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showFocusTimer) { focusTimerSheet }
            .sheet(isPresented: $showMenu, onDismiss: {
                guard openNotificationSettingsAfterMenu else { return }
                openNotificationSettingsAfterMenu = false
                showNotificationSettings = true
            }) {
                NavigationStack {
                    appMenu
                        .navigationTitle("メニュー")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("閉じる") { showMenu = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showNotificationSettings) { NativePushSettings() }
            .tint(.blue)
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(\.timeZone, JapanTime.zone)
            .onOpenURL { url in
                if let route = AppRoute(url: url) { open(route) }
            }
            .onChange(of: inbox.route, initial: true) { _, route in
                guard let route else { return }
                open(route)
                inbox.route = nil
            }
            .onChange(of: inbox.notificationID, initial: true) { _, identifier in
                guard identifier != nil else { return }
                service = .main
                mainWeb = nil
                utilityPage = nil
                tab = .home
            }
            .onChange(of: inbox.alarmTaskKey, initial: true) { _, key in
                guard let key else { return }
                inbox.alarmTaskKey = nil
                if key.hasPrefix("server-"), let id = Int(key.dropFirst(7)) {
                    openServerTask(id)
                } else if key.hasPrefix("device-"), let id = UUID(uuidString: String(key.dropFirst(7))) {
                    open(.task(id))
                }
            }
            .task(id: scenePhase == .active && service == .main) {
                guard scenePhase == .active, service == .main else { return }
                while !Task.isCancelled {
                    await refreshMessageUnread()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .task(id: mainWeb?.id) {
                if scenePhase == .active, service == .main { await refreshMessageUnread() }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await NativePush.shared.refreshRegistration()
                model.refreshCaptures()
                model.reconcileReminders()
                model.syncWatch()
                model.syncFocusActivity()
                if model.connected { await model.refreshCalendar() }
                await ServerImportantNotifications.reconcile()
            }
            .task(id: scenePhase == .active && model.connected) {
                guard scenePhase == .active, model.connected else { return }
                var first = true
                while !Task.isCancelled {
                    await CalendarAlarmSync.shared.refresh(force: first)
                    first = false
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            .alert("LIFECORE", isPresented: Binding(
                get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.alert ?? "")
            }
        }
    }

    @ViewBuilder
    private func serviceContent(_ entry: LIFECOREService) -> some View {
        if entry == .main {
            HStack(spacing: 0) {
                if canShowSidebar && showSidebar {
                    appMenu.frame(width: 216)
                    Divider()
                }
                ZStack {
                    ForEach(Tab.allCases, id: \.self) { section in
                        if section == tab || visitedTabs.contains(section) {
                            content(for: section)
                                .zIndex(section == tab && mainWeb == nil && utilityPage == nil ? 1 : 0)
                                .opacity(section == tab && mainWeb == nil && utilityPage == nil ? 1 : 0)
                                .allowsHitTesting(section == tab && mainWeb == nil && utilityPage == nil)
                                .accessibilityHidden(section != tab || mainWeb != nil || utilityPage != nil)
                        }
                    }
                    if let utilityPage {
                        Group {
                            switch utilityPage {
                            case .goals: GoalReportsScreen()
                            case .notes: QuickNotesScreen()
                            case .gantt: NavigationStack { NativeGanttScreen() }
                            case .projects: NavigationStack {
                                NativeProjectsScreen {
                                    self.utilityPage = nil
                                    service = .business
                                }
                            }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .systemBackground))
                        .zIndex(2)
                    } else if let mainWeb {
                        LIFECOREWebScreen(service: .main, destination: mainWeb, isVisible: service == .main,
                                          openService: openService, openSection: openSection)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(uiColor: .systemBackground))
                            .zIndex(2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            webScreen(entry)
        }
    }

    private var canShowSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && availableWidth >= 760
    }

    private var focusTimerSheet: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Text(activeSharedTimer?.taskTitle ?? (focusTitle.isEmpty ? "作業中のタスク" : focusTitle))
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    FocusDial(elapsed: detailFocusElapsed(at: context.date))
                        .frame(maxWidth: 240, maxHeight: 240)
                }
                Button("計測を終了", systemImage: "stop.fill") {
                    Task { await finishFocus() }
                }
                .disabled(finishingFocus)
                .buttonStyle(.borderedProminent)
                if let finishFocusError {
                    Text(finishFocusError).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .navigationTitle("作業タイマー")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { showFocusTimer = false }
                }
            }
        }
    }

    private var activeSharedTimer: HomeData.Timer? {
        model.sharedTimer.flatMap { ["running", "paused", "break"].contains($0.status) ? $0 : nil }
    }

    private func finishFocus() async {
        guard !finishingFocus else { return }
        finishingFocus = true
        finishFocusError = nil
        defer { finishingFocus = false }
        if let timer = activeSharedTimer {
            do {
                let saved = try await HomeData.change(timer, action: .finish, requestID: finishRequestID)
                model.updateWatchFocus(saved)
                NotificationCenter.default.post(name: .init("LIFECOREFocusTimerChanged"), object: nil)
            } catch {
                finishFocusError = error.localizedDescription
                return
            }
        } else {
            focusTaskID = 0
            focusReference = 0
            model.publishDetailFocus()
        }
        finishRequestID = UUID()
        showFocusTimer = false
    }

    private func detailFocusElapsed(at date: Date) -> Int {
        if let timer = activeSharedTimer {
            let extra = timer.status == "running" ? max(0, Int(date.timeIntervalSince(model.sharedTimerObservedAt))) : 0
            return max(0, timer.workSeconds) + extra
        }
        let start = Date(timeIntervalSince1970: focusReference - 1500)
        return max(0, Int(date.timeIntervalSince(start)))
    }

    private func openUtility(_ page: UtilityPage) {
        mainWeb = nil
        utilityPage = page
        showMenu = false
    }

    private var appMenu: some View {
        MainAppMenu(items: [
            .init(title: "タスクを追加", icon: "plus.circle", selected: false, action: openTaskCreation),
            .init(title: "目標リスト", icon: "target", selected: utilityPage == .goals) { openUtility(.goals) },
            .init(title: "プロジェクト", icon: "folder", selected: utilityPage == .projects) { openUtility(.projects) },
            .init(title: "即時メモ", icon: "note.text", selected: utilityPage == .notes) { openUtility(.notes) }
        ] + Tab.allCases.map { section in
            .init(title: section.title, icon: section.icon, selected: section == tab && mainWeb == nil && utilityPage == nil) {
                showMenu = false
                mainWeb = nil
                utilityPage = nil
                tab = section
            }
        } + [
            .init(title: "通知設定", icon: "bell.badge", selected: false) {
                if showMenu {
                    openNotificationSettingsAfterMenu = true
                    showMenu = false
                } else {
                    showNotificationSettings = true
                }
            }
        ], selectedWeb: mainWeb == nil ? nil : mainWebPage, unreadMessagePeople: unreadMessagePeople, openWeb: openWebPage)
    }

    private func webScreen(_ entry: LIFECOREService) -> some View {
        LIFECOREWebScreen(service: entry, destination: destinations[entry],
                          isVisible: entry == service,
                          openService: openService, openSection: openSection)
    }

    private func openService(_ entry: LIFECOREService, url: URL) {
        utilityPage = nil
        if entry == .main {
            mainWebPage = nil
            mainWeb = LIFECOREWebDestination(url: url)
            service = .main
            return
        }
        mainWeb = nil
        utilityPage = nil
        destinations[entry] = LIFECOREWebDestination(url: url)
        service = entry
    }

    private func refreshMessageUnread() async {
        struct Unread: Decodable { let peopleCount: Int }
        if let unread: Unread = try? await ServerTasks.send(path: "/api/messages/unread"), !Task.isCancelled {
            unreadMessagePeople = unread.peopleCount
        }
    }

    private func openChecks() {
        openWebPage(.messages)
        var address = URLComponents(url: MainWebPage.messages.url, resolvingAgainstBaseURL: false)!
        address.queryItems = [URLQueryItem(name: "lifecore_open", value: "checks")]
        if let url = address.url { mainWeb = LIFECOREWebDestination(url: url) }
    }

    private func openWebPage(_ page: MainWebPage) {
        if page == .gantt {
            openUtility(.gantt)
            return
        }
        showMenu = false
        utilityPage = nil
        mainWebPage = page
        mainWeb = LIFECOREWebDestination(url: page.url)
    }

    @ViewBuilder
    private func content(for section: Tab) -> some View {
        switch section {
        case .home:
            NavigationStack {
                NativeHome(active: service == .main && mainWeb == nil && utilityPage == nil && tab == .home,
                           openTask: openServerTask, openTasks: { openSection(.tasks) },
                           openCalendar: { openSection(.calendar) }, addTask: openTaskCreation, openWeb: openWebPage)
            }
        case .today:
            DayCalendar(model: model, active: service == .main && mainWeb == nil && utilityPage == nil && tab == .today,
                        openRequest: $calendarRequest)
        case .board:
            NavigationStack {
                NativeTaskBoard(active: service == .main && mainWeb == nil && utilityPage == nil && tab == .board) {
                    openWebPage(.taskManagement)
                }
            }
        case .tasks:
            NavigationStack(path: $taskPath) {
                TaskList(model: model, active: service == .main && mainWeb == nil && utilityPage == nil && tab == .tasks,
                         requestedTask: $requestedTask, requestedNewTask: $requestedNewTask) {
                    openWebPage(.taskManagement)
                }
                    .navigationDestination(for: UUID.self) { id in
                        TaskDetail(model: model, id: id)
                    }
            }
        }
    }

    private func openTaskCreation() {
        showMenu = false
        openSection(.tasks)
        requestedNewTask = true
    }

    private func openServerTask(_ id: Int) {
        guard loadingTaskID == nil else { return }
        loadingTaskID = id
        Task {
            defer { loadingTaskID = nil }
            do {
                let task: ServerTask = try await ServerTasks.send(path: "/api/tasks/\(id)")
                guard task.id == id else { throw ServerTasks.Failure.invalidResponse }
                service = .main
                openSection(.tasks)
                requestedTask = task
            } catch {
                model.alert = error.localizedDescription
            }
        }
    }

    private func dockButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func openSection(_ section: LIFECORESection) {
        mainWeb = nil
        utilityPage = nil
        switch section {
        case .tasks:
            taskPath = NavigationPath()
            tab = .tasks
        case .calendar:
            tab = .today
        }
    }

    private func open(_ route: AppRoute) {
        mainWeb = nil
        utilityPage = nil
        service = .main
        switch route {
        case .today:
            tab = .today
            showSchedule = true
        case .calendar:
            showSchedule = false
            tab = .today
            calendarRequest = .init(target: .today)
        case .addEvent:
            showSchedule = false
            tab = .today
            calendarRequest = .init(target: .newEvent)
        case .addTask:
            showSchedule = false
            openTaskCreation()
        case .calendarEvent(let id, let day):
            guard let date = JapanTime.day(day) else { return }
            showSchedule = false
            tab = .today
            calendarRequest = .init(target: .event(id, date))
        case .task(let id):
            tab = .tasks
            taskPath = NavigationPath()
            taskPath.append(id)
        case .serverTask(let id):
            openServerTask(id)
        }
    }
}



private struct QuickNotesScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var notes: [QuickNote] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("何をメモしますか？", text: $draft, axis: .vertical)
                        .lineLimit(3...8)
                    Button("保存", systemImage: "checkmark", action: save)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let error { Text(error).foregroundStyle(.secondary) }
                Section("保存したメモ") {
                    if notes.isEmpty && error == nil {
                        Text("まだメモはありません").foregroundStyle(.secondary)
                    }
                    ForEach(notes) { note in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.text).textSelection(.enabled)
                            Text(note.createdAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("即時メモ")
            .task(id: scenePhase) {
                if scenePhase == .active { reload() }
            }
            .refreshable { reload() }
        }
    }

    private func save() {
        do {
            try QuickNote.save(draft)
            draft = ""
            reload()
        } catch {
            self.error = "メモを保存できませんでした。"
        }
    }

    private func reload() {
        do {
            notes = try QuickNote.all()
            error = nil
        } catch {
            self.error = "保存したメモを読み込めませんでした。"
        }
    }
}
