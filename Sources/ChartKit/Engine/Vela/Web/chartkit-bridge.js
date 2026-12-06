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
  // The candle look hollow candles replaced, while they are on.
  let candlesBeforeHollow = null;
  let applyingPriceStyle = false;
  // Operations for tests, registered only when Swift starts a debug build.
  let debugOperations = {};

  async function post(message) {
    const reply = await native.postMessage(JSON.stringify(message));
    return typeof reply === 'string' ? JSON.parse(reply) : null;
  }

  // Returns a reply, or throws the error it carries.
  function unwrap(reply) {
    if (reply === null) throw new Error('Swift sent no reply.');
    if (reply.error !== undefined) throw new Error(reply.error);
    return reply;
  }

  window.onerror = (message) => {
    post({ kind: 'jsError', message: String(message) });
  };

  function expandBar([time, open, high, low, close, volume]) {
    return volume === undefined ? { time, open, high, low, close } : { time, open, high, low, close, volume };
  }

  function marketKey(provider, ticker, timeframe) {
    return `${provider}|${ticker}|${timeframe}`;
  }

  function noteNewestBar(key, time) {
    if (time !== undefined) newestBarTimes.set(key, Math.max(time, newestBarTimes.get(key) ?? time));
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
        const reply = await post({
          kind: 'bars', source: name, ticker, timeframe, from: range.from, to: range.to, limit: range.limit,
        });
        if (reply !== null && reply.unavailable !== undefined) {
          const { finest, default: suggested } = reply.unavailable;
          throw new Vela.DataUnavailableError({ reason: 'timeframe', finest, default: suggested });
        }
        const bars = unwrap(reply).bars.map(expandBar);
        // Swift sends bars sorted by time.
        noteNewestBar(marketKey(name, ticker, timeframe), bars.at(-1)?.time);
        return bars;
      },
      async listSymbols() {
        return unwrap(await post({ kind: 'symbols', source: name })).symbols;
      },
      async getSymbolInfo(ticker) {
        return unwrap(await post({ kind: 'symbolInfo', source: name, ticker })).info;
      },
      subscribe(ticker, timeframe, onBar) {
        const id = nextSubscription++;
        const key = marketKey(name, ticker, timeframe);
        subscriptions.set(id, (bar) => {
          noteNewestBar(key, bar.time);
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
    chart.on('load:start', () => post({ kind: 'load:start' }));
    chart.on('load:end', (event) => post({ kind: 'load:end', bars: event.bars }));
    chart.on('market:changed', (event) => {
      post({ kind: 'market:changed', symbol: event.symbol, timeframe: event.timeframe });
      listsChanged('indicators', 'drawings', 'panes');
    });
    chart.on('priceStyle:change', (event) => {
      // A style picked in Vela's own menu leaves hollow candles.
      if (!applyingPriceStyle) queueMicrotask(restoreCandles);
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
    chart.on('drawing:tool', (event) => post({ kind: 'drawingTool', tool: event.type ?? null }));
    chart.ready().then(() => {
      post({ kind: 'ready' });
      postVisibleRange(chart.getVisibleRange());
      listsChanged('indicators', 'drawings', 'panes');
      post({ kind: 'drawingTool', tool: chart.drawings.getTool() });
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

  // Vela reports every pan and zoom step and every pointer move; Swift gets the latest of each per frame.
  const postVisibleRange = oncePerFrame((range) => {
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

  // Each operation takes the payload Swift sent and returns its reply, or nothing.
  const operations = {
    async setMarket({ symbol, timeframe, force }) {
      await chart.setMarket({ symbol, timeframe, force });
    },
    setPriceStyle: applyPriceStyle,
    setTheme({ theme }) {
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
      const visibleBars = (range.to - range.from) / Vela.timeframeToMs(chart.market.timeframe) + 1;
      chart.panBy(bars / visibleBars);
    },
    // Keeps the visible width and ends it at the newest bar handed to Vela.
    scrollToLatest() {
      const range = chart.getVisibleRange();
      if (range === null) return;
      const { provider, symbol, timeframe } = chart.market;
      const newest = newestBarTimes.get(marketKey(provider, symbol.slice(symbol.indexOf(':') + 1), timeframe));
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

  window.chartkit = {
    post,

    // Builds the single-chart workspace from the options Swift sends.
    start(payload) {
      const options = JSON.parse(payload);
      const providers = {};
      for (const source of options.sources) providers[source.name] = () => makeProvider(source);
      // The first load begins inside the constructor, before any listener can be attached.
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
        providers,
      });
      chart = workspace.chart;
      applyPriceStyle(options);
      forwardEvents();
      if (options.debug) {
        window.chartkit.debug = { workspace, subscriptions };
        debugOperations = { debugLastBar };
      }
      return null;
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
