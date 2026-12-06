import ChartKit
import Foundation

/// Offline random-walk prices as a ChartKit `MarketDataSource`.
///
/// The demo's second source: it needs no network, so a chart can show several sources and the preview
/// works anywhere. Symbols look like `DEMO:RANDOM`. Prices are a pure function of time, so history is
/// the same for every timeframe and request, and the live stream continues it.
nonisolated struct SyntheticSource: MarketDataSource {
    let name = "DEMO"
    let displayName = "Demo"

    /// Ticker to seed. The seed shifts the walk so each symbol looks different.
    private static let seeds: [String: UInt64] = ["RANDOM": 1, "DRIFT": 2]
    private static let defaultLimit = 300
    private static let samplesPerBar = 24

    // MARK: - Symbols

    func symbols() async throws -> [SymbolInfo] {
        Self.seeds.keys.sorted().map(info)
    }

    func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? {
        Self.seeds[symbol.ticker] == nil ? nil : info(symbol.ticker)
    }

    private func info(_ ticker: String) -> SymbolInfo {
        SymbolInfo(
            symbol: Symbol(ticker, source: name), name: "\(ticker.capitalized) random walk",
            exchange: displayName, kind: .crypto, priceIncrement: 0.01,
            timeframes: SupportedTimeframes(finest: .minutes(1), preferred: .oneHour))
    }

    // MARK: - History

    func bars(for request: BarRequest) async throws -> [Bar] {
        let seed = try Self.seed(for: request.symbol)
        let span = Self.seconds(request.timeframe)
        let end = request.range.to ?? Date.now
        let limit = request.range.limit ?? Self.defaultLimit
        let firstBucket = request.range.from.map { Self.bucket(of: $0, span: span) }
            ?? Self.bucket(of: end, span: span) - Double(limit - 1) * span
        var bars: [Bar] = []
        var start = firstBucket
        while start <= end.timeIntervalSince1970, bars.count < max(limit, 0) {
            bars.append(Self.bar(seed: seed, start: start, span: span, until: start + span))
            start += span
        }
        return bars
    }

    // MARK: - Live

    /// Yields the forming bar about once per second; a new bar starts when the bucket rolls over.
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { continuation in
            let seed: UInt64
            do { seed = try Self.seed(for: symbol) } catch {
                continuation.finish(throwing: error)
                return
            }
            let span = Self.seconds(timeframe)
            let task = Task {
                while !Task.isCancelled {
                    let now = Date.now.timeIntervalSince1970
                    let start = Self.bucket(of: Date(timeIntervalSince1970: now), span: span)
                    continuation.yield(Self.bar(seed: seed, start: start, span: span, until: now))
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Prices

    private static func seed(for symbol: Symbol) throws -> UInt64 {
        guard let seed = seeds[symbol.ticker] else { throw MarketDataError.symbolNotFound(symbol) }
        return seed
    }

    private static func seconds(_ timeframe: Timeframe) -> Double {
        Double(timeframe.duration.components.seconds)
    }

    private static func bucket(of date: Date, span: Double) -> Double {
        (date.timeIntervalSince1970 / span).rounded(.down) * span
    }

    /// The bar opening at `start`, drawn from the price path up to `until` (`start + span` for a closed bar).
    private static func bar(seed: UInt64, start: Double, span: Double, until: Double) -> Bar {
        let covered = max(until - start, 0)
        let prices = (0...samplesPerBar).map { price(seed: seed, at: start + covered * Double($0) / Double(samplesPerBar)) }
        let volume = 50 + 450 * noise(seed &+ 99, Int(start / span)) * (1 + abs(prices.last! - prices[0]))
        return Bar(
            time: Date(timeIntervalSince1970: start), open: prices[0], high: prices.max()!,
            low: prices.min()!, close: prices.last!, volume: volume * covered / span)
    }

    /// A smooth walk: two slow waves plus value noise on a one-minute lattice.
    private static func price(seed: UInt64, at time: Double) -> Double {
        let lattice = time / 60
        let cell = Int(lattice.rounded(.down))
        let fraction = lattice - Double(cell)
        let blend = fraction * fraction * (3 - 2 * fraction)
        let jitter = noise(seed, cell) * (1 - blend) + noise(seed, cell + 1) * blend
        let drift = seed == 2 ? time / 86_400 * 0.5 : 0
        return 1_000 + 80 * sin(time / 86_400 * 2 + Double(seed)) + 25 * sin(time / 5_400)
            + 6 * (jitter - 0.5) + drift
    }

    /// Deterministic noise in `0..<1` for a lattice cell (SplitMix64).
    private static func noise(_ seed: UInt64, _ cell: Int) -> Double {
        var value = seed &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(bitPattern: Int64(cell)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value >> 11) / Double(1 << 53)
    }
}
