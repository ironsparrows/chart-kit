import Foundation
import Synchronization

/// Answers each request from the response stubbed for its URL, and counts the requests every URL received.
///
/// Stubs are shared by every test, so each test stubs URLs of its own.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    /// A canned response.
    struct Response: Sendable {
        var status = 200
        var contentType: String
        var body: Data
        /// Whether the response states its length in `Content-Length`.
        var declaresLength = true
        /// Whether the response waits until `release(_:)` lets it go.
        var isHeld = false
    }

    private struct State {
        var responses: [URL: Response] = [:]
        var requests: [URL: Int] = [:]
        var held: [URL: [StubURLProtocol]] = [:]
    }

    private static let state = Mutex(State())
    /// The thread URLSession started this request on, which its answer must be delivered on.
    private var loadingThread: Thread?

    /// A session whose requests this protocol answers.
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    /// A URL no other test stubs.
    static func uniqueURL(extension pathExtension: String = "png") -> URL {
        URL(string: "https://icons.example/\(UUID().uuidString).\(pathExtension)")!
    }

    static func stub(_ url: URL, with response: Response) {
        state.withLock { $0.responses[url] = response }
    }

    /// How many requests for `url` arrived.
    static func requests(to url: URL) -> Int {
        state.withLock { $0.requests[url, default: 0] }
    }

    /// Answers every held request for `url`, and every later one at once.
    static func release(_ url: URL) {
        let held = state.withLock { state in
            state.responses[url]?.isHeld = false
            return state.held.removeValue(forKey: url) ?? []
        }
        for request in held {
            guard let thread = request.loadingThread else { continue }
            request.perform(
                #selector(answer), on: thread, with: nil, waitUntilDone: false, modes: [RunLoop.Mode.common.rawValue])
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        loadingThread = Thread.current
        let isHeld = Self.state.withLock { state in
            state.requests[url, default: 0] += 1
            guard state.responses[url]?.isHeld == true else { return false }
            state.held[url, default: []].append(self)
            return true
        }
        if !isHeld { answer() }
    }

    override func stopLoading() {}

    @objc private func answer() {
        guard let url = request.url, let stubbed = Self.state.withLock({ $0.responses[url] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        var headers = ["Content-Type": stubbed.contentType]
        if stubbed.declaresLength { headers["Content-Length"] = "\(stubbed.body.count)" }
        let response = HTTPURLResponse(url: url, statusCode: stubbed.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stubbed.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension Data {
    /// A valid PNG of one pixel.
    static let onePixelPNG = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
}
