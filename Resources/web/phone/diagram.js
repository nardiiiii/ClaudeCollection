/* Draws Mermaid diagrams for the conversation page. This page runs apart from it and has no network:
 * the host sends a source and receives the SVG, which the conversation shows only as a picture. */
(function () {
  'use strict';

  const host = window.chrome && window.chrome.webview;
  // Outside WebView2 the page is driven by hand: window.__receive takes a message, window.__sent collects the answers.
  if (!host) {
    window.__sent = [];
    window.__receive = handle;
  }
  const post = (message) => { if (host) host.postMessage(message); else window.__sent.push(message); };

  const stage = document.getElementById('stage');
  let queue = Promise.resolve();
  let count = 0;

  // One at a time and in order: Mermaid keeps shared state while it draws.
  function handle(message) {
    if (!message || typeof message !== 'object' || message.type !== 'draw') return;
    queue = queue.then(() => draw(message));
  }

  async function draw(message) {
    const id = 'diagram' + ++count;
    let svg = null;
    try {
      mermaid.initialize({
        startOnLoad: false,
        securityLevel: 'strict',
        theme: message.dark ? 'dark' : 'default',
        suppressErrorRendering: true,
        // The system font of the phone, as the Mac draws it.
        fontFamily: '-apple-system, sans-serif',
      });
      const { svg: drawn } = await mermaid.render(id, String(message.source));
      stage.innerHTML = drawn;
      const element = stage.querySelector('svg');
      // Sized from the viewBox: an image without a size would have none of its own.
      const view = element.viewBox.baseVal;
      if (view && view.width) {
        element.setAttribute('width', view.width);
        element.setAttribute('height', view.height);
      }
      element.style.removeProperty('max-width');
      // Only well-formed XML can be used as an image.
      svg = new XMLSerializer().serializeToString(element);
    } catch (error) {
      svg = null;
    } finally {
      stage.replaceChildren();
      // Mermaid leaves its working elements in the body when it fails.
      for (const leftover of document.querySelectorAll('[id="' + id + '"], [id="d' + id + '"]')) leftover.remove();
    }
    post({ type: 'drawing', key: message.key, svg });
  }

  if (host) host.addEventListener('message', (event) => handle(event.data));

  post({ type: 'ready' });
})();
