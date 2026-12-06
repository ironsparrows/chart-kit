import ChartKit
import Foundation
import HyperliquidKit

/// Hyperliquid perpetuals as a ChartKit `MarketDataSource`, built on HyperliquidKit.
///
/// This is the demo's example of a custom source: an app implements `name` and `bars(for:)`, and
/// adds `liveBars`, `symbols()` and `symbolInfo` where its venue offers them. Symbols look like
/// `HYPERLIQUID:BTC`. Timeframes Hyperliquid has no candle for throw `timeframeUnavailable`;
/// nothing is aggregated.
nonisolated struct HyperliquidSource: MarketDataSource {
    let name = "HYPERLIQUID"
    let displayName = "Hyperliquid"

    private let client: Hyperliquid.Client

    init(client: Hyperliquid.Client = Hyperliquid.Client()) {
        self.client = client
    }

    /// Hyperliquid answers at most the latest 5000 candles.
    private static let maxCandles = 5_000
    private static let defaultLimit = 300

    // MARK: - Timeframes

    /// The candle intervals Hyperliquid serves, matched by unit and count: `1w` only for weeks,
    /// `1M` only for months.
    private static let intervals: [(Timeframe, Hyperliquid.Candle.Interval)] = [
        (.minutes(1), .oneMinute), (.minutes(3), .threeMinutes), (.minutes(5), .fiveMinutes),
        (.minutes(15), .fifteenMinutes), (.minutes(30), .thirtyMinutes),
        (.hours(1), .oneHour), (.hours(2), .twoHours), (.hours(4), .fourHours),
        (.hours(8), .eightHours), (.hours(12), .twelveHours),
        (.days(1), .oneDay), (.days(3), .threeDays),
        (.weeks(1), .oneWeek), (.months(1), .oneMonth),
    ]

    private static func interval(for timeframe: Timeframe) throws -> Hyperliquid.Candle.Interval {
        if let match = intervals.first(where: { $0.0 == timeframe }) { return match.1 }
        let target = seconds(timeframe)
        let suggested = intervals.map(\.0).min { abs(seconds($0) - target) < abs(seconds($1) - target) }
        throw MarketDataError.timeframeUnavailable(finest: .oneMinute, suggested: suggested)
    }

    private static func seconds(_ timeframe: Timeframe) -> Double {
        Double(timeframe.duration.components.seconds)
    }

    // MARK: - Symbols

    /// Every perpetual on Hyperliquid's first perp DEX that is not delisted.
    func symbols() async throws -> [SymbolInfo] {
        try await client.market.perpetuals(dex: .first).filter { !$0.isDelisted }.map(info)
    }

    /// Facts about a listed perpetual, or `nil` for any other.
    func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? {
        try await symbols().first { $0.symbol.ticker == symbol.ticker }
    }

    /// Prices show at most `6 - szDecimals` decimals on a perpetual.
    private func info(_ perpetual: Hyperliquid.Perpetual) -> SymbolInfo {
        let decimals = max(0, 6 - perpetual.sizeDecimals)
        return SymbolInfo(
            symbol: Symbol(perpetual.coin.name, source: name), name: "\(perpetual.coin.name) perpetual",
            exchange: displayName, kind: .crypto, priceIncrement: pow(10, -Double(decimals)),
            timeframes: SupportedTimeframes(finest: .oneMinute, preferred: .oneHour,
                                            only: Self.intervals.map(\.0)))
    }

    // MARK: - History

    /// Fetches bars oldest first from the candle snapshot.
    ///
    /// Without `range.from` and `range.limit` it returns the latest 300 bars. Hyperliquid keeps
    /// only the latest 5000 candles, so older bars are never returned.
    func bars(for request: BarRequest) async throws -> [Bar] {
        let interval = try Self.interval(for: request.timeframe)
        let span = Self.seconds(request.timeframe)
        let end = request.range.to ?? Date.now
        let limit = max(0, min(request.range.limit ?? (request.range.from == nil ? Self.defaultLimit : Self.maxCandles),
                               Self.maxCandles))
        // One extra bar covers a partial bucket.
        let start = request.range.from ?? end.addingTimeInterval(-Double(limit + 1) * span)
        do {
            let candles = try await client.market.candles(
                Hyperliquid.Coin(request.symbol.ticker), interval: interval, from: start, to: end)
            let bars = candles.map(Self.bar).sorted { $0.time < $1.time }
                .filter { $0.time >= start && $0.time <= end }
            return Array(request.range.from == nil ? bars.suffix(limit) : bars.prefix(limit))
        } catch let error as Hyperliquid.ClientError
            where error.reason == .unknownCoin || error.reason == .unsupportedMarket {
            throw MarketDataError.symbolNotFound(request.symbol)
        }
    }

    private static func bar(_ candle: Hyperliquid.Candle) -> Bar {
        func double(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
        return Bar(
            time: candle.openTime, open: double(candle.open), high: double(candle.high),
            low: double(candle.low), close: double(candle.close), volume: double(candle.volume))
    }

    // MARK: - Live

    /// Streams the forming bar from Hyperliquid's `candle` WebSocket channel.
    ///
    /// Each stream opens its own connection and closes it when the stream ends or is cancelled.
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { continuation in
            let interval: Hyperliquid.Candle.Interval
            do { interval = try Self.interval(for: timeframe) } catch {
                continuation.finish(throwing: error)
                return
            }
            let client = Hyperliquid.Client()
            let task = Task {
                do {
                    for try await candle in client.stream.candles(Hyperliquid.Coin(symbol.ticker), interval: interval) {
                        continuation.yield(Self.bar(candle))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as Hyperliquid.ClientError
                    where error.reason == .unknownCoin || error.reason == .unsupportedMarket {
                    continuation.finish(throwing: MarketDataError.symbolNotFound(symbol))
                } catch {
                    continuation.finish(throwing: error)
                }
                await client.stream.disconnect()
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task { await client.stream.disconnect() }
            }
        }
    }
}
