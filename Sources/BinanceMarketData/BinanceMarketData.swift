@_exported public import ChartKitCore
public import Foundation
package import MarketData

/// Binance spot or USDⓈ-M futures as a `MarketDataSource`.
///
/// Timeframes Binance does not serve are aggregated from the largest native interval that
/// divides them. Spot falls back to `binance.us` when Binance answers 451 or 403.
public struct BinanceMarketData: MarketDataSource {
    /// Which Binance market to read.
    public struct Market: Hashable, Sendable {
        let restBase: URL
        let fallbackBase: URL?
        let streamBase: String
        let kind: SymbolInfo.Kind

        /// Spot pairs.
        public static let spot = Market(
            restBase: URL(string: "https://api.binance.com/api/v3")!,
            fallbackBase: URL(string: "https://api.binance.us/api/v3")!,
            streamBase: "wss://stream.binance.com:9443/ws",
            kind: .crypto)

        /// USDⓈ-M perpetual and delivery futures.
        public static let usdMarginedFutures = Market(
            restBase: URL(string: "https://fapi.binance.com/fapi/v1")!,
            fallbackBase: nil,
            streamBase: "wss://fstream.binance.com/ws",
            kind: .futures)
    }

    /// `"BINANCE"`.
    public let name = "BINANCE"
    /// `"Binance"`.
    public let displayName = "Binance"

    private let market: Market
    private let session: URLSession
    private let connector: any WebSocketConnector

    private static let pageLimit = 1_000

    /// Creates a source for `market`; HTTP goes through `session`.
    public init(market: Market = .spot, session: URLSession = .shared) {
        self.init(market: market, session: session, connector: URLSessionWebSocketConnector(session: session))
    }

    package init(market: Market = .spot, session: URLSession, connector: any WebSocketConnector) {
        self.market = market
        self.session = session
        self.connector = connector
    }

    // MARK: - Symbols

    /// Every symbol in `TRADING` status, with its tick size.
    public func symbols() async throws -> [SymbolInfo] {
        let info: BinanceExchangeInfo = try await get("exchangeInfo")
        return info.symbols.filter { $0.status == "TRADING" }.map(symbolInfo)
    }

    /// Facts about one symbol, or `nil` when it is unknown or not trading.
    public func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? {
        let info: BinanceExchangeInfo
        do {
            info = try await get("exchangeInfo", query: [URLQueryItem(name: "symbol", value: symbol.ticker)])
        } catch let error as HTTPStatusError where error.status == 400 {
            return nil
        }
        return info.symbols.first { $0.symbol == symbol.ticker && $0.status == "TRADING" }.map(symbolInfo)
    }

    private func symbolInfo(_ entry: BinanceExchangeInfo.Entry) -> SymbolInfo {
        SymbolInfo(
            symbol: Symbol(entry.symbol, source: name),
            name: "\(entry.baseAsset) / \(entry.quoteAsset)",
            exchange: displayName,
            kind: market.kind,
            priceIncrement: entry.tickSize,
            timeframes: SupportedTimeframes(finest: .oneMinute))
    }

    // MARK: - History

    /// Klines at the request's timeframe, oldest first. Over 1,000 bars take several calls.
    public func bars(for request: BarRequest) async throws -> [Bar] {
        let timeframe = request.timeframe
        guard let interval = BinanceInterval.best(for: timeframe) else {
            throw MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: .oneMinute)
        }
        let ratio = interval.ratio(to: timeframe)
        let wanted = request.range.limit
        // One extra bucket of native bars so the oldest aggregated bar is not cut short.
        let need = wanted.map { $0 * ratio + (ratio > 1 ? ratio : 0) } ?? Self.pageLimit
        let native = try await klines(
            request.symbol, interval: interval, from: request.range.from, to: request.range.to, count: need)
        guard ratio > 1 else { return native }
        let merged = BarAggregator.aggregate(native, from: interval.timeframe, to: timeframe)
        guard let wanted else { return merged }
        return request.range.from == nil ? Array(merged.suffix(wanted)) : Array(merged.prefix(wanted))
    }

    /// Pages forward from `from` when it is set, otherwise backwards from `to` (or now).
    private func klines(
        _ symbol: Symbol, interval: BinanceInterval, from: Date?, to: Date?, count: Int
    ) async throws -> [Bar] {
        var result: [Bar] = []
        var start = from.map(Self.milliseconds)
        var end = to.map(Self.milliseconds)
        while result.count < count {
            let size = min(Self.pageLimit, count - result.count)
            var query = [
                URLQueryItem(name: "symbol", value: symbol.ticker),
                URLQueryItem(name: "interval", value: interval.code),
                URLQueryItem(name: "limit", value: String(size)),
            ]
            if let start { query.append(URLQueryItem(name: "startTime", value: String(start))) }
            if let end { query.append(URLQueryItem(name: "endTime", value: String(end))) }
            let page: [Bar]
            do {
                page = try await get("klines", query: query, as: [BinanceKline].self).map(\.bar).sorted { $0.time < $1.time }
            } catch let error as HTTPStatusError where error.status == 400 && error.body.contains("-1121") {
                throw MarketDataError.symbolNotFound(symbol)
            }
            guard let first = page.first, let last = page.last else { break }
            if from == nil {
                result = page + result
                end = Self.milliseconds(first.time) - 1
            } else {
                result += page
                start = Self.milliseconds(last.time) + 1
            }
            if page.count < size { break }
        }
        return result
    }

    // MARK: - Live

    /// Streams the symbol's kline updates, open or closed.
    ///
    /// Timeframes Binance lacks are built from the native stream, seeded with the native bars
    /// already in the forming bar.
    public func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        guard let interval = BinanceInterval.best(for: timeframe),
            let url = URL(string: "\(market.streamBase)/\(symbol.ticker.lowercased())@kline_\(interval.code)")
        else {
            return AsyncThrowingStream { $0.finish(throwing: MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: .oneMinute)) }
        }
        let messages = reconnectingMessages(url: url, connector: connector, onOpen: { _ in })
        let ratio = interval.ratio(to: timeframe)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var parts: [Date: Bar] = [:]
                    if ratio > 1 {
                        let seed = try await klines(symbol, interval: interval, from: nil, to: nil, count: ratio)
                        parts = Dictionary(seed.map { ($0.time, $0) }, uniquingKeysWith: { $1 })
                    }
                    for try await message in messages {
                        guard let event = try? JSONDecoder().decode(BinanceKlineEvent.self, from: Data(message.utf8)) else { continue }
                        guard ratio > 1 else {
                            continuation.yield(event.bar)
                            continue
                        }
                        parts[event.bar.time] = event.bar
                        let merged = BarAggregator.aggregate(Array(parts.values), from: interval.timeframe, to: timeframe)
                        if let forming = merged.last {
                            // Drop native bars of earlier buckets.
                            parts = parts.filter { $0.key >= forming.time }
                            continuation.yield(forming)
                        }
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

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type = T.self) async throws -> T {
        let primary = HTTPJSONClient(baseURL: market.restBase, session: session)
        do {
            return try await primary.get(path, query: query)
        } catch let error as HTTPStatusError where [451, 403].contains(error.status) {
            guard let fallback = market.fallbackBase else { throw error }
            return try await HTTPJSONClient(baseURL: fallback, session: session).get(path, query: query)
        }
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }
}
