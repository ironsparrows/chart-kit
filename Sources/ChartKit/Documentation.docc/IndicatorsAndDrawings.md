# Indicators and Drawings

Add indicators, arrange their panes and draw on the chart from Swift.

## Overview

Users add indicators and drawings with the chart's own UI, and your code can do the same through ``ChartController/indicators``, ``ChartController/panes`` and ``ChartController/drawings``. Each of these lists what is on the chart, whoever added it, and updates as the chart changes. Every command waits for the chart to apply it and throws ``ChartError``, with ``ChartError/Code-swift.struct/engine`` when the chart rejects it, for example for an id that no longer exists.

### Add indicators

Describe an indicator with an ``IndicatorSpec``. Its factories cover common indicators with typed inputs, and ``IndicatorSpec/named(_:inputs:)`` adds any indicator the chart offers by its ``IndicatorKind``. Inputs you leave out keep the chart's defaults.

```swift
let rsi = try await chart.indicators.add(.rsi(length: 14))
try await chart.indicators.update(rsi, inputs: ["length": .int(21)])
try await chart.indicators.move(rsi, to: .newPane)

let catalog = try await chart.indicators.catalog()
if let supertrend = catalog.first(where: { $0.kind == "supertrend" }) {
    try await chart.indicators.add(.named(supertrend.kind, inputs: ["mult": .double(2.5)]))
}
```

``ChartIndicators/catalog()`` lists every indicator the chart offers as an ``IndicatorDescriptor``, with each input's key, title, kind, default value and allowed range. ``ChartIndicators/all`` lists the indicators on the chart, each with its current inputs, its visibility and its pane.

To start a new chart with indicators, set ``ChartConfiguration/initialIndicators``. They are added only when the chart did not restore saved state, so a restored chart never gets them twice.

### Arrange panes

The chart is a stack of panes: the price pane, ``Pane/ID/price``, and a study pane for each indicator drawn apart from the price. ``ChartPanes/all`` lists them from top to bottom. Move an indicator into another pane, or into a new one, with ``ChartIndicators/move(_:to:)``. ``ChartPanes`` moves, collapses, resizes and removes panes; removing a study pane removes its indicators, and the price pane cannot be removed.

### Draw

Arm a ``DrawingTool`` to let the user draw with it, or place a drawing yourself at ``ChartPoint`` anchors:

```swift
// Arm a tool: the user's next taps on the chart place the drawing.
try await chart.drawings.begin(.trendLine)

// Or place a drawing from Swift.
let level = try await chart.drawings.add(.horizontalLine, at: [ChartPoint(time: .now, price: 64_000)])
try await chart.drawings.setLocked(level, true)
```

``ChartDrawings/activeTool`` is the armed tool, which the user can also pick in the chart's toolbar. ``ChartDrawings`` moves, locks, hides and removes drawings, and undoes and redoes drawing changes. ``DrawingTool`` names common tools, and any tool key the chart supports works too.

### Drawings belong to their symbol

Each symbol keeps its own drawings. Switching symbols takes the old symbol's drawings off the chart and puts the new symbol's back, so ``ChartDrawings/all`` always lists the drawings of the symbol on show. A snapshot holds the drawings of every symbol. Undo history starts over at each switch.

Copying drawings in the chart puts them on the system pasteboard, and pasting reads them back from there, so drawings copied on one symbol can be pasted onto another. Pasting reads only drawings copied from a ChartKit chart, never other text on the pasteboard.
