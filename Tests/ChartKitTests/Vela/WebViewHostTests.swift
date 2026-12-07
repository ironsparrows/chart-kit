import Foundation
import Testing
import WebKit
@testable import ChartKit

@Suite("Web view host", .timeLimit(.minutes(1)))
@MainActor struct WebViewHostTests {
    /// Counts callbacks and replies to every message with `reply`, a JSON text.
    @MainActor final class Probe {
        var messages: [String] = []
        var urls: [URL] = []
        var terminations = 0
        var reply: String? = #""ok""#

        func makeHost() -> WebViewHost {
            WebViewHost(
                icons: IconCache(directory: FileManager.default.temporaryDirectory.appending(path: "WebViewHostTests")),
                onMessage: { [self] message, answer in
                    messages.append(message)
                    answer(reply)
                },
                onOpenURL: { [self] url in urls.append(url) },
                onTerminate: { [self] in terminations += 1 }
            )
        }
    }

    @Test func `the bundle page loads with WebGL2 and no network`() async throws {
        let host = Probe().makeHost()
        defer { host.teardown() }
        try await host.load()

        let webgl = try await host.webView.callAsyncJavaScript(
            "return !!document.createElement('canvas').getContext('webgl2')", contentWorld: .page)
        #expect(webgl as? Bool == true)

        let fetched = try await host.webView.callAsyncJavaScript(
            "try { await fetch('https://example.com', { mode: 'no-cors' }); return 'reached' } catch (e) { return 'blocked' }",
            contentWorld: .page)
        #expect(fetched as? String == "blocked")
    }

    @Test func `the page forbids a base address and form submissions`() async throws {
        let host = Probe().makeHost()
        defer { host.teardown() }
        try await host.load()

        let policy = try await host.webView.callAsyncJavaScript(
            "return document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]').content", contentWorld: .page)
        let directives = (policy as? String)?.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(directives?.contains("base-uri 'none'") == true)
        #expect(directives?.contains("form-action 'none'") == true)
    }

    @Test func `a page message reaches Swift and its reply returns`() async throws {
        let probe = Probe()
        let host = probe.makeHost()
        defer { host.teardown() }
        try await host.load()

        let reply = try await host.webView.callAsyncJavaScript(
            "return await chartkit.post({ hello: 1 })", contentWorld: .page)
        #expect(reply as? String == "ok")
        // A page that has not started stamps no session.
        #expect(probe.messages == [#"{"hello":1,"session":null}"#])
    }

    @Test func `page messages reach Swift in the order the page posted them`() async throws {
        let probe = Probe()
        let host = probe.makeHost()
        defer { host.teardown() }
        try await host.load()

        _ = try await host.webView.callAsyncJavaScript(
            "await Promise.all(Array.from({ length: 200 }, (_, index) => chartkit.post({ index })))",
            contentWorld: .page)
        #expect(probe.messages == (0..<200).map { #"{"index":\#($0),"session":null}"# })
    }

    @Test func `call runs a page function with the json payload`() async throws {
        let host = Probe().makeHost()
        defer { host.teardown() }
        try await host.load()
        _ = try await host.webView.callAsyncJavaScript(
            "window.chartkit.perform = p => p + '!'", contentWorld: .page)

        #expect(try await host.call(.perform, json: "{}") == "{}!")
    }

    @Test func `call fails when the page function is missing`() async throws {
        let host = Probe().makeHost()
        defer { host.teardown() }
        try await host.load()
        _ = try await host.webView.callAsyncJavaScript("delete window.chartkit.push", contentWorld: .page)

        await #expect(throws: ChartError.self) { try await host.call(.push, json: "{}") }
    }

    @Test(arguments: [
        "window.chartkit.perform = () => { throw new Error('no such op') }",
        "window.chartkit.perform = async () => { throw new Error('no such op') }",
    ])
    func `a throwing page function fails with its message`(definition: String) async throws {
        let host = Probe().makeHost()
        defer { host.teardown() }
        try await host.load()
        _ = try await host.webView.callAsyncJavaScript(definition, contentWorld: .page)

        await #expect {
            try await host.call(.perform, json: "{}")
        } throws: { error in
            (error as? ChartError).map { $0.code == .engine && $0.message.contains("no such op") } ?? false
        }
    }

    @Test(arguments: ["https://evil.example/", "file:///etc/hosts", "about:blank"])
    func `a script navigation away from the bundle is cancelled`(target: String) async throws {
        let probe = Probe()
        let host = probe.makeHost()
        defer { host.teardown() }
        try await host.load()

        _ = try await host.webView.callAsyncJavaScript(
            "setTimeout(() => { location.href = target }, 0)", arguments: ["target": target], contentWorld: .page)
        // A cancelled navigation leaves no trace to wait for, so one that went through gets time to land.
        try await Task.sleep(for: .milliseconds(500))

        #expect(host.webView.url?.scheme == "chartkit")
        #expect(probe.urls.isEmpty)
    }

    @Test func `releasing the host releases the web view`() async throws {
        weak var weakView: WKWebView?
        do {
            let host = Probe().makeHost()
            try await host.load()
            weakView = host.webView
            host.teardown()
        }
        try await until(timeout: .seconds(5)) { weakView == nil }
    }

    @Test func `a killed web content process is reported`() async throws {
        let probe = Probe()
        let host = probe.makeHost()
        defer { host.teardown() }
        try await host.load()

        host.webViewWebContentProcessDidTerminate(host.webView)
        #expect(probe.terminations == 1)
    }

    @Test func `teardown drops the callbacks`() async throws {
        let probe = Probe()
        let host = probe.makeHost()
        try await host.load()
        host.teardown()

        host.webViewWebContentProcessDidTerminate(host.webView)
        #expect(probe.terminations == 0)
    }
}
