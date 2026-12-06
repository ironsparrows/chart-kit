// Message plumbing between the page and Swift. The engine entry points are added with the Vela bridge.
(function () {
  const native = window.webkit.messageHandlers.chartkit;
  window.chartkit = {
    // Sends one JSON message to Swift and resolves with its reply.
    post(message) { return native.postMessage(JSON.stringify(message)); },
  };
})();
