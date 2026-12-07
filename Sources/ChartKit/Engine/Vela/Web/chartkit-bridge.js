// The page half of the bridge. Swift calls `start`, `perform` and `push` with one JSON string each; the
// page sends Swift one JSON message per request or event through `post`, and parses the reply, if any.
(function () {
  'use strict';
  const native = window.webkit.messageHandlers.chartkit;
  const subscriptions = new Map();
  let nextSubscription = 1;
  let workspace = null;
  let chart = null;
  // The newest bar time handed to Vela for each market, by `marketKey`.
  const newestBarTimes = new Map();
  // The history of each market loaded since the latest market load began, by `marketKey`. Vela loads a fixed
  // number of bars per market and never fetches older ones on its own, so the page asks it for more as the view
  // nears the oldest bar. Each entry holds:
  // - `bars`: the bars Vela holds: its count when the history last ended, plus each live bar opened since;
  // - `oldest`: the time of the oldest bar;
  // - `state`: `loading` while Vela loads the history (the market's load, or older bars), `failing` once a request
  //   of that load failed, `more` when older bars may exist or the load failed, and `complete` once the source has
  //   nothing older;
  // - `edge`: the newest left and right edges of the view, `from` and `to`, since the history last ended. Only a
  //   scroll back from them loads older bars, so a chart that has just loaded, or failed to load more, asks for
  //   nothing until the user scrolls back.
  const histories = new Map();
  // The bars Vela loads a market at when no depth was asked for.
  const velaDepth = 500;
  // The fewest older bars one load asks for: as many as Vela loads for a market. A load also asks for two visible
  // widths at least, so the bars it adds leave the view more than one width from the oldest bar.
  const fewestOlderBars = velaDepth;
  // The depth the chart loaded markets at before it first loaded older bars of the market on show, or null while it
  // has not. Vela loads every market it switches to at the depth it was last given, so a switch puts this one back.
  let depthBeforeOlderBars = null;
  // Vela's own `setMarket` of the chart, which loads older bars without the switch handling that replaces it.
  let velaSetMarket = null;
  // The candle look hollow candles replaced, while they are on.
  let candlesBeforeHollow = null;
  // While ChartKit sets the price style itself; Vela's own menu leaves hollow candles.
  let applyingPriceStyle = false;
  // The drawings of each symbol the chart has shown, by `symbolKey`; a snapshot carries them all.
  const drawingsBySymbol = new Map();
  // The symbol the chart's drawings belong to. Null from the moment a switch takes them off the chart until it
  // lands and the next symbol's drawings are put back.
  let drawingsSymbol = null;
  // The theme Swift last set. A snapshot records it, so a restore can re-base the colors the saved chart took
  // from its theme.
  let theme = null;
  // Operations for tests, registered only when Swift starts a debug build.
  let debugOperations = {};
  // The id of the start that loaded this page. Every message carries it, so Swift can drop the messages of a page
  // that outlived its start.
  let session = null;

  async function post(message) {
    const reply = await native.postMessage(JSON.stringify({ ...message, session }));
    return typeof reply === 'string' ? JSON.parse(reply) : null;
  }

  // Returns a reply, or throws the error it carries.
  function unwrap(reply) {
    if (reply === null) throw new Error('Swift sent no reply.');
    if (reply.error !== undefined) throw new Error(reply.error);
    return reply;
  }

  // A report that fails is dropped, so it cannot raise another.
  function reportScriptError(message) {
    post({ kind: 'jsError', message }).catch(() => {});
  }

  window.onerror = (message) => reportScriptError(String(message));
  window.addEventListener('unhandledrejection', (event) => {
    reportScriptError(`Unhandled promise rejection: ${String(event.reason)}`);
  });

  function expandBar([time, open, high, low, close, volume]) {
    return volume === undefined ? { time, open, high, low, close } : { time, open, high, low, close, volume };
  }

  function marketKey(provider, ticker, timeframe) {
    return `${provider}|${ticker}|${timeframe}`;
  }

  function noteNewestBar(key, time) {
    if (time !== undefined) newestBarTimes.set(key, Math.max(time, newestBarTimes.get(key) ?? time));
  }

  // A live bar that opens after the newest one adds a bar to the market's history.
  function noteLiveBar(key, time) {
    const history = histories.get(key);
    if (history !== undefined && time > (newestBarTimes.get(key) ?? Infinity)) history.bars += 1;
    noteNewestBar(key, time);
  }

  // One Vela data provider per Swift source. Every request goes to Swift under the source's name.
  function makeProvider(source) {
    const name = source.name;
    return {
      info: () => ({
        name,
        displayName: source.displayName,
        capabilities: { enumerate: true, stream: true, symbolInfo: true },
      }),
      async getBars(ticker, timeframe, range) {
        const key = marketKey(name, ticker, timeframe);
        const reply = await post({
          kind: 'bars', source: name, ticker, timeframe, from: range.from, to: range.to, limit: range.limit,
        });
        if (reply !== null && reply.unavailable !== undefined) {
          const { finest, default: suggested } = reply.unavailable;
          throw new Vela.DataUnavailableError({ reason: 'timeframe', finest, default: suggested });
        }
        if (reply === null || reply.error !== undefined) historyRequestFailed(key);
        const bars = unwrap(reply).bars.map(expandBar);
        // Swift sends bars sorted by time.
        noteNewestBar(key, bars.at(-1)?.time);
        return bars;
      },
      async listSymbols() {
        return unwrap(await post({ kind: 'symbols', source: name })).symbols;
      },
      async getSymbolInfo(ticker) {
        return unwrap(await post({ kind: 'symbolInfo', source: name, ticker })).info;
      },
      // Swift lists each symbol with the `chartkit://icons/<hash>` address of its icon, if it has one.
      resolveSymbolIcon(symbol) {
        return symbol.icon;
      },
      subscribe(ticker, timeframe, onBar) {
        const id = nextSubscription++;
        const key = marketKey(name, ticker, timeframe);
        subscriptions.set(id, (bar) => {
          noteLiveBar(key, bar.time);
          onBar(bar);
        });
        post({ kind: 'subscribe', id, source: name, ticker, timeframe });
        return () => {
          subscriptions.delete(id);
          post({ kind: 'unsubscribe', id });
        };
      },
    };
  }

  function forwardEvents() {
    // Vela's `ready()` also resolves when a restored market replaces the first load, before that market loads,
    // so `ready` waits for the load of the market the chart asks for as well. It goes after that load's
    // `load:end`, which tells whether the market had bars, so the chart never shows ready before no data. A first
    // load of a market no source serves never resolves `ready()`, so the end of that load is enough.
    let velaReady = false;
    let readyPosted = false;
    let loadedMarket = null;
    let loadedMarketUnserved = false;
    const requestedMarket = () => `${symbolKey(chart.market.symbol)}|${chart.market.timeframe}`;
    function postReadyOnceLoaded() {
      if (readyPosted || !(velaReady || loadedMarketUnserved) || loadedMarket !== requestedMarket()) return;
      readyPosted = true;
      post({ kind: 'ready' });
      postVisibleRange(chart.getVisibleRange());
      listsChanged('indicators', 'drawings', 'panes');
      post({ kind: 'drawingTool', tool: chart.drawings.getTool() });
    }
    chart.on('load:start', () => post({ kind: 'load:start' }));
    chart.on('load:end', (event) => {
      loadedMarket = `${symbolKey(event.symbol)}|${event.timeframe}`;
      loadedMarketUnserved = chart.data.resolve(event.symbol) === null;
      post({ kind: 'load:end', symbol: event.symbol, timeframe: event.timeframe, bars: event.bars });
      postReadyOnceLoaded();
    });
    chart.on('market:changed', (event) => {
      showDrawingsOf(event.symbol);
      post({ kind: 'market:changed', symbol: event.symbol, timeframe: event.timeframe });
      listsChanged('indicators', 'drawings', 'panes');
    });
    chart.on('priceStyle:change', (event) => {
      // Swift knows the styles it sets, and a restore reports the one it lands on.
      if (applyingPriceStyle) return;
      // A style picked in Vela's own menu leaves hollow candles.
      queueMicrotask(restoreCandles);
      post({ kind: 'priceStyle:change', from: event.from, to: event.to });
    });
    chart.renderer.onCrosshairMove((event) => postCrosshair(event));
    chart.renderer.onClick((event) => post({ kind: 'tap', time: event.time, price: event.price, paneId: event.paneId }));
    chart.on('viewport:changed', postVisibleRange);
    for (const name of ['indicator:added', 'indicator:removed', 'indicator:inputs', 'indicator:moved',
      'indicator:visibility', 'pane:changed', 'pane:moved']) {
      chart.on(name, () => listsChanged('indicators', 'panes'));
    }
    for (const name of ['drawing:created', 'drawing:edited', 'drawing:removed', 'drawing:replaced', 'drawing:history']) {
      chart.on(name, () => listsChanged('drawings'));
    }
    for (const name of ['drawing:created', 'drawing:edited', 'drawing:removed', 'drawing:history', 'drawing:groups']) {
      chart.on(name, keepDrawings);
    }
    chart.on('drawing:replaced', (event) => {
      // A symbol switch takes the drawings off the chart; they stay kept under the symbol they belong to.
      if (event.cause === 'symbol') drawingsSymbol = null;
      else keepDrawings();
    });
    // Vela debounces it, about 500 ms after the last change.
    workspace.on('state:changed', () => post({ kind: 'state:changed', document: snapshotDocument() }));
    chart.on('drawing:tool', (event) => post({ kind: 'drawingTool', tool: event.type ?? null }));
    chart.ready().then(() => {
      velaReady = true;
      postReadyOnceLoaded();
    });
  }

  // Calls `send` with the latest value at most once per animation frame. A hidden page runs no animation
  // frames, so a timer sends it there instead.
  function oncePerFrame(send) {
    let latest;
    let cancel = null;
    function flush() {
      cancel();
      cancel = null;
      send(latest);
    }
    return (value) => {
      latest = value;
      if (cancel !== null) return;
      const frame = requestAnimationFrame(flush);
      const timer = setTimeout(flush, 100);
      cancel = () => { cancelAnimationFrame(frame); clearTimeout(timer); };
    };
  }

  // Vela reports every pan and zoom step and every pointer move; Swift gets the latest of each per frame. The
  // latest range also decides whether to load older bars, before it is posted.
  const postVisibleRange = oncePerFrame((range) => {
    if (range != null) loadOlderBarsNear(range);
    post(range == null ? { kind: 'viewport:changed' } : { kind: 'viewport:changed', from: range.from, to: range.to });
  });
  const postCrosshair = oncePerFrame((event) => {
    if (event.time == null || event.price == null) return post({ kind: 'crosshair' });
    // A series without a value at the crosshair reports NaN, which JSON cannot carry.
    const values = [...(event.values ?? [])].filter(([, value]) => Number.isFinite(value));
    post({
      kind: 'crosshair', time: event.time, price: event.price, paneId: event.paneId,
      values: Object.fromEntries(values), ohlc: event.ohlc,
    });
  });

  // Each list is read whole from Vela and sent once after the events that changed it.
  const lists = {
    indicators() {
      const paneOf = new Map();
      for (const pane of chart.panes.list()) for (const { id } of pane.indicators) paneOf.set(id, pane.id);
      return chart.indicators().filter((handle) => handle.nativeType !== undefined).map((handle) => ({
        id: handle.id,
        type: handle.nativeType,
        title: handle.title,
        visible: handle.visible,
        // An indicator without a legend row is in no pane's list; Vela draws it over the price.
        paneId: paneOf.get(handle.id) ?? 'price',
        inputs: handle.inputValues(),
        schema: handle.inputs.map(inputSchema),
      }));
    },
    drawings() {
      return chart.drawings.all().map(({ id, type, paneId, anchors, locked, visible }) => ({
        id, type, paneId, anchors: anchors.map(({ time, price }) => ({ time, price })), locked, visible,
      }));
    },
    panes() {
      return chart.panes.list().map(({ id, kind, collapsed, heightWeight, indicators }) => ({
        id, kind, collapsed, heightWeight, indicators: indicators.map((indicator) => indicator.id),
      }));
    },
  };
  const changedLists = new Set();
  function listsChanged(...names) {
    if (changedLists.size === 0) queueMicrotask(postChangedLists);
    for (const name of names) changedLists.add(name);
  }
  function postChangedLists() {
    const names = [...changedLists];
    changedLists.clear();
    for (const name of names) post({ kind: name, [name]: lists[name]() });
  }

  function inputSchema({ key, title, type, defval, min, max, options }) {
    return { key, title: typeof title === 'string' ? title : key, type, defval, min, max, options };
  }

  function requireIndicator(id) {
    const handle = chart.indicators().find((indicator) => indicator.id === id);
    if (handle === undefined) throw new Error(`No indicator ${id}`);
    return handle;
  }

  function requireDrawing(id) {
    if (!chart.drawings.all().some((drawing) => drawing.id === id)) throw new Error(`No drawing ${id}`);
  }

  function requireTool(tool) {
    if (Vela.getDrawingType(tool) == null) throw new Error(`Unknown drawing tool ${tool}`);
  }

  function requirePane(id) {
    const pane = chart.panes.list().find((candidate) => candidate.id === id);
    if (pane === undefined) throw new Error(`No pane ${id}`);
    return pane;
  }

  // Hollow candles are Vela's candles with `candles: {bodyVisible: false, borderVisible: true}`. The look they
  // replace comes back when the series leaves them; every other style leaves the candle look alone.
  function applyPriceStyle({ priceStyle, candles }) {
    applyingPriceStyle = true;
    try {
      chart.renderer.set('priceStyle', priceStyle);
    } finally {
      applyingPriceStyle = false;
    }
    if (candles === undefined) return restoreCandles();
    if (candlesBeforeHollow === null) {
      const { bodyVisible, borderVisible } = chart.renderer.getConfig().candles;
      candlesBeforeHollow = { bodyVisible, borderVisible };
    }
    chart.renderer.applyConfig({ candles });
  }

  function restoreCandles() {
    if (candlesBeforeHollow === null) return;
    chart.renderer.applyConfig({ candles: candlesBeforeHollow });
    candlesBeforeHollow = null;
  }

  // `SOURCE:TICKER` with the source uppercased, as Swift writes symbols, so each symbol has one key however Vela
  // spells its provider. Vela's `canonicalSymbol` cannot serve: it knows no symbol before the providers register,
  // and a start restores before that.
  function symbolKey(symbol) {
    const colon = symbol.indexOf(':');
    return colon < 0 ? symbol : symbol.slice(0, colon).toUpperCase() + symbol.slice(colon);
  }

  // Keeps the current symbol's drawings, unless a switch has taken them off the chart. A symbol without drawings
  // keeps no entry.
  function keepDrawings() {
    if (drawingsSymbol === null || drawingsSymbol !== symbolKey(chart.market.symbol)) return;
    const drawings = chart.drawings.toJSON();
    if (drawings.drawings.length === 0 && !(drawings.groups?.length > 0)) drawingsBySymbol.delete(drawingsSymbol);
    else drawingsBySymbol.set(drawingsSymbol, drawings);
  }

  // Puts the drawings of `symbol` on the chart once a switch to it lands. Runs inside the `market:changed`
  // listener, before anything reads the drawings.
  function showDrawingsOf(symbol) {
    const key = symbolKey(symbol);
    if (key === drawingsSymbol) return;
    drawingsSymbol = key;
    chart.drawings.fromJSON(drawingsBySymbol.get(key) ?? { version: 1, drawings: [] });
  }

  // Everything a snapshot holds: Vela's workspace state, every symbol's drawings and, while hollow candles are on,
  // the candle look they replaced.
  function snapshotDocument() {
    keepDrawings();
    const document = { workspace: workspace.getState(), drawingsBySymbol: Object.fromEntries(drawingsBySymbol) };
    if (candlesBeforeHollow !== null) document.candlesBeforeHollow = candlesBeforeHollow;
    document.theme = theme;
    return document;
  }

  function isObject(value) {
    return typeof value === 'object' && value !== null && !Array.isArray(value);
  }

  // Throws unless `document` has the shape `snapshotDocument` gives it. Vela checks the contents of the parts it
  // reads itself.
  function requireSnapshotDocument(document) {
    if (!isObject(document) || !isObject(document.workspace)) throw new Error('The snapshot document is malformed.');
    const { drawingsBySymbol = {}, theme: savedTheme = null, candlesBeforeHollow: candles = null } = document;
    if (!isObject(drawingsBySymbol) || !Object.values(drawingsBySymbol).every(isObject)) {
      throw new Error("The snapshot's drawings are malformed.");
    }
    if (savedTheme !== null && typeof savedTheme !== 'string' && !isObject(savedTheme)) {
      throw new Error("The snapshot's theme is malformed.");
    }
    if (candles !== null && !(isObject(candles) && typeof candles.bodyVisible === 'boolean'
      && typeof candles.borderVisible === 'boolean')) {
      throw new Error("The snapshot's candle look is malformed.");
    }
  }

  // Puts a snapshot document in place: Vela's workspace state, then every symbol's drawings, the current symbol's
  // on the chart. The saved style and candle look replace the chart's, and Swift is told the style. The chart
  // keeps its theme. A malformed document throws before anything changes.
  function applySnapshot(document) {
    requireSnapshotDocument(document);
    const from = chart.renderer.get('priceStyle');
    // The saved colors are applied under the theme they were saved with, and the swap back to the chart's theme
    // re-bases those that theme gave, keeping the ones the user picked.
    const savedTheme = document.theme ?? null;
    applyingPriceStyle = true;
    try {
      if (savedTheme !== null) workspace.setTheme(savedTheme);
      workspace.applyState(document.workspace);
    } finally {
      applyingPriceStyle = false;
      if (savedTheme !== null) workspace.setTheme(theme);
    }
    candlesBeforeHollow = document.candlesBeforeHollow ?? null;
    drawingsBySymbol.clear();
    for (const [symbol, drawings] of Object.entries(document.drawingsBySymbol ?? {})) drawingsBySymbol.set(symbol, drawings);
    drawingsSymbol = symbolKey(chart.market.symbol);
    chart.drawings.fromJSON(drawingsBySymbol.get(drawingsSymbol) ?? { version: 1, drawings: [] });
    const message = { kind: 'priceStyle:change', from, to: chart.renderer.get('priceStyle') };
    // Hollow candles carry their candle look, as in the payload that sets them.
    if (candlesBeforeHollow !== null) {
      const { bodyVisible, borderVisible } = chart.renderer.getConfig().candles;
      message.candles = { bodyVisible, borderVisible };
    }
    post(message);
  }

  // The `marketKey` of the market on show.
  function marketOnShow() {
    const { provider, symbol, timeframe } = chart.market;
    return marketKey(provider, symbol.slice(symbol.indexOf(':') + 1), timeframe);
  }

  // How many bars of the market on show fit in `range`.
  function barsIn(range) {
    return (range.to - range.from) / Vela.timeframeToMs(chart.market.timeframe) + 1;
  }

  // The history entry of the market `key`, made as `loading` when Vela first loads its history.
  function historyOf(key) {
    if (!histories.has(key)) {
      histories.set(key, { bars: 0, oldest: 0, state: 'loading', edge: { from: -Infinity, to: -Infinity } });
    }
    return histories.get(key);
  }

  // Vela reads a failed history request as one with nothing older, so the history load under way notes the failure.
  function historyRequestFailed(key) {
    const history = historyOf(key);
    if (history.state === 'loading') history.state = 'failing';
  }

  // Follows the history of the market on show. A market's load starts it afresh; each end of its history, the
  // market's own load or a load of older bars, says whether older bars may exist.
  function followHistory() {
    chart.on('load:start', () => histories.clear());
    chart.on('history:complete', ({ reason, oldestTime, barsLoaded }) => {
      const history = historyOf(marketOnShow());
      history.state = reason === 'genesis' && history.state !== 'failing' ? 'complete' : 'more';
      history.bars = barsLoaded;
      history.oldest = oldestTime;
      const range = chart.getVisibleRange();
      history.edge = { from: range?.from ?? -Infinity, to: range?.to ?? -Infinity };
    });
  }

  // Asks Vela for older bars of the market on show when `range` scrolls back to within one visible width of the
  // oldest bar. Vela keeps the view where it is and posts no load events, so Swift's phase stays as it is. Nothing is
  // asked while history loads, once the source has nothing older, or during a replay, which a new depth would end.
  function loadOlderBarsNear(range) {
    const history = histories.get(marketOnShow());
    if (history?.state !== 'more' || chart.replay.state.active) return;
    // Vela ends a market's own load in `depth` even when its source sent fewer bars than asked, and live bars move a
    // view that shows the whole history along, so only a scroll back asks.
    if (!scrollsBack(history, range)) return;
    if (history.bars === 0 || range.from - history.oldest > range.to - range.from) return;
    // Vela keeps the newest `bars` it is asked for, and ignores the depth it already has, which a failed load leaves
    // above the bars it holds.
    let bars = history.bars + Math.max(fewestOlderBars, Math.ceil(2 * barsIn(range)));
    if (bars === chart.market.bars) bars += 1;
    depthBeforeOlderBars ??= chart.market.bars ?? velaDepth;
    history.state = 'loading';
    velaSetMarket({ bars });
  }

  // Whether `range` scrolls back from the newest edges since the history last ended: its left edge moved back, or it
  // starts at the oldest bar and its right edge moved back. Vela starts a view that reaches past the oldest bar at
  // that bar, so there only the right edge tells a scroll back. A range that does not scroll back moves the edges.
  function scrollsBack(history, range) {
    const { edge } = history;
    if (range.from < edge.from || (range.from <= history.oldest && range.to < edge.to)) return true;
    edge.from = Math.max(edge.from, range.from);
    edge.to = Math.max(edge.to, range.to);
    return false;
  }

  // Vela loads every market the chart switches to at the depth it was last given, which loads of older bars raise.
  // The chart's `setMarket`, which ChartKit, Vela's own symbol search and timeframe picker, and a restored state all
  // call, is replaced on that instance: a switch that asks for no depth of its own loads at the one from before.
  function keepDepthAcrossSwitches() {
    velaSetMarket = chart.setMarket.bind(chart);
    chart.setMarket = (options) => {
      if (options.bars !== undefined) {
        depthBeforeOlderBars = null;
      } else if (depthBeforeOlderBars !== null && switchesMarket(options)) {
        options = { ...options, bars: depthBeforeOlderBars };
        depthBeforeOlderBars = null;
      }
      return velaSetMarket(options);
    };
  }

  // Whether `setMarket(options)` loads a market, as Vela decides it. A depth given with any other change trims or
  // extends the bars on show instead.
  function switchesMarket({ force, symbol, timeframe, session, data }) {
    const market = chart.market;
    return force === true || data !== undefined
      || (symbol !== undefined && symbol !== market.symbol)
      || (timeframe !== undefined && timeframe !== market.timeframe)
      || (session !== undefined && session !== market.session);
  }

  // Vela parks the load of a market no registered provider serves until one registers. It ends the first load
  // itself once the providers have listed their symbols; a later load of such a market ends here, at once and
  // without bars.
  function endUnservedLoads() {
    chart.on('load:start', ({ symbol, timeframe }) => {
      if (chart.data.resolve(symbol) === null) post({ kind: 'load:end', symbol, timeframe, bars: 0 });
    });
  }

  // The chart as a PNG in base64, or null when it shows nothing.
  function screenshotPNG() {
    const url = workspace.screenshot();
    return url === null ? null : url.slice(url.indexOf(',') + 1);
  }

  // Hands the chart's image to Swift to share, named after the market on show.
  function shareScreenshot() {
    const png = screenshotPNG();
    if (png === null) return;
    post({ kind: 'share', png, symbol: chart.market.symbol, timeframe: chart.market.timeframe });
  }

  // Marks clipboard text that holds copied drawings.
  const drawingsOnClipboard = 'chartkit.drawings';

  // The drawings clipboard text holds, or none for any other text. Only objects with a string `type` that Vela can
  // revive are kept: Vela's paste opens an undo step first, and a drawing that throws midway leaves it open, which
  // breaks undo from then on.
  function drawingsIn(text) {
    let value;
    try {
      value = JSON.parse(text);
    } catch {
      return [];
    }
    if (value?.kind !== drawingsOnClipboard || !Array.isArray(value.drawings)) return [];
    return value.drawings.filter(
      (drawing) => isObject(drawing) && typeof drawing.type === 'string' && revives(drawing));
  }

  function revives(drawing) {
    try {
      Vela.reviveDrawing(drawing);
      return true;
    } catch {
      return false;
    }
  }

  // Vela keeps copied drawings in its own memory; they go to the system clipboard instead, as text, and a paste
  // reads them back from there. Vela's shortcuts and `chart.drawings` both copy and paste through its drawing
  // controller, so its two methods are replaced on that instance.
  function useSystemClipboard() {
    const controller = chart.drawings.ctrl;
    const copy = controller.copy.bind(controller);
    const paste = controller.paste.bind(controller);
    controller.copy = (ids) => {
      const before = controller.clipboard;
      copy(ids);
      // Copying nothing leaves the clipboard alone.
      if (controller.clipboard === before) return;
      const text = JSON.stringify({ kind: drawingsOnClipboard, drawings: controller.clipboard });
      post({ kind: 'clipboard', action: 'write', text });
    };
    // Vela's paste is synchronous and its callers ignore what it returns; this one pastes once Swift answers.
    controller.paste = () => {
      post({ kind: 'clipboard', action: 'read' }).then((reply) => {
        controller.clipboard = drawingsIn(reply?.text);
        try {
          paste();
        } catch (error) {
          reportScriptError(`The copied drawings were not pasted: ${String(error)}`);
        }
      });
      return [];
    };
  }

  // Each operation takes the payload Swift sent and returns its reply, or nothing.
  const operations = {
    async setMarket({ symbol, timeframe, force }) {
      const switched = chart.setMarket({ symbol, timeframe, force });
      // Vela never lands a switch to a market no provider serves, so the op does not wait for one.
      if (chart.data.resolve(symbol) !== null) await switched;
    },
    setPriceStyle: applyPriceStyle,
    snapshot() {
      return { document: snapshotDocument() };
    },
    restore({ document }) {
      applySnapshot(document);
    },
    screenshot() {
      return { png: screenshotPNG() };
    },
    setTheme(operation) {
      theme = operation.theme;
      workspace.setTheme(theme);
    },
    showRange({ from, to }) {
      chart.setVisibleRange({ from, to });
    },
    showPreset({ preset }) {
      chart.setVisibleRangePreset(preset);
    },
    // Vela pans by a share of the visible width, so the bars become that share of the bars on screen.
    scroll({ bars }) {
      const range = chart.getVisibleRange();
      if (range === null) return;
      chart.panBy(bars / barsIn(range));
    },
    // Keeps the visible width and ends it at the newest bar handed to Vela.
    scrollToLatest() {
      const range = chart.getVisibleRange();
      if (range === null) return;
      const newest = newestBarTimes.get(marketOnShow());
      if (newest === undefined) return;
      chart.setVisibleRange({ from: newest - (range.to - range.from), to: newest });
    },
    async indicatorCatalog() {
      const available = await chart.availableNativeIndicators();
      return {
        indicators: available.filter((entry) => entry.supported).map(({ type, title, multiInstance, beta }) => ({
          type,
          title,
          multiInstance: multiInstance ?? false,
          beta: beta ?? false,
          inputs: Vela.getNativeIndicator(type, chart.i18n).inputsSchema().map(inputSchema),
        })),
      };
    },
    addIndicator({ type, inputs }) {
      // Vela adds an unknown type as an indicator that never draws, so it is refused here.
      if (Vela.getNativeIndicator(type) === undefined) throw new Error(`Unknown indicator ${type}`);
      return { id: chart.addNativeIndicator(type, { inputs }).id };
    },
    updateIndicator({ id, inputs }) {
      requireIndicator(id).setInputs(inputs);
    },
    setIndicatorVisible({ id, visible }) {
      requireIndicator(id).setVisible(visible);
    },
    moveIndicator({ id, target }) {
      requireIndicator(id);
      if (target.pane !== undefined) requirePane(target.pane);
      chart.panes.moveIndicator(id, target);
    },
    removeIndicator({ id }) {
      requireIndicator(id).remove();
    },
    beginDrawing({ tool }) {
      requireTool(tool);
      chart.drawings.setTool(tool);
    },
    cancelDrawing() {
      chart.drawings.setTool(null);
    },
    addDrawing({ tool, paneId, anchors }) {
      requireTool(tool);
      requirePane(paneId);
      const drawing = chart.drawings.add(tool, { paneId, anchors });
      if (drawing === null) throw new Error(`The chart cannot draw a ${tool}`);
      return { id: drawing.id };
    },
    moveDrawing({ id, anchors }) {
      requireDrawing(id);
      chart.drawings.update(id, { anchors });
    },
    setDrawingLocked({ id, locked }) {
      requireDrawing(id);
      chart.drawings.lock(id, locked);
    },
    setDrawingVisible({ id, visible }) {
      requireDrawing(id);
      chart.drawings.show(id, visible);
    },
    removeDrawing({ id }) {
      requireDrawing(id);
      chart.drawings.remove(id);
    },
    removeAllDrawings() {
      chart.drawings.clear();
    },
    undo() {
      chart.drawings.undo();
    },
    redo() {
      chart.drawings.redo();
    },
    movePane({ id, direction }) {
      requirePane(id);
      chart.panes.move(id, direction);
    },
    removePane({ id }) {
      if (requirePane(id).kind === 'price') throw new Error('The price pane cannot be removed.');
      chart.panes.remove(id);
    },
    setPaneCollapsed({ id, collapsed }) {
      requirePane(id);
      chart.panes.collapse(id, collapsed);
    },
    setPaneHeightWeight({ id, weight }) {
      requirePane(id);
      chart.panes.setHeightWeight(id, weight);
    },
  };

  // Vela has no public reader for the bars it holds, so this reads the series its orchestrator keeps.
  function debugLastBar() {
    const bars = chart.orchestrator.rawBars;
    const bar = bars[bars.length - 1];
    if (bar === undefined) return { bar: null };
    const row = [bar.time, bar.open, bar.high, bar.low, bar.close];
    if (bar.volume !== undefined) row.push(bar.volume);
    return { bar: row };
  }

  // The number of bars Vela holds, read from the same series.
  function debugBarCount() {
    return { count: chart.orchestrator.rawBars.length };
  }

  // Clicks the topbar's screenshot button, as the user would.
  function debugClickScreenshot() {
    const button = document.querySelector('.vela-widget-screenshot');
    if (button === null) throw new Error('The topbar has no screenshot button.');
    button.click();
  }

  window.chartkit = {
    post,

    // Builds the single-chart workspace from the options Swift sends, restores the snapshot it carries, if any,
    // and then registers the sources. Replies whether the snapshot was restored.
    start(payload) {
      const options = JSON.parse(payload);
      session = options.session;
      // The first load begins inside the constructor, before any listener can be attached. It waits for a
      // provider that serves the symbol.
      post({ kind: 'load:start' });
      workspace = new Vela.VelaWorkspace('#chart', {
        layout: false,
        persist: false,
        live: true,
        symbol: options.symbol,
        timeframe: options.timeframe,
        priceStyle: options.priceStyle,
        theme: options.theme,
        layoutMode: options.layoutMode,
        timeframes: options.timeframes,
        timezone: options.timezone,
        locale: options.locale,
        // Vela's defaults without the alerts bell and the layout picker.
        topbar: {
          left: ['symbol', 'compare', 'timeframes', 'style', 'indicators', 'actions', 'undo-redo'],
          right: ['actions', 'panels', 'screenshot', 'fullscreen'],
        },
      });
      chart = workspace.chart;
      // Vela's screenshot button, its drawer entry and its shortcut all download through the workspace's
      // `downloadScreenshot`, which a web view cannot save; the image goes to Swift's share instead.
      workspace.downloadScreenshot = shareScreenshot;
      useSystemClipboard();
      keepDepthAcrossSwitches();
      theme = options.theme;
      chart.drawings.setClearOnSymbolChange(true);
      drawingsSymbol = symbolKey(chart.market.symbol);
      applyPriceStyle(options);
      forwardEvents();
      followHistory();
      let restored = false;
      if (options.snapshot !== undefined) {
        // A saved state that cannot be restored must not keep the chart from starting, launch after launch.
        try {
          applySnapshot(options.snapshot);
          restored = true;
        } catch (error) {
          reportScriptError(`The saved chart state was not restored: ${String(error)}`);
        }
      }
      // Registering a provider that serves the symbol fires the first load, so a restored chart loads its own market.
      for (const source of options.sources) chart.data.registerProvider(source.name, makeProvider(source));
      endUnservedLoads();
      if (options.debug) {
        window.chartkit.debug = { workspace, subscriptions };
        debugOperations = { debugLastBar, debugBarCount, debugClickScreenshot };
      }
      return JSON.stringify({ restored });
    },

    // Runs one operation and resolves with its reply as JSON, or null, once the chart has applied it.
    async perform(payload) {
      const operation = JSON.parse(payload);
      const run = Object.hasOwn(operations, operation.op) ? operations[operation.op]
        : Object.hasOwn(debugOperations, operation.op) ? debugOperations[operation.op]
        : undefined;
      if (run === undefined) throw new Error(`Unknown operation ${operation.op}`);
      const reply = await run(operation);
      return reply === undefined ? null : JSON.stringify(reply);
    },

    // Delivers each batch of live bars to the subscription it belongs to. Batches for a closed subscription are dropped.
    push(payload) {
      for (const { id, bars } of JSON.parse(payload)) {
        const onBar = subscriptions.get(id);
        if (onBar !== undefined) for (const bar of bars) onBar(expandBar(bar));
      }
      return null;
    },
  };
})();
