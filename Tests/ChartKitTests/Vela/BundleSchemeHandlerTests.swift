import Foundation
import Testing
@testable import ChartKit

@Suite("Bundle scheme handler")
@MainActor struct BundleSchemeHandlerTests {
    @Test(arguments: [
        ("chart.html", "text/html; charset=utf-8"),
        ("chartkit-bridge.js", "text/javascript; charset=utf-8"),
        ("vela-bundle.min.js", "text/javascript; charset=utf-8"),
    ])
    func `an allowed file is served with its content type`(name: String, contentType: String) async throws {
        let (response, data) = await handler().reply(for: try #require(URL(string: "chartkit://bundle/\(name)")))
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == contentType)
        #expect(!data.isEmpty)
    }

    @Test(arguments: [
        "chartkit://bundle/../Package.swift", "chartkit://bundle/other.js", "chartkit://bundle/VERSION",
        "chartkit://bundle/a/chart.html", "chartkit://elsewhere/chart.html", "chartkit://bundle/",
        "chartkit://icons/", "chartkit://icons/0123abcd",
    ])
    func `anything else is not found`(url: String) async throws {
        let (response, data) = await handler().reply(for: try #require(URL(string: url)))
        #expect(response.statusCode == 404)
        #expect(data.isEmpty)
    }

    @Test func `a registered icon is served with its type to any origin and runs nothing`() async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let icons = IconCache(session: StubURLProtocol.session(), directory: directory)
        let iconURL = BundleSchemeHandler.iconURL(forHash: try #require(await icons.register(url)))

        let (response, data) = await BundleSchemeHandler(icons: icons).reply(for: iconURL)
        #expect(iconURL.absoluteString.hasPrefix("chartkit://icons/"))
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "image/png")
        #expect(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*")
        #expect(response.value(forHTTPHeaderField: "Content-Security-Policy") == "default-src 'none'")
        #expect(response.value(forHTTPHeaderField: "X-Content-Type-Options") == "nosniff")
        #expect(data == .onePixelPNG)
    }

    private func handler() -> BundleSchemeHandler {
        BundleSchemeHandler(icons: IconCache(directory: temporaryDirectory()))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(
            path: "BundleSchemeHandlerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}
