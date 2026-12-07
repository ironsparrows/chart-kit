# Getting Started with ChartKit

Show a chart in a SwiftUI view, then drive it from Swift.

## Overview

A chart needs three things: a data source, a ``ChartController`` that reads from it, and a ``ChartView`` that shows the controller's chart.

### Add the package

Add ChartKit with Swift Package Manager and depend on its `ChartKit` product. It supports iOS 18 and macOS 15, needs Xcode 27, and has no runtime dependencies.

### Show a chart

Create the controller once, in your app's `@main` type or another model that lives as long as the screen, and pass it down:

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

`ExchangeSource` is a ``MarketDataSource`` of your own; <doc:WritingADataSource> builds it. A symbol such as `EXCHANGE:BTCUSD` names its source before the colon, and a symbol without one reads from the first source.

The controller owns the chart's web view. SwiftUI evaluates a view's `@State` initial value each time the view is rebuilt, so a controller created inside a view would build and throw away a web view on every rebuild. ``ChartView`` starts the chart when it appears, and rebuilding it never reloads the chart. The first chart of a launch can take a moment while the system starts the web content process; call ``ChartController/prepare()`` early, before the view appears, to have it ready sooner.

``ChartConfiguration`` holds the options that stay fixed while the chart runs: the layout, the timeframes the chart offers, the locale and time zone, the indicators of a new chart, where state is saved, and what the attribution link and the screenshot button do.

### Use the chart's own controls

The chart always shows Vela's full UI:

- symbol search over every data source, with each source's ``MarketDataSource/displayName`` as the venue;
- the timeframes in ``ChartConfiguration/timeframes``;
- the chart type, comparing another symbol, and undo and redo;
- Vela's catalog of built-in indicators, each with its settings;
- drawing tools, in a toolbar on wide layouts and in the bottom bar on compact ones;
- a chart settings panel and an object tree;
- a screenshot button, which hands the image to ``ChartConfiguration/share``.

On compact layouts the More menu gathers the chart type, comparing, undo and redo, and the screenshot. ``ChartConfiguration/layoutMode`` picks the compact or regular arrangement, or follows the available width.

### Drive the chart from Swift

The controller's ``ChartController/symbol``, ``ChartController/timeframe``, ``ChartController/seriesStyle`` and ``ChartController/theme`` are settable. Setting one changes the chart, and a change the user makes in the chart comes back into the property:

```swift
chart.symbol = "EXCHANGE:ETHUSD"
chart.seriesStyle = .heikinAshi
try await chart.viewport.show(.oneWeek)
```

The controller is observable, so SwiftUI controls can bind to it:

```swift
struct TimeframePicker: View {
    @Bindable var chart: ChartController

    var body: some View {
        Picker("Timeframe", selection: $chart.timeframe) {
            Text("1h").tag(Timeframe.oneHour)
            Text("4h").tag(Timeframe.fourHours)
            Text("1D").tag(Timeframe.oneDay)
        }
    }
}
```

Commands are grouped by area: ``ChartController/indicators``, ``ChartController/drawings``, ``ChartController/panes`` and ``ChartController/viewport``. Each runs after the commands sent before it and throws ``ChartError``. See <doc:IndicatorsAndDrawings>.

### Follow the chart's phase

``ChartController/phase`` says where the chart is in loading its data. ``ChartView`` shows a progress indicator while it is ``ChartPhase/starting`` or ``ChartPhase/loading``. When the market has no bars because its source failed, the phase is ``ChartPhase/noData`` and the view offers a Retry button. When the chart cannot run at all, the phase is ``ChartPhase/failed(_:)`` and the view offers a Reload button. Retry asks the data source for the market again; Reload calls ``ChartController/reload()``, which restarts the chart.

### Listen to events

Events too frequent to be state come as streams: ``ChartController/crosshairMoves()``, ``ChartController/taps()`` and ``ChartController/dataSourceErrors()``. Each call returns a new stream, so several parts of an app can listen at once:

```swift
for await failure in chart.dataSourceErrors() {
    print("\(failure.source) failed on \(failure.symbol): \(failure.message)")
}
```

``ChartController/visibleRange`` holds the time span on screen.

### Theme the chart

``ChartTheme/automatic``, the default, follows the system appearance. ``ChartTheme/dark`` and ``ChartTheme/light`` fix it, and ``ChartTheme/custom(_:)`` draws the chart in your own colors and font.
