/* Conversation page for the Windows edition, shown in WebView2.
 * Chat text is never parsed as HTML: only Markdown goes through markdown-it
 * and then DOMPurify. */
(function () {
  'use strict';

  const host = window.chrome && window.chrome.webview;
  // Outside WebView2 (plain browser) messages to the host are dropped.
  const post = (message) => { if (host) host.postMessage(message); };

  const scroller = document.getElementById('scroll');
  const itemsBox = document.getElementById('items');
  const olderButton = document.getElementById('older');
  const emptyNote = document.getElementById('empty');
  const activityBox = document.getElementById('activity');
  const activityText = document.getElementById('activity-text');
  const activityTime = document.getElementById('activity-time');
  const toBottomButton = document.getElementById('to-bottom');
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

  const SCROLL_SLACK = 40;
  const TEXT_LINES = 12;
  const DIFF_LINES = 20;
  const IMAGE_BASE = 'https://files.local/';
  const TOKEN_KINDS = new Set(['keyword', 'string', 'comment', 'number']);
  const ACTION_LABELS = { retry: 'Riprova', reopen: 'Riapri', login: 'Accedi', openSettings: 'Apri Impostazioni' };
  const OUTCOME_LABELS = { running: 'In corso', failed: 'Non riuscita', denied: 'Rifiutata', interrupted: 'Interrotta' };
  const DIFF_KIND_LABELS = { created: 'Nuovo file', updated: 'Modificato', deleted: 'Eliminato', renamed: 'Rinominato' };
  const STEP_LABELS = { done: 'Fatto', running: 'In corso', pending: 'Da fare' };
  const DRAWING_LIMIT = 50000; // longer Mermaid sources stay code
  const DRAWINGS_LIMIT = 200;
  const DRAWING_ERROR = 'Il diagramma ha errori: ecco il testo.';
  const PREVIEW_ORIGIN = 'https://preview.local/';
  const PREVIEW_WAIT_MS = 5000;
  const PREVIEW_MAX_HEIGHT = 10000; // whatever a page reports, it is clamped to this
  const PREVIEW_UNAVAILABLE = "L'anteprima non è disponibile.";
  const WIDGET_START = 200;
  const WIDGET_MAX = 480;
  const DEFAULT_EMPTY = emptyNote.textContent;

  const entries = new Map(); // id -> { item, node, ui }
  let order = [];
  let fields = {};
  let pendingBelow = false; // content arrived while the user was above the bottom
  let tokenSeq = 0;
  const pendingTokens = new Map(); // key -> colouring targets
  const dirtyIds = new Set();
  let frameQueued = false;

  // ---- Markdown ----

  const md = window.markdownit({ html: false, linkify: true, breaks: false });
  // Remote images are not loaded: they become a link, then a button that asks the app for the picture.
  md.renderer.rules.image = (tokens, index) => {
    const token = tokens[index];
    const src = token.attrGet('src') || '';
    const label = md.utils.escapeHtml(token.content || src);
    return src ? '<a' + (/^https?:/i.test(src) ? ' class="remote-picture"' : '') + ' href="' + md.utils.escapeHtml(src) + '">' + label + '</a>' : label;
  };

  const purify = window.DOMPurify;
  // Only the language class of code blocks survives: it drives colouring.
  purify.addHook('uponSanitizeAttribute', (node, data) => {
    if (data.attrName !== 'class') return;
    // "html: false" leaves no way to write the second one in an answer.
    const keep = (node.nodeName === 'CODE' && /^language-[\w+-]+$/.test(data.attrValue))
      || (node.nodeName === 'A' && data.attrValue === 'remote-picture');
    if (!keep) data.keepAttr = false;
  });
  const PURIFY_CONFIG = {
    RETURN_DOM_FRAGMENT: true,
    FORBID_TAGS: ['img', 'style', 'form', 'input'],
    FORBID_ATTR: ['style', 'id'],
    ALLOW_DATA_ATTR: false,
  };

  function markdownFragment(text) {
    const fragment = Rich.markdownFragment(text, (source) => purify.sanitize(md.render(source), PURIFY_CONFIG));
    fragment.querySelectorAll('a.remote-picture').forEach((link) => link.replaceWith(remotePicture(link.href, link.textContent)));
    return fragment;
  }

  // ---- Remote pictures: only the app can download them, after its own question ----

  // address -> { state: 'waiting' | 'failed' | 'ready', picture }. Kept here because an answer still being written is redrawn often.
  const remotePictures = new Map();

  function remotePicture(url, label) {
    const holder = el('span', 'remote');
    holder.dataset.url = url;
    holder.dataset.label = label;
    fillRemote(holder);
    return holder;
  }

  function fillRemote(holder) {
    const url = holder.dataset.url;
    const found = remotePictures.get(url) || {};
    const host = new URL(url).host;
    const label = /^https?:/i.test(holder.dataset.label) ? '' : holder.dataset.label;
    if (found.state === 'ready') {
      const picture = el('img', 'drawing-img');
      picture.alt = label || 'Immagine';
      picture.src = found.picture;
      picture.addEventListener('click', () => openZoom(picture));
      picture.addEventListener('error', () => setRemote(url, {})); // the app no longer keeps it
      holder.replaceChildren(picture);
      return;
    }
    if (found.state === 'failed') {
      const link = el('a', '', 'Immagine non disponibile: ' + host);
      link.href = url;
      holder.replaceChildren(link);
      return;
    }
    const load = button("Carica l'immagine da " + host, 'chip', () => {
      setRemote(url, { state: 'waiting' });
      post({ type: 'remotePicture', url });
    });
    load.title = (label ? label + '\n' : '') + url;
    load.disabled = found.state === 'waiting';
    holder.replaceChildren(load);
  }

  function setRemote(url, value) {
    remotePictures.set(url, value);
    document.querySelectorAll('.remote').forEach((holder) => { if (holder.dataset.url === url) fillRemote(holder); });
  }

  function applyRemotePicture(message) {
    if (message.address) setRemote(message.url, { state: 'ready', picture: message.address });
    else setRemote(message.url, message.refused ? {} : { state: 'failed' });
  }

  // ---- Small helpers ----

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function button(label, cls, onClick) {
    const node = el('button', cls, label);
    node.type = 'button';
    node.addEventListener('click', onClick);
    return node;
  }

  function appendAll(parent, nodes) {
    const fragment = document.createDocumentFragment();
    for (const node of nodes) fragment.append(node);
    parent.append(fragment);
  }

  function newUi() {
    return { open: false, full: new Set() };
  }

  function baseName(path) {
    return String(path).split(/[\\/]/).pop() || String(path);
  }

  function formatDate(ms) {
    const date = new Date(ms);
    return isNaN(date) ? '' : date.toLocaleString('it-IT', { dateStyle: 'short', timeStyle: 'short' });
  }

  function fileChip(path) {
    const chip = button(baseName(path), 'chip', () => post({ type: 'file', path }));
    chip.title = path;
    return chip;
  }

  function chipRow(paths) {
    const row = el('div', 'chips');
    for (const path of paths) row.append(fileChip(path));
    return row;
  }

  function thumbRow(paths) {
    const row = el('div', 'thumbs');
    for (const path of paths) {
      const img = el('img', 'thumb');
      img.alt = 'Immagine allegata';
      img.loading = 'lazy';
      img.src = IMAGE_BASE + encodeURIComponent(path);
      row.append(img);
    }
    return row;
  }

  // ---- Colouring: code is coloured by the host, then the spans are built here ----

  function requestTokens(targets, language, path, text) {
    if (!targets.length || !text) return;
    const key = 'k' + (++tokenSeq);
    pendingTokens.set(key, targets);
    post({ type: 'tokens', key, language, path, text });
  }

  function colorCode(code) {
    const match = /language-([\w+-]+)/.exec(code.getAttribute('class') || '');
    if (!match) return;
    const text = code.textContent;
    requestTokens([{ el: code, start: 0, text }], match[1], null, text);
  }

  function colorMarkdownCode(body) {
    body.querySelectorAll('pre > code').forEach((code) => {
      // A block that became a drawing is not coloured; the code of a drawing is coloured when it is shown.
      if (!startDrawing(code)) colorCode(code);
    });
  }

  // marks: parts that changed inside the line of a diff, as [start, length].
  function applySpans(node, text, tokens, marks) {
    const fragment = document.createDocumentFragment();
    let pos = 0;
    if (marks) {
      const edges = [0, text.length];
      for (const [start, length] of tokens.concat(marks)) edges.push(Math.min(start, text.length), Math.min(start + length, text.length));
      edges.sort((a, b) => a - b);
      const at = (list, place) => list.find(([start, length]) => start <= place && place < start + length);
      for (let k = 0; k + 1 < edges.length; k++) {
        if (edges[k] === edges[k + 1]) continue;
        const token = at(tokens, edges[k]);
        const cls = [token && 'tk-' + token[2], at(marks, edges[k]) && 'chg'].filter(Boolean).join(' ');
        const part = text.slice(edges[k], edges[k + 1]);
        fragment.append(cls ? el('span', cls, part) : part);
      }
      node.replaceChildren(fragment);
      return;
    }
    for (const [start, length, kind] of tokens) {
      const from = Math.max(start, pos);
      const to = Math.min(start + length, text.length);
      if (to <= from) continue;
      if (from > pos) fragment.append(text.slice(pos, from));
      fragment.append(el('span', 'tk-' + kind, text.slice(from, to)));
      pos = to;
    }
    if (pos < text.length) fragment.append(text.slice(pos));
    node.replaceChildren(fragment);
  }

  // Each target is one text node whose start is an offset in the whole sent text.
  function colorTargets(targets, tokens) {
    const sorted = tokens
      .filter((t) => Array.isArray(t) && Number.isInteger(t[0]) && Number.isInteger(t[1]) && t[1] > 0 && TOKEN_KINDS.has(t[2]))
      .sort((a, b) => a[0] - b[0]);
    let first = 0;
    for (const target of targets) {
      const start = target.start;
      const end = start + target.text.length;
      while (first < sorted.length && sorted[first][0] + sorted[first][1] <= start) first++;
      if (!target.el.isConnected) continue;
      const local = [];
      for (let k = first; k < sorted.length && sorted[k][0] < end; k++) {
        const from = Math.max(sorted[k][0], start);
        const to = Math.min(sorted[k][0] + sorted[k][1], end);
        if (to > from) local.push([from - start, to - from, sorted[k][2]]);
      }
      applySpans(target.el, target.text, local, target.marks);
    }
  }

  function applyTokenReply(message) {
    const targets = pendingTokens.get(message.key);
    if (!targets) return;
    pendingTokens.delete(message.key);
    colorTargets(targets, Array.isArray(message.tokens) ? message.tokens : []);
  }

  // ---- Drawings: Mermaid is drawn by the host, SVG is shown as it is; both only as pictures ----

  const drawings = new Map(); // key -> svg, or null when the diagram has errors
  const waitingDrawings = new Map(); // key -> callbacks while the host draws it
  const mermaidDrawings = new Set(); // Mermaid blocks on the page
  const drawingOf = new WeakMap(); // figure -> its Mermaid block
  const onScreen = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      const drawing = drawingOf.get(entry.target);
      if (!drawing) continue;
      drawing.visible = entry.isIntersecting;
      if (drawing.visible && drawing.dark !== isDark()) drawMermaid(drawing);
    }
  }, { root: scroller });

  function isDark() {
    return document.documentElement.dataset.theme === 'dark';
  }

  function requestDrawing(key, source, dark, done) {
    if (drawings.has(key)) {
      queueMicrotask(() => done(drawings.get(key)));
      return;
    }
    if (waitingDrawings.has(key)) {
      waitingDrawings.get(key).push(done);
      return;
    }
    waitingDrawings.set(key, [done]);
    post({ type: 'draw', key, source, dark });
  }

  function applyDrawing(message) {
    const callbacks = waitingDrawings.get(message.key);
    if (!callbacks) return;
    waitingDrawings.delete(message.key);
    const svg = typeof message.svg === 'string' ? message.svg : null;
    if (drawings.size >= DRAWINGS_LIMIT) drawings.delete(drawings.keys().next().value);
    drawings.set(message.key, svg);
    for (const done of callbacks) done(svg);
  }

  function waitBox() {
    return el('div', 'drawing-wait', 'Disegno in corso…');
  }

  // Replaces a finished code block with a drawing; false when the block stays code.
  function startDrawing(code) {
    const match = /language-([\w+-]+)/.exec(code.getAttribute('class') || '');
    const language = match ? match[1].toLowerCase() : '';
    const source = code.textContent;
    const mermaid = language === 'mermaid' && source.length <= DRAWING_LIMIT;
    if (!mermaid && language !== 'svg') return false;

    const drawing = {
      code,
      pre: code.parentElement,
      source,
      mermaid: language === 'mermaid',
      figure: el('figure', 'drawing'),
      view: el('div', 'drawing-view'),
      picture: null,
      showsCode: false,
      dark: null,
      visible: false,
      token: 0,
    };
    drawing.view.append(waitBox());
    drawing.toggle = button('Mostra codice', 'drawing-btn', () => {
      drawing.showsCode = !drawing.showsCode;
      if (drawing.showsCode) colorCode(drawing.code);
      showDrawing(drawing);
    });
    drawing.toggle.hidden = true;
    const tools = el('div', 'drawing-tools');
    tools.append(drawing.toggle, button('Copia codice', 'drawing-btn', () => post({ type: 'copy', text: source })));
    drawing.figure.append(drawing.view, tools);
    drawing.pre.replaceWith(drawing.figure);

    if (drawing.mermaid) {
      drawingOf.set(drawing.figure, drawing);
      mermaidDrawings.add(drawing);
      onScreen.observe(drawing.figure);
      drawMermaid(drawing);
    } else {
      showPicture(drawing, source, drawing.token);
    }
    return true;
  }

  function drawMermaid(drawing) {
    const dark = isDark();
    const token = ++drawing.token;
    drawing.dark = dark;
    const key = (dark ? 'dark' : 'light') + '\n' + drawing.source;
    requestDrawing(key, drawing.source, dark, (svg) => {
      if (token !== drawing.token || !drawing.figure.isConnected) return;
      if (svg) showPicture(drawing, svg, token);
      else showCode(drawing, true);
    });
  }

  // The picture is shown once decoded, so that its height is known; a broken one falls back to the code.
  function showPicture(drawing, svg, token) {
    const picture = el('img', 'drawing-img');
    picture.alt = 'Disegno';
    picture.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
    picture.addEventListener('click', () => openZoom(picture));
    picture.decode().then(() => {
      if (token !== drawing.token || !drawing.figure.isConnected) return;
      // An SVG without its own size would fill the column: it stays at its natural width at most.
      picture.style.maxWidth = 'min(100%, ' + picture.naturalWidth + 'px)';
      drawing.picture = picture;
      showDrawing(drawing);
    }, () => {
      if (token === drawing.token && drawing.figure.isConnected) showCode(drawing, drawing.mermaid);
    });
  }

  function showDrawing(drawing) {
    withScroll(() => {
      drawing.view.replaceChildren(drawing.showsCode ? drawing.pre : drawing.picture || waitBox());
      drawing.toggle.hidden = !drawing.picture;
      drawing.toggle.textContent = drawing.showsCode ? 'Nascondi codice' : 'Mostra codice';
    }, false);
  }

  // The code comes back in place of the drawing that could not be made.
  function showCode(drawing, withNote) {
    withScroll(() => {
      onScreen.unobserve(drawing.figure);
      mermaidDrawings.delete(drawing);
      drawing.figure.replaceWith(drawing.pre);
      if (withNote) drawing.pre.after(el('p', 'drawing-note', DRAWING_ERROR));
    }, false);
    colorCode(drawing.code);
  }

  // Mermaid drawings on screen take the new theme at once; the others when they come into view.
  function refreshMermaid() {
    for (const drawing of mermaidDrawings) {
      if (!drawing.figure.isConnected) {
        onScreen.unobserve(drawing.figure);
        mermaidDrawings.delete(drawing);
      } else if (drawing.visible && drawing.dark !== isDark()) {
        drawMermaid(drawing);
      }
    }
  }

  const zoom = document.getElementById('zoom');
  const zoomPicture = zoom.querySelector('img');
  function openZoom(picture) {
    zoomPicture.src = picture.src;
    zoom.showModal();
  }
  zoom.addEventListener('click', (event) => { if (event.target === zoom) zoom.close(); });
  document.getElementById('zoom-close').addEventListener('click', () => zoom.close());

  // ---- Previews: Claude's HTML runs in a sandboxed frame at another address, never in this page ----

  const previewDialog = document.getElementById('preview');
  let dialogFrame = null; // what the dialog shows: a frame, or the note
  let dialogTicket = 0; // an answer meant for an earlier opening must not reach a later one
  let previewSeq = 0;
  const previewWaiting = new Map(); // key -> callback(refused) while the host keeps the HTML
  const previewFrames = new Map(); // frame in a conversation -> callback(height)
  const startOnScreen = new WeakMap(); // widget -> callback, run once it comes near the screen
  const nearScreen = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      nearScreen.unobserve(entry.target);
      const start = startOnScreen.get(entry.target);
      if (start) start();
    }
  }, { root: scroller, rootMargin: '200px 0px' });

  function newPreviewKey() {
    return 'p' + Date.now().toString(36) + (++previewSeq).toString(36);
  }

  // done(key) once the host keeps the HTML, done(null) if it refuses or does not answer.
  // holder.preview remembers the key, so a redrawn widget does not send its HTML again.
  function keepPreview(html, holder, done) {
    if (holder.preview && holder.preview.html === html) {
      done(holder.preview.key);
      return;
    }
    const key = newPreviewKey();
    const timer = setTimeout(() => {
      previewWaiting.delete(key);
      done(null);
    }, PREVIEW_WAIT_MS);
    previewWaiting.set(key, (refused) => {
      clearTimeout(timer);
      if (refused) {
        done(null);
        return;
      }
      holder.preview = { html, key };
      done(key);
    });
    post({ type: 'preview', key, html });
  }

  function applyPreviewReady(message) {
    const answer = previewWaiting.get(message.key);
    if (!answer) return;
    previewWaiting.delete(message.key);
    answer(message.refused === true);
  }

  // Only once the host has the HTML under its key: the address is what loads it.
  function previewIframe(key) {
    const frame = el('iframe', 'preview-frame');
    frame.setAttribute('sandbox', 'allow-scripts');
    frame.setAttribute('referrerpolicy', 'no-referrer');
    frame.title = 'Anteprima';
    frame.src = PREVIEW_ORIGIN + key;
    return frame;
  }

  // Only the windows of our frames may report a height, and it is clamped.
  function applyPreviewHeight(event) {
    const data = event.data;
    if (!data || typeof data !== 'object') return;
    const height = data.previewHeight;
    if (typeof height !== 'number' || !Number.isFinite(height) || height <= 0) return;
    for (const [frame, onHeight] of previewFrames) {
      if (!frame.isConnected) {
        previewFrames.delete(frame);
      } else if (frame.contentWindow === event.source) {
        onHeight(Math.min(height, PREVIEW_MAX_HEIGHT));
        return;
      }
    }
  }
  window.addEventListener('message', applyPreviewHeight);

  // With the focus in the page, a dialog of the app around it would not see Esc.
  // The keys of the app would stop here too: see Shortcuts.cs. The others, such as copying and zooming, stay with the page.
  const APP_KEYS = [',', '1', '2', '3', 'd', 'f', 'n', 'r', 'Enter'];
  const APP_SHIFT_KEYS = ['c', 'n', 'r'];
  document.addEventListener('keydown', (event) => {
    const name = event.key.length === 1 ? event.key.toLowerCase() : event.key;
    const isKey = event.ctrlKey ? (event.shiftKey ? APP_SHIFT_KEYS : APP_KEYS).includes(name) : name === 'F5';
    if (isKey && !event.altKey && !event.metaKey && !event.repeat) {
      event.preventDefault();
      post({ type: 'key', code: event.keyCode, control: event.ctrlKey, shift: event.shiftKey });
    }
    if (event.key === 'Escape' && !zoom.open && !previewDialog.open) post({ type: 'escape' });
  });

  // A widget is as high as its page, up to WIDGET_MAX; a taller one opens in full in the dialog.
  function widgetBlock(html, ui) {
    const area = el('div', 'widget-area');
    area.style.height = WIDGET_START + 'px';
    const more = button('Mostra tutto', 'more-btn', () => openPreviewDialog(html, ui));
    more.hidden = true;
    const box = el('div', 'widget');
    box.append(area, more);
    startOnScreen.set(box, () => {
      keepPreview(html, ui, (key) => {
        if (!box.isConnected) return;
        if (!key) {
          area.replaceChildren(el('p', 'note', PREVIEW_UNAVAILABLE));
          return;
        }
        const frame = previewIframe(key);
        previewFrames.set(frame, (height) => {
          withScroll(() => {
            area.style.height = Math.min(height + 2, WIDGET_MAX) + 'px'; // 2: the border of the frame
            more.hidden = height <= WIDGET_MAX;
          }, false);
        });
        area.append(frame);
      });
    });
    nearScreen.observe(box);
    return box;
  }

  function openPreviewDialog(html, holder) {
    if (previewDialog.open) return;
    const ticket = ++dialogTicket;
    withScroll(() => previewDialog.showModal(), false);
    keepPreview(html, holder, (key) => {
      if (ticket !== dialogTicket || !previewDialog.open) return;
      dialogFrame = key ? previewIframe(key) : el('p', 'note', PREVIEW_UNAVAILABLE);
      previewDialog.append(dialogFrame);
    });
  }

  // Closing takes the frame away, so that its scripts stop. Esc closes; a click outside does not.
  previewDialog.addEventListener('close', () => {
    if (previewDialog.open) return;
    withScroll(() => {
      if (dialogFrame) dialogFrame.remove();
      dialogFrame = null;
    }, false);
  });
  document.getElementById('preview-close').addEventListener('click', () => previewDialog.close());

  // Finished HTML code keeps its text and gets a button that previews it.
  function addPreviewButtons(body) {
    body.querySelectorAll('pre > code').forEach((code) => {
      if (!/^language-htm(l)?$/i.test(code.getAttribute('class') || '')) return;
      const html = code.textContent;
      code.parentElement.after(button('Anteprima', 'preview-btn', () => openPreviewDialog(html, {})));
    });
  }

  // ---- Scrolling ----

  function isAtBottom() {
    return scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight <= SCROLL_SLACK;
  }

  function scrollToBottom() {
    scroller.scrollTop = scroller.scrollHeight;
  }

  // First item whose bottom is inside the view; binary search over the list.
  function anchorItem() {
    const kids = itemsBox.children;
    const top = scroller.getBoundingClientRect().top;
    let lo = 0;
    let hi = kids.length - 1;
    let found = null;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (kids[mid].getBoundingClientRect().bottom > top) {
        found = kids[mid];
        hi = mid - 1;
      } else {
        lo = mid + 1;
      }
    }
    return found;
  }

  function updateToBottom() {
    const bottom = isAtBottom();
    if (bottom) pendingBelow = false;
    toBottomButton.hidden = bottom || !pendingBelow;
  }

  // Follows the bottom only if the user was there; otherwise keeps the visible item in place.
  function withScroll(change, grewBelow) {
    const wasAtBottom = isAtBottom();
    const anchor = wasAtBottom ? null : anchorItem();
    const anchorTop = anchor ? anchor.getBoundingClientRect().top : 0;
    change();
    if (wasAtBottom) {
      scrollToBottom();
    } else {
      if (anchor && anchor.isConnected) {
        scroller.scrollTop += anchor.getBoundingClientRect().top - anchorTop;
      }
      if (grewBelow) pendingBelow = true;
    }
    updateEmpty();
    updateToBottom();
  }

  scroller.addEventListener('scroll', updateToBottom, { passive: true });

  toBottomButton.addEventListener('click', () => {
    pendingBelow = false;
    scroller.scrollTo({ top: scroller.scrollHeight, behavior: reduceMotion.matches ? 'auto' : 'smooth' });
    updateToBottom();
  });

  olderButton.addEventListener('click', () => post({ type: 'loadOlder' }));

  // The page never navigates: the host decides what to do with a link.
  function openLink(event) {
    const link = event.target instanceof Element ? event.target.closest('a') : null;
    if (!link) return;
    event.preventDefault();
    if (event.type === 'click') post({ type: 'link', url: link.getAttribute('href') || '' });
  }
  for (const type of ['click', 'auxclick', 'dragstart']) document.addEventListener(type, openLink, true);

  // Heights settle after a change, because distant items are not laid out and pictures load later.
  let sticks = true;
  scroller.addEventListener('scroll', () => { sticks = isAtBottom(); }, { passive: true });
  new ResizeObserver(() => { if (sticks) scrollToBottom(); }).observe(document.getElementById('column'));

  // ---- Activity and empty state ----

  function updateEmpty() {
    emptyNote.hidden = itemsBox.children.length > 0 || !!fields.activity;
  }

  function tickActivity() {
    const activity = fields.activity;
    if (!activity) return;
    const started = typeof activity.startedAt === 'number' ? activity.startedAt : Date.now();
    const seconds = Math.max(0, Math.floor((Date.now() - started) / 1000));
    const minutes = Math.floor(seconds / 60);
    activityTime.textContent = minutes > 0 ? minutes + ' min ' + (seconds % 60) + ' s' : seconds + ' s';
  }

  function applyChrome() {
    emptyNote.textContent = typeof fields.emptyText === 'string' ? fields.emptyText : DEFAULT_EMPTY;
    olderButton.hidden = !fields.hasOlder;
    olderButton.disabled = !!fields.isLoadingHistory;
    activityBox.hidden = !fields.activity;
    if (fields.activity) {
      activityText.textContent = fields.activity.text || '';
      tickActivity();
    }
    if (typeof fields.state === 'string') document.documentElement.dataset.state = fields.state;
  }

  setInterval(tickActivity, 1000);

  // ---- Item builders ----

  function buildUser(item) {
    const wrap = el('div', 'user');
    const bubble = el('div', 'bubble');
    if (item.text) bubble.append(el('div', 'bubble-text', item.text));
    if (item.files && item.files.length) bubble.append(chipRow(item.files));
    if (item.images && item.images.length) bubble.append(thumbRow(item.images));
    wrap.append(bubble);
    if (item.date) wrap.append(el('div', 'stamp', formatDate(item.date)));
    return wrap;
  }

  function renderAssistantBody(node, item) {
    const body = node.querySelector('.md');
    body.replaceChildren(markdownFragment(item.text || ''));
    node.querySelector('.copy').hidden = !!item.isStreaming;
    // Colouring and previews wait for the end of the message: they would be redone at every step.
    if (!item.isStreaming) {
      colorMarkdownCode(body);
      addPreviewButtons(body);
    }
  }

  function buildAssistant(item) {
    const wrap = el('div', 'assistant');
    wrap.append(el('div', 'md'));
    wrap.append(button('Copia', 'copy', () => post({ type: 'copy', text: item.text || '' })));
    renderAssistantBody(wrap, item);
    return wrap;
  }

  function codeLines(text, firstLine, targets) {
    const nodes = [];
    let offset = 0;
    text.split('\n').forEach((line, index) => {
      const row = el('div', 'line');
      if (firstLine !== null && firstLine !== undefined) row.append(el('span', 'num', String(firstLine + index)));
      const body = el('span', 'txt', line);
      row.append(body);
      if (targets) targets.push({ el: body, start: offset, text: line });
      offset += line.length + 1;
      nodes.push(row);
    });
    return nodes;
  }

  // Long texts show their first lines; ui.full remembers an expansion across rebuilds.
  function textBlock(nodes, key, ui) {
    const box = el('div', 'longtext');
    if (nodes.length <= TEXT_LINES || ui.full.has(key)) {
      appendAll(box, nodes);
      return box;
    }
    const rest = el('div', 'longtext-rest');
    rest.hidden = true;
    appendAll(rest, nodes.slice(TEXT_LINES));
    const toggle = button('Mostra tutto (' + nodes.length + ' righe)', 'more-btn', () => {
      rest.hidden = false;
      toggle.remove();
      ui.full.add(key);
    });
    appendAll(box, nodes.slice(0, TEXT_LINES));
    box.append(rest, toggle);
    return box;
  }

  // The content is built on the first opening only; ui.open survives a rebuild.
  function lazyDetails(cls, summary, ui, buildContent) {
    const details = el('details', cls);
    details.append(summary);
    let built = false;
    const ensure = () => {
      if (built) return;
      built = true;
      details.append(buildContent());
    };
    details.addEventListener('toggle', () => {
      ui.open = details.open;
      if (details.open) ensure();
    });
    if (ui.open) {
      details.open = true;
      ensure();
    }
    return details;
  }

  // Reasoning and instructions: text folded away until it is opened.
  function buildFolded(kind, title, item, ui) {
    const wrap = el('div', kind);
    wrap.append(lazyDetails('fold', el('summary', '', title), ui,
      () => textBlock(codeLines(item.text || '', null, null), 'text', ui)));
    return wrap;
  }

  function buildNotice(item) {
    const wrap = el('div', 'notice notice-' + (item.notice || 'info'));
    wrap.append(el('div', 'notice-text', item.text || ''));
    const label = ACTION_LABELS[item.action];
    if (label && fields.actionableNotice === item.id) {
      wrap.append(button(label, 'action', () => post({ type: 'action', action: item.action })));
    }
    return wrap;
  }

  function renderDiff(diff, ui) {
    const box = el('div', 'diff');
    const head = el('div', 'diff-head');
    head.append(el('span', 'diff-path', diff.shownPath || diff.path || ''));
    const kindParts = [DIFF_KIND_LABELS[diff.kind], diff.isApplied ? '' : 'proposta'].filter(Boolean);
    if (kindParts.length) head.append(el('span', 'diff-kind', kindParts.join(', ')));
    head.append(el('span', 'diff-stat', '+' + (diff.added || 0) + ' −' + (diff.removed || 0)));
    box.append(head);
    if (diff.unavailable) {
      box.append(el('div', 'note', diff.unavailable === 'binary' ? 'File binario' : 'File troppo grande'));
      return box;
    }

    const expanded = ui.full.has('diff');
    const rows = [];
    const targets = [];
    const lines = [];
    let offset = 0;
    let count = 0;
    (diff.hunks || []).forEach((hunk, index) => {
      if (index > 0) {
        const separator = el('div', 'diff-sep', '…');
        separator.hidden = !expanded && count >= DIFF_LINES;
        rows.push(separator);
      }
      for (const [sign, oldNo, newNo, text, marks] of hunk) {
        const line = String(text === undefined || text === null ? '' : text);
        const body = el('span', 'txt', line);
        if (marks) applySpans(body, line, [], marks);
        const kind = sign === '+' ? 'add' : sign === '-' ? 'del' : 'ctx';
        const row = el('div', 'dl ' + kind);
        row.append(
          el('span', 'n', oldNo === null || oldNo === undefined ? '' : String(oldNo)),
          el('span', 'n', newNo === null || newNo === undefined ? '' : String(newNo)),
          el('span', 'sign', sign),
          body,
        );
        row.hidden = !expanded && count >= DIFF_LINES;
        rows.push(row);
        targets.push({ el: body, start: offset, text: line, marks });
        lines.push(line);
        offset += line.length + 1;
        count += 1;
      }
    });
    appendAll(box, rows);
    if (count > DIFF_LINES && !expanded) {
      const toggle = button('Mostra tutte le ' + count + ' righe', 'more-btn', () => {
        rows.forEach((row) => { row.hidden = false; });
        toggle.remove();
        ui.full.add('diff');
      });
      box.append(toggle);
    }
    requestTokens(targets, null, diff.path || diff.shownPath || null, lines.join('\n'));
    return box;
  }

  function checklistNode(steps) {
    const list = el('ul', 'checklist');
    for (const step of steps) {
      const state = STEP_LABELS[step.state] ? step.state : 'pending';
      const row = el('li', 'step step-' + state);
      row.append(el('span', 'mark', STEP_LABELS[state]), el('span', 'step-text', step.text || ''));
      list.append(row);
    }
    return list;
  }

  function sourcesList(sources) {
    const list = el('ul', 'sources');
    for (const source of sources) {
      if (!source || typeof source.url !== 'string') continue;
      const link = el('a', '', source.title || source.url);
      link.setAttribute('href', source.url);
      const row = el('li');
      row.append(link);
      list.append(row);
    }
    return list;
  }

  function answersList(answers) {
    const box = el('div', 'answers');
    for (const answer of answers) {
      const row = el('div', 'answer');
      row.append(el('div', 'answer-q', answer.question || ''), el('div', 'answer-a', answer.answer || ''));
      box.append(row);
    }
    return box;
  }

  function codeBlock(code, ui) {
    const box = el('div', 'code-block');
    if (code.path) box.append(el('div', 'code-path', code.path));
    const text = code.text || '';
    const targets = [];
    const nodes = codeLines(text, code.firstLine ?? 1, targets);
    box.append(textBlock(nodes, 'code', ui));
    requestTokens(targets, null, code.path || null, text);
    return box;
  }

  function toolBody(item, ui, diffInPreview, checklistLatest) {
    const box = el('div', 'tool-body');
    if (item.diff) {
      if (!diffInPreview) box.append(renderDiff(item.diff, ui));
    } else if (item.details) {
      box.append(textBlock(codeLines(item.details, null, null), 'details', ui));
    }
    if (item.code) box.append(codeBlock(item.code, ui));
    if (item.result) box.append(textBlock(codeLines(item.result, null, null), 'result', ui));
    if (item.sources && item.sources.length) box.append(sourcesList(item.sources));
    if (item.answers && item.answers.length) box.append(answersList(item.answers));
    if (item.files && item.files.length) box.append(chipRow(item.files));
    if (item.savedOutput) box.append(chipRow([item.savedOutput]));
    if (item.checklist && !checklistLatest) box.append(checklistNode(item.checklist));
    return box;
  }

  function buildTool(item, ui) {
    const diff = item.diff || null;
    const diffInPreview = !!diff && item.outcome === 'succeeded';
    const checklistLatest = !!item.checklist && fields.latestChecklist === item.id;
    const widget = item.outcome === 'succeeded' && typeof item.widget === 'string' ? item.widget : '';

    const summary = el('summary', 'tool-row');
    summary.append(el('span', 'tool-title', item.title || item.tool || ''));
    summary.append(el('span', 'tool-summary', item.summary || ''));
    const outcome = OUTCOME_LABELS[item.outcome];
    if (outcome) summary.append(el('span', 'tool-outcome', outcome));
    if (diff) summary.append(el('span', 'tool-stat', '+' + (diff.added || 0) + ' −' + (diff.removed || 0)));

    const wrap = el('div', 'tool');
    wrap.append(lazyDetails('tool-fold', summary, ui,
      () => toolBody(item, ui, diffInPreview, checklistLatest)));

    // Shown without opening: pictures, the latest checklist, diffs of finished actions.
    const preview = el('div', 'tool-preview');
    if (item.images && item.images.length) preview.append(thumbRow(item.images));
    if (item.caption) preview.append(el('div', 'caption', item.caption));
    if (widget) preview.append(widgetBlock(widget, ui));
    if (diffInPreview) preview.append(renderDiff(diff, ui));
    if (checklistLatest) preview.append(checklistNode(item.checklist));
    if (item.background) {
      preview.append(button('Apri', 'open-bg', () => post({ type: 'background', id: item.id, kind: item.background })));
    }
    if (preview.childNodes.length) wrap.append(preview);
    return wrap;
  }

  function buildItem(item, ui) {
    let node;
    switch (item.kind) {
      case 'user': node = buildUser(item); break;
      case 'assistant': node = buildAssistant(item); break;
      case 'thinking': node = buildFolded('thinking', 'Ragionamento', item, ui); break;
      case 'instructions': node = buildFolded('instructions', 'Istruzioni di Claude', item, ui); break;
      case 'notice': node = buildNotice(item); break;
      case 'tool': node = buildTool(item, ui); break;
      case 'diff': node = renderDiff(item, ui); break;
      default: node = el('div', 'unknown', item.text || ''); break;
    }
    node.classList.add('item');
    return node;
  }

  // Replaces the element of an item in place, keeping its UI state.
  function rerender(id) {
    const entry = entries.get(id);
    if (!entry) return;
    const next = buildItem(entry.item, entry.ui);
    entry.node.replaceWith(next);
    entry.node = next;
  }

  // ---- Updates from the host ----

  function scheduleMarkdown(id) {
    dirtyIds.add(id);
    if (frameQueued) return;
    frameQueued = true;
    requestAnimationFrame(() => {
      frameQueued = false;
      const ids = [...dirtyIds];
      dirtyIds.clear();
      withScroll(() => {
        for (const id of ids) {
          const entry = entries.get(id);
          if (entry) renderAssistantBody(entry.node, entry.item);
        }
      }, true);
    });
  }

  function applySnapshot(message) {
    entries.clear();
    dirtyIds.clear();
    order = [];
    fields = Object.assign({}, message.fields || {});
    const fragment = document.createDocumentFragment();
    for (const item of message.items || []) {
      const ui = newUi();
      const node = buildItem(item, ui);
      entries.set(item.id, { item, node, ui });
      order.push(item.id);
      fragment.append(node);
    }
    itemsBox.replaceChildren(fragment);
    applyChrome();
    scrollToBottom();
    pendingBelow = false;
    updateEmpty();
    updateToBottom();
  }

  // The order list is authoritative; items it does not name keep their place at the end.
  function applyOrder(list) {
    const seen = new Set();
    const next = [];
    for (const id of list) {
      if (entries.has(id) && !seen.has(id)) {
        seen.add(id);
        next.push(id);
      }
    }
    for (const id of order) {
      if (!seen.has(id)) {
        seen.add(id);
        next.push(id);
      }
    }
    order = next;
    let prev = null;
    for (const id of order) {
      const node = entries.get(id).node;
      const want = prev ? prev.nextSibling : itemsBox.firstChild;
      if (node !== want) itemsBox.insertBefore(node, want);
      prev = node;
    }
  }

  function applyItems(message) {
    let grew = false;
    withScroll(() => {
      const removed = message.removed || [];
      for (const id of removed) {
        const entry = entries.get(id);
        if (!entry) continue;
        entry.node.remove();
        entries.delete(id);
      }
      if (removed.length) order = order.filter((id) => entries.has(id));

      for (const item of message.set || []) {
        const entry = entries.get(item.id);
        if (entry) {
          entry.item = item;
          const next = buildItem(item, entry.ui);
          entry.node.replaceWith(next);
          entry.node = next;
        } else {
          const ui = newUi();
          const node = buildItem(item, ui);
          entries.set(item.id, { item, node, ui });
          itemsBox.append(node);
          order.push(item.id);
          grew = true;
        }
      }
      if (Array.isArray(message.order)) applyOrder(message.order);
    }, grew);
  }

  function applyText(message) {
    const entry = entries.get(message.id);
    if (!entry || entry.item.kind !== 'assistant') return;
    entry.item.text = (entry.item.text || '') + (message.text || '');
    scheduleMarkdown(message.id);
  }

  function applyFields(next) {
    const previous = fields;
    fields = Object.assign({}, fields, next || {});
    withScroll(() => {
      applyChrome();
      for (const key of ['actionableNotice', 'latestChecklist']) {
        if (previous[key] === fields[key]) continue;
        if (previous[key]) rerender(previous[key]);
        if (fields[key]) rerender(fields[key]);
      }
    }, false);
  }

  function applyTheme(message) {
    const root = document.documentElement;
    root.dataset.theme = message.dark ? 'dark' : 'light';
    if (/^#[0-9a-fA-F]{6}$/.test(message.accent || '')) root.style.setProperty('--accent', message.accent);
    refreshMermaid();
  }

  function handle(message) {
    if (!message || typeof message !== 'object') return;
    switch (message.type) {
      case 'snapshot': applySnapshot(message); break;
      case 'items': applyItems(message); break;
      case 'text': applyText(message); break;
      case 'fields': applyFields(message.fields); break;
      case 'theme': applyTheme(message); break;
      case 'tokens': applyTokenReply(message); break;
      case 'drawing': applyDrawing(message); break;
      case 'remotePicture': applyRemotePicture(message); break;
      case 'previewReady': applyPreviewReady(message); break;
      default: break;
    }
  }

  if (host) {
    host.addEventListener('message', (event) => handle(event.data));
  } else {
    window.__receive = handle;
  }

  post({ type: 'ready' });
})();
