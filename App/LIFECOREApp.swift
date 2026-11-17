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

    @State private var service: LIFECOREService = .main
    @State private var visitedServices: Set<LIFECOREService> = [.main]
    @State private var destinations: [LIFECOREService: LIFECOREWebDestination] = [:]
    @State private var tab: Tab = .web
    @State private var visitedTabs: Set<Tab> = [.web]
    @State private var taskPath = NavigationPath()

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

                ZStack {
                    ForEach(LIFECOREService.allCases, id: \.self) { entry in
                        if entry == service || visitedServices.contains(entry) {
                            serviceContent(entry)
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
            VStack(spacing: 0) {
                Picker("LIFECORE内の画面を切り替える", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { section in
                        Text(section.title).tag(section)
                    }
                }
                .accessibilityIdentifier("lifecore-section-picker")
                .modifier(TopPickerStyle(maxWidth: 360))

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
        } else {
            webScreen(entry)
        }
    }

    private func webScreen(_ entry: LIFECOREService) -> some View {
        LIFECOREWebScreen(service: entry, destination: destinations[entry],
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
        service = .main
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
