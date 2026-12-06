package import Foundation
package import ChartKitCore

/// A non-success HTTP answer that is not worth retrying, with the response body for diagnosis.
package struct HTTPStatusError: Error, Equatable, Sendable {
    package let status: Int
    package let body: String

    package init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}

/// Fetches and decodes JSON from one base URL, retrying transient failures with `Backoff`.
///
/// Retries 429, 5xx, `URLError.timedOut` and `URLError.networkConnectionLost` up to `retries`
/// times; any other status throws `HTTPStatusError`.
package struct HTTPJSONClient: Sendable {
    package let baseURL: URL
    package let session: URLSession
    package let retries: Int
    package let backoff: Backoff

    package init(baseURL: URL, session: URLSession = .shared, retries: Int = 2, backoff: Backoff = .standard) {
        self.baseURL = baseURL
        self.session = session
        self.retries = retries
        self.backoff = backoff
    }

    /// GETs `path` under the base URL with `query` and decodes the JSON body.
    package func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(request(path, query: query, method: "GET", body: nil))
    }

    /// POSTs `body` as JSON to `path` under the base URL and decodes the JSON answer.
    package func post<T: Decodable>(_ path: String, body: some Encodable & Sendable) async throws -> T {
        try await send(request(path, query: [], method: "POST", body: JSONEncoder().encode(body)))
    }

    private func request(_ path: String, query: [URLQueryItem], method: String, body: Data?) -> URLRequest {
        let url = baseURL.appending(path: path)
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components?.url ?? url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                if (200..<300).contains(status) { return try JSONDecoder().decode(T.self, from: data) }
                let failure = HTTPStatusError(status: status, body: String(decoding: data, as: UTF8.self))
                guard Self.isTransient(status: status), attempt < retries else { throw failure }
            } catch let error as URLError where Self.isTransient(error) && attempt < retries {
                // Retried after the wait below.
            }
            try await backoff.wait(forAttempt: attempt)
            attempt += 1
        }
    }

    private static func isTransient(status: Int) -> Bool { status == 429 || (500..<600).contains(status) }

    private static func isTransient(_ error: URLError) -> Bool {
        error.code == .timedOut || error.code == .networkConnectionLost
    }
}
