import SwiftUI

enum MainWebPage: String, CaseIterable {
    case input, review, people, messages, reports, settings, taskManagement, gantt, home

    var title: String {
        switch self {
        case .input: return "入力する"
        case .review: return "原文と候補"
        case .people: return "人物メモ・記憶"
        case .messages: return "メッセージ"
        case .reports: return "作業レポート"
        case .settings: return "設定・入力元"
        case .taskManagement: return "タスク管理"
        case .gantt: return "ガントチャート"
        case .home: return "LIFECORE Web版"
        }
    }

    var icon: String {
        switch self {
        case .input: return "square.and.pencil"
        case .review: return "tray"
        case .people: return "person.2"
        case .messages: return "bubble.left"
        case .reports: return "chart.bar"
        case .settings: return "gearshape"
        case .taskManagement: return "list.bullet.rectangle"
        case .gantt: return "chart.bar.xaxis"
        case .home: return "safari"
        }
    }

    var url: URL {
        switch self {
        case .messages: return LIFECOREWebAddress.home.appendingPathComponent("messages")
        case .taskManagement: return LIFECOREWebAddress.tasks
        case .gantt:
            var address = URLComponents(url: LIFECOREWebAddress.tasks, resolvingAgainstBaseURL: false)!
            address.queryItems = (address.queryItems ?? []) + [URLQueryItem(name: "lifecore_view", value: "gantt")]
            return address.url!
        case .home: return LIFECOREWebAddress.home
        default:
            var address = URLComponents(url: LIFECOREWebAddress.tasks, resolvingAgainstBaseURL: false)!
            address.fragment = self == .review ? "now-action/review" : rawValue
            return address.url!
        }
    }
}

struct MainAppMenu: View {
    struct Item: Identifiable {
        let title: String
        let icon: String
        let selected: Bool
        let action: () -> Void
        var id: String { title }
    }

    let items: [Item]
    let selectedWeb: MainWebPage?
    let unreadMessagePeople: Int?
    let openWeb: (MainWebPage) -> Void

    var body: some View {
        List {
            Section("LIFECORE") {
                ForEach(items) { item in
                    Button(action: item.action) {
                        Label(item.title, systemImage: item.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(item.selected ? Color.accentColor : Color.primary)
                    .listRowBackground(item.selected ? Color.accentColor.opacity(0.12) : nil)
                    .accessibilityAddTraits(item.selected ? .isSelected : [])
                }
            }
            Section("Web版の機能") {
                ForEach(MainWebPage.allCases, id: \.self) { page in
                    Button { openWeb(page) } label: {
                        HStack {
                            Label(page.title, systemImage: page.icon)
                            if page == .messages, let unreadMessagePeople, unreadMessagePeople > 0 {
                                Spacer()
                                MessageUnreadBadge(count: unreadMessagePeople)
                            }
                        }
                    }
                    .accessibilityIdentifier("main-web-\(page.rawValue)")
                    .listRowBackground(selectedWeb == page ? Color.accentColor.opacity(0.12) : nil)
                    .accessibilityAddTraits(selectedWeb == page ? .isSelected : [])
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct MessageUnreadBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : String(count))
            .font(.caption2.weight(.bold).monospacedDigit())
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .foregroundStyle(.white)
            .background(.red, in: Capsule())
            .accessibilityLabel("未読の相手 \(count)件")
    }
}
