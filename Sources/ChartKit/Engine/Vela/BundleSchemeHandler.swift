import Foundation
import WebKit

/// Serves the chart page and its scripts from the package bundle on the `chartkit` scheme.
@MainActor
final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    /// The scheme the web view loads from.
    static let scheme = "chartkit"
    /// The host of bundle files: `chartkit://bundle/<name>`.
    static let host = "bundle"

    /// The only files served, with their content types.
    private static let files: [String: String] = [
        "chart.html": "text/html",
        "chartkit-bridge.js": "text/javascript",
        "vela-bundle.min.js": "text/javascript",
    ]

    /// Builds the reply for `url`: the file for an allowed name, otherwise a 404.
    static func reply(for url: URL) -> (response: HTTPURLResponse, data: Data) {
        let name = url.path.dropFirst()
        guard url.host == host, url.path.hasPrefix("/"),
              let type = files[String(name)],
              let file = Bundle.module.url(forResource: String(name), withExtension: nil, subdirectory: "Web"),
              let data = try? Data(contentsOf: file)
        else {
            return (response(url, status: 404, type: "text/plain"), Data())
        }
        return (response(url, status: 200, type: type), data)
    }

    private static func response(_ url: URL, status: Int, type: String) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "\(type); charset=utf-8", "Cache-Control": "no-store"]
        )!
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let (response, data) = Self.reply(for: urlSchemeTask.request.url ?? URL(fileURLWithPath: "/"))
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
