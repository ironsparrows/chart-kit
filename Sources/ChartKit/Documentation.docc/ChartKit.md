# ``ChartKit``

Show a full trading chart in SwiftUI and drive it from Swift.

## Overview

ChartKit puts a trading chart in a SwiftUI app on iOS and macOS. The chart is Vela, LuxAlgo's open-source chart engine, running in a locked-down web view; your app talks to it only through Swift types.

- ``ChartView`` shows the chart, with loading, no-data and failure overlays.
- ``ChartController`` holds the chart's symbol, timeframe, series style, theme, indicators, drawings and panes as observable state. Setting a property changes the chart, and a change the user makes in the chart updates the property.
- ``MarketDataSource`` is how your app supplies symbols, history and live bars. A chart can use several sources at once.

The chart shows Vela's own UI, with symbol search, timeframes, indicators, drawing tools and a screenshot button, so users can do everything by hand while your code drives the same chart. The web view loads only ChartKit's bundled files and never reaches the network: every bar comes from your data sources.

## Topics

### Essentials

- <doc:GettingStarted>
- ``ChartView``
- ``ChartController``
- ``MarketDataSource``

### Supplying market data

- <doc:WritingADataSource>
- ``Bar``
- ``BarRequest``
- ``Symbol``
- ``SymbolInfo``
- ``TradingSession``
- ``TimeOfDay``
- ``SupportedTimeframes``
- ``Timeframe``
- ``MarketDataError``
- ``DataSourceFailure``

### Configuring the chart

- ``ChartConfiguration``
- ``SeriesStyle``
- ``ChartTheme``
- ``ChartColor``
- ``ChartShareItem``

### Adding indicators

- <doc:IndicatorsAndDrawings>
- ``ChartIndicators``
- ``IndicatorSpec``
- ``IndicatorKind``
- ``IndicatorValue``
- ``PriceSource``
- ``Indicator``
- ``IndicatorInput``
- ``IndicatorDescriptor``
- ``IndicatorPlacement``

### Drawing on the chart

- ``ChartDrawings``
- ``DrawingTool``
- ``Drawing``
- ``ChartPoint``

### Arranging panes

- ``ChartPanes``
- ``Pane``
- ``PaneMoveDirection``

### Moving through time

- ``ChartViewport``
- ``VisibleRangePreset``

### Following the user

- ``Crosshair``
- ``ChartTap``

### Saving state

- <doc:SavingState>
- ``ChartSnapshot``
- ``ChartStateStore``
- ``FileChartStateStore``
- ``UserDefaultsChartStateStore``

### Handling phases and errors

- ``ChartPhase``
- ``ChartError``

### Licensing

- <doc:Licensing>
