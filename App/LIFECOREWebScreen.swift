import SwiftUI
import WebKit

enum LIFECOREWebAddress {
    static let host = "ohmkun1.tail30f179.ts.net"
    static let home = URL(string: "https://\(host)/")!
    static let tasks = URL(string: "https://\(host)/static/lifecore-main30.html#tasks")!

    static func contains(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == host && url.user == nil && url.password == nil
    }
}

enum LIFECOREService: String, CaseIterable {
    case main = "LIFECORE"
    case business = "Business"
    case study = "Study"
    case helth = "Helth"

    static var businessWork: URL {
        var address = URLComponents(url: Self.business.home, resolvingAgainstBaseURL: false)!
        address.fragment = "business/consulting/work"
        return address.url!
    }

    var home: URL {
        let host = LIFECOREWebAddress.host
        switch self {
        case .main: return LIFECOREWebAddress.home
        case .business: return URL(string: "https://\(host):8444/static/business/app.html?app=business#business")!
        case .study: return URL(string: "https://\(host):8445/static/study/app.html")!
        case .helth: return URL(string: "https://\(host)/helth/")!
        }
    }

    static func matching(_ url: URL) -> Self? {
        guard LIFECOREWebAddress.contains(url) else { return nil }
        switch (url.port ?? 443, url.path) {
        case (443, "/"), (443, "/static/lifecore-main30.html"): return .main
        case (8444, "/static/business/app.html"): return .business
        case (8445, "/static/study/app.html"): return .study
        case (443, "/helth"), (443, "/helth/"), (9443, "/helth"), (9443, "/helth/"): return .helth
        default: return nil
        }
    }

    func allows(_ url: URL) -> Bool {
        guard LIFECOREWebAddress.contains(url) else { return false }
        let port = url.port ?? 443
        switch self {
        case .main: return [443, 8444].contains(port)
        case .business: return port == 8444
        case .study: return port == 8445
        case .helth: return [443, 9443].contains(port) && (url.path == "/helth" || url.path.hasPrefix("/helth/"))
        }
    }
}

struct LIFECOREWebDestination: Identifiable {
    let id = UUID()
    let url: URL
}

enum LIFECORESection: String {
    case tasks, calendar
}

enum LIFECOREPanel: String {
    case calendar, board

    var section: LIFECORESection { self == .calendar ? .calendar : .tasks }
    var url: URL { self == .calendar ? CalendarConnection.site : LIFECOREWebAddress.tasks }
}

struct LIFECOREWebScreen: View {
    let service: LIFECOREService
    let destination: LIFECOREWebDestination?
    var panel: LIFECOREPanel? = nil
    let isVisible: Bool
    let openService: (LIFECOREService, URL) -> Void
    let openSection: (LIFECORESection) -> Void
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        LIFECOREWebView(failure: $failure, service: service, destination: destination, panel: panel,
                        isVisible: isVisible, openService: openService, openSection: openSection)
            .id(attempt)
            .overlay {
                if let failure {
                    ContentUnavailableView {
                        Label("LIFECOREに接続できません", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("再読み込み") {
                            self.failure = nil
                            attempt += 1
                        }
                        .buttonStyle(.borderedProminent)
                        Link("Safariで開く", destination: destination?.url ?? panel?.url ?? service.home)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
    }
}

private struct LIFECOREWebView: UIViewRepresentable {
    @Binding var failure: String?
    let service: LIFECOREService
    let destination: LIFECOREWebDestination?
    var panel: LIFECOREPanel? = nil
    let isVisible: Bool
    let openService: (LIFECOREService, URL) -> Void
    let openSection: (LIFECORESection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(failure: $failure, service: service, openService: openService, openSection: openSection)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        if service == .main {
            installMainNavigation(in: configuration, coordinator: context.coordinator)
            installMainSidebarAppearance(in: configuration)
            installTaskViewSelection(in: configuration)
            installChecksSelection(in: configuration)
            installBulkRead(in: configuration)
        }
        let browser = WKWebView(frame: .zero, configuration: configuration)
        updateVisibility(of: browser)
        if let panel { browser.accessibilityIdentifier = "lifecore-panel-\(panel.rawValue)" }
        browser.allowsBackForwardNavigationGestures = true
        browser.navigationDelegate = context.coordinator
        browser.uiDelegate = context.coordinator
        context.coordinator.destinationID = destination?.id
        browser.load(URLRequest(url: destination?.url ?? panel?.url ?? service.home))
        return browser
    }

    private func installMainSidebarAppearance(in configuration: WKWebViewConfiguration) {
        guard let source = MainSidebarAppearance.script(host: LIFECOREWebAddress.host) else { return }
        configuration.userContentController.addUserScript(WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    private func installMainNavigation(in configuration: WKWebViewConfiguration, coordinator: Coordinator) {
        configuration.userContentController.add(coordinator, contentWorld: .defaultClient, name: "openSection")
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (() => {
                const { hostname, pathname } = window.location;
                if (hostname !== "\(LIFECOREWebAddress.host)" || pathname !== "/static/lifecore-main30.html") return;
                const currentPanel = "\(panel?.section.rawValue ?? "")";
                const section = value => value === "calendar" && value !== currentPanel;
                const open = value => window.webkit.messageHandlers.openSection.postMessage(value);
                document.addEventListener("click", event => {
                    if (!(event.target instanceof Element)) return;
                    const entry = event.target.closest("[data-nav], #dashboard-tasks-all");
                    const target = entry?.id === "dashboard-tasks-all" ? "tasks" : entry?.dataset.nav;
                    const dashboardShortcut = entry?.id === "dashboard-tasks-all" && currentPanel !== "tasks";
                    if (!dashboardShortcut && !section(target)) return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                    open(target);
                }, true);
                window.addEventListener("hashchange", () => {
                    const target = window.location.hash.slice(1);
                    if (section(target)) open(target);
                });
            })();
            """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    private func installTaskViewSelection(in configuration: WKWebViewConfiguration) {
        guard panel == .board else { return }
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (() => {
                const { hostname, pathname, hash } = window.location;
                if (hostname !== "\(LIFECOREWebAddress.host)" || pathname !== "/static/lifecore-main30.html" || hash !== "#tasks") return;
                const selectTaskView = () => {
                    const tab = document.getElementById("tv-tab-board");
                    if (!tab || tab.disabled) return;
                    observer.disconnect();
                    if (tab.getAttribute("aria-selected") !== "true") tab.click();
                };
                const observer = new MutationObserver(selectTaskView);
                observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ["disabled"] });
                selectTaskView();
            })();
            """,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    private func installChecksSelection(in configuration: WKWebViewConfiguration) {
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (() => {
                const { hostname, pathname, search } = window.location;
                if (hostname !== "\(LIFECOREWebAddress.host)" || pathname !== "/messages"
                    || new URLSearchParams(search).get("lifecore_open") !== "checks") return;
                const open = () => {
                    const button = document.getElementById("checks-open");
                    if (!button) return;
                    observer.disconnect();
                    button.click();
                };
                const observer = new MutationObserver(open);
                observer.observe(document.documentElement, { childList: true, subtree: true });
                open();
                window.setTimeout(() => observer.disconnect(), 15000);
            })();
            """,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    private func installBulkRead(in configuration: WKWebViewConfiguration) {
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (() => {
                if (location.hostname !== "\(LIFECOREWebAddress.host)" || location.pathname !== "/messages") return;
                const header = document.querySelector(".app-header-v3");
                if (!header || document.getElementById("lifecore-bulk-read")) return;
                const button = document.createElement("button");
                button.id = "lifecore-bulk-read";
                button.type = "button";
                button.textContent = "すべて既読";
                const status = document.createElement("span");
                status.setAttribute("role", "status");
                header.append(button, status);
                const get = async (path, options = {}) => {
                    const response = await fetch("/api/messages/" + path, {cache: "no-store", ...options});
                    if (!response.ok) throw new Error(String(response.status));
                    return response.json();
                };
                button.onclick = async () => {
                    button.disabled = true;
                    status.textContent = "既読にしています…";
                    let done = 0;
                    let failed = 0;
                    try {
                        const list = await get("chats");
                        const unread = list.items.filter(chat => chat.unread_count > 0
                            && /^[a-f0-9]{64}$/.test(chat.chat_key));
                        for (const chat of unread) {
                            const path = "chats/" + chat.chat_key;
                            try {
                                const {unread_snapshot: snapshot} = await get(path + "/messages?view_intent=true");
                                if (snapshot) {
                                    const receipt = await get(path + "/read-view", {
                                        method: "POST",
                                        headers: {"Content-Type": "application/json"},
                                        body: JSON.stringify({snapshot})
                                    });
                                    if (receipt.unread_count > 0) { failed++; continue; }
                                } else {
                                    failed++;
                                    continue;
                                }
                                done++;
                            } catch {
                                failed++;
                            }
                        }
                        const latest = await get("chats");
                        const remaining = latest.items.filter(chat => chat.unread_count > 0).length;
                        if (!failed && !remaining && !latest.truncated) {
                            sessionStorage.setItem("lifecore.bulk-read.status", done + "件のトークを既読にしました");
                            location.reload();
                            return;
                        }
                        status.textContent = done + "件を既読にしました。未確認 " + Math.max(failed, remaining)
                            + "件" + (latest.truncated ? "（取得範囲外のトークあり）" : "");
                    } catch {
                        status.textContent = "完了を確認できませんでした。確認済み " + done + "件";
                    } finally {
                        button.disabled = false;
                    }
                };
                const result = sessionStorage.getItem("lifecore.bulk-read.status");
                if (result) {
                    status.textContent = result;
                    sessionStorage.removeItem("lifecore.bulk-read.status");
                }
            })();
            """,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    private func updateVisibility(of browser: WKWebView) {
        browser.isHidden = !isVisible
        browser.isUserInteractionEnabled = isVisible
        browser.accessibilityElementsHidden = !isVisible
    }

    func updateUIView(_ browser: WKWebView, context: Context) {
        updateVisibility(of: browser)
        context.coordinator.openService = openService
        context.coordinator.openSection = openSection
        if let destination, context.coordinator.destinationID != destination.id {
            context.coordinator.destinationID = destination.id
            browser.load(URLRequest(url: destination.url))
        }
    }

    static func dismantleUIView(_ browser: WKWebView, coordinator: Coordinator) {
        browser.configuration.userContentController.removeScriptMessageHandler(forName: "openSection", contentWorld: .defaultClient)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let failure: Binding<String?>
        private let service: LIFECOREService
        var destinationID: UUID?
        var openService: (LIFECOREService, URL) -> Void
        var openSection: (LIFECORESection) -> Void

        init(failure: Binding<String?>, service: LIFECOREService, openService: @escaping (LIFECOREService, URL) -> Void,
             openSection: @escaping (LIFECORESection) -> Void) {
            self.failure = failure
            self.service = service
            self.openService = openService
            self.openSection = openSection
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "openSection", message.frameInfo.isMainFrame,
                  let value = message.body as? String, let section = LIFECORESection(rawValue: value),
                  let url = message.frameInfo.request.url, LIFECOREWebAddress.contains(url),
                  url.path == "/static/lifecore-main30.html" else { return }
            openSection(section)
        }

        func webView(
            _ browser: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if action.targetFrame?.isMainFrame == false {
                decisionHandler(.allow)
            } else if let target = LIFECOREService.matching(url), target != service,
                      action.navigationType == .linkActivated || action.targetFrame == nil {
                decisionHandler(.cancel)
                openService(target, url)
            } else if service.allows(url) {
                if action.targetFrame == nil {
                    decisionHandler(.cancel)
                    browser.load(action.request)
                } else {
                    decisionHandler(.allow)
                }
            } else {
                decisionHandler(.cancel)
                if action.navigationType == .linkActivated,
                   ["https", "http", "mailto", "tel"].contains(url.scheme ?? "") {
                    UIApplication.shared.open(url)
                }
            }
        }

        func webView(_ browser: WKWebView, didFinish navigation: WKNavigation!) {
            failure.wrappedValue = nil
        }

        func webView(_ browser: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showConnectionFailure(error)
        }

        func webView(_ browser: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showConnectionFailure(error)
        }

        func webViewWebContentProcessDidTerminate(_ browser: WKWebView) {
            failure.wrappedValue = "画面を表示できませんでした。再読み込みしてください。"
        }

        func webView(
            _ browser: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = UIAlertController(title: "LIFECORE", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            if !present(alert, on: browser, frame: frame) { completionHandler() }
        }

        func webView(
            _ browser: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = UIAlertController(title: "LIFECORE", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            if !present(alert, on: browser, frame: frame) { completionHandler(false) }
        }

        private func present(_ alert: UIAlertController, on browser: WKWebView, frame: WKFrameInfo) -> Bool {
            guard let url = frame.request.url, service.allows(url),
                  let controller = browser.window?.rootViewController,
                  controller.presentedViewController == nil else { return false }
            controller.present(alert, animated: true)
            return true
        }

        private func showConnectionFailure(_ error: Error) {
            let underlying = error as NSError
            if underlying.domain == NSURLErrorDomain && underlying.code == NSURLErrorCancelled { return }
            failure.wrappedValue = "端末のTailscale接続と、Windows上のLIFECOREが起動しているか確認してください。"
        }
    }
}
