// The page half of the bridge. Swift calls `start`, `perform` and `push` with one JSON string each; the
// page sends Swift one JSON message per request or event through `post`, and parses the reply, if any.
(function () {
  'use strict';
  const native = window.webkit.messageHandlers.chartkit;
  const subscriptions = new Map();
  let nextSubscription = 1;
  let chart = null;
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
        return unwrap(reply).bars.map(expandBar);
      },
      async listSymbols() {
        return unwrap(await post({ kind: 'symbols', source: name })).symbols;
      },
      async getSymbolInfo(ticker) {
        return unwrap(await post({ kind: 'symbolInfo', source: name, ticker })).info;
      },
      subscribe(ticker, timeframe, onBar) {
        const id = nextSubscription++;
        subscriptions.set(id, onBar);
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
    chart.on('market:changed', (event) => post({ kind: 'market:changed', symbol: event.symbol, timeframe: event.timeframe }));
    chart.on('priceStyle:change', (event) => post({ kind: 'priceStyle:change', from: event.from, to: event.to }));
    chart.renderer.onCrosshairMove((event) => {
      if (event.time == null || event.price == null) return post({ kind: 'crosshair' });
      post({
        kind: 'crosshair', time: event.time, price: event.price, paneId: event.paneId,
        values: Object.fromEntries(event.values ?? []), ohlc: event.ohlc,
      });
    });
    chart.renderer.onClick((event) => post({ kind: 'tap', time: event.time, price: event.price, paneId: event.paneId }));
    chart.on('viewport:changed', postVisibleRange);
    chart.ready().then(() => {
      post({ kind: 'ready' });
      postVisibleRange(chart.getVisibleRange());
    });
  }

  // Vela reports every pan and zoom step; Swift gets at most one range per frame, the latest. A hidden page
  // runs no animation frames, so a timer flushes the range there instead.
  let latestRange = null;
  let rangeFlush = null;
  function postVisibleRange(range) {
    latestRange = range;
    if (rangeFlush !== null) return;
    const frame = requestAnimationFrame(() => flushVisibleRange());
    const timer = setTimeout(() => flushVisibleRange(), 100);
    rangeFlush = () => { cancelAnimationFrame(frame); clearTimeout(timer); };
  }
  function flushVisibleRange() {
    rangeFlush();
    rangeFlush = null;
    const range = latestRange;
    post(range == null ? { kind: 'viewport:changed' } : { kind: 'viewport:changed', from: range.from, to: range.to });
  }

  // Vela has no public reader for the bars it holds, so this reads the series its orchestrator keeps.
  function debugLastBar() {
    const bars = chart.orchestrator.rawBars;
    const bar = bars[bars.length - 1];
    if (bar === undefined) return JSON.stringify({ bar: null });
    const row = [bar.time, bar.open, bar.high, bar.low, bar.close];
    if (bar.volume !== undefined) row.push(bar.volume);
    return JSON.stringify({ bar: row });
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
      const workspace = new Vela.VelaWorkspace('#chart', {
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
      forwardEvents();
      if (options.debug) {
        window.chartkit.debug = { workspace, subscriptions };
        debugOperations = { debugLastBar };
      }
      return null;
    },

    // Runs one operation and resolves once the chart has applied it.
    async perform(payload) {
      const operation = JSON.parse(payload);
      switch (operation.op) {
        case 'setMarket':
          await chart.setMarket({ symbol: operation.symbol, timeframe: operation.timeframe, force: operation.force });
          return null;
        default:
          if (Object.hasOwn(debugOperations, operation.op)) return debugOperations[operation.op](operation);
          throw new Error(`Unknown operation ${operation.op}`);
      }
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
