/* Stands for WebView2 in a frame that is isolated (sandbox without same-origin): it reaches the page around it only with messages.
 * It accepts messages only from that page, which is its parent; the page checks where each message comes from too. */
"use strict";
window.chrome = {
  webview: {
    // The frame has an opaque origin, so the target is "*": the message is not secret, the page checks its source.
    postMessage: message => window.parent.postMessage(message, "*"),
    addEventListener: (type, receive) => {
      if (type !== "message") return;
      window.addEventListener("message", event => { if (event.source === window.parent) receive({ data: event.data }); });
    },
  },
};
