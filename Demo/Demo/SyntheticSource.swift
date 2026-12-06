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

    /// The walks on offer; each ticker is one case.
    private enum Series: String, CaseIterable {
        case random = "RANDOM"
        case drift = "DRIFT"

        /// Shifts the walk so each series looks different.
        var seed: UInt64 {
            switch self {
            case .random: 1
            case .drift: 2
            }
        }

        /// Price added per day on top of the waves.
        var drift: Double {
            switch self {
            case .random: 0
            case .drift: 0.5
            }
        }

        var summary: String {
            switch self {
            case .random: "Random walk"
            case .drift: "Random walk with an upward drift"
            }
        }

        init?(_ symbol: Symbol) { self.init(rawValue: symbol.ticker) }
    }
    private static let defaultLimit = 300
    private static let samplesPerBar = 24

    // MARK: - Symbols

    func symbols() async throws -> [SymbolInfo] {
        Series.allCases.map(info)
    }

    func symbolInfo(for symbol: Symbol) async throws -> SymbolInfo? {
        Series(symbol).map(info)
    }

    private func info(_ series: Series) -> SymbolInfo {
        SymbolInfo(
            symbol: Symbol(series.rawValue, source: name), name: series.summary,
            exchange: displayName, kind: .crypto, priceIncrement: 0.01,
            timeframes: SupportedTimeframes(finest: .minutes(1), preferred: .oneHour))
    }

    // MARK: - History

    /// Oldest first. With `range.from` it starts at the bar holding `from`; without, it returns the latest
    /// `limit` bars up to `range.to`. Nothing later than now is drawn.
    func bars(for request: BarRequest) async throws -> [Bar] {
        let series = try Self.series(for: request.symbol)
        let span = Self.seconds(request.timeframe)
        let end = min((request.range.to ?? .now).timeIntervalSince1970, Date.now.timeIntervalSince1970)
        let limit = max(request.range.limit ?? Self.defaultLimit, 0)
        let firstBucket = request.range.from.map { Self.bucket(of: $0, span: span) }
            ?? Self.bucket(of: Date(timeIntervalSince1970: end), span: span) - Double(max(limit - 1, 0)) * span
        var bars: [Bar] = []
        var start = firstBucket
        while start <= end, bars.count < limit {
            bars.append(Self.bar(series: series, start: start, span: span, until: min(start + span, end)))
            start += span
        }
        return bars
    }

    // MARK: - Live

    /// Yields the forming bar about once per second; a new bar starts when the bucket rolls over.
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { continuation in
            let series: Series
            do { series = try Self.series(for: symbol) } catch {
                continuation.finish(throwing: error)
                return
            }
            let span = Self.seconds(timeframe)
            let task = Task {
                while !Task.isCancelled {
                    let now = Date.now.timeIntervalSince1970
                    let start = Self.bucket(of: Date(timeIntervalSince1970: now), span: span)
                    continuation.yield(Self.bar(series: series, start: start, span: span, until: now))
                    try? await Task.sleep(for: .seconds(1))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Prices

    private static func series(for symbol: Symbol) throws -> Series {
        guard let series = Series(symbol) else { throw MarketDataError.symbolNotFound(symbol) }
        return series
    }

    private static func seconds(_ timeframe: Timeframe) -> Double {
        Double(timeframe.duration.components.seconds)
    }

    private static func bucket(of date: Date, span: Double) -> Double {
        (date.timeIntervalSince1970 / span).rounded(.down) * span
    }

    /// The bar opening at `start`, drawn from the price path up to `until` (`start + span` for a closed bar).
    private static func bar(series: Series, start: Double, span: Double, until: Double) -> Bar {
        let covered = max(until - start, 0)
        let open = price(series, at: start)
        var bar = Bar(time: Date(timeIntervalSince1970: start), open: open, high: open, low: open, close: open)
        for step in 1...samplesPerBar {
            let price = price(series, at: start + covered * Double(step) / Double(samplesPerBar))
            bar.high = max(bar.high, price)
            bar.low = min(bar.low, price)
            bar.close = price
        }
        let activity = 50 + 450 * noise(series.seed &+ 99, Int(start / span)) * (1 + abs(bar.close - open))
        bar.volume = activity * covered / span
        return bar
    }

    /// A smooth walk: two slow waves plus value noise on a one-minute lattice.
    private static func price(_ series: Series, at time: Double) -> Double {
        let lattice = time / 60
        let cell = Int(lattice.rounded(.down))
        let fraction = lattice - Double(cell)
        let blend = fraction * fraction * (3 - 2 * fraction)
        let jitter = noise(series.seed, cell) * (1 - blend) + noise(series.seed, cell + 1) * blend
        return 1_000 + 80 * sin(time / 86_400 * 2 + Double(series.seed)) + 25 * sin(time / 5_400)
            + 6 * (jitter - 0.5) + series.drift * time / 86_400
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
