import SwiftUI
import WebKit

enum LIFECOREWebAddress {
    static let host = "ohmkun1.tail30f179.ts.net"
    static let home = URL(string: "https://\(host)/")!

    static func contains(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == host && url.user == nil && url.password == nil
            && [443, 8444].contains(url.port ?? 443)
    }
}

struct LIFECOREWebScreen: View {
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        LIFECOREWebView(failure: $failure)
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

    func makeCoordinator() -> Coordinator {
        Coordinator(failure: $failure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.allowsBackForwardNavigationGestures = true
        browser.navigationDelegate = context.coordinator
        browser.uiDelegate = context.coordinator
        browser.load(URLRequest(url: LIFECOREWebAddress.home))
        return browser
    }

    func updateUIView(_ browser: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let failure: Binding<String?>

        init(failure: Binding<String?>) {
            self.failure = failure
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
            failure.wrappedValue = "iPhoneのTailscale接続と、Windows上のLIFECOREが起動しているか確認してください。"
        }
    }
}
