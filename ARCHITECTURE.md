# ChartKit architecture

How ChartKit is put together, how its Swift code talks to Vela in the web view, and what to check when Vela is upgraded.

## Vocabulary

- **Chart**: what the user sees, Vela's chart and its UI in a web view.
- **Controller**: `ChartController`, the observable model an app holds. It is the only place that turns engine events into state.
- **Engine**: the code behind the `ChartEngine` seam that draws the chart. Today that is `VelaEngine`.
- **Data source**: a `MarketDataSource` the app supplies.
- **Bar**: one open, high, low, close and volume period, `Bar`.
- **Chrome**: the chart's built-in UI: the top bar, toolbars, bottom bar, menus and panels.
- **Snapshot**: saved chart state, `ChartSnapshot`.

## Layout

ChartKit is one product with one target, `ChartKit`, and no runtime dependencies. Apps bring their own data sources.

```text
Sources/ChartKit/
├── *.swift                       the public API: controller, view, configuration, data contract, domain types
├── Documentation.docc/           the DocC catalog
├── Internal/                     helpers: Backoff, EventBroadcast, FrameClock, JSONValue
└── Engine/
    ├── ChartEngine.swift         the seam
    └── Vela/
        ├── VelaEngine.swift          lifecycle, data requests, event folding
        ├── VelaBridge.swift          typed messages in both directions; wire types are private
        ├── WebViewHost.swift         the WKWebView, its navigation policy and its message channel
        ├── BundleSchemeHandler.swift the chartkit: scheme
        ├── IconCache.swift           symbol icons, fetched in Swift
        ├── LiveBars.swift            live subscriptions, batched per frame
        ├── PlatformPasteboard.swift  the pasteboard that copied drawings go through
        └── Web/                      chart.html, chartkit-bridge.js, vela-bundle.min.js, VERSION

Tests/ChartKitTests/              controller, domain and documentation-sample tests
Tests/ChartKitTests/Vela/         engine tests against a real web view and the real bundle
Scripts/build-vela-bundle.sh      rebuilds the Vela bundle, the notices and LICENSES/
Scripts/vela-bundle/              the bundle's npm inputs, its esbuild metafile and the licence guard
Demo/                             an iOS and macOS app over a Hyperliquid source and an offline one
```

Access is as narrow as it can be: `public` only for app API, internal for everything the target shares, and `private` for wire types. The tests depend on `swift-snapshot-testing`; the library depends on nothing.

## The engine seam

`ChartEngine` is an internal, main-actor protocol. Everything Vela-specific sits behind it, so a second engine would be new code under `Engine/` with no change to the public API.

- `start(_ setup: EngineSetup)` shows the first frame and returns whether it restored the snapshot. `EngineSetup` carries the sources, the market, the style, the resolved theme, the configuration and the snapshot to restore, if any.
- `perform(_ command: EngineCommand) -> EngineReply` runs one command: one `EngineCommand` case per operation, and an `EngineReply` of nothing, an id, the indicator catalog, a snapshot or an image.
- `events` is one `AsyncStream<EngineEvent>` for the engine's whole life, with one case per report: phase changes, market and style changes, the indicator, drawing and pane lists, the visible range, crosshair moves, taps, share requests, state changes and data source failures.
- `stop()` tears the chart down; `name` is written into every snapshot, and `platformView` is the view `ChartView` hosts.

The controller sends commands through one queue, so they run in the order they were sent. Setting a property sends one command, except while the controller applies an engine event, so a change made in the chart is never echoed back. The controller folds events into its state, saves a snapshot one second after the last `stateChanged` event, and adds `initialIndicators` once the first `ready` arrives on a chart that restored nothing. A stored snapshot the chart cannot restore, because the store cannot read it, it fails validation or the engine cannot apply it, is never lost: the controller starts fresh, has the store copy it aside with `ChartStateStore.backUp()` before its first save, and saves nothing during that run when the copy fails. Controller tests run against `RecordingEngine`, which records commands and replays events, so they need no WebKit.

## The web view

- The page is `chartkit://bundle/chart.html`. `BundleSchemeHandler` serves only `chart.html`, `chartkit-bridge.js` and `vela-bundle.min.js` from `bundle`, and symbol icons from `icons`. Any other address is a 404.
- The page's Content-Security-Policy is `default-src 'none'; script-src chartkit:; style-src 'unsafe-inline'; img-src data: chartkit:; font-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'`. Vela's UI needs the inline styles.
- Only `chartkit:` navigations load. A link the user follows to `https://velacharts.dev` or one of its subdomains, which is Vela's attribution mark, goes to `ChartConfiguration.openURL`. Every other navigation is cancelled, and no window ever opens.
- Swift never builds JavaScript by joining strings. Values travel as `callAsyncJavaScript` arguments.
- The web view is inspectable only in DEBUG builds.
- Vela's own persistence is off (`persist: false`). State is saved only through `ChartStateStore`. Vela's own exchange providers are never registered.

## The bridge

`VelaBridge.swift` is the Swift half and `Web/chartkit-bridge.js` the page half. `WebViewHost` carries the messages.

### Transport

- **Swift to the page.** Swift runs one of three constant sources: `return chartkit.start(payload)`, `return chartkit.perform(payload)` or `return chartkit.push(payload)`. `payload` is always one JSON string passed as an argument. The function's return value, a string or null, is the call's result. When the page throws, Swift gets `ChartError(code: .engine)` with the page's message.
- **The page to Swift.** `chartkit.post(message)` sends `JSON.stringify({...message, session})` to the single `chartkit` message handler. Swift replies with a JSON string, or `nil`, which the page sees as `null`.
- **Sessions.** Every start, and every automatic restart, gets a new id, sent as `session` in the `start` payload. The page stamps it on every message it posts. The engine handles a message only when its `session` is the current start's. It drops any other message, one without a `session` included: an event is ignored, and a data request gets a `nil` reply without asking a source. A page that `reload()` or a restart replaced can outlive it, and its late messages would otherwise reach the new chart.
- **Ordering.** WebKit's completion-handler form of the message handler delivers messages in the order the page posted them. Events, `subscribe` and `unsubscribe` are handled on arrival, so they keep that order. Data requests (`bars`, `symbols`, `symbolInfo`) each run in a task and resolve as their sources answer, possibly out of order. A request whose task begins after its session ended replies `nil` without asking its source.
- **Values.** Times are epoch milliseconds. Timeframes are Vela's strings, such as `"30S"`, `"1"`, `"60"`, `"240"`, `"1D"`, `"W"`, `"2W"`, `"1M"` and `"3M"`. Symbols are `SOURCE:TICKER`, and a bare symbol is scoped to the first source before it is sent.

### Starting

`chartkit.start` gets the symbol, timeframe, price style, theme, layout mode, timeframes, time zone, locale, the sources' names and display names, the session, a debug flag and the snapshot document, if there is one. In order, the page:

1. records the session and posts `load:start`;
2. builds `new Vela.VelaWorkspace('#chart', …)` with `layout: false`, `persist: false`, `live: true` and a top bar without the alerts bell and the layout picker. It registers no providers yet, so the first load waits;
3. replaces the workspace's `downloadScreenshot` and the drawing controller's `copy` and `paste` (see Screenshots and Clipboard), and the chart's `setMarket` on the instance (see Older history);
4. turns on `chart.drawings.setClearOnSymbolChange(true)`, applies the price style and attaches its event listeners, including the `load:start` and `history:complete` listeners that follow each market's history;
5. restores the snapshot, if any. A document that fails to restore is reported as a `jsError` and the start goes on without it, so a bad saved state cannot fail every launch;
6. registers one provider per source with `chart.data.registerProvider(name, provider)`, which starts the waiting load. A restored chart therefore asks for its restored market first;
7. attaches a `load:start` listener that ends, with a 0-bar `load:end`, every later load of a market no provider serves (see Bars and data errors).

`start` replies `{"restored": true}` when it restored the snapshot, and `{"restored": false}` without one or when the snapshot failed to restore, which tells the controller to start fresh and keep the stored snapshot.

### Operations

`chartkit.perform` takes `{op, …}` and resolves once Vela has applied the operation. Op names live in one private Swift enum, `Operation.Op` in `VelaBridge.swift`, whose `reply` property says how its reply decodes.

| `EngineCommand` | `op` | Vela call | Reply |
|---|---|---|---|
| `setMarket` | `setMarket` | `chart.setMarket({symbol, timeframe, force})`, awaited only when `chart.data.resolve(symbol)` names a provider | none |
| `setSeriesStyle` | `setPriceStyle` | `renderer.set('priceStyle', …)`; hollow candles also set `renderer.applyConfig({candles})` | none |
| `setTheme` | `setTheme` | `workspace.setTheme(theme)` | none |
| `showRange`, `showPreset` | same | `chart.setVisibleRange`, `chart.setVisibleRangePreset` | none |
| `scroll(bars:)` | `scroll` | `chart.panBy(bars / visibleBars)` | none |
| `scrollToLatest` | `scrollToLatest` | `chart.setVisibleRange` ending at the newest bar handed to Vela | none |
| `indicatorCatalog` | `indicatorCatalog` | `chart.availableNativeIndicators()`, inputs from `Vela.getNativeIndicator(type, chart.i18n).inputsSchema()` | `{indicators}` |
| `addIndicator` | `addIndicator` | `chart.addNativeIndicator(type, {inputs})` | `{id}` |
| `updateIndicator`, `setIndicatorVisible`, `removeIndicator` | same | the indicator handle's `setInputs`, `setVisible`, `remove` | none |
| `moveIndicator` | `moveIndicator` | `chart.panes.moveIndicator(id, {pane} or {newPane: true})` | none |
| `beginDrawing`, `cancelDrawing` | same | `chart.drawings.setTool(tool)`, `setTool(null)` | none |
| `addDrawing` | `addDrawing` | `chart.drawings.add(tool, {paneId, anchors})` | `{id}` |
| `moveDrawing`, `setDrawingLocked`, `setDrawingVisible`, `removeDrawing`, `removeAllDrawings` | same | `chart.drawings.update`, `lock`, `show`, `remove`, `clear` | none |
| `undoDrawing`, `redoDrawing` | `undo`, `redo` | `chart.drawings.undo`, `redo` | none |
| `movePane`, `removePane`, `setPaneCollapsed`, `setPaneHeightWeight` | same | `chart.panes.move`, `remove`, `collapse`, `setHeightWeight` | none |
| `snapshot` | `snapshot` | the snapshot document (see Snapshots) | `{document}` |
| `restore` | `restore` | applies a snapshot document | none |
| `screenshot` | `screenshot` | `workspace.screenshot()` | `{png}` |

An op naming an indicator, drawing, pane, indicator type or drawing tool that does not exist throws on the page, and Swift sees `ChartError(code: .engine)`. A command holding a number that is not finite is never sent: it throws `ChartError(code: .unsupported)`. An unknown op throws `Unknown operation <op>`. DEBUG builds also register `debugLastBar`, `debugBarCount` and `debugClickScreenshot` for tests.

`setMarket` with `force: true` loads the market on show again. `ChartView`'s Retry button over a chart with no data sends it, so the source is asked again without restarting the web content.

### Live bars

`chartkit.push` takes `[{id, bars: [row, …]}, …]`, one entry per live subscription. `LiveBars` sends at most one push per display frame (`CADisplayLink` on iOS, a 16 ms timer on macOS) with the newest bar per opening time, sorted, and only one push is in flight at a time. Each row goes to that subscription's `onBar`, and an entry for a closed subscription is dropped.

### Messages from the page

| `kind` | Sent when | Swift |
|---|---|---|
| `bars` | Vela asks a provider for history | calls the source's `bars(for:)` and replies `{bars}`, `{unavailable: {finest, default}}` or `{error}` |
| `symbols` | Vela lists a provider's symbols | replies `{symbols: [{ticker, description, type, icon}]}` |
| `symbolInfo` | Vela asks about one symbol | replies `{info}` with Vela's keys, or `{}` |
| `subscribe`, `unsubscribe` | Vela opens or closes a live subscription | opens or cancels the source's `liveBars` stream |
| `load:start`, `load:end` | a load begins or ends | the phase moves to loading, then to ready or no data |
| `ready` | the requested market has loaded and Vela is ready, posted just after that load's `load:end` | the start ends; `initialIndicators` may be added |
| `market:changed` | the symbol or timeframe changed | updates `symbol` and `timeframe` |
| `priceStyle:change` | the user picked a style in Vela's menu, or a restore landed | updates `seriesStyle` |
| `viewport:changed`, `crosshair` | at most once per animation frame, with a 100 ms fallback for a hidden page | updates `visibleRange`; feeds `crosshairMoves()` |
| `tap` | the user taps the plot | feeds `taps()` |
| `indicators`, `drawings`, `panes`, `drawingTool` | after any change, each list read whole once per microtask | updates `indicators.all`, `drawings.all`, `panes.all`, `drawings.activeTool` |
| `state:changed` | Vela's debounced `state:changed`, about 500 ms after the last change | keeps the state for recovery; the controller saves it |
| `share` | the screenshot button | hands the image to `ChartConfiguration.share` |
| `clipboard` | drawings are copied or pasted | writes or reads the pasteboard |
| `jsError` | `window.onerror`, an unhandled rejection or a snapshot that failed to restore | logged |

A message with an unknown `kind`, malformed JSON or a missing field is logged and dropped with a `nil` reply. The page turns a `null` reply to a data request into a thrown error.

### Bars and data errors

- A bar travels as the row `[time, open, high, low, close, volume]`, and a bar without volume as five numbers. History and pushes alike are sorted by time, keep the last bar for each opening time and drop any bar with a value that is not finite.
- `MarketDataError.timeframeUnavailable` becomes `{unavailable}`, which the page throws as `Vela.DataUnavailableError({reason: 'timeframe', finest, default})`. Vela ends the load and may switch to `default`.
- Any other error becomes `{error}`, which Vela reads as an empty answer. Swift also reports it through `dataSourceErrors()` and records the market as failed for the load under way. A load that ends with no bars ends in `.noData` when its market failed or names a source the chart does not have, and in `.ready` otherwise: an empty answer without an error is a valid, empty chart.
- Vela holds the load of a market no provider serves until one registers. The page ends such a load itself, with no bars, so a chart on an unknown source still reaches `ready`. Vela posts no `market:changed` for such a market, since it never lands, so the engine reports the market change itself at the end of that load, and a restore or a start onto a missing source still updates `symbol` and `timeframe`.

### Older history

Vela loads `market.bars` bars per market (500 when unset) and never fetches more on its own. The page loads older bars as the view scrolls back toward the oldest one:

- It follows the market on show by `provider|ticker|timeframe`. Every `load:start`, a market's own load, starts afresh. Each `history:complete {reason, oldestTime, barsLoaded}` says what may come next: `depth` means older bars may exist, `genesis` means the source has nothing older, and `aborted` means the load failed.
- Vela reads a failed provider request as an empty answer, so a source error ends a load in `genesis`. The page therefore notes an `{error}` reply itself and treats that end as a failure.
- On each visible range, at most once per frame and before it posts `viewport:changed`, the page checks three things: that older bars may exist, that the view has scrolled back since the history last ended, and that it is within one visible width of the oldest bar. When all three hold, it calls Vela's own `setMarket({bars})`. The new depth is the bars Vela holds (counting live bars opened since) plus the larger of 500 bars and two visible widths, so the view is left well clear of the new oldest bar. Vela ignores the depth it was last asked for, which a failed load leaves above the bars it holds, so a depth equal to it asks for one bar more.
- A scroll back is a left edge further back than the newest left edge seen since the history last ended. Vela reports a view that reaches past the oldest bar as starting at that bar, so there a right edge further back than the newest one counts too. A zoom out that keeps the right edge while the whole history is already on screen moves neither edge, so it asks for nothing; a scroll back does.
- The scroll back matters because ChartKit's providers have no progressive loader. Vela then ends a market's own load in `depth` even when the source sent fewer bars than asked (at depths up to 5000), so a short history in view would otherwise ask for more by itself as soon as it loads. It also keeps live bars, which move a view of the whole history along, from asking.
- Vela loads the older chunks in place. It asks the provider for `{to: oldest, limit}`, keeps the view, and posts no `load:start`, `load:end` or `market:changed`, so the phase and its overlay stay put. It does stop and reopen the live subscription.
- After `genesis`, that market is not asked again until its next load. After a failure, only a later scroll back retries, so a failing source never loops. A failed request still reports through `dataSourceErrors()`, and it cannot end in `.noData`, since no `load:end` follows.
- Vela loads every market it switches to at the depth it was last given, so a deepened depth would carry into the next market. `start` replaces `chart.setMarket` on the instance, which is also the chart Vela's own symbol search, timeframe picker, range presets and `applyState` call. A call that switches market, by Vela's own rule, and gives no depth gets the depth from before the first deepening (500 when unset). A call that gives a depth, such as Vela's Bars setting or a range preset, keeps it, and the next deepening starts from it.
- Snapshots never record the deepened depth: `workspace.getState()` saves a chart's `bars` only from Vela's own Bars setting. A restart or a `reload()` therefore loads the usual depth.

### Snapshots

For the Vela engine, `ChartSnapshot.document` is `{workspace, drawingsBySymbol, theme, candlesBeforeHollow?}`:

- `workspace` is `workspace.getState()`, Vela's versioned state: layout, market, renderer config with colors and price style, indicators, the current drawings and preferences;
- `drawingsBySymbol` maps each `SOURCE:TICKER` that has drawings to its `chart.drawings.toJSON()`;
- `theme` is the theme Swift last set;
- `candlesBeforeHollow` is the candle look hollow candles replaced, present only while they are on.

`ChartSnapshot` wraps the document with a format version, the engine name `vela` and the engine version, read from `Web/VERSION`. Restoring sets the saved theme, runs `workspace.applyState` in place, puts the chart's own theme back so Vela re-bases the colors the saved theme gave it, replaces the per-symbol drawings and puts the current symbol's on the chart, then posts `priceStyle:change` with the restored style.

Drawings stay per symbol through `setClearOnSymbolChange(true)`: a switch takes the drawings off (`drawing:replaced` with cause `symbol`), and the `market:changed` listener puts the new symbol's back with `fromJSON`, which also clears Vela's undo history. The page's per-symbol cache follows every drawing event while the drawings on the chart belong to the current symbol.

### Screenshots

Vela's screenshot button, its More menu entry and its `mod+alt+s` shortcut all call the workspace's `downloadScreenshot`, which saves through an `<a download>` click a web view cannot complete. `start` replaces `downloadScreenshot` on the instance with a function that posts `share` with `workspace.screenshot()`. Vela's own hook, `Vela.registerWidgetAction({id: 'screenshot'})`, is global and would replace the camera button with a pinned widget action, so it is not used.

### Clipboard

Vela never touches `navigator.clipboard`. Its drawing controller, `chart.drawings.ctrl`, keeps copied drawings in its own `clipboard` array, and the copy and paste shortcuts and `chart.drawings` all go through the controller's `copy(ids)` and `paste()`. `start` replaces both on the instance:

- **copy** runs Vela's copy and, when it changed the array, posts `clipboard` with `action: "write"` and `{"kind": "chartkit.drawings", "drawings": […]}` as text. Swift writes one pasteboard item holding the text twice: as plain text and as the private type `dev.chartkit.drawings`.
- **paste** posts `clipboard` with `action: "read"`. Swift answers only when the pasteboard holds `dev.chartkit.drawings`, so text copied in other apps never pastes. The page keeps only entries that `Vela.reviveDrawing` revives without throwing, since an entry that throws midway would leave Vela's undo step open, and then runs Vela's paste.

### Icons

A symbol's `iconURL` reaches the page as `chartkit://icons/<hash>`, the SHA-256 of the URL. The page cannot fetch the icon itself, so `IconCache` does: it registers only `http` and `https` URLs a source listed, accepts only `image/*` responses of at most 512 KB, and keeps them in memory and in the app's caches folder. Icons are served with `Access-Control-Allow-Origin: *`, so a screenshot that contains them is not tainted, and with `Content-Security-Policy: default-src 'none'` and `X-Content-Type-Options: nosniff`.

### Lifecycle

`VelaEngine` keeps one private `Lifecycle`: stopped, starting, shown, or ended after the web content process died. Each start checks after every `await` that it is still the current one, so a `stop()`, a later start or a process death overtakes it cleanly. When the process dies while a chart is shown, the engine restarts from the last `state:changed` document. A chart that dies again within 30 seconds of an automatic restart fails with `.webContentFailed` instead, and `ChartController.reload()` recovers it.

## Upgrading Vela

1. Run `Scripts/build-vela-bundle.sh <version>`. It installs the exact version with `--ignore-scripts`, bundles Vela's core and workspace with esbuild into `Web/vela-bundle.min.js`, runs the licence guard, rewrites `THIRD_PARTY_NOTICES.md` and `LICENSES/`, and records the version in `Web/VERSION`.
2. Run `node Scripts/vela-bundle/check-licenses.mjs Scripts/vela-bundle/meta.json` and review the diff. It fails on Vela's AGPL scripting packages, on Vela Pro, and on any licence other than MIT, Apache-2.0, ISC, BSD-2-Clause or BSD-3-Clause; when it passes, it writes `THIRD_PARTY_NOTICES.md` and `LICENSES/` again from the installed packages.
3. Walk the checklist below against the new version's changelog and source, then run `swift test`: the engine tests in `Tests/ChartKitTests/Vela/` run the real bundle and fail when one of these behaviours changes.
4. Check that a previous snapshot still restores. `Tests/ChartKitTests/Fixtures/vela-0.11.1-snapshot.json` is a chart Vela 0.11.1 saved, with two symbols, indicators and drawings, and the engine test `a snapshot Vela 0.11.1 saved still restores` restores it. When it fails, every user's saved chart would start fresh after the update, so make the bridge read the old document first. Then commit a fixture saved by the new version beside it, with its own test.
5. Update the version in `README.md` and the DocC `Licensing` article.

The bridge depends on these parts of Vela:

- **Workspace:** `new Vela.VelaWorkspace(selector, options)` with `layout`, `persist`, `live`, `symbol`, `timeframe`, `priceStyle`, `theme`, `layoutMode`, `timeframes`, `timezone`, `locale` and `topbar: {left, right}` using the widget ids `symbol`, `compare`, `timeframes`, `style`, `indicators`, `actions`, `undo-redo`, `panels`, `screenshot` and `fullscreen`; `workspace.chart`; `workspace.getState()`, `workspace.applyState(state)` applied in place, `workspace.setTheme(theme)` and `workspace.screenshot()` returning a PNG data URL or `null`; `workspace.on('state:changed')`, debounced and fired with `persist: false` too.
- **Screenshots:** the instance method `workspace.downloadScreenshot`, called by the screenshot button, the More menu entry and `mod+alt+s`.
- **Clipboard:** `chart.drawings.ctrl` with `copy(ids)`, `paste()` and the `clipboard` array, and the `Vela.reviveDrawing` export.
- **Data:** `chart.data.registerProvider(name, provider)`, with the first load waiting until a provider that serves the symbol registers; `chart.data.resolve(symbol)` returning `null` for a market no provider serves; the provider shape `info()`, `getBars(ticker, timeframe, {from, to, limit})`, `listSymbols()`, `getSymbolInfo(ticker)`, `resolveSymbolIcon(symbol)` and `subscribe(ticker, timeframe, onBar)` returning an unsubscribe function; `Vela.DataUnavailableError`; other provider errors read as empty answers.
- **Market and readiness:** `chart.market`, `chart.setMarket({symbol, timeframe, force})`, replaced on the instance as Older history says, whose promise does not settle for a market no provider serves and which loads the market on show again with `force: true`, and `chart.ready()`, which resolves when a restored market supersedes the waiting first load and never for a first load no provider serves. Vela keeps the `SOURCE:TICKER` spelling, the provider name before the colon, in `chart.market.symbol` and in event payloads; the page's `symbolKey` and `drawingsBySymbol` depend on it.
- **Load events:** `load:start`, fired inside the workspace constructor before any listener can attach, and `load:end` with `{symbol, timeframe, bars}`, including the 0-bar end of an unresolved first load. `load:start` fires with `{symbol, timeframe}` on every switch, a switch to a market no provider serves included, which never reaches `load:end`; the listener that ends such loads depends on it.
- **Older history:**
  - `chart.setMarket({bars})` with only `bars` changed deepens the loaded market in place, through `extendDepth` and `backfillHistory`. It pages `getBars` with `{to: oldest, limit}` and keeps the view. It posts no `load:start`, `load:end` or `market:changed`. A depth below the bars held trims the oldest bars, and the depth last asked for is ignored.
  - `chart.setMarket` switching market on `force`, `data`, or a changed `symbol`, `timeframe` or `session`, and keeping `market.bars` for the next market unless the call passes `bars`.
  - `workspace.chart` being the instance whose `setMarket` Vela's chart cell calls for its symbol search, timeframe picker (`bars` passed only when its Bars setting chose one), range presets and `applyState`, so replacing it on the instance catches every switch.
  - `chart.market` with `bars`, `symbol`, `timeframe` and `session`.
  - `chart.getVisibleRange()` starting a view that reaches past the oldest bar at that bar.
  - `history:complete` with `{reason: 'depth' | 'genesis' | 'aborted', oldestTime, barsLoaded}`, fired at the end of each load and each deepening.
  - A provider error read as an empty chunk, which ends the load in `genesis`.
  - For a provider without `getBarsProgressive`, a market's own load at depths up to 5000 ends in `depth` whatever the count.
  - `chart.replay.state.active`.
  - `workspace.getState()` leaving `chart.market.bars` out.
- **Other events:** `market:changed`, `priceStyle:change` with `{from, to}`, `viewport:changed`, `indicator:added`, `indicator:removed`, `indicator:inputs`, `indicator:moved`, `indicator:visibility`, `pane:changed`, `pane:moved`, `drawing:created`, `drawing:edited`, `drawing:removed`, `drawing:replaced` with `cause`, `drawing:history`, `drawing:groups` and `drawing:tool`.
- **Renderer:** `chart.renderer.onCrosshairMove`, `onClick`, `set('priceStyle', …)`, `get('priceStyle')`, `getConfig().candles` with `bodyVisible` and `borderVisible`, and `applyConfig({candles})`. The `attribution` feature must stay on by default.
- **Viewport:** `chart.getVisibleRange()`, `setVisibleRange({from, to})`, `setVisibleRangePreset(preset)`, `panBy(fraction)` and `Vela.timeframeToMs`.
- **Indicators and panes:** `chart.availableNativeIndicators()` with `supported`, `Vela.getNativeIndicator(type, chart.i18n).inputsSchema()`, `chart.addNativeIndicator(type, {inputs})`, `chart.indicators()` handles with `nativeType`, `inputs`, `inputValues()`, `setInputs`, `setVisible` and `remove`, and `chart.panes` with `list()`, `moveIndicator`, `move`, `remove`, `collapse` and `setHeightWeight`.
- **Drawings:** `chart.drawings` with `setClearOnSymbolChange`, `toJSON()`, `fromJSON()` clearing the undo history, `all()`, `add`, `update`, `lock`, `show`, `remove`, `clear`, `undo`, `redo`, `setTool` and `getTool`, and `Vela.getDrawingType(tool)`.
- **The page:** the bundle runs under the page's Content-Security-Policy, with no network, workers, wasm or fonts, and the attribution link still points to `velacharts.dev`.
- **Debug only:** `chart.orchestrator.rawBars`, `chart.historyComplete()`, `chart.data.providerInstance(name)` returning the registered provider object, and the `.vela-widget-screenshot` button class, which the engine tests use. The engine tests also check every `DrawingTool` against `Vela.getDrawingType` and every `VisibleRangePreset` against `chart.setVisibleRangePreset`.

## Tests

- Controller and domain tests run against `RecordingEngine` and need no WebKit.
- Engine tests in `Tests/ChartKitTests/Vela/` run on macOS with a real `WKWebView` and the real bundle: history and live bars, several sources, drawings per symbol, snapshots, data errors, screenshots, the clipboard, icons, the navigation policy and the CSP. Wire payloads are pinned with inline snapshots.
- `DocumentationSamplesTests` compiles the code samples of the README and the DocC articles.
