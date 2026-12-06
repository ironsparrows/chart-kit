# ChartKit

A full trading chart for SwiftUI on iOS and macOS, driven entirely from Swift.

ChartKit runs [Vela](https://velacharts.dev), LuxAlgo's open-source chart engine, in a locked-down web view and wraps it in one SwiftUI view, one observable controller and one data protocol:

- `ChartView` shows the chart, with loading, no-data and failure overlays.
- `ChartController` holds the symbol, timeframe, series style, theme, indicators, drawings and panes as observable Swift state, and runs every command with `async` and typed errors.
- `MarketDataSource` is how your app supplies symbols, history and live bars. A chart can use several sources at once.

The web view never reaches the network: it loads only ChartKit's bundled files, and every bar comes from your Swift code.

## Requirements

- iOS 18 or later, or macOS 15 or later
- Xcode 27 (Swift 6.4)

ChartKit has no runtime dependencies.

## Installation

Add the package with Swift Package Manager and depend on the `ChartKit` product:

```swift
dependencies: [
    // Replace OWNER with the repository's owner, and `branch: "main"` with `from:` a version once one is tagged.
    .package(url: "https://github.com/OWNER/chart-kit.git", branch: "main"),
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "ChartKit", package: "chart-kit")]),
]
```

In Xcode, choose **File > Add Package Dependencies…**, enter the repository URL and add `ChartKit` to your app target.

## Quick start

```swift
import ChartKit
import SwiftUI

struct MarketApp: App {
    @State private var chart = ChartController(
        dataSource: ExchangeSource(),
        symbol: "EXCHANGE:BTCUSD",
        timeframe: .oneHour,
        configuration: ChartConfiguration(
            initialIndicators: [.volume, .rsi(length: 14)],
            stateStore: .file(at: .applicationSupportDirectory.appending(path: "chart.json"))
        )
    )

    var body: some Scene {
        WindowGroup {
            ChartView(chart)
        }
    }
}
```

Put the controller in your app's `@main` type, as `MarketApp` does here, or in another model that lives as long as the screen, and pass it down. The controller owns the chart's web view, and SwiftUI evaluates a view's `@State` initial value each time the view is rebuilt, so a controller created inside a view would build and throw away a web view on every rebuild. `ExchangeSource` is your data source, shown in the next section. `ChartView` starts the chart when it appears, and rebuilding it never reloads the chart. Call `chart.prepare()` to warm the chart up before its view appears.

Set a property to change the chart, and read it to follow changes the user makes in the chart:

```swift
chart.symbol = "EXCHANGE:ETHUSD"
chart.seriesStyle = .heikinAshi
try await chart.viewport.show(.oneWeek)
```

## Writing a data source

A data source needs a `name` and `bars(for:)`. This one reads candles from an HTTP API:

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

- `name` identifies the source in symbols (`EXCHANGE:BTCUSD`) and in saved state, so keep it stable. A symbol without a source reads from the chart's first source.
- The chart asks for the newest bars first, then for older pages ending at `range.to` as the user scrolls back.
- A sandboxed macOS app needs the outgoing connections entitlement, `com.apple.security.network.client`, for a source that uses `URLSession` and for symbol icons.
- Everything else has a default. `displayName` is `name`, `symbols()` lists nothing, `symbolInfo(for:)` knows nothing, and `liveBars(for:timeframe:)` polls `bars(for:)` every 5 seconds. Implement `symbols()` to fill the chart's symbol search, and `liveBars(for:timeframe:)` to stream updates.
- Throw `MarketDataError.timeframeUnavailable(finest:suggested:)` for a timeframe the source cannot serve, and the chart moves to the suggested one, if any. Any other error is reported by `chart.dataSourceErrors()`, and a market left without bars shows a no-data message with a Retry button.

Pass several sources with `ChartController(dataSources:symbol:timeframe:)`. The chart's symbol search covers all of them, and switching between them is a property change.

## The chart's own UI

ChartKit always shows Vela's full UI, so users can do everything by hand. Changes they make come back into the controller's properties.

- **Symbol search** lists every source's `symbols()`, with each source's `displayName` as the venue and each symbol's icon.
- **Timeframes** offers `ChartConfiguration.timeframes`.
- **Drawing tools** sit in a toolbar on wide layouts and in the bottom bar on compact ones. Each symbol keeps its own drawings, and copy and paste of drawings go through the system pasteboard.
- **Indicators** opens Vela's catalog of built-in indicators, each with its settings.
- **Screenshot** hands an image to `ChartConfiguration.share`: the share sheet on iOS and a save panel on macOS by default.
- **More** holds the chart type, comparing another symbol, undo and redo, and the screenshot on compact layouts.

There is also a chart settings panel and an object tree. The top bar leaves out the alerts bell, since alerts need a scripting engine, and the layout picker, since ChartKit shows a single chart.

## Saving state

Give the configuration a `stateStore` and the chart saves itself shortly after each change, then restores that state on the next launch: symbol, timeframe, style, colors, indicators, panes and the drawings of every symbol. ChartKit ships `.file(at:)` and `.userDefaults(key:)`, and any type that conforms to `ChartStateStore` works. `initialIndicators` are added only when the chart restored nothing. A saved state the chart cannot restore, such as one an older Vela wrote, is not lost: the store's `backUp()` keeps a copy before the chart saves over it, at the same path or key with `.bak` appended. To save and restore by hand, call `chart.snapshot()` and `chart.restore(_:)`; a `ChartSnapshot` is `Codable`.

## Demo app

`Demo/Demo.xcodeproj` is an iOS and macOS app that uses the local package. It shows a chart over two sources, keeps its state between launches and adds a few Swift-driven actions next to the chart's own UI.

- `Demo/Demo/HyperliquidSource.swift` is a real-world data source: Hyperliquid perpetuals with history, live candles, symbol search and timeframes Hyperliquid has no candle for. It uses the HyperliquidKit package, which only the demo depends on.
- `Demo/Demo/SyntheticSource.swift` serves offline random-walk prices, so the chart works without a network.

## Engine and version

ChartKit bundles Vela 0.11.1, the version recorded in `Sources/ChartKit/Engine/Vela/Web/VERSION`. The JavaScript bundle is built by `Scripts/build-vela-bundle.sh` and checked in, so apps never run npm. Vela is not yet 1.0, so ChartKit pins it exactly and upgrades it on purpose; [CONTRIBUTING.md](CONTRIBUTING.md) describes how. [ARCHITECTURE.md](ARCHITECTURE.md) explains how ChartKit and Vela talk to each other.

## Documentation

The DocC catalog in `Sources/ChartKit/Documentation.docc` covers getting started, writing a data source, indicators and drawings, saving state, and licensing. Build it in Xcode with **Product > Build Documentation**.

## Licensing

ChartKit is licensed under the [Apache License 2.0](LICENSE). Copyright 2026 The ChartKit Authors; see [NOTICE](NOTICE).

ChartKit bundles Vela 0.11.1 by LuxAlgo, which is also Apache-2.0, together with the JavaScript packages Vela depends on, each under its own licence (MIT or Apache-2.0). [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists every bundled package with its version and licence and reproduces Vela's NOTICE; the full licence texts are in [LICENSES/](LICENSES/).

An app that ships ChartKit must:

- include ChartKit's `LICENSE` and `NOTICE`, `THIRD_PARTY_NOTICES.md` and every licence text in `LICENSES/` in its acknowledgements or licences screen, since the MIT and Apache licences of the bundled packages require their text to travel with the app. These files are not copied into your app's bundle: take them from the ChartKit package checkout, the folder Xcode shows for ChartKit under Package Dependencies;
- keep Vela's attribution mark visible on every screen that shows a chart. ChartKit always draws the mark, never turns it off and has no API to hide it, so don't cover it with your own views. The mark's link is the only one that opens outside the app, through `ChartConfiguration.openURL`.

The bundle contains no AGPL code: Vela's AGPL scripting addon is not included, and neither is Vela Pro. The bundle script fails if either appears, or if any bundled package has a licence other than MIT, Apache-2.0, ISC, BSD-2-Clause or BSD-3-Clause.
