/* Terminal page for the Windows edition, shown in WebView2.
 * One xterm.js terminal per chat; the process itself (ConPTY) lives in the host,
 * which sends output and receives input. Terminal text is never parsed as HTML. */
(function () {
  'use strict';

  const host = window.chrome && window.chrome.webview;
  // Outside WebView2 (plain browser) messages are collected in window.__sent.
  const outbox = host ? null : (window.__sent = []);
  const post = (message) => {
    if (host) host.postMessage(message);
    else outbox.push(message);
  };

  // Size used when the terminal is hidden or cannot be measured.
  const FALLBACK_COLS = 100;
  const FALLBACK_ROWS = 30;
  const HEX_COLOR = /^#[0-9a-fA-F]{6}$/;
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const container = document.getElementById('terminals');
  const tip = document.getElementById('tip');
  const tipUrl = document.getElementById('tip-url');

  const LIGHT_THEME = {
    background: '#f3f3f3', foreground: '#1a1a1a', cursor: '#005fb8', cursorAccent: '#f3f3f3',
    selectionBackground: 'rgba(0, 95, 184, 0.25)',
    black: '#1a1a1a', red: '#c42b1c', green: '#2e7d32', yellow: '#8a6100',
    blue: '#005fb8', magenta: '#7a3e9d', cyan: '#00717a', white: '#d6d6d6',
    brightBlack: '#5d5d5d', brightRed: '#d13438', brightGreen: '#38813b', brightYellow: '#9d5d00',
    brightBlue: '#0f6cbd', brightMagenta: '#8e4ec6', brightCyan: '#09685a', brightWhite: '#fbfbfb',
  };
  const DARK_THEME = {
    background: '#202020', foreground: '#f2f2f2', cursor: '#60cdff', cursorAccent: '#202020',
    selectionBackground: 'rgba(96, 205, 255, 0.3)',
    black: '#1c1c1c', red: '#ff8a80', green: '#6ccb5f', yellow: '#f0c060',
    blue: '#60cdff', magenta: '#c586c0', cyan: '#4ec9b0', white: '#cccccc',
    brightBlack: '#6e6e6e', brightRed: '#ffa19a', brightGreen: '#8ee081', brightYellow: '#ffd98a',
    brightBlue: '#8fdcff', brightMagenta: '#d7a4d6', brightCyan: '#7fe0cc', brightWhite: '#f2f2f2',
  };

  const panes = new Map(); // chat -> { chat, term, fit, pane, opened, title }
  let shown = null;
  let dark = false;
  let accent = null;

  // ---- Theme ----

  function themeFor() {
    const theme = Object.assign({}, dark ? DARK_THEME : LIGHT_THEME);
    if (accent) theme.cursor = accent;
    return theme;
  }

  function applyTheme(message) {
    dark = !!message.dark;
    accent = HEX_COLOR.test(message.accent || '') ? message.accent : null;
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
    for (const entry of panes.values()) entry.term.options.theme = themeFor();
  }

  // ---- Keyboard, mouse and links ----

  function copySelection(term) {
    const text = term.getSelection();
    if (text) post({ type: 'copy', text });
    term.clearSelection();
  }

  // Keydown only. Returning false stops xterm from handling the key.
  function handleKey(entry, event) {
    if (event.type !== 'keydown') return true;
    const term = entry.term;
    const key = event.key.toLowerCase();

    if (event.ctrlKey && !event.altKey && !event.metaKey) {
      // Ctrl+C is the interrupt unless there is a selection to copy.
      if (key === 'c' && (event.shiftKey || term.hasSelection())) {
        event.preventDefault();
        copySelection(term);
        return false;
      }
      // Let the browser paste: xterm listens to its 'paste' event.
      if (key === 'v') return false;
    }

    // Shift+Enter sends its own sequence; preventDefault also stops the keypress Enter.
    if (event.key === 'Enter' && event.shiftKey && !event.ctrlKey && !event.altKey && !event.metaKey) {
      event.preventDefault();
      term.input('\x1b\r', true);
      return false;
    }
    return true;
  }

  // Shared by plain-text and OSC 8 links: only Ctrl+click opens, only web addresses.
  function openLink(event, uri) {
    if (!event || !event.ctrlKey) return;
    let url;
    try {
      url = new URL(uri);
    } catch {
      return;
    }
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return;
    post({ type: 'link', url: uri });
  }

  function showTip(event, uri) {
    tipUrl.textContent = uri;
    tip.hidden = false;
    const left = Math.min(event.clientX + 12, window.innerWidth - tip.offsetWidth - 4);
    tip.style.left = Math.max(4, left) + 'px';
    tip.style.top = (event.clientY + 18) + 'px';
  }

  function hideTip() {
    tip.hidden = true;
  }

  // ---- Terminals ----

  function fitShown(entry) {
    if (!entry.opened || entry.pane.clientWidth === 0 || entry.pane.clientHeight === 0) return;
    entry.fit.fit();
  }

  function reveal(entry) {
    if (!entry.opened) {
      entry.term.open(entry.pane);
      entry.opened = true;
    }
    fitShown(entry);
    entry.term.focus();
  }

  function createEntry(chat) {
    const pane = document.createElement('div');
    pane.className = 'pane';
    pane.hidden = chat !== shown;
    container.append(pane);

    const term = new window.Terminal({
      fontFamily: '"Cascadia Mono", Consolas, monospace',
      fontSize: 13,
      scrollback: 5000,
      cursorBlink: !reduceMotion.matches,
      minimumContrastRatio: 4.5,
      allowProposedApi: false,
      cols: FALLBACK_COLS,
      rows: FALLBACK_ROWS,
      theme: themeFor(),
      linkHandler: { activate: openLink, hover: showTip, leave: hideTip },
    });
    const fit = new window.FitAddon.FitAddon();
    term.loadAddon(fit);
    term.loadAddon(new window.WebLinksAddon.WebLinksAddon(openLink, { hover: showTip, leave: hideTip }));

    const entry = { chat, term, fit, pane, opened: false, title: '' };
    term.attachCustomKeyEventHandler((event) => handleKey(entry, event));
    term.onData((data) => post({ type: 'input', chat, data }));
    term.onResize(({ cols, rows }) => post({ type: 'resize', chat, cols, rows }));
    term.onTitleChange((title) => {
      if (title === entry.title) return;
      entry.title = title;
      post({ type: 'title', chat, title });
    });
    // Right click: copy the selection if there is one, otherwise ask the host to paste.
    pane.addEventListener('contextmenu', (event) => {
      event.preventDefault();
      if (term.hasSelection()) copySelection(term);
      else post({ type: 'askPaste', chat });
    });

    panes.set(chat, entry);
    return entry;
  }

  function disposeEntry(entry) {
    entry.term.dispose();
    entry.pane.remove();
    panes.delete(entry.chat);
  }

  function handleOpen(chat) {
    const old = panes.get(chat);
    if (old) disposeEntry(old);
    const entry = createEntry(chat);
    if (!entry.pane.hidden) reveal(entry);
    post({ type: 'opened', chat, cols: entry.term.cols, rows: entry.term.rows });
  }

  function handleShow(chat) {
    shown = chat ?? null;
    hideTip();
    for (const entry of panes.values()) entry.pane.hidden = entry.chat !== shown;
    const entry = panes.get(shown);
    if (entry) reveal(entry);
  }

  function handleOutput(chat, data) {
    const bytes = Uint8Array.from(atob(data), (char) => char.charCodeAt(0));
    const entry = panes.get(chat);
    // Without a terminal there is nothing to wait for.
    if (!entry) {
      post({ type: 'ack', chat, bytes: bytes.length });
      return;
    }
    // The callback runs after xterm has parsed the bytes: the host's flow control counts on it.
    entry.term.write(bytes, () => post({ type: 'ack', chat, bytes: bytes.length }));
  }

  // ---- Messages ----

  function handle(message) {
    if (!message || typeof message !== 'object') return;
    switch (message.type) {
      case 'theme': applyTheme(message); break;
      case 'open': handleOpen(message.chat); break;
      case 'show': handleShow(message.chat); break;
      case 'output': handleOutput(message.chat, message.data); break;
      case 'paste': panes.get(message.chat)?.term.paste(message.text); break;
      case 'focus': {
        const entry = panes.get(shown);
        if (entry && entry.opened) entry.term.focus();
        break;
      }
      case 'close': {
        const entry = panes.get(message.chat);
        if (entry) disposeEntry(entry);
        break;
      }
      default: break;
    }
  }

  // Resizing the window re-fits the shown terminal, once per frame.
  let frameQueued = false;
  new ResizeObserver(() => {
    if (frameQueued) return;
    frameQueued = true;
    requestAnimationFrame(() => {
      frameQueued = false;
      const entry = panes.get(shown);
      if (entry) fitShown(entry);
    });
  }).observe(container);

  if (host) {
    host.addEventListener('message', (event) => handle(event.data));
  } else {
    window.__receive = handle;
  }

  post({ type: 'ready' });
})();
