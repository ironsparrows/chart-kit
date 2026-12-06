import ChartKit
import SwiftUI

/// The demo's market screen: one chart over Hyperliquid and an offline synthetic source.
struct ContentView: View {
    @State private var controller: ChartController
    @State private var notice: String?
    @State private var screenshot: Screenshot?

    init(controller: ChartController? = nil) {
        _controller = State(initialValue: controller ?? .demo)
    }

    var body: some View {
        NavigationStack {
            ChartView(controller)
                .ignoresSafeArea(edges: .bottom)
                .toolbar {
                    DemoActions(
                        controller: controller, onError: { notice = $0 }, onScreenshot: { screenshot = Screenshot(image: $0) })
                }
        }
        .task {
            for await failure in controller.dataSourceErrors() {
                notice = "\(failure.source): \(failure.message)"
            }
        }
        .alert("Chart", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(notice ?? "")
        }
        .sheet(item: $screenshot) { screenshot in
            NavigationStack {
                screenshot.image
                    .resizable()
                    .scaledToFit()
                    .padding()
                    .toolbar {
                        ShareLink(item: screenshot.image, preview: SharePreview("Chart screenshot", image: screenshot.image))
                    }
            }
        }
    }
}

/// A screenshot waiting to be shared.
private struct Screenshot: Identifiable {
    let id = UUID()
    let image: Image
}

extension ChartController {
    /// Hyperliquid and offline data on BTC, with the chart's state kept between launches.
    static var demo: ChartController {
        ChartController(
            dataSources: [HyperliquidSource(), SyntheticSource()],
            symbol: "HYPERLIQUID:BTC",
            timeframe: .oneHour,
            configuration: .init(
                initialIndicators: [.volume, .rsi()],
                stateStore: .file(at: .applicationSupportDirectory.appending(path: "ChartKitDemo/chart.json"))))
    }
}

#Preview {
    ContentView(controller: ChartController(dataSource: SyntheticSource(), symbol: "DEMO:RANDOM", timeframe: .oneHour))
}
