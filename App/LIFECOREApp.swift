import SwiftUI

@main
@MainActor
struct LIFECOREApp: App {
    @UIApplicationDelegateAdaptor(NotificationRouter.self) private var delegate
    @StateObject private var model = AppModel.shared
    @ObservedObject private var inbox = NotificationRouter.sharedRoute
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab: CaseIterable, Hashable {
        case web, today, tasks

        var title: String {
            switch self {
            case .web: return "今の行動"
            case .today: return "カレンダー"
            case .tasks: return "タスク"
            }
        }
    }

    @State private var tab: Tab = .web
    @State private var visitedTabs: Set<Tab> = [.web]
    @State private var taskPath = NavigationPath()

    init() {
        LIFECOREShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                Picker("画面を切り替える", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("lifecore-section-picker")
                .frame(maxWidth: 460)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }

                ZStack {
                    ForEach(Tab.allCases, id: \.self) { section in
                        if section == tab || visitedTabs.contains(section) {
                            content(for: section)
                                .opacity(section == tab ? 1 : 0)
                                .allowsHitTesting(section == tab)
                                .accessibilityHidden(section != tab)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onChange(of: tab) { _, current in
                visitedTabs.insert(current)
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
    private func content(for section: Tab) -> some View {
        switch section {
        case .web:
            LIFECOREWebScreen(openSection: openSection)
        case .today:
            NavigationStack {
                TodayScreen(model: model)
            }
        case .tasks:
            NavigationStack(path: $taskPath) {
                TaskList(model: model)
                    .navigationDestination(for: UUID.self) { id in
                        TaskDetail(model: model, id: id)
                    }
            }
        }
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
        switch route {
        case .today:
            tab = .today
        case .task(let id):
            tab = .tasks
            taskPath = NavigationPath()
            taskPath.append(id)
        }
    }
}

