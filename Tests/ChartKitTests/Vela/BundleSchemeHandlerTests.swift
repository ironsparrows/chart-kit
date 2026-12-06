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
    func `an allowed file is served with its content type`(name: String, contentType: String) throws {
        let (response, data) = BundleSchemeHandler.reply(for: try #require(URL(string: "chartkit://bundle/\(name)")))
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Type") == contentType)
        #expect(!data.isEmpty)
    }

    @Test(arguments: [
        "chartkit://bundle/../Package.swift", "chartkit://bundle/other.js", "chartkit://bundle/VERSION",
        "chartkit://bundle/a/chart.html", "chartkit://elsewhere/chart.html", "chartkit://bundle/",
    ])
    func `anything else is not found`(url: String) throws {
        let (response, data) = BundleSchemeHandler.reply(for: try #require(URL(string: url)))
        #expect(response.statusCode == 404)
        #expect(data.isEmpty)
    }
}
