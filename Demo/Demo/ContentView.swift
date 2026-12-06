import ChartKit
import SwiftUI

/// The demo's market screen: one chart over Hyperliquid and an offline synthetic source.
struct ContentView: View {
    let controller: ChartController
    @State private var notice: Notice?
    @State private var screenshot: Screenshot?

    var body: some View {
        NavigationStack {
            ChartView(controller)
                .ignoresSafeArea(edges: .bottom)
                .toolbar {
                    DemoActions(
                        controller: controller, onError: { show($0) },
                        onScreenshot: { screenshot = Screenshot(image: $0) })
                }
        }
        .task {
            for await failure in controller.dataSourceErrors() {
                show("\(failure.source): \(failure.message)")
            }
        }
        .alert("Chart", isPresented: Binding(presenting: $notice), presenting: notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
        .sheet(item: $screenshot) { screenshot in
            NavigationStack {
                screenshot.image
                    .resizable()
                    .scaledToFit()
                    .padding()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { self.screenshot = nil }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(
                                item: screenshot.image,
                                preview: SharePreview("Chart screenshot", image: screenshot.image))
                        }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 360)
            #endif
        }
    }

    /// Shows `message`, unless the alert already shows it: a failing source repeats itself.
    private func show(_ message: String) {
        guard notice?.message != message else { return }
        notice = Notice(message: message)
    }
}

private struct Notice: Identifiable {
    let id = UUID()
    let message: String
}

extension Binding where Value == Bool {
    fileprivate init(presenting item: Binding<Notice?>) {
        self.init(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

/// A screenshot waiting to be shared.
private struct Screenshot: Identifiable {
    let id = UUID()
    let image: Image
}

#Preview {
    ContentView(
        controller: ChartController(dataSource: SyntheticSource(), symbol: "DEMO:RANDOM", timeframe: .oneHour))
}
