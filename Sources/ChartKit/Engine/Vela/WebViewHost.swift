import Foundation
import WebKit

/// Where a navigation request goes.
enum NavigationDecision: Equatable {
    /// The web view loads it.
    case allow
    /// The app opens it outside the web view.
    case openExternally(URL)
    /// Nothing happens.
    case cancel
}

/// Owns the locked-down `WKWebView` that shows the chart, and the two-way channel to its page.
@MainActor
final class WebViewHost: NSObject {
    /// The page functions Swift may call. Each runs a fixed source with the payload as an argument.
    enum Function {
        case start, perform, push

        fileprivate var source: String {
            switch self {
            case .start: "return chartkit.start(payload)"
            case .perform: "return chartkit.perform(payload)"
            case .push: "return chartkit.push(payload)"
            }
        }
    }

    /// Handles one page message and calls `reply` exactly once with the answer, or `nil` for none.
    typealias MessageHandler = @MainActor (_ message: String, _ reply: @escaping @MainActor (String?) -> Void) -> Void

    /// The view that shows the chart.
    let webView: WKWebView

    private static let handlerName = "chartkit"
    /// The host the attribution link may point to, with its subdomains.
    private static let attributionHost = "velacharts.dev"
    private static let pageURL = URL(string: "chartkit://bundle/chart.html")!

    private var onMessage: MessageHandler?
    private var onOpenURL: (@MainActor (URL) -> Void)?
    private var onTerminate: (@MainActor () -> Void)?
    private var loadContinuation: CheckedContinuation<Void, any Error>?
    /// The navigation `load` waits for. The end of an earlier one, such as one a new load cancelled, is ignored.
    private var loadingNavigation: WKNavigation?

    /// Creates the web view, which loads symbol icons from `icons`. `onMessage` gets every page message in the order
    /// the page posted it, `onOpenURL` receives the attribution link and `onTerminate` runs when the web content
    /// process dies.
    init(
        icons: IconCache,
        onMessage: @escaping MessageHandler,
        onOpenURL: @escaping @MainActor (URL) -> Void,
        onTerminate: @escaping @MainActor () -> Void
    ) {
        self.onMessage = onMessage
        self.onOpenURL = onOpenURL
        self.onTerminate = onTerminate

        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.setURLSchemeHandler(BundleSchemeHandler(icons: icons), forURLScheme: BundleSchemeHandler.scheme)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        configuration.userContentController.addScriptMessageHandler(
            WeakScriptMessageHandler(self), contentWorld: .page, name: Self.handlerName)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
        webView.isInspectable = true
        #endif
    }

    /// Loads `chart.html` and returns once it has finished loading. A load still waiting fails with a
    /// `ChartError.Code.webContentFailed`.
    func load() async throws(ChartError) {
        finishLoad(throwing: CancellationError())
        do {
            try await withCheckedThrowingContinuation { continuation in
                loadContinuation = continuation
                loadingNavigation = webView.load(URLRequest(url: Self.pageURL))
            }
        } catch {
            throw ChartError(code: .webContentFailed, message: error.localizedDescription)
        }
    }

    /// Runs `chartkit.<function>(json)` in the page and returns its string result.
    ///
    /// Throws `ChartError.Code.engine` carrying the page's exception message when the function throws or rejects.
    func call(_ function: Function, json: String) async throws(ChartError) -> String? {
        do {
            let result = try await webView.callAsyncJavaScript(
                function.source, arguments: ["payload": json], in: nil, contentWorld: .page)
            return result as? String
        } catch {
            // WebKit reports the exception text under this key and has no public constant for it.
            let exception = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw ChartError(code: .engine, message: exception ?? error.localizedDescription)
        }
    }

    /// Stops loading and fails a `load` still waiting at once, since WebKit need not report a load it stopped.
    func cancelLoad() {
        webView.stopLoading()
        finishLoad(throwing: CancellationError())
    }

    /// Removes the message handler, stops loading and drops the callbacks.
    func teardown() {
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: Self.handlerName, contentWorld: .page)
        cancelLoad()
        onMessage = nil
        onOpenURL = nil
        onTerminate = nil
    }

    /// Decides what to do with a navigation to `url`. Only bundle pages load, and only the attribution link leaves.
    static func decide(url: URL?, isUserLink: Bool) -> NavigationDecision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if scheme == BundleSchemeHandler.scheme { return .allow }
        guard isUserLink, scheme == "https", let host = url.host?.lowercased() else { return .cancel }
        let isAttribution = host == attributionHost || host.hasSuffix(".\(attributionHost)")
        return isAttribution ? .openExternally(url) : .cancel
    }

    private func finishLoad(throwing error: (any Error)? = nil) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        loadingNavigation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    fileprivate func receive(_ body: Any, reply: @escaping @MainActor (String?) -> Void) {
        guard let message = body as? String, let onMessage else { return reply(nil) }
        onMessage(message, reply)
    }
}

// MARK: - Navigation

extension WebViewHost: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        switch Self.decide(url: navigationAction.request.url, isUserLink: navigationAction.navigationType == .linkActivated) {
        case .allow: return .allow
        case .openExternally(let url):
            onOpenURL?(url)
            return .cancel
        case .cancel: return .cancel
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if isLoading(navigation) { finishLoad() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if isLoading(navigation) { finishLoad(throwing: error) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if isLoading(navigation) { finishLoad(throwing: error) }
    }

    /// Whether `navigation` is the one `load` waits for. WebKit may track a load without a navigation object.
    private func isLoading(_ navigation: WKNavigation?) -> Bool {
        loadingNavigation == nil || navigation === loadingNavigation
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoad(throwing: URLError(.networkConnectionLost))
        onTerminate?()
    }
}

// MARK: - New windows

extension WebViewHost: WKUIDelegate {
    /// Never opens a window. A `target=_blank` attribution link goes to `onOpenURL` instead.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if case .openExternally(let url) = Self.decide(url: navigationAction.request.url, isUserLink: navigationAction.navigationType == .linkActivated) {
            onOpenURL?(url)
        }
        return nil
    }
}

// MARK: - Script messages

/// Forwards page messages to the host without letting the content controller keep the host alive.
///
/// WebKit calls this completion-handler form in the order the page posted. Its `async` form runs each message
/// in a task of its own, and those tasks can start out of order.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var host: WebViewHost?

    init(_ host: WebViewHost) {
        self.host = host
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let host else { return replyHandler(nil, nil) }
        host.receive(message.body) { replyHandler($0, nil) }
    }
}
