import Foundation
import Testing
@testable import ChartKit

@Suite("Icon cache")
struct IconCacheTests {
    @Test func `a registered URL is fetched once and then served from cache`() async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)

        let hash = try #require(await cache.register(url))
        #expect(hash.count == 64 && hash.allSatisfy(\.isHexDigit))
        let fetched = try await cache.data(forHash: hash)
        #expect(fetched.0 == .onePixelPNG)
        #expect(fetched.mimeType == "image/png")
        #expect(try await cache.data(forHash: hash) == fetched)

        // Another cache over the same directory reads the icon from disk.
        let reopened = IconCache(session: StubURLProtocol.session(), directory: directory)
        #expect(await reopened.register(url) == hash)
        #expect(try await reopened.data(forHash: hash) == fetched)
        #expect(StubURLProtocol.requests(to: url) == 1)
    }

    @Test func `overlapping requests for an icon share one fetch`() async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG, isHeld: true))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = try #require(await cache.register(url))

        async let first = cache.data(forHash: hash)
        async let second = cache.data(forHash: hash)
        // Both calls are under way long before the held request reaches the stub.
        try await until { StubURLProtocol.requests(to: url) >= 1 }
        StubURLProtocol.release(url)
        let (a, b) = try await (first, second)
        #expect(a.0 == .onePixelPNG && b.0 == .onePixelPNG)
        #expect(StubURLProtocol.requests(to: url) == 1)
    }

    @Test(arguments: ["file:///etc/hosts", "data:image/png;base64,AAAA", "ftp://icons.example/a.png"])
    func `only http and https URLs are registered`(text: String) async throws {
        let cache = IconCache(session: StubURLProtocol.session(), directory: temporaryDirectory())
        #expect(await cache.register(try #require(URL(string: text))) == nil)
    }

    @Test func `an unregistered hash is refused`() async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let registering = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = try #require(await registering.register(url))
        _ = try await registering.data(forHash: hash)

        // The icon is on disk, but this cache never registered its URL.
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)
        await #expect(throws: IconCache.Refusal.unregistered) { try await cache.data(forHash: hash) }
        await #expect(throws: IconCache.Refusal.unregistered) { try await cache.data(forHash: "../\(hash)") }
        #expect(StubURLProtocol.requests(to: url) == 1)
    }

    @Test(arguments: RefusedResponse.allCases)
    func `a non-image or oversized response is refused`(refused: RefusedResponse) async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: refused.response)
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = try #require(await cache.register(url))

        await #expect(throws: refused.refusal) { try await cache.data(forHash: hash) }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty ?? true)
    }

    @Test func `an icon of exactly 512 KB is accepted`() async throws {
        let url = StubURLProtocol.uniqueURL()
        let body = Data(count: 512 * 1024)
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: body, declaresLength: false))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = try #require(await cache.register(url))

        #expect(try await cache.data(forHash: hash).0 == body)
    }

    @Test(arguments: BadStoredIcon.allCases)
    func `a bad icon on disk is deleted and fetched again`(bad: BadStoredIcon) async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = try #require(await cache.register(url))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bad.contents.write(to: directory.appending(path: hash))

        let served = try await cache.data(forHash: hash)
        #expect(served.0 == .onePixelPNG && served.mimeType == "image/png")
        #expect(StubURLProtocol.requests(to: url) == 1)
    }

    @Test(arguments: FailedFetch.allCases)
    func `a failed fetch is logged with the URL's host and path only`(failed: FailedFetch) throws {
        let url = try #require(URL(string: "https://user:pass@icons.example/a/b.png?token=SECRET#part"))
        let message = IconCache.fetchFailure(at: url, failed.error(for: url))
        #expect(message == "The icon at icons.example/a/b.png was not fetched: \(failed.reason)")
        #expect(!message.contains("SECRET") && !message.contains("pass"))
    }

    @Test func `icons are kept in the app's own caches folder by default`() {
        let owner = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        #expect(IconCache.defaultDirectory.pathComponents.suffix(3) == [owner, "ChartKit", "Icons"])
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(
            path: "IconCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}

/// A response the icon cache refuses, and why.
enum RefusedResponse: CaseIterable, Sendable {
    case notAnImage, failed, oversized, oversizedWithoutLength

    var response: StubURLProtocol.Response {
        let tooLarge = Data(count: 512 * 1024 + 1)
        return switch self {
        case .notAnImage: .init(contentType: "text/html", body: Data("<html></html>".utf8))
        case .failed: .init(status: 404, contentType: "image/png", body: .onePixelPNG)
        case .oversized: .init(contentType: "image/png", body: tooLarge)
        case .oversizedWithoutLength: .init(contentType: "image/png", body: tooLarge, declaresLength: false)
        }
    }

    var refusal: IconCache.Refusal {
        switch self {
        case .notAnImage: .notAnImage
        case .failed: .status(404)
        case .oversized, .oversizedWithoutLength: .tooLarge
        }
    }
}

/// An entry on disk the icon cache must not serve.
enum BadStoredIcon: CaseIterable, Sendable {
    case unreadable, notAnImage, oversized

    /// The file's contents, in the form the cache keeps icons in.
    var contents: Data {
        switch self {
        case .unreadable: Data("not a property list".utf8)
        case .notAnImage: Self.encoded(StoredIcon(data: Data("<html></html>".utf8), mimeType: "text/html"))
        case .oversized: Self.encoded(StoredIcon(data: Data(count: 512 * 1024 + 1), mimeType: "image/png"))
        }
    }

    private struct StoredIcon: Encodable {
        let data: Data
        let mimeType: String
    }

    private static func encoded(_ icon: StoredIcon) -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try! encoder.encode(icon)
    }
}

/// An error a failed icon fetch can end with, carrying the URL the way URLSession's errors do, and the reason logged
/// for it.
enum FailedFetch: CaseIterable, Sendable {
    case urlError, refusal, other

    func error(for url: URL) -> any Error {
        let userInfo: [String: Any] = [
            NSURLErrorFailingURLErrorKey: url, NSURLErrorFailingURLStringErrorKey: url.absoluteString,
        ]
        return switch self {
        case .urlError: URLError(.cannotFindHost, userInfo: userInfo)
        case .refusal: IconCache.Refusal.status(404)
        case .other: NSError(domain: "Other", code: 1, userInfo: userInfo)
        }
    }

    var reason: String {
        switch self {
        case .urlError: "URLError -1003"
        case .refusal: "status 404"
        case .other: "NSError"
        }
    }
}
