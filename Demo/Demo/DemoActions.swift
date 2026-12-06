import ChartKit
import SwiftUI

/// Programmatic actions on the chart, as one toolbar menu. The chart's own toolbar handles search,
/// timeframes and drawing tools; these show what the `ChartController` API can do from app code.
struct DemoActions: View {
    let controller: ChartController
    let onError: (String) -> Void
    let onScreenshot: (Image) -> Void

    var body: some View {
        Menu("Actions", systemImage: "ellipsis.circle") {
            Button("Add RSI", systemImage: "waveform.path.ecg") {
                perform { _ = try await controller.indicators.add(.rsi()) }
            }
            Button("Draw trend line", systemImage: "line.diagonal") {
                perform { try await controller.drawings.begin(.trendLine) }
            }
            Button("Last week", systemImage: "calendar") {
                perform { try await controller.viewport.show(.oneWeek) }
            }
            Button("Share screenshot", systemImage: "camera") {
                perform {
                    let image = try await controller.screenshot()
                    onScreenshot(Image(decorative: image, scale: 1))
                }
            }
            Divider()
            Button("Reset", systemImage: "arrow.counterclockwise", role: .destructive) {
                perform {
                    try await controller.drawings.removeAll()
                    for indicator in controller.indicators.all {
                        try await controller.indicators.remove(indicator.id)
                    }
                }
            }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch let error as ChartError { onError(error.message) } catch { onError(error.localizedDescription) }
        }
    }
}
