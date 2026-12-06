import ChartKit
import Foundation

/// The demo's chart setup.
enum DemoChart {
    /// Hyperliquid and offline data on BTC, with the chart's state kept between launches.
    static func makeController() -> ChartController {
        ChartController(
            dataSources: [HyperliquidSource(), SyntheticSource()],
            symbol: "HYPERLIQUID:BTC",
            timeframe: .oneHour,
            configuration: .init(
                initialIndicators: [.volume, .rsi()],
                stateStore: .file(at: .applicationSupportDirectory.appending(path: "ChartKitDemo/chart.json"))))
    }
}
