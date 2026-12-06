@_exported public import ChartKitCore
public import Foundation
package import MarketData
import Synchronization

/// Coinbase spot markets through the public Exchange API: no key needed.
///
/// Symbols are product ids such as `COINBASE:BTC-USD`. Coinbase serves 1, 5, 15 minute, 1, 6 hour
/// and 1 day candles; other timeframes are aggregated from the coarsest of those that divides them
/// (4 hours from 1 hour, weeks and months from days). Bars below one minute are unavailable.
public struct CoinbaseMarketData: MarketDataSource {
    /// `"COINBASE"`.
    public let name = "COINBASE"
    /// `"Coinbase"`.
    public let displayName = "Coinbase"

    private let client: HTTPJSONClient
    private let connector: any WebSocketConnector
    private let reseedInterval: Duration
    private let backoff: Backoff

    /// Creates the source; requests and the ticker socket both use `session`.
    public init(session: URLSession = .shared) {
        self.init(session: session, connector: URLSessionWebSocketConnector(session: session))
    }

    package init(
        session: URLSession, connector: any WebSocketConnector,
        reseedInterval: Duration = .seconds(60), backoff: Backoff = .standard
    ) {
        client = HTTPJSONClient(baseURL: Self.restURL, session: session, backoff: backoff)
        self.connector = connector
        self.reseedInterval = reseedInterval
        self.backoff = backoff
    }

    private static let restURL = URL(string: "https://api.exchange.coinbase.com")!
    private static let feedURL = URL(string: "wss://ws-feed.exchange.coinbase.com")!
    private static let pageSize = 300
    private static let defaultLimit = 300
    /// The candle spans Coinbase serves, in seconds.
    private static let granularities = [86_400, 21_600, 3_600, 900, 300, 60]

    // MARK: - Symbols

    /// Every product that is online.
    public func symbols() async throws -> [SymbolInfo] {
        let products: [Product] = try await client.get("products")
        return products.filter { $0.status == "online" }.map { $0.info(source: name) }
    }

    /// Facts about an online product, or `nil` for any other.
    public func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? {
        try await symbols().first { $0.symbol.ticker == symbol.ticker }
    }

    // MARK: - History

    /// Fetches bars oldest first, paging 300 candles at a time and aggregating timeframes Coinbase lacks.
    ///
    /// Without `range.from` and `range.limit` it returns the latest 300 bars. A page with no
    /// candles ends the fetch, so a gap longer than a page in a thin market cuts history short.
    public func bars(for request: BarRequest) async throws -> [Bar] {
        let target = request.timeframe
        let span = Int(target.duration.components.seconds)
        guard let granularity = Self.granularities.first(where: { $0 <= span && span % $0 == 0 }) else {
            throw MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: .oneMinute)
        }
        let base = Timeframe.seconds(granularity)
        let ratio = span / granularity
        let end = request.range.to ?? Date.now
        let limit = request.range.limit ?? (request.range.from == nil ? Self.defaultLimit : nil)
        // One extra target bar covers a partial bucket and uneven month lengths.
        let start = request.range.from
            ?? end.addingTimeInterval(-Double(((limit ?? 0) + (ratio > 1 ? 1 : 0)) * ratio * granularity))

        var candles: [Bar] = []
        var pageEnd = end
        while pageEnd > start {
            let pageStart = max(start, pageEnd.addingTimeInterval(-Double(Self.pageSize * granularity)))
            let page = try await fetchCandles(request.symbol, granularity: granularity, start: pageStart, end: pageEnd)
            if page.isEmpty { break }
            candles += page
            pageEnd = pageStart
        }

        var unique = Dictionary(candles.map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
            .values.sorted { $0.time < $1.time }
        if ratio > 1 { unique = BarAggregator.aggregate(unique, from: base, to: target) }
        if let limit { unique = Array(unique.suffix(limit)) }
        return unique
    }

    private func fetchCandles(_ symbol: Symbol, granularity: Int, start: Date, end: Date) async throws -> [Bar] {
        let query = [
            URLQueryItem(name: "granularity", value: String(granularity)),
            URLQueryItem(name: "start", value: start.formatted(.iso8601)),
            URLQueryItem(name: "end", value: end.formatted(.iso8601)),
        ]
        do {
            let rows: [Candle] = try await client.get("products/\(symbol.ticker)/candles", query: query)
            return rows.map(\.bar)
        } catch let error as HTTPStatusError where error.status == 404 {
            throw MarketDataError.symbolNotFound(symbol)
        }
    }

    // MARK: - Live

    /// Streams the forming bar from the `ticker` channel, re-seeded from the candles every 60 seconds.
    ///
    /// The first bar comes from the candles; every ticker then folds its price and last size in.
    /// A failed seed finishes the stream with the error; a dropped socket reconnects with backoff.
    public func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let aggregator = Mutex(BarAggregator())
                    try await self.seed(aggregator, symbol, timeframe, continuation)
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            try await self.follow(symbol, timeframe, aggregator, continuation)
                        }
                        group.addTask {
                            while true {
                                try await Task.sleep(for: self.reseedInterval)
                                try await self.seed(aggregator, symbol, timeframe, continuation)
                            }
                        }
                        try await group.next()
                        group.cancelAll()
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func seed(
        _ aggregator: borrowing Mutex<BarAggregator>, _ symbol: Symbol, _ timeframe: Timeframe,
        _ continuation: AsyncThrowingStream<Bar, any Error>.Continuation
    ) async throws {
        let request = BarRequest(symbol: symbol, timeframe: timeframe, range: .init(limit: 1))
        guard let latest = try await bars(for: request).last else { return }
        if let bar = aggregator.withLock({ $0.seed(latest) }) { continuation.yield(bar) }
    }

    private func follow(
        _ symbol: Symbol, _ timeframe: Timeframe, _ aggregator: borrowing Mutex<BarAggregator>,
        _ continuation: AsyncThrowingStream<Bar, any Error>.Continuation
    ) async throws {
        let subscribe = try Subscribe(productID: symbol.ticker).text()
        let messages = reconnectingMessages(
            url: Self.feedURL, connector: connector, onOpen: { try await $0.send(subscribe) }, retry: backoff)
        for try await message in messages {
            guard let tick = Ticker(message), tick.productID == symbol.ticker else { continue }
            let bar = aggregator.withLock {
                $0.apply(trade: tick.price, size: tick.size, at: tick.time, timeframe: timeframe)
            }
            if let bar { continuation.yield(bar) }
        }
    }
}

// MARK: - Wire types

/// `[time, low, high, open, close, volume]`, time in epoch seconds.
private struct Candle: Decodable {
    let bar: Bar

    init(from decoder: any Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let time = try row.decode(Double.self)
        let low = try row.decode(Double.self)
        let high = try row.decode(Double.self)
        let open = try row.decode(Double.self)
        let close = try row.decode(Double.self)
        let volume = try row.decode(Double.self)
        bar = Bar(
            time: Date(timeIntervalSince1970: time), open: open, high: high, low: low, close: close, volume: volume)
    }
}

private struct Product: Decodable {
    let id: String
    let baseCurrency: String
    let quoteCurrency: String
    let quoteIncrement: String
    let status: String

    private enum CodingKeys: String, CodingKey {
        case id, status
        case baseCurrency = "base_currency"
        case quoteCurrency = "quote_currency"
        case quoteIncrement = "quote_increment"
    }

    func info(source: String) -> SymbolInfo {
        SymbolInfo(
            symbol: Symbol(id, source: source), name: "\(baseCurrency) / \(quoteCurrency)", exchange: "Coinbase",
            kind: .crypto, priceIncrement: Double(quoteIncrement), timeframes: SupportedTimeframes(finest: .oneMinute))
    }
}

private struct Subscribe: Encodable {
    let type = "subscribe"
    let productIDs: [String]
    let channels = ["ticker"]

    init(productID: String) { productIDs = [productID] }

    private enum CodingKeys: String, CodingKey {
        case type, channels
        case productIDs = "product_ids"
    }

    func text() throws -> String { String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
}

/// One `ticker` message; any other message type fails to parse and is skipped.
private struct Ticker {
    let productID: String
    let price: Double
    let size: Double
    let time: Date

    init?(_ message: String) {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(message.utf8)),
            raw.type == "ticker", let productID = raw.productID, let price = raw.price.flatMap(Double.init),
            let time = raw.time.flatMap(Self.parse)
        else { return nil }
        self.productID = productID
        self.price = price
        self.size = raw.lastSize.flatMap(Double.init) ?? 0
        self.time = time
    }

    private struct Raw: Decodable {
        let type: String
        let productID: String?
        let price: String?
        let lastSize: String?
        let time: String?

        private enum CodingKeys: String, CodingKey {
            case type, price, time
            case productID = "product_id"
            case lastSize = "last_size"
        }
    }

    private static func parse(_ text: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) ?? (try? Date(text, strategy: .iso8601))
    }
}
