public import SwiftUI

/// Shows the chart a controller drives, with a progress, no-data or failure overlay while it has nothing to draw.
///
/// The controller owns the chart's view, so rebuilding this view never reloads the chart.
@MainActor
public struct ChartView: View {
    private let controller: ChartController
    @Environment(\.colorScheme) private var colorScheme

    /// Creates a view that shows `controller`'s chart.
    public init(_ controller: ChartController) {
        self.controller = controller
    }

    public var body: some View {
        PlatformChartView(view: controller.engine.platformView)
            .overlay { overlay }
            .task { await controller.start() }
            .onChange(of: colorScheme, initial: true) { _, scheme in
                controller.appearanceChanged(isDark: scheme == .dark)
            }
    }

    @ViewBuilder private var overlay: some View {
        switch controller.phase {
        case .starting, .loading:
            ProgressView()
        case .ready:
            EmptyView()
        case .noData:
            ContentUnavailableView {
                Label("No data", systemImage: "chart.xyaxis.line")
            } actions: {
                Button("Retry") { Task { await controller.reload() } }
            }
        case .failed(let error):
            ContentUnavailableView {
                Label("The chart failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                Button("Reload") { Task { await controller.reload() } }
            }
        }
    }
}

#if canImport(UIKit)
@MainActor
private struct PlatformChartView: UIViewRepresentable {
    let view: UIView

    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#elseif canImport(AppKit)
@MainActor
private struct PlatformChartView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif

/// Serves synthetic hourly bars so the preview needs no network.
private struct PreviewSource: MarketDataSource {
    let name = "PREVIEW"

    func bars(for request: BarRequest) async throws -> [Bar] {
        let hour = 3_600.0
        let latest = (Date().timeIntervalSince1970 / hour).rounded(.down) * hour
        return (0..<300).map { index in
            let wave = 100 + 10 * sin(Double(index) / 12)
            return Bar(
                time: Date(timeIntervalSince1970: latest - Double(299 - index) * hour),
                open: wave, high: wave + 2, low: wave - 2, close: wave + 1, volume: 10)
        }
    }

    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        AsyncThrowingStream { _ in }
    }
}

#Preview {
    ChartView(ChartController(dataSource: PreviewSource(), symbol: "PREVIEW:SYNTH", timeframe: .oneHour))
}
