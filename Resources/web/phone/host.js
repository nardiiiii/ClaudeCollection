/* Stands for WebView2: the page that holds this one answers the messages of conversation.js. */
"use strict";
window.chrome = {
  webview: {
    postMessage: message => window.parent.phoneHost.receive(window, message),
    addEventListener: (type, receive) => { if (type === "message") window.phoneReceive = data => receive({ data }); },
  },
};
