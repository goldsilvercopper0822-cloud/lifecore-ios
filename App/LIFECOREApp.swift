import SwiftUI

@main
@MainActor
struct LIFECOREApp: App {
    @UIApplicationDelegateAdaptor(NotificationRouter.self) private var delegate
    @StateObject private var model = AppModel.shared
    @ObservedObject private var inbox = NotificationRouter.sharedRoute
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab: Hashable { case web, today, tasks }

    @State private var tab: Tab = .web
    @State private var taskPath = NavigationPath()

    init() {
        LIFECOREShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                LIFECOREWebScreen(openSection: openSection)
                    .tabItem { Label("今の行動", systemImage: "house") }
                    .tag(Tab.web)
                NavigationStack {
                    TodayScreen(model: model)
                }
                .tabItem { Label("カレンダー", systemImage: "calendar") }
                .tag(Tab.today)
                NavigationStack(path: $taskPath) {
                    TaskList(model: model)
                        .navigationDestination(for: UUID.self) { id in
                            TaskDetail(model: model, id: id)
                        }
                }
                .tabItem { Label("タスク", systemImage: "checklist") }
                .tag(Tab.tasks)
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

