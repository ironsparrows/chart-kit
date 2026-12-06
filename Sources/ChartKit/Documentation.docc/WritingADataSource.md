# Writing a Data Source

Feed a chart from your own market data.

## Overview

A chart gets every symbol, bar and live update from the ``MarketDataSource`` values you give its controller. A source needs only a ``MarketDataSource/name`` and ``MarketDataSource/bars(for:)``; the other requirements have defaults. ChartKit calls a source from tasks off the main actor, so a source is `Sendable`.

### Serve history

This source reads candles from an HTTP API:

```swift
import ChartKit
import Foundation

/// Candles from an HTTP API that answers rows of `[time in ms, open, high, low, close, volume]`, oldest first.
struct ExchangeSource: MarketDataSource {
    let name = "EXCHANGE"
    var session = URLSession.shared

    func bars(for request: BarRequest) async throws -> [Bar] {
        var query = [
            URLQueryItem(name: "symbol", value: request.symbol.ticker),
            URLQueryItem(name: "seconds", value: "\(request.timeframe.duration.components.seconds)"),
            URLQueryItem(name: "limit", value: "\(request.range.limit ?? 500)"),
        ]
        if let end = request.range.to {
            query.append(URLQueryItem(name: "end", value: "\(Int(end.timeIntervalSince1970 * 1_000))"))
        }
        let url = URL(string: "https://api.example.com/candles")!.appending(queryItems: query)
        let (data, _) = try await session.data(from: url)
        return try JSONDecoder().decode([[Double]].self, from: data).map(Self.bar)
    }

    static func bar(_ row: [Double]) throws -> Bar {
        guard row.count == 6 else { throw URLError(.cannotParseResponse) }
        return Bar(time: Date(timeIntervalSince1970: row[0] / 1_000),
                   open: row[1], high: row[2], low: row[3], close: row[4], volume: row[5])
    }
}
```

A sandboxed macOS app needs the outgoing connections entitlement, `com.apple.security.network.client`, for a source like this one, which uses `URLSession`, and for symbol icons.

A ``BarRequest`` names the ``Symbol``, the ``Timeframe`` and a range whose `from`, `to` and `limit` are each optional. The chart first asks for the newest bars with a limit, then for older pages ending at `to` as the user scrolls back. Return bars oldest first; the newest may be the one still forming. Each ``Bar`` is stamped with its opening time, and its volume is optional. The chart sorts what you return, keeps the last bar for each opening time and drops any bar with a value that is not finite.

### Name the source

``MarketDataSource/name`` identifies the source in symbols, as in `EXCHANGE:BTCUSD`, and in saved state, so keep it stable across releases. A symbol's source is matched to a source name ignoring case, and a symbol without a source reads from the chart's first source. The names of one chart's sources must differ. ``MarketDataSource/displayName``, which defaults to the name, is the venue the symbol search shows.

### Report what cannot be served

Throw ``MarketDataError/timeframeUnavailable(finest:suggested:)`` when the source has no bars at the requested timeframe: the chart moves to the suggested timeframe, if there is one. Throw ``MarketDataError/symbolNotFound(_:)`` for a symbol the source does not know.

Any error other than an unavailable timeframe is reported by ``ChartController/dataSourceErrors()`` as a ``DataSourceFailure``. When the market ends up without bars, the chart's phase becomes ``ChartPhase/noData`` and ``ChartView`` offers a Retry button. A source that answers with no bars and no error gives an empty chart, which is ready.

### Stream live bars

By default ``MarketDataSource/liveBars(for:timeframe:)`` polls ``MarketDataSource/bars(for:)`` every 5 seconds for the latest two bars. To stream instead, return an `AsyncThrowingStream` of bars: a bar with the same opening time as the forming bar updates it, and a later one starts a new bar.

```swift
extension ExchangeSource {
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        var url = URL(string: "wss://api.example.com/candles")!
        url.append(queryItems: [
            URLQueryItem(name: "symbol", value: symbol.ticker),
            URLQueryItem(name: "seconds", value: "\(timeframe.duration.components.seconds)"),
        ])
        let socket = session.webSocketTask(with: url)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    while true {
                        guard case .string(let text) = try await socket.receive() else { continue }
                        continuation.yield(try Self.bar(JSONDecoder().decode([Double].self, from: Data(text.utf8))))
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                socket.cancel(with: .goingAway, reason: nil)
            }
            socket.resume()
        }
    }
}
```

The chart opens a stream for each market it shows and cancels it when it no longer needs it, which runs the stream's `onTermination` handler. Bars that arrive faster than the screen refreshes are batched, keeping the newest bar for each opening time. A stream that ends or throws is reported by ``ChartController/dataSourceErrors()`` and opened again after a delay that grows from 1 to 30 seconds, for as long as the chart still shows that market.

### Fill the symbol search

``MarketDataSource/symbols()`` lists the symbols the chart's search offers, as ``SymbolInfo`` values. Give each a ``SymbolInfo/name`` and an ``SymbolInfo/exchange`` to show beside the ticker, and an ``SymbolInfo/iconURL`` for its icon. ChartKit fetches an `http` or `https` icon itself, accepts only images of up to 512 KB, and caches them in the app's caches folder.

``MarketDataSource/symbolInfo(for:)`` tells the chart about one symbol: its time zone, its ``TradingSession``, its price increment, the timeframes it offers and whether it has volume. Return `nil` to let the chart use its defaults.

### Use several sources

Pass several sources to ``ChartController/init(dataSources:symbol:timeframe:seriesStyle:theme:configuration:)``. The chart's symbol search covers all of them, and switching to a symbol of another source is a change of ``ChartController/symbol``.
