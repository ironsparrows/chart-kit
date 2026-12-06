import Foundation
import Testing
@testable import ChartKit

@Suite("Navigation policy")
@MainActor struct NavigationPolicyTests {
    @Test(arguments: [
        ("chartkit://bundle/chart.html", false, NavigationDecision.allow),
        ("https://velacharts.dev/?utm_source=vela", true, .openExternally(URL(string: "https://velacharts.dev/?utm_source=vela")!)),
        ("https://velacharts.dev/", false, .cancel),
        ("https://evil.example", true, .cancel),
        ("http://velacharts.dev", true, .cancel),
        ("https://velacharts.dev.evil.example", true, .cancel),
        ("https://evilvelacharts.dev", true, .cancel),
        ("https://velacharts.dev@evil.example", true, .cancel),
        ("https://evil.example", false, .cancel),
        ("file:///etc/hosts", true, .cancel),
        ("javascript:alert(1)", true, .cancel),
    ])
    func `only bundle pages load and the attribution link leaves the app`(
        url: String, isUserLink: Bool, expected: NavigationDecision
    ) {
        #expect(WebViewHost.decide(url: URL(string: url), isUserLink: isUserLink) == expected)
    }

    @Test func `a missing url is cancelled`() {
        #expect(WebViewHost.decide(url: nil, isUserLink: true) == .cancel)
    }
}
