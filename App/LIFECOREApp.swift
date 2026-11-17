import SwiftUI

@main
@MainActor
struct LIFECOREApp: App {
    @UIApplicationDelegateAdaptor(NotificationRouter.self) private var delegate
    @StateObject private var model = AppModel.shared
    @ObservedObject private var inbox = NotificationRouter.sharedRoute
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab: CaseIterable, Hashable {
        case web, today, tasks, board

        var title: String {
            switch self {
            case .web: return "今の行動"
            case .today: return "カレンダー"
            case .tasks: return "一覧"
            case .board: return "ボード"
            }
        }
    }

    @State private var service: LIFECOREService = .main
    @State private var visitedServices: Set<LIFECOREService> = [.main]
    @State private var destinations: [LIFECOREService: LIFECOREWebDestination] = [:]
    @State private var tab: Tab = .web
    @State private var visitedTabs: Set<Tab> = [.web]
    @State private var taskPath = NavigationPath()
    @State private var showSchedule = false

    init() {
        LIFECOREShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                Picker("LIFECOREアプリを切り替える", selection: $service) {
                    ForEach(LIFECOREService.allCases, id: \.self) { entry in
                        Text(entry.rawValue).tag(entry)
                    }
                }
                .accessibilityIdentifier("lifecore-service-picker")
                .modifier(TopPickerStyle(maxWidth: 460))

                if service == .main {
                    Picker("LIFECORE内の画面を切り替える", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .accessibilityIdentifier("lifecore-section-picker")
                    .modifier(TopPickerStyle(maxWidth: 360))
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
            }
            .onChange(of: service) { _, current in
                visitedServices.insert(current)
            }
            .onChange(of: tab) { _, current in
                visitedTabs.insert(current)
            }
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
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                model.refreshCaptures()
                model.reconcileReminders()
                model.syncWatch()
                model.syncFocusActivity()
                if model.connected { await model.refreshCalendar() }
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
            ZStack {
                ForEach(Tab.allCases, id: \.self) { section in
                    if section == tab || visitedTabs.contains(section) {
                        content(for: section)
                            .zIndex(section == tab ? 1 : 0)
                            .opacity(section == tab ? 1 : 0)
                            .allowsHitTesting(section == tab)
                            .accessibilityHidden(section != tab)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            webScreen(entry)
        }
    }

    private func webScreen(_ entry: LIFECOREService) -> some View {
        LIFECOREWebScreen(service: entry, destination: destinations[entry],
                          isVisible: entry == service && (entry != .main || tab == .web),
                          openService: openService, openSection: openSection)
    }

    private func openService(_ entry: LIFECOREService, url: URL) {
        destinations[entry] = LIFECOREWebDestination(url: url)
        service = entry
        if entry == .main { tab = .web }
    }

    @ViewBuilder
    private func content(for section: Tab) -> some View {
        switch section {
        case .web:
            webScreen(.main)
        case .today:
            if UIDevice.current.userInterfaceIdiom == .phone {
                DayCalendar(model: model, active: service == .main && tab == .today)
            } else {
                tabletCalendar
            }
        case .board:
            if UIDevice.current.userInterfaceIdiom == .phone {
                NavigationStack {
                    NativeTaskBoard(active: service == .main && tab == .board)
                }
            } else {
                taskPanel(.board)
            }
        case .tasks:
            NavigationStack(path: $taskPath) {
                TaskList(model: model, active: service == .main && tab == .tasks)
                    .navigationDestination(for: UUID.self) { id in
                        TaskDetail(model: model, id: id)
                    }
            }
        }
    }

    private var tabletCalendar: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("今日の予定", systemImage: "list.bullet") { showSchedule = true }
                    .labelStyle(.titleAndIcon)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(.bar)
            taskPanel(.calendar)
        }
    }

    private func taskPanel(_ panel: LIFECOREPanel) -> some View {
        LIFECOREWebScreen(service: .main, destination: nil, panel: panel,
                          isVisible: service == .main && tab == (panel == .calendar ? .today : .board),
                          openService: openService, openSection: openSection)
    }

    private func openSection(_ section: LIFECORESection) {
        switch section {
        case .tasks:
            taskPath = NavigationPath()
            tab = .tasks
        case .calendar:
            tab = .today
        }
    }

    private func open(_ route: AppRoute) {
        service = .main
        switch route {
        case .today:
            tab = .today
            showSchedule = true
        case .task(let id):
            tab = .tasks
            taskPath = NavigationPath()
            taskPath.append(id)
        }
    }
}



private struct TopPickerStyle: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .pickerStyle(.segmented)
            .frame(maxWidth: maxWidth)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
    }
}
