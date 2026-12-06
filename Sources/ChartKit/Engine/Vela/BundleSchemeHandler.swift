import Foundation
import WebKit

/// Serves the `chartkit` scheme: the chart page and its scripts from the package bundle, and symbol icons from an
/// `IconCache`.
@MainActor
final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    /// The scheme the web view loads from.
    nonisolated static let scheme = "chartkit"

    private let icons: IconCache
    /// Replies under way, by the task they answer; WebKit stopping a task cancels its reply.
    private var replies: [ObjectIdentifier: Task<Void, Never>] = [:]

    /// Creates a handler that serves icons from `icons`.
    init(icons: IconCache) {
        self.icons = icons
    }

    /// The address the page loads the icon registered under `hash` from.
    nonisolated static func iconURL(forHash hash: String) -> URL {
        URL(string: "\(scheme)://\(Host.icons.rawValue)/\(hash)")!
    }

    /// Builds the reply for `url`: an allowed bundle file or a served icon, otherwise a 404.
    func reply(for url: URL) async -> (response: HTTPURLResponse, data: Data) {
        switch Route(url) {
        case .file(let file, let contentType):
            guard let data = try? Data(contentsOf: file) else { return Self.notFound(url) }
            return (Self.response(url, status: 200, headers: ["Content-Type": contentType]), data)
        case .icon(let hash):
            // The cache logs why it refused an icon or failed to fetch it.
            guard let (data, mimeType) = try? await icons.data(forHash: hash) else { return Self.notFound(url) }
            let headers = [
                "Content-Type": mimeType,
                // Vela loads icons as anonymous cross-origin images, which only a response that allows it may draw.
                "Access-Control-Allow-Origin": "*",
                // An SVG icon opened as a document runs no script and loads nothing.
                "Content-Security-Policy": "default-src 'none'",
                "X-Content-Type-Options": "nosniff",
            ]
            return (Self.response(url, status: 200, headers: headers), data)
        case .notFound:
            return Self.notFound(url)
        }
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let url = urlSchemeTask.request.url ?? URL(fileURLWithPath: "/")
        let id = ObjectIdentifier(urlSchemeTask)
        replies[id] = Task {
            let (response, data) = await reply(for: url)
            // A stopped task must not be answered.
            guard replies.removeValue(forKey: id) != nil else { return }
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        replies.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
    }

    private static func notFound(_ url: URL) -> (response: HTTPURLResponse, data: Data) {
        (response(url, status: 404, headers: ["Content-Type": "text/plain; charset=utf-8"]), Data())
    }

    private static func response(_ url: URL, status: Int, headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: headers.merging(["Cache-Control": "no-store"]) { header, _ in header })!
    }
}

/// The hosts of the `chartkit` scheme.
private enum Host: String {
    /// Bundle files: `chartkit://bundle/<name>`.
    case bundle
    /// Symbol icons: `chartkit://icons/<hash>`.
    case icons
}

/// What a `chartkit` URL serves.
private enum Route {
    /// A bundle file, with its content type.
    case file(URL, contentType: String)
    /// The icon registered under a hash.
    case icon(hash: String)
    case notFound

    /// The only bundle files served, with their content types.
    private static let files: [String: String] = [
        "chart.html": "text/html; charset=utf-8",
        "chartkit-bridge.js": "text/javascript; charset=utf-8",
        "vela-bundle.min.js": "text/javascript; charset=utf-8",
    ]

    init(_ url: URL) {
        let name = String(url.path.dropFirst())
        guard url.path.hasPrefix("/"), !name.isEmpty, !name.contains("/") else {
            self = .notFound
            return
        }
        switch url.host.flatMap(Host.init(rawValue:)) {
        case .bundle:
            guard let contentType = Self.files[name],
                  let file = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Web")
            else {
                self = .notFound
                return
            }
            self = .file(file, contentType: contentType)
        case .icons:
            self = .icon(hash: name)
        case nil:
            self = .notFound
        }
    }
}
