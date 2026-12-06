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

        let hash = await cache.register(url)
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

    @Test func `an unregistered hash is refused`() async throws {
        let url = StubURLProtocol.uniqueURL()
        StubURLProtocol.stub(url, with: .init(contentType: "image/png", body: .onePixelPNG))
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let registering = IconCache(session: StubURLProtocol.session(), directory: directory)
        let hash = await registering.register(url)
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
        let hash = await cache.register(url)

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

        #expect(try await cache.data(forHash: await cache.register(url)).0 == body)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "IconCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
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
