import ChartKitCore
import ChartKitTestSupport
import Foundation
import Synchronization
import Testing

@testable import MarketData

@Suite
struct HTTPJSONClientTests {
    private struct Answer: Codable, Equatable { var value: Int }

    private let baseURL = URL(string: "https://example.test/api")!

    private func client(
        retries: Int = 2, sleeps: Sleeps = Sleeps(), handler: @escaping StubURLProtocol.Handler
    ) -> HTTPJSONClient {
        HTTPJSONClient(
            baseURL: baseURL,
            session: StubURLProtocol.session(handler: handler),
            retries: retries,
            backoff: Backoff { sleeps.record($0) })
    }

    @Test
    func `a 429 is retried then succeeds`() async throws {
        let calls = Mutex(0)
        let sleeps = Sleeps()
        let client = client(sleeps: sleeps) { request in
            let call = calls.withLock { $0 += 1; return $0 }
            return call == 1
                ? StubURLProtocol.response(for: request, status: 429)
                : StubURLProtocol.response(for: request, status: 200, body: #"{"value":7}"#)
        }
        let answer: Answer = try await client.get("klines", query: [URLQueryItem(name: "symbol", value: "BTC")])
        #expect(answer == Answer(value: 7))
        #expect(calls.withLock { $0 } == 2)
        #expect(sleeps.values == [.seconds(1)])
    }

    @Test
    func `a 404 throws a status error with the body`() async throws {
        let client = client { StubURLProtocol.response(for: $0, status: 404, body: "no such symbol") }
        await #expect(throws: HTTPStatusError(status: 404, body: "no such symbol")) {
            let _: Answer = try await client.get("klines")
        }
    }

    @Test
    func `retries stop after the configured count`() async throws {
        let calls = Mutex(0)
        let client = client(retries: 2) { request in
            calls.withLock { $0 += 1 }
            return StubURLProtocol.response(for: request, status: 503, body: "down")
        }
        await #expect(throws: HTTPStatusError(status: 503, body: "down")) {
            let _: Answer = try await client.get("klines")
        }
        #expect(calls.withLock { $0 } == 3)
    }

    @Test
    func `a dropped connection is retried`() async throws {
        let calls = Mutex(0)
        let client = client { request in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1 { throw URLError(.networkConnectionLost) }
            return StubURLProtocol.response(for: request, status: 200, body: #"{"value":1}"#)
        }
        let answer: Answer = try await client.get("klines")
        #expect(answer == Answer(value: 1))
    }

    @Test
    func `get puts the query on the path and post sends a JSON body`() async throws {
        let seen = Mutex<[URLRequest]>([])
        let client = client { request in
            seen.withLock { $0.append(request) }
            return StubURLProtocol.response(for: request, status: 200, body: #"{"value":2}"#)
        }
        let _: Answer = try await client.get("klines", query: [URLQueryItem(name: "symbol", value: "BTC")])
        let _: Answer = try await client.post("info", body: Answer(value: 5))
        let requests = seen.withLock { $0 }
        #expect(requests[0].url?.absoluteString == "https://example.test/api/klines?symbol=BTC")
        #expect(requests[1].httpMethod == "POST")
        #expect(requests[1].value(forHTTPHeaderField: "Content-Type") == "application/json")
    }
}
