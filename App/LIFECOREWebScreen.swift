import SwiftUI
import WebKit

enum LIFECOREWebAddress {
    static let host = "ohmkun1.tail30f179.ts.net"
    static let home = URL(string: "https://\(host)/")!
    static let tasks = URL(string: "https://\(host)/static/lifecore-main30.html#tasks")!

    static func contains(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == host && url.user == nil && url.password == nil
            && [443, 8444].contains(url.port ?? 443)
    }
}

struct LIFECOREWebScreen: View {
    let openTasks: () -> Void
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        LIFECOREWebView(failure: $failure, openTasks: openTasks)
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
                        Link("Safariで開く", destination: LIFECOREWebAddress.home)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
    }
}

private struct LIFECOREWebView: UIViewRepresentable {
    @Binding var failure: String?
    let openTasks: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(failure: $failure, openTasks: openTasks)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "openTasks")
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            (() => {
                const open = () => window.webkit.messageHandlers.openTasks.postMessage("tasks");
                document.addEventListener("click", event => {
                    if (!(event.target instanceof Element)) return;
                    if (!event.target.closest('[data-nav="tasks"], #dashboard-tasks-all')) return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                    open();
                }, true);
                window.addEventListener("hashchange", () => {
                    if (window.location.hash === "#tasks") open();
                });
            })();
            """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient
        ))
        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.allowsBackForwardNavigationGestures = true
        browser.navigationDelegate = context.coordinator
        browser.uiDelegate = context.coordinator
        browser.load(URLRequest(url: LIFECOREWebAddress.home))
        return browser
    }

    func updateUIView(_ browser: WKWebView, context: Context) {
        context.coordinator.openTasks = openTasks
    }

    static func dismantleUIView(_ browser: WKWebView, coordinator: Coordinator) {
        browser.configuration.userContentController.removeScriptMessageHandler(forName: "openTasks", contentWorld: .defaultClient)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let failure: Binding<String?>
        var openTasks: () -> Void

        init(failure: Binding<String?>, openTasks: @escaping () -> Void) {
            self.failure = failure
            self.openTasks = openTasks
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "openTasks", message.frameInfo.isMainFrame,
                  message.body as? String == "tasks", let url = message.frameInfo.request.url,
                  LIFECOREWebAddress.contains(url),
                  url.path == "/" || url.path == "/static/lifecore-main30.html" else { return }
            openTasks()
        }

        func webView(
            _ browser: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if action.targetFrame?.isMainFrame == false {
                decisionHandler(.allow)
            } else if LIFECOREWebAddress.contains(url) {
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
            guard let url = frame.request.url, LIFECOREWebAddress.contains(url),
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
