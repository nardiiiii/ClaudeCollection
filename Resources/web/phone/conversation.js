/* The conversation page of the Windows edition, adapted to the phone: icons from the Mac, pictures asked for with the key.
 * Diagrams are drawn by the host (diagram.html) and shown as pictures; HTML previews are refused and shown as code.
 * This page is isolated: it talks to the page around it only with messages, through host.js (the WebView2 stand-in).
 * Chat text is never parsed as HTML: only Markdown goes through markdown-it
 * and then DOMPurify. */
(function () {
  'use strict';

  const host = window.chrome && window.chrome.webview;
  // Outside WebView2 (plain browser) messages to the host are dropped.
  const post = (message) => { if (host) host.postMessage(message); };

  const scroller = document.getElementById('scroll');
  const itemsBox = document.getElementById('items');
  const olderBox = document.getElementById('older');
  const emptyBox = document.getElementById('empty');
  const emptyIcon = document.getElementById('empty-icon');
  const emptySpinner = document.getElementById('empty-spinner');
  const emptyTitle = document.getElementById('empty-title');
  const emptyLine = document.getElementById('empty-line');
  const activityBox = document.getElementById('activity');
  const activityText = document.getElementById('activity-text');
  const activityTime = document.getElementById('activity-time');
  const activityEsc = document.getElementById('activity-esc');
  const toBottomButton = document.getElementById('to-bottom');
  const toBottomIcon = document.getElementById('to-bottom-icon');
  const toBottomText = document.getElementById('to-bottom-text');
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

  // SF Symbols, drawn by the Mac. The engine sends their names already.
  const ICON = {
    check: 'checkmark', checkCircle: 'checkmark.circle.fill', copy: 'doc.on.doc', show: 'eye', info: 'info.circle', warning: 'exclamationmark.triangle',
    error: 'exclamationmark.octagon', empty: 'circle', right: 'chevron.right', folder: 'folder', file: 'doc', chat: 'bubble.left.and.bubble.right',
    toBottom: 'arrow.down', waiting: 'questionmark.bubble', sparkle: 'brain', settings: 'gearshape',
  };
  function setIcon(node, name) {
    const picture = 'url("/symbol/' + name + '.png")';
    node.style.webkitMaskImage = picture;
    node.style.maskImage = picture;
  }

  const OLDER_TRIGGER = 80; // px from the top that load the messages before
  const SCROLL_SLACK = 40;
  const TEXT_LINES = 12;
  const TEXT_CHARS = 20000; // more than this is cut, as on the Mac
  const PIECE_CHARS = 100000; // a whole text is built in pieces this long, so that the page stays responsive
  const PICTURE_CACHE = 60; // pictures kept by path; the oldest is forgotten first
  const DIFF_LINES = 20;
  const SOURCES_SHOWN = 5;
  const IMAGES_SHOWN = 6;
  const COPIED_MS = 1500;
  const IMAGE_EXT = /\.(png|jpe?g|gif|webp|bmp)$/i;
  const TOKEN_KINDS = new Set(['keyword', 'string', 'comment', 'number']);
  const ACTION_LABELS = { retry: 'Invia di nuovo', reopen: 'Riprendi', login: 'Accedi nel terminale', openSettings: 'Apri Impostazioni' };
  const DIFF_KIND_LABELS = { created: 'Nuovo file', deleted: 'File eliminato', renamed: 'File rinominato' };
  const DIFF_UNAVAILABLE = {
    binary: 'Il file non è di testo: il contenuto non viene mostrato.',
    tooLarge: 'Il file è troppo grande per mostrare le differenze.',
  };
  const HAS_COLUMNS = ['Bash', 'BashOutput', 'TaskOutput', 'Grep', 'Glob', 'Read', 'Edit', 'Write'];
  const CUT_NOTE = 'Il testo continua, ma è troppo lungo per mostrarlo tutto.';
  const DRAWING_LIMIT = 50000; // longer Mermaid sources stay code
  const DRAWINGS_LIMIT = 200;
  const PREVIEW_ORIGIN = 'https://preview.local/';
  const PREVIEW_WAIT_MS = 5000;
  const PREVIEW_MAX_HEIGHT = 10000; // whatever a page reports, it is clamped to this
  const PREVIEW_REFUSED = "Per sicurezza l'anteprima si apre solo sul Mac.";
  const WIDGET_START = 200;
  const WIDGET_MAX = 480;

  const entries = new Map(); // id -> { item, node, ui }
  const itemJSON = new Map(); // id -> the item as last received; a snapshot that keeps the conversation redraws only what differs
  let order = [];
  let fields = {};
  let olderAsked = false; // a request for older messages is waiting for its answer
  let tokenSeq = 0;
  const pendingTokens = new Map(); // key -> colouring targets
  const dirtyIds = new Set();
  let frameQueued = false;

  // ---- Markdown ----

  const md = window.markdownit({ html: false, linkify: true, breaks: false });
  // Remote pictures are not loaded: they become a link, then a button that asks the app for the picture.
  // Pictures on this computer are shown only when the app has named them; otherwise their label stays.
  md.renderer.rules.image = (tokens, index) => {
    const token = tokens[index];
    const src = token.attrGet('src') || '';
    const label = md.utils.escapeHtml(token.content || src);
    if (/^https?:/i.test(src)) return '<a class="remote-picture" href="' + md.utils.escapeHtml(src) + '">' + label + '</a>';
    // The address is kept in the title: only the app knows which file it is.
    if (src && !/^data:/i.test(src)) return '<a class="local-picture" href="#" title="' + md.utils.escapeHtml(src) + '">' + label + '</a>';
    return label;
  };

  const purify = window.DOMPurify;
  // Only the language class of code blocks survives: it drives colouring.
  purify.addHook('uponSanitizeAttribute', (node, data) => {
    if (data.attrName !== 'class') return;
    // "html: false" leaves no way to write the second one in an answer.
    const keep = (node.nodeName === 'CODE' && /^language-[\w+-]+$/.test(data.attrValue))
      || (node.nodeName === 'A' && (data.attrValue === 'remote-picture' || data.attrValue === 'local-picture'));
    if (!keep) data.keepAttr = false;
  });
  const PURIFY_CONFIG = {
    RETURN_DOM_FRAGMENT: true,
    FORBID_TAGS: ['img', 'style', 'form', 'input'],
    FORBID_ATTR: ['style', 'id'],
    ALLOW_DATA_ATTR: false,
    // The default addresses, plus Windows paths ("C:\\..."): the app decides what to do with them.
    ALLOWED_URI_REGEXP: /^(?:(?:(?:f|ht)tps?|mailto|tel|callto|sms|cid|xmpp|matrix):|[a-z]:(?:%5c|[\\/])|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
  };

  function markdownFragment(text) {
    const fragment = Rich.markdownFragment(text, (source) => purify.sanitize(md.render(source), PURIFY_CONFIG));
    fragment.querySelectorAll('a.remote-picture').forEach((link) => link.replaceWith(remotePicture(link.href, link.textContent)));
    fragment.querySelectorAll('a.local-picture').forEach((link) => link.replaceWith(localPicture(link.title, link.textContent)));
    fragment.querySelectorAll('li').forEach(markTask);
    return fragment;
  }

  // "[ ] " and "[x] " at the start of an item become the boxes of the Mac's checklists.
  function markTask(item) {
    const walker = document.createTreeWalker(item, NodeFilter.SHOW_TEXT);
    const first = walker.nextNode();
    const match = first && /^\[( |x|X)\] /.exec(first.nodeValue);
    if (!match) return;
    first.nodeValue = first.nodeValue.slice(4);
    item.classList.add('task');
    first.before(el('span', match[1] === ' ' ? 'task-box' : 'task-box done'));
  }

  // The whole answer as Markdown, with its code blocks; `streaming` leaves them as plain text until they are complete.
  function richContent(text, streaming) {
    const fragment = markdownFragment(text);
    decorateCode(fragment, streaming);
    return fragment;
  }

  function richBlock(text, streaming) {
    const block = el('div', 'md');
    block.append(richContent(text, streaming));
    return block;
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
      const picture = el('img', 'thumb single');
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
    const load = button("Carica l'immagine da " + host, 'more-btn', () => {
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

  // Pictures of the project named by an answer: the app says which file it is, or that there is none to show.
  const localPictures = new Map(); // address -> path, or null; undefined while the app looks for it

  function localPicture(url, label) {
    const holder = el('span', 'local');
    holder.dataset.url = url;
    holder.dataset.label = label;
    fillLocal(holder);
    if (!localPictures.has(url)) {
      localPictures.set(url, undefined);
      post({ type: 'localPicture', url });
    }
    return holder;
  }

  function fillLocal(holder) {
    const path = localPictures.get(holder.dataset.url);
    if (path) holder.replaceChildren(pictureThumb(path, 'single'));
    else holder.textContent = holder.dataset.label;
  }

  function applyLocalPicture(message) {
    localPictures.set(message.url, message.path || null);
    withScroll(() => {
      document.querySelectorAll('.local').forEach((holder) => { if (holder.dataset.url === message.url) fillLocal(holder); });
    });
  }

  // The menu of a file is native: the page only says where.
  function withMenu(node, path) {
    node.addEventListener('contextmenu', (event) => {
      event.preventDefault();
      post({ type: 'fileMenu', path, x: event.clientX, y: event.clientY });
    });
    return node;
  }

  // ---- Small helpers ----

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function icon(glyph, cls) {
    const node = el('span', 'icon' + (cls ? ' ' + cls : ''));
    setIcon(node, glyph);
    return node;
  }

  function button(label, cls, onClick) {
    const node = el('button', cls, label);
    node.type = 'button';
    node.addEventListener('click', onClick);
    return node;
  }

  function iconButton(glyph, name, onClick) {
    const node = el('button', 'icon-btn');
    node.type = 'button';
    node.title = name;
    node.setAttribute('aria-label', name);
    node.append(icon(glyph));
    node.addEventListener('click', onClick);
    return node;
  }

  function appendAll(parent, nodes) {
    const fragment = document.createDocumentFragment();
    for (const node of nodes) fragment.append(node);
    parent.append(fragment);
  }

  function newUi() {
    return { open: false, full: new Set(), closed: new Set() };
  }

  function baseName(path) {
    return String(path).split(/[\\/]/).pop() || String(path);
  }

  function hostOf(url) {
    try {
      return new URL(url).host.replace(/^www\./, '');
    } catch (e) {
      return '';
    }
  }

  function oneLine(text) {
    return String(text).replace(/\s*\n\s*/g, ' ').trim();
  }

  function hasPending() {
    return Array.isArray(fields.pending) && fields.pending.length > 0;
  }

  // Copies through the host, which owns the clipboard. The icon turns into a check for a moment.
  function copyControl(text, labelled) {
    const control = el('button', labelled ? 'code-btn' : 'copy');
    control.type = 'button';
    let timer = 0;
    const show = (copied) => {
      const name = copied ? 'Copiato' : labelled ? 'Copia' : 'Copia risposta';
      control.replaceChildren(icon(copied ? ICON.check : ICON.copy));
      if (labelled) control.append(el('span', '', name));
      control.title = name;
      control.setAttribute('aria-label', name);
    };
    show(false);
    control.addEventListener('click', () => {
      post({ type: 'copy', text: text() });
      show(true);
      clearTimeout(timer);
      timer = setTimeout(() => show(false), COPIED_MS);
    });
    return control;
  }

  // ---- Pictures of the project: the app reads each file and answers with a data address; this page never asks for files ----

  let pictureSeq = 0;
  const pictureUrls = new Map(); // path -> data address, or null when the file is missing
  const pictureAsks = new Map(); // path -> callbacks waiting for the answer
  const pictureKeys = new Map(); // key of a request -> path

  // Every picture of the conversation goes through here: the promise gives a data address, or null.
  function pictureAddress(path) {
    return new Promise((resolve) => {
      if (pictureUrls.has(path)) {
        resolve(pictureUrls.get(path));
        return;
      }
      if (pictureAsks.has(path)) {
        pictureAsks.get(path).push(resolve);
        return;
      }
      const key = 'i' + (++pictureSeq);
      pictureAsks.set(path, [resolve]);
      pictureKeys.set(key, path);
      post({ type: 'picture', key, path });
    });
  }

  function applyPicture(message) {
    const path = pictureKeys.get(message.key);
    if (path === undefined) return;
    pictureKeys.delete(message.key);
    // Only data addresses: a blob address belongs to the page around, which this page cannot use.
    const url = typeof message.url === 'string' && /^data:/i.test(message.url) ? message.url : null;
    const callbacks = pictureAsks.get(path) || [];
    pictureAsks.delete(path);
    if (pictureUrls.size >= PICTURE_CACHE) pictureUrls.delete(pictureUrls.keys().next().value);
    pictureUrls.set(path, url);
    for (const done of callbacks) done(url);
  }

  // Pictures: a thumbnail that opens in the zoom dialog. size: "large" (attachments), "single", "grid".
  function pictureThumb(path, size) {
    const img = el('img', 'thumb ' + size);
    img.alt = 'Immagine allegata';
    img.title = path;
    img.loading = 'lazy';
    img.addEventListener('click', () => openZoom(img));
    const missing = () => img.replaceWith(el('span', 'note', 'Immagine non disponibile'));
    img.addEventListener('error', missing);
    pictureAddress(path).then((address) => { if (address) img.src = address; else missing(); });
    return withMenu(img, path);
  }

  // A file that is not a picture. A click shows it in Explorer: nothing is opened.
  function fileCard(path, shared) {
    const card = el('div', 'file-card');
    const open = el('button', 'file-open');
    open.type = 'button';
    open.title = path;
    const names = el('span', 'file-names');
    names.append(el('span', 'file-name', baseName(path)));
    if (shared) names.append(el('span', 'file-kind', kindOf(path)));
    open.append(icon(ICON.file, 'file-icon'), names);
    open.addEventListener('click', () => post({ type: 'file', path }));
    card.append(open);
    if (shared) card.append(iconButton(ICON.folder, 'Apri', () => post({ type: 'file', path })));
    return withMenu(card, path);
  }

  function kindOf(path) {
    const match = /\.([^.\\/]+)$/.exec(path);
    return match ? match[1].toUpperCase() : 'File';
  }

  // A file Claude shares: a picture, or a card with its name.
  function sharedFile(path) {
    return IMAGE_EXT.test(path) ? pictureThumb(path, 'single') : fileCard(path, true);
  }

  // ---- Colouring: code is coloured by the host, then the spans are built here ----

  function requestTokens(targets, language, path, text) {
    if (!targets.length || !text) return;
    const key = 'k' + (++tokenSeq);
    pendingTokens.set(key, targets);
    post({ type: 'tokens', key, language, path, text });
  }

  function languageOf(code) {
    const match = /language-([\w+-]+)/.exec((code && code.getAttribute('class')) || '');
    return match ? match[1].toLowerCase() : '';
  }

  function colorCode(code) {
    const match = /language-([\w+-]+)/.exec(code.getAttribute('class') || '');
    if (!match) return;
    const text = code.textContent;
    requestTokens([{ el: code, start: 0, text }], match[1], null, text);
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

  // ---- ANSI colours of terminal output: escape sequences become spans, the others are dropped (port of AnsiText.swift) ----

  // ANSI-BEGIN
  const ANSI_NAMES = ['fg', 'red', 'green', 'orange', 'blue', 'purple', 'cyan', 'fg'];
  const ANSI_BRIGHT = ['muted', 'red', 'green', 'orange', 'blue', 'purple', 'cyan', 'fg'];
  const ANSI_CUBE = [0, 95, 135, 175, 215, 255];

  // A colour is a class name ("red") or, for 256 and true colours, a CSS colour.
  function ansi256(n) {
    const index = Math.min(Math.max(n, 0), 255);
    if (index < 8) return ANSI_NAMES[index];
    if (index < 16) return ANSI_BRIGHT[index - 8];
    if (index < 232) {
      const m = index - 16;
      return rgbColour(ANSI_CUBE[Math.floor(m / 36)], ANSI_CUBE[Math.floor(m / 6) % 6], ANSI_CUBE[m % 6]);
    }
    const grey = 8 + 10 * (index - 232);
    return rgbColour(grey, grey, grey);
  }

  function rgbColour(r, g, b) {
    const part = (v) => Math.min(Math.max(v, 0), 255);
    return 'rgb(' + part(r) + ' ' + part(g) + ' ' + part(b) + ')';
  }

  // Returns the style after the SGR parameters; the old style is never changed.
  function applySgr(params, style) {
    const codes = params === '' ? [0] : params.split(';').map((p) => parseInt(p, 10) || 0);
    let next = Object.assign({}, style);
    for (let k = 0; k < codes.length; k++) {
      const code = codes[k];
      if (code === 0) next = {};
      else if (code === 1) next.bold = true;
      else if (code === 2) next.dim = true;
      else if (code === 3) next.italic = true;
      else if (code === 4) next.underline = true;
      else if (code === 9) next.strike = true;
      else if (code === 22) { next.bold = false; next.dim = false; }
      else if (code === 23) next.italic = false;
      else if (code === 24) next.underline = false;
      else if (code === 29) next.strike = false;
      else if (code >= 30 && code <= 37) next.fg = ANSI_NAMES[code - 30];
      else if (code === 39) next.fg = undefined;
      else if (code >= 40 && code <= 47) next.bg = ANSI_NAMES[code - 40];
      else if (code === 49) next.bg = undefined;
      else if (code >= 90 && code <= 97) next.fg = ANSI_BRIGHT[code - 90];
      else if (code >= 100 && code <= 107) next.bg = ANSI_BRIGHT[code - 100];
      else if (code === 38 || code === 48) {
        let colour = null;
        if (k + 2 < codes.length && codes[k + 1] === 5) {
          colour = ansi256(codes[k + 2]);
          k += 2;
        } else if (k + 4 < codes.length && codes[k + 1] === 2) {
          colour = rgbColour(codes[k + 2], codes[k + 3], codes[k + 4]);
          k += 4;
        } else {
          k = codes.length;
        }
        if (colour !== null) {
          if (code === 38) next.fg = colour;
          else next.bg = colour;
        }
      }
    }
    return next;
  }

  // Lines of runs { text, style }. A carriage return that is not part of "\r\n" rewrites the line.
  function parseAnsi(text) {
    const lines = [[]];
    let style = {};
    let pending = '';
    const n = text.length;
    const flush = () => {
      if (pending) lines[lines.length - 1].push({ text: pending, style });
      pending = '';
    };
    const skipEscape = (start) => {
      if (start + 1 >= n) return n;
      const next = text[start + 1];
      if (next === '[') {
        let end = start + 2;
        while (end < n && text.charCodeAt(end) >= 0x20 && text.charCodeAt(end) <= 0x3f) end++;
        if (end >= n) return end;
        const code = text.charCodeAt(end);
        if (code < 0x40 || code > 0x7e) return end;
        if (text[end] === 'm') {
          flush();
          style = applySgr(text.slice(start + 2, end), style);
        }
        return end + 1;
      }
      if (next === ']') {
        // Hyperlinks (OSC): the visible text is outside the sequence, so only the sequence goes.
        let end = start + 2;
        while (end < n) {
          if (text[end] === '\x07') return end + 1;
          if (text[end] === '\x1b') return Math.min(end + 2, n);
          end++;
        }
        return n;
      }
      return start + (next.charCodeAt(0) < 0x20 ? 1 : 2);
    };
    let i = 0;
    while (i < n) {
      const ch = text[i];
      if (ch === '\x1b') {
        i = skipEscape(i);
      } else if (ch === '\n') {
        flush();
        lines.push([]);
        i++;
      } else if (ch === '\r') {
        while (i < n && text[i] === '\r') i++;
        if (i < n && text[i] !== '\n') {
          flush();
          lines[lines.length - 1] = [];
        }
      } else {
        pending += ch;
        i++;
      }
    }
    flush();
    return lines;
  }

  function hasAnsi(text) {
    return /\x1b|\r[^\r\n]/.test(text);
  }

  function ansiNode(text, style) {
    const classes = [];
    let inline = null;
    if (style.fg && style.fg !== 'fg') {
      if (style.fg.startsWith('rgb(')) inline = { color: style.fg };
      else classes.push('ansi-' + style.fg);
    } else if (style.dim) {
      classes.push('ansi-muted');
    }
    if (style.bg) {
      if (style.bg.startsWith('rgb(')) inline = Object.assign(inline || {}, { backgroundColor: style.bg });
      else classes.push('ansi-bg-' + style.bg);
    }
    if (style.bold) classes.push('ansi-bold');
    if (style.italic) classes.push('ansi-italic');
    if (style.underline) classes.push('ansi-underline');
    if (style.strike) classes.push('ansi-strike');
    if (!classes.length && !inline) return document.createTextNode(text);
    const span = el('span', classes.join(' '), text);
    if (inline) Object.assign(span.style, inline);
    return span;
  }

  // Text with colours, lines joined by newlines (for notices).
  function ansiFragment(text) {
    const fragment = document.createDocumentFragment();
    parseAnsi(text).forEach((runs, index) => {
      if (index > 0) fragment.append('\n');
      for (const run of runs) fragment.append(ansiNode(run.text, run.style));
    });
    return fragment;
  }

  // One row per line, with the line numbers when asked for.
  function ansiRows(text, firstLine) {
    return parseAnsi(text).map((runs, index) => {
      const row = el('div', 'line');
      if (firstLine !== null && firstLine !== undefined) row.append(el('span', 'num', String(firstLine + index)));
      const body = el('span', 'txt');
      for (const run of runs) body.append(ansiNode(run.text, run.style));
      row.append(body);
      return row;
    });
  }
  // ANSI-END

  // ---- Drawings: Mermaid is drawn by the host, SVG is shown as it is; both only as pictures ----

  const drawings = new Map(); // key -> svg, or null when the diagram has errors
  const waitingDrawings = new Map(); // key -> callbacks while the host draws it
  const mermaidDrawings = new Set(); // Mermaid blocks on the page
  const drawingOf = new WeakMap(); // code block -> its drawing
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

  function startDrawing(drawing) {
    if (drawing.mermaid) {
      drawingOf.set(drawing.block, drawing);
      mermaidDrawings.add(drawing);
      onScreen.observe(drawing.block);
      drawMermaid(drawing);
    } else {
      showPicture(drawing, drawing.source, drawing.token);
    }
  }

  function drawMermaid(drawing) {
    const dark = isDark();
    const token = ++drawing.token;
    drawing.dark = dark;
    const key = (dark ? 'dark' : 'light') + '\n' + drawing.source;
    requestDrawing(key, drawing.source, dark, (svg) => {
      if (token !== drawing.token || !drawing.block.isConnected) return;
      if (svg) showPicture(drawing, svg, token);
      else showCode(drawing);
    });
  }

  // The picture is shown once decoded, so that its height is known; a broken one falls back to the code.
  function showPicture(drawing, svg, token) {
    const picture = el('img', 'drawing-img');
    picture.alt = 'Disegno';
    picture.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
    picture.addEventListener('click', () => openZoom(picture));
    picture.decode().then(() => {
      if (token !== drawing.token || !drawing.block.isConnected) return;
      // An SVG without its own size would fill the column: it stays at its natural width at most.
      picture.style.maxWidth = 'min(100%, ' + picture.naturalWidth + 'px)';
      drawing.picture = picture;
      showDrawing(drawing);
    }, () => {
      if (token === drawing.token && drawing.block.isConnected) showCode(drawing);
    });
  }

  function showDrawing(drawing) {
    withScroll(() => {
      drawing.body.replaceChildren(drawing.showsCode ? drawing.pre : drawing.picture || waitBox());
      drawing.toggle.hidden = !drawing.picture;
      drawing.toggle.textContent = drawing.showsCode ? 'Mostra disegno' : 'Mostra codice';
    });
  }

  // The code takes the place of a drawing that could not be made; its header says so and no picture is offered.
  function showCode(drawing) {
    withScroll(() => {
      onScreen.unobserve(drawing.block);
      mermaidDrawings.delete(drawing);
      drawing.toggle.hidden = true;
      drawing.label.textContent = drawing.language + ' · Il disegno contiene errori';
      drawing.body.replaceChildren(drawing.pre);
    });
    colorCode(drawing.code);
  }

  // Mermaid drawings on screen take the new theme at once; the others when they come into view.
  function refreshMermaid() {
    for (const drawing of mermaidDrawings) {
      if (!drawing.block.isConnected) {
        onScreen.unobserve(drawing.block);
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

  // ---- Code blocks: language and buttons on top, the code or the drawing below ----

  // Replaces each fenced block of the fragment with a block that has a header.
  function decorateCode(root, streaming) {
    root.querySelectorAll('pre').forEach((pre) => {
      const code = pre.querySelector('code');
      const built = codeBlock(languageOf(code), code ? code.textContent : pre.textContent, streaming);
      pre.replaceWith(built.block);
      if (built.drawing) {
        built.drawing.pre = pre;
        built.drawing.code = code;
        startDrawing(built.drawing);
      } else {
        built.body.append(pre);
        if (!streaming && code) colorCode(code);
      }
    });
  }

  function codeBlock(language, source, streaming) {
    const block = el('div', 'code-block');
    const head = el('div', 'code-head');
    const body = el('div', 'code-body');
    const label = el('span', 'code-lang', language);
    head.append(label);
    block.append(head, body);

    let drawing = null;
    // Mermaid is drawn by the host, up to DRAWING_LIMIT; a longer one stays code.
    const drawable = language === 'svg' || (language === 'mermaid' && String(source).length <= DRAWING_LIMIT);
    if (!streaming && drawable) {
      drawing = {
        block, body, label, language, source, mermaid: language === 'mermaid', picture: null, showsCode: false,
        dark: null, visible: false, token: 0, pre: null, code: null,
      };
      drawing.toggle = button('Mostra codice', 'code-btn', () => {
        drawing.showsCode = !drawing.showsCode;
        if (drawing.showsCode) colorCode(drawing.code);
        showDrawing(drawing);
      });
      drawing.toggle.hidden = true;
      head.append(drawing.toggle);
      body.classList.add('picture');
      body.append(waitBox());
    }
    if (false) { // no previews of HTML on the phone
      const preview = button('Anteprima', 'code-btn', () => openPreviewDialog(source, {}));
      preview.prepend(icon(ICON.show));
      head.append(preview);
    }
    head.append(copyControl(() => source, true));
    return { block, body, drawing };
  }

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
  let appKeys = [];
  document.addEventListener('keydown', (event) => {
    const pressed = (event.ctrlKey ? 'ctrl+' : '') + (event.shiftKey ? 'shift+' : '') + event.keyCode;
    if (appKeys.includes(pressed) && !event.altKey && !event.metaKey && !event.repeat) {
      event.preventDefault();
      post({ type: 'key', code: event.keyCode, control: event.ctrlKey, shift: event.shiftKey });
    }
    if (event.key === 'Escape' && !zoom.open && !previewDialog.open) post({ type: 'escape' });
  });

  // What the phone shows instead of a preview: the code of the page, with the reason above it.
  function refusedPreview(html) {
    const built = codeBlock('html', html, false);
    const code = el('code', 'language-html', html);
    const pre = el('pre');
    pre.append(code);
    built.body.append(pre);
    colorCode(code);
    const wrap = el('div', 'widget');
    wrap.append(el('p', 'note', PREVIEW_REFUSED), built.block);
    return wrap;
  }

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
          box.replaceWith(refusedPreview(html));
          return;
        }
        const frame = previewIframe(key);
        previewFrames.set(frame, (height) => {
          withScroll(() => {
            area.style.height = Math.min(height + 2, WIDGET_MAX) + 'px'; // 2: the border of the frame
            more.hidden = height <= WIDGET_MAX;
          });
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
    withScroll(() => previewDialog.showModal());
    keepPreview(html, holder, (key) => {
      if (ticket !== dialogTicket || !previewDialog.open) return;
      dialogFrame = key ? previewIframe(key) : refusedPreview(html);
      previewDialog.append(dialogFrame);
    });
  }

  // Closing takes the frame away, so that its scripts stop. Esc closes; a click outside does not.
  previewDialog.addEventListener('close', () => {
    if (previewDialog.open) return;
    withScroll(() => {
      if (dialogFrame) dialogFrame.remove();
      dialogFrame = null;
    });
  });
  document.getElementById('preview-close').addEventListener('click', () => previewDialog.close());

  // ---- Scrolling ----

  function isAtBottom() {
    return scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight <= SCROLL_SLACK;
  }

  // Whether the page follows the end of the conversation. Only the user stops it: a hidden page, a resize or
  // heights that settle later can also leave the view away from the bottom, and must not count.
  let sticks = true;
  let userScrollsUntil = 0;
  let seen = { top: 0, height: 0, view: 0 };

  function lookAtScroll() {
    const now = { top: scroller.scrollTop, height: scroller.scrollHeight, view: scroller.clientHeight };
    if (now.view === 0) return; // not on screen
    if (isAtBottom()) {
      sticks = true;
    } else if (now.top < seen.top) {
      const isSameSize = now.height === seen.height && now.view === seen.view;
      if (isSameSize || performance.now() < userScrollsUntil) sticks = false;
    }
    seen = now;
  }

  function scrollToBottom() {
    sticks = true;
    scroller.scrollTop = scroller.scrollHeight;
    seen = { top: scroller.scrollTop, height: scroller.scrollHeight, view: scroller.clientHeight };
  }

  function userScrolls(milliseconds) {
    userScrollsUntil = Math.max(userScrollsUntil, performance.now() + milliseconds);
  }
  scroller.addEventListener('wheel', () => userScrolls(500), { passive: true });
  scroller.addEventListener('touchmove', () => userScrolls(1500), { passive: true });
  // The scroll bar belongs to the scroller itself, and does not always tell when it is released.
  scroller.addEventListener('pointerdown', (event) => { if (event.target === scroller) userScrolls(3000); });
  document.addEventListener('keydown', (event) => {
    if (['ArrowUp', 'PageUp', 'Home', ' ', 'Tab'].includes(event.key)) userScrolls(500);
  }, true);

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

  // Follows the bottom only if the user was there; otherwise keeps the visible item in place.
  function withScroll(change) {
    lookAtScroll();
    const wasAtBottom = sticks;
    const anchor = wasAtBottom ? null : anchorItem();
    const anchorTop = anchor ? anchor.getBoundingClientRect().top : 0;
    change();
    if (wasAtBottom) {
      scrollToBottom();
    } else if (anchor && anchor.isConnected) {
      scroller.scrollTop += anchor.getBoundingClientRect().top - anchorTop;
    }
    updateEmpty();
    updateToBottom();
  }

  function updateToBottom() {
    const pending = hasPending();
    toBottomButton.hidden = isAtBottom() || (entries.size === 0 && !pending);
    toBottomButton.classList.toggle('pending', pending);
    setIcon(toBottomIcon, pending ? ICON.waiting : ICON.toBottom);
    toBottomText.textContent = pending ? 'Claude aspetta una risposta' : 'Vai in fondo';
  }

  // The messages before are asked for once the top is reached; one request at a time.
  function maybeLoadOlder() {
    if (olderAsked || !fields.hasOlder || fields.isLoadingHistory || scroller.scrollTop > OLDER_TRIGGER) return;
    olderAsked = true;
    post({ type: 'loadOlder' });
  }

  scroller.addEventListener('scroll', () => {
    // Away from the top, a request that was never answered may be made again.
    if (scroller.scrollTop > OLDER_TRIGGER) olderAsked = false;
    lookAtScroll();
    updateToBottom();
    maybeLoadOlder();
  }, { passive: true });

  toBottomButton.addEventListener('click', () => {
    scroller.scrollTo({ top: scroller.scrollHeight, behavior: reduceMotion.matches ? 'auto' : 'smooth' });
    updateToBottom();
  });

  // The page never navigates: the host decides what to do with a link.
  function openLink(event) {
    const link = event.target instanceof Element ? event.target.closest('a') : null;
    if (!link) return;
    event.preventDefault();
    if (event.type === 'click') post({ type: 'link', url: link.getAttribute('href') || '' });
  }
  for (const type of ['click', 'auxclick', 'dragstart']) document.addEventListener(type, openLink, true);

  // Heights settle after a change, because distant items are not laid out and pictures load later.
  // The view itself changes with the window and the message box, and when the page is shown again.
  function followBottom() {
    if (sticks) scrollToBottom();
    updateToBottom();
  }
  const sizes = new ResizeObserver(followBottom);
  sizes.observe(document.getElementById('column'));
  sizes.observe(scroller);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) followBottom(); });

  // The page would take dragged files for itself: the app shows its own target over it.
  for (const type of ['dragenter', 'dragover', 'drop']) {
    document.addEventListener(type, (event) => {
      if (!event.dataTransfer || !event.dataTransfer.types.includes('Files')) return;
      event.preventDefault();
      if (type === 'dragenter') post({ type: 'filesOver' });
    });
  }

  // ---- Activity and empty state ----

  function updateEmpty() {
    const idle = itemsBox.children.length === 0 && !hasPending() && (fields.isLoadingHistory || fields.emptyText !== '');
    emptyBox.hidden = !idle;
    if (!idle) return;
    const loading = !!fields.isLoadingHistory;
    const titled = typeof fields.emptyText === 'string';
    emptyIcon.hidden = loading;
    emptySpinner.hidden = !loading;
    setIcon(emptyIcon, ICON.chat);
    emptyTitle.textContent = loading ? 'Apertura della chat…' : titled ? fields.emptyText : 'Scrivi a Claude';
    emptyLine.hidden = loading || titled;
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
    document.body.classList.toggle('has-tasks', (fields.tasks || []).length > 0);
    olderBox.hidden = !fields.hasOlder;
    activityBox.hidden = !fields.activity;
    if (fields.activity) {
      activityText.textContent = fields.activity.text || '';
      activityEsc.hidden = !!fields.isInterrupting;
      tickActivity();
    }
    if (typeof fields.state === 'string') document.documentElement.dataset.state = fields.state;
    updateEmpty();
    updateToBottom();
  }

  setInterval(tickActivity, 1000);

  // ---- Item builders ----

  function buildUser(item) {
    const wrap = el('div', 'user');
    const attachments = [...(item.files || []), ...(item.images || [])];
    if (attachments.length) {
      const row = el('div', 'attachments');
      for (const path of attachments) row.append(IMAGE_EXT.test(path) ? pictureThumb(path, 'large') : fileCard(path, false));
      wrap.append(row);
    }
    if (item.text) wrap.append(el('div', 'bubble', item.text));
    return wrap;
  }

  // The answer's copy button shows only at the end of a turn, as on the Mac.
  function endsTurn(index) {
    const item = entries.get(order[index]).item;
    if (item.isStreaming) return false;
    const next = order[index + 1] !== undefined ? entries.get(order[index + 1]) : null;
    if (next) return next.item.kind !== 'assistant' && next.item.kind !== 'tool';
    return !fields.isBusy && !fields.activity;
  }

  function updateCopies() {
    order.forEach((id, index) => {
      const entry = entries.get(id);
      if (!entry || entry.item.kind !== 'assistant') return;
      const copy = entry.node.querySelector('.copy');
      if (copy) copy.hidden = !endsTurn(index);
    });
  }

  function renderAssistantBody(node, item) {
    node.querySelector('.md').replaceChildren(richContent(item.text || '', !!item.isStreaming));
  }

  function buildAssistant(item) {
    const wrap = el('div', 'assistant');
    const copy = copyControl(() => {
      const entry = entries.get(item.id);
      return (entry ? entry.item : item).text || '';
    }, false);
    copy.hidden = true;
    wrap.append(el('div', 'md'), copy);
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

  // At most 20,000 characters, ending with a whole line; the rest is said in a note.
  function clipText(text) {
    if (text.length <= TEXT_CHARS) return { text: text.replace(/\r?\n$/, ''), isCut: false };
    const head = text.slice(0, TEXT_CHARS);
    const cut = head.lastIndexOf('\n');
    return { text: cut > 0 ? head.slice(0, cut) : head, isCut: true };
  }

  // ---- Whole texts: a cut text of a tool item can be asked to the app, which sends it whole ----

  // item id -> key ('result', 'details', 'code') -> { source, text }. text is undefined while the app answers, null when
  // it has no more. source is the cut text that was asked for: a text that has changed is not that one any more.
  const fullTexts = new Map();

  function wholeText(id, key, text) {
    const slot = fullTexts.get(id);
    const entry = slot && slot.get(key);
    return entry && entry.source === text ? entry.text : undefined;
  }

  // Only the three texts of a tool item can change without the item being new.
  function codeText(item) {
    return item.code ? item.code.text : undefined;
  }

  function textsChanged(previous, next) {
    return previous.result !== next.result || previous.details !== next.details || codeText(previous) !== codeText(next);
  }

  // "Mostra tutto" after a cut text: asks the app for the whole text, which then redraws the item.
  function fullButton(id, key, text) {
    const slot = fullTexts.get(id);
    const entry = slot && slot.get(key);
    const asked = !!entry && entry.source === text;
    if (asked && entry.text === null) return el('p', 'note', 'Il testo completo non è più disponibile.');
    const more = button(asked ? 'Carico…' : 'Mostra tutto', 'more-btn', () => {
      if (!fullTexts.has(id)) fullTexts.set(id, new Map());
      fullTexts.get(id).set(key, { source: text, text: undefined });
      more.textContent = 'Carico…';
      more.disabled = true;
      post({ type: 'fullText', id, key });
    });
    more.disabled = asked;
    return more;
  }

  function applyFullText(message) {
    const slot = fullTexts.get(message.id);
    const entry = slot && slot.get(message.key);
    if (!entry) return; // the item went away or its text changed meanwhile
    entry.text = typeof message.text === 'string' ? message.text : null;
    withScroll(() => rerender(message.id));
  }

  // Text of any length: its first lines, then the rest on request. The rest is built the first time it is opened,
  // in pieces of PIECE_CHARS, each in a node of its own. ui.full remembers the expansion across rebuilds.
  // options: id (tool items: their whole text can be asked), language or path (colours by the host), ansi (terminal colours),
  // firstLine, wraps, prose.
  function textBlock(text, key, ui, options = {}) {
    const whole = options.id ? wholeText(options.id, key, text) : undefined;
    const clipped = typeof whole === 'string' ? { text: whole.replace(/\r?\n$/, ''), isCut: false } : clipText(text || '');
    const language = options.language || null;
    const path = options.path || null;
    const useAnsi = !!options.ansi && !language && !path && hasAnsi(clipped.text);
    const firstLine = options.firstLine ?? null;
    const lines = clipped.text.split('\n');
    const total = lines.length;

    // The rows of the lines from..to, coloured by the host as one text.
    const rowsOf = (from, to) => {
      const piece = lines.slice(from, to).join('\n');
      const number = firstLine === null ? null : firstLine + from;
      const targets = [];
      const rows = useAnsi ? ansiRows(piece, number) : codeLines(piece, number, targets);
      if (targets.length && (language || path)) requestTokens(targets, language, path, piece);
      return rows;
    };

    // The lines after the first ones, grouped as [from, to) ranges of at most PIECE_CHARS characters (a longer line goes alone).
    const pieces = [];
    for (let from = TEXT_LINES; from < total;) {
      let to = from;
      let size = 0;
      while (to < total && (to === from || size + lines[to].length <= PIECE_CHARS)) {
        size += lines[to].length + 1;
        to++;
      }
      pieces.push([from, to]);
      from = to;
    }

    const wrap = el('div', 'textwrap');
    const box = el('div', 'longtext' + (options.wraps ? ' wraps' : '') + (options.prose ? ' prose' : ''));
    wrap.append(box);
    appendAll(box, rowsOf(0, Math.min(total, TEXT_LINES)));
    if (total > TEXT_LINES) {
      const rest = el('div', 'longtext-rest');
      box.append(rest);
      let built = false;
      const more = button('', 'more-btn', () => setOpen(!ui.full.has(key)));
      const setOpen = (open) => {
        if (open) ui.full.add(key);
        else ui.full.delete(key);
        if (open && !built) {
          built = true;
          for (const [from, to] of pieces) {
            const piece = el('div', 'piece');
            appendAll(piece, rowsOf(from, to));
            rest.append(piece);
          }
        }
        rest.hidden = !open;
        more.textContent = open ? 'Mostra meno' : options.wraps ? 'Mostra tutto' : 'Mostra tutte le ' + total + ' righe';
      };
      setOpen(ui.full.has(key));
      wrap.append(more);
    }
    if (clipped.isCut) wrap.append(el('p', 'note', CUT_NOTE));
    if (clipped.isCut && options.id) wrap.append(fullButton(options.id, key, text));
    return wrap;
  }

  // Code of a file, with its line numbers, coloured by the language of its path.
  function numberedCode(code, ui, id) {
    return textBlock(code.text || '', 'code', ui, { id, firstLine: code.firstLine ?? 1, path: code.path || null });
  }

  // Reasoning and instructions: folded away until they are opened.
  function foldedRow(title, preview) {
    const summary = el('summary', 'fold-row');
    summary.append(el('span', 'fold-title', title));
    if (preview) summary.append(el('span', 'fold-preview', preview));
    summary.append(el('span', 'fill'), icon(ICON.right, 'chev'));
    return summary;
  }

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

  function buildThinking(item, ui) {
    const wrap = el('div', 'thinking');
    const summary = foldedRow('Ragionamento', oneLine(item.text || ''));
    summary.prepend(icon(ICON.sparkle, 'thinking-icon'));
    wrap.append(lazyDetails('fold', summary, ui, () => {
      const body = el('div', 'thinking-body');
      body.append(richBlock(item.text || '', false));
      return body;
    }));
    return wrap;
  }

  function buildInstructions(item, ui) {
    const wrap = el('div', 'instructions');
    wrap.append(lazyDetails('fold', foldedRow('Istruzioni di Claude', ''), ui,
      () => textBlock(item.text || '', 'text', ui, { wraps: true, prose: true })));
    return wrap;
  }

  function buildNotice(item, ui) {
    const kind = item.notice || 'info';
    const wrap = el('div', 'notice notice-' + kind);
    const text = item.text || '';
    if (kind === 'interruption') {
      wrap.append(el('p', 'interrupted', text));
    } else if (kind === 'compaction') {
      wrap.append(el('span', 'rule'), el('span', 'compaction-text', text), el('span', 'rule'));
    } else if (kind === 'info') {
      wrap.append(icon(ICON.info, 'notice-icon'));
      const lines = text.split('\n').length;
      if (text.length > 600 || lines > 9) {
        wrap.append(textBlock(text, 'notice', ui, { ansi: true, wraps: true }));
      } else {
        const paragraph = el('div', 'notice-text');
        paragraph.append(ansiFragment(text));
        wrap.append(paragraph);
      }
    } else {
      wrap.append(icon(kind === 'error' ? ICON.error : ICON.warning, 'notice-icon'), el('div', 'notice-text', text));
      const label = ACTION_LABELS[item.action];
      if (label && fields.actionableNotice === item.id) {
        wrap.append(button(label, 'action', () => post({ type: 'action', action: item.action })));
      }
    }
    return wrap;
  }

  // A file change: a header that opens and closes it, then its lines with numbers and a sign.
  function renderDiff(diff, ui) {
    const box = el('div', 'diff');
    const head = el('button', 'diff-head');
    head.type = 'button';
    const chevron = icon(ICON.right, 'chev');
    head.append(chevron, el('span', 'diff-path', diff.shownPath || diff.path || ''));
    if (!diff.unavailable) head.append(el('span', 'diff-add', '+' + (diff.added || 0)), el('span', 'diff-del', '−' + (diff.removed || 0)));
    if (DIFF_KIND_LABELS[diff.kind]) head.append(el('span', 'diff-kind', DIFF_KIND_LABELS[diff.kind]));
    if (!diff.isApplied) head.append(el('span', 'diff-off', 'Non applicata'));
    box.append(head);

    const body = el('div', 'diff-body');
    const setClosed = (closed) => {
      if (closed) ui.closed.add('diff');
      else ui.closed.delete('diff');
      body.hidden = closed;
      chevron.classList.toggle('open', !closed);
    };
    head.addEventListener('click', () => setClosed(!ui.closed.has('diff')));
    box.append(body);

    if (diff.unavailable) {
      body.append(el('div', 'note', DIFF_UNAVAILABLE[diff.unavailable] || DIFF_UNAVAILABLE.binary));
      setClosed(ui.closed.has('diff'));
      return box;
    }

    const rows = [];
    const beyond = []; // hidden until the user asks for all lines
    const targets = [];
    const lines = [];
    let offset = 0;
    let count = 0;
    (diff.hunks || []).forEach((hunk, index) => {
      if (index > 0) {
        const separator = el('div', 'diff-sep', '…');
        rows.push(separator);
        if (count >= DIFF_LINES) beyond.push(separator);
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
          el('span', 'sign', sign === '-' ? '−' : sign === '+' ? '+' : ''),
          body,
        );
        rows.push(row);
        if (count >= DIFF_LINES) beyond.push(row);
        targets.push({ el: body, start: offset, text: line, marks });
        lines.push(line);
        offset += line.length + 1;
        count += 1;
      }
    });
    if (count === 0) {
      body.append(el('div', 'note', 'Nessuna differenza'));
    } else {
      appendAll(body, rows);
    }
    if (count > DIFF_LINES) {
      const more = button('', 'more-btn', () => setAll(!ui.full.has('diff')));
      const setAll = (all) => {
        if (all) ui.full.add('diff');
        else ui.full.delete('diff');
        beyond.forEach((node) => { node.hidden = !all; });
        more.textContent = all ? 'Mostra meno' : 'Mostra tutte le ' + count + ' righe';
      };
      setAll(ui.full.has('diff'));
      body.append(more);
    }
    requestTokens(targets, null, diff.path || diff.shownPath || null, lines.join('\n'));
    setClosed(ui.closed.has('diff'));
    return box;
  }

  function checklistNode(steps) {
    const list = el('ul', 'checklist');
    for (const step of steps) {
      const state = step.state === 'done' || step.state === 'running' ? step.state : 'pending';
      const row = el('li', 'step step-' + state);
      const mark = state === 'done' ? icon(ICON.checkCircle, 'mark done')
        : state === 'running' ? el('span', 'mark running')
          : icon(ICON.empty, 'mark pending');
      row.append(mark, el('span', 'step-text', step.text || ''));
      list.append(row);
    }
    return list;
  }

  // Web pages Claude read or found: five at first, then all on request.
  function sourcesList(sources, ui) {
    const box = el('div', 'sources-box');
    const list = el('ul', 'sources');
    const rows = [];
    for (const source of sources) {
      if (!source || typeof source.url !== 'string') continue;
      const link = el('a', '', source.title || source.url);
      link.setAttribute('href', source.url);
      const row = el('li', 'source');
      row.append(link, el('span', 'source-host', hostOf(source.url)));
      rows.push(row);
      list.append(row);
    }
    box.append(list);
    if (rows.length > SOURCES_SHOWN) {
      const more = button('', 'more-btn', () => setAll(!ui.full.has('sources')));
      const setAll = (all) => {
        if (all) ui.full.add('sources');
        else ui.full.delete('sources');
        rows.forEach((row, index) => { row.hidden = !all && index >= SOURCES_SHOWN; });
        more.textContent = all ? 'Mostra meno' : 'Mostra tutte le ' + rows.length + ' fonti';
      };
      setAll(ui.full.has('sources'));
      box.append(more);
    }
    return box;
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

  // Pictures of an action: one as it is, several as a grid of thumbnails, the first six at first.
  function imageRow(paths, ui) {
    const box = el('div', 'images');
    if (paths.length === 1) {
      box.append(pictureThumb(paths[0], 'single'));
      return box;
    }
    const grid = el('div', 'thumbs');
    const shown = () => (ui.full.has('images') ? paths : paths.slice(0, IMAGES_SHOWN));
    const draw = () => grid.replaceChildren(...shown().map((path) => pictureThumb(path, 'grid')));
    draw();
    box.append(grid);
    if (paths.length > IMAGES_SHOWN) {
      const label = () => (ui.full.has('images') ? 'Mostra meno' : 'Mostra tutte le ' + paths.length + ' immagini');
      const more = button(label(), 'more-btn', () => {
        if (ui.full.has('images')) ui.full.delete('images');
        else ui.full.add('images');
        draw();
        more.textContent = label();
      });
      box.append(more);
    }
    return box;
  }

  function widgetOrNull(item) {
    return typeof item.widget === 'string' && item.widget ? item.widget : null;
  }

  // Language of the details of an action, as the Mac chooses it.
  function detailLanguage(tool) {
    switch (tool) {
      case 'Bash': return 'shell';
      case 'NotebookEdit': return 'python';
      case 'Edit': case 'Read': case 'ExitPlanMode': case 'SendMessage': case 'Write': return null;
      default: return 'json';
    }
  }

  // Connectors often answer with JSON.
  function resultLanguage(item) {
    return item.tool !== 'Bash' && /^[[{]/.test(item.result || '') ? 'json' : null;
  }

  // What is shown inside an action, when it is opened. A numbered file is shown only as its code.
  function toolBody(item, ui) {
    const box = el('div', 'tool-body');
    if (item.checklist && fields.latestChecklist !== item.id) box.append(checklistNode(item.checklist));
    if (item.code) {
      box.append(numberedCode(item.code, ui, item.id));
      return box;
    }
    const isExitPlan = item.tool === 'ExitPlanMode';
    if (!item.diff && item.details) {
      if (isExitPlan) {
        box.append(richBlock(item.details, false));
      } else {
        box.append(textBlock(item.details, 'details', ui, {
          id: item.id,
          language: detailLanguage(item.tool),
          path: item.tool === 'Write' ? item.summary || null : null,
          ansi: true,
        }));
      }
    }
    if (item.sources && item.sources.length) {
      box.append(el('div', 'label', 'Fonti'), sourcesList(item.sources, ui));
    } else if (item.result && !(isExitPlan && item.outcome === 'succeeded')) {
      box.append(el('div', 'label', 'Risultato'));
      if (item.tool === 'WebFetch' && item.outcome === 'succeeded' && item.result.length < TEXT_CHARS) {
        box.append(richBlock(item.result, false));
      } else {
        const language = resultLanguage(item);
        box.append(textBlock(item.result, 'result', ui, {
          id: item.id,
          language,
          wraps: !language && !HAS_COLUMNS.includes(item.tool),
          ansi: true,
        }));
      }
    }
    if (item.savedOutput) {
      box.append(button("Apri l'output completo", 'more-btn', () => post({ type: 'file', path: item.savedOutput })));
    }
    return box;
  }

  // Outcome at the end of the row: a green check, a spinner, or the word for the others.
  function outcomeNode(item) {
    if (item.background === 'shell' && item.outcome === 'running') return el('span', 'tool-outcome muted', 'In background');
    switch (item.outcome) {
      case 'running': return el('span', 'spinner');
      case 'succeeded': return icon(ICON.check, 'ok');
      case 'failed': return el('span', 'tool-outcome danger', 'Non riuscita');
      case 'denied': return el('span', 'tool-outcome muted', 'Rifiutata');
      case 'interrupted': return el('span', 'tool-outcome muted', 'Interrotta');
      default: return el('span');
    }
  }

  function buildTool(item, ui) {
    const diff = item.diff || null;
    const applied = !['failed', 'denied', 'interrupted'].includes(item.outcome);
    const checklistLatest = !!item.checklist && fields.latestChecklist === item.id;
    const answers = item.answers || [];
    const files = item.files || [];
    const images = item.images || [];
    const hasDetails = item.background !== 'agent' && !checklistLatest && !answers.length && (!diff || !!item.result)
      && !!(item.code || item.details || item.result || (item.sources && item.sources.length) || item.savedOutput);

    const wrap = el('div', 'tool');
    const row = el('div', 'tool-row' + (hasDetails ? ' clickable' : ''));
    row.append(icon(item.symbol || ICON.settings, 'tool-icon'));
    row.append(el('span', 'tool-title', item.title || item.tool || ''));
    const summary = (item.summary || '').replace(/\n/g, ' ');
    // The diff below shows the same file: its path is not repeated.
    if (summary && !(diff && diff.shownPath === item.summary)) row.append(el('span', 'tool-summary', summary));
    row.append(el('span', 'fill'), outcomeNode(item));
    const chevron = hasDetails ? icon(ICON.right, 'chev') : null;
    if (chevron) row.append(chevron);
    wrap.append(row);

    const preview = el('div', 'tool-preview');
    if (diff) preview.append(renderDiff(diff, ui));
    if (checklistLatest) preview.append(checklistNode(item.checklist));
    if (answers.length) preview.append(answersList(answers));
    const widget = widgetOrNull(item);
    if (widget && applied) preview.append(widgetBlock(widget, ui));
    if (item.caption) preview.append(el('div', 'caption', item.caption));
    for (const path of files) preview.append(sharedFile(path));
    if (images.length) preview.append(imageRow(images, ui));
    if (preview.childNodes.length) wrap.append(preview);

    if (hasDetails) {
      const body = el('div', 'tool-details');
      body.hidden = !ui.open;
      const ensure = () => { if (!body.childNodes.length) body.append(toolBody(item, ui)); };
      if (ui.open) ensure();
      const toggle = () => {
        ui.open = !ui.open;
        body.hidden = !ui.open;
        if (ui.open) ensure();
        chevron.classList.toggle('open', ui.open);
        row.setAttribute('aria-expanded', String(ui.open));
      };
      row.setAttribute('role', 'button');
      row.setAttribute('aria-expanded', String(!!ui.open));
      row.tabIndex = 0;
      chevron.classList.toggle('open', !!ui.open);
      row.addEventListener('click', toggle);
      row.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          toggle();
        }
      });
      wrap.append(body);
    } else if (item.background === 'agent') {
      // As on the Mac, the row opens the conversation of the agent; a command opens from the strip above the composer.
      const open = () => post({ type: 'background', id: item.id, kind: item.background });
      row.classList.add('clickable');
      row.setAttribute('role', 'button');
      row.tabIndex = 0;
      row.append(icon(ICON.right, 'chev'));
      row.addEventListener('click', open);
      row.addEventListener('keydown', (event) => {
        if (event.key !== 'Enter' && event.key !== ' ') return;
        event.preventDefault();
        open();
      });
    }
    return wrap;
  }

  function buildItem(item, ui) {
    let node;
    switch (item.kind) {
      case 'user': node = buildUser(item); break;
      case 'assistant': node = buildAssistant(item); break;
      case 'thinking': node = buildThinking(item, ui); break;
      case 'instructions': node = buildInstructions(item, ui); break;
      case 'notice': node = buildNotice(item, ui); break;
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
      });
    });
  }

  function applySnapshot(message) {
    // A snapshot that keeps the conversation shown, as the app sends after a refresh, changes only what differs.
    if (message.keeps === true && entries.size && !message.fromTop) {
      applyKeepingSnapshot(message);
      return;
    }
    entries.clear();
    itemJSON.clear();
    fullTexts.clear();
    dirtyIds.clear();
    order = [];
    olderAsked = false;
    fields = Object.assign({}, message.fields || {});
    const fragment = document.createDocumentFragment();
    for (const item of message.items || []) {
      const ui = newUi();
      const node = buildItem(item, ui);
      entries.set(item.id, { item, node, ui });
      itemJSON.set(item.id, JSON.stringify(item));
      order.push(item.id);
      fragment.append(node);
    }
    itemsBox.replaceChildren(fragment);
    applyChrome();
    scrollToBottom();
    if (message.fromTop) { // a file or a diff, not a conversation
      sticks = false;
      scroller.scrollTop = 0;
      seen = { top: 0, height: scroller.scrollHeight, view: scroller.clientHeight };
    }
    updateCopies();
    updateEmpty();
    updateToBottom();
    maybeLoadOlder();
  }

  // Only the items that differ are redrawn: open sections, scroll and whole texts stay as they are.
  function applyKeepingSnapshot(message) {
    const items = message.items || [];
    const received = new Set(items.map((item) => item.id));
    const removed = [...entries.keys()].filter((id) => !received.has(id));
    const set = items.filter((item) => itemJSON.get(item.id) !== JSON.stringify(item));
    // The fields come first: the items that are redrawn read them.
    const previous = fields;
    fields = Object.assign({}, message.fields || {});
    applyItems({ set, removed, order: items.map((item) => item.id) });
    withScroll(() => {
      applyChrome();
      for (const key of ['actionableNotice', 'latestChecklist']) {
        if (previous[key] === fields[key]) continue;
        if (previous[key]) rerender(previous[key]);
        if (fields[key]) rerender(fields[key]);
      }
      updateCopies();
    });
    maybeLoadOlder();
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
    const before = entries.size;
    withScroll(() => {
      const removed = message.removed || [];
      for (const id of removed) {
        const entry = entries.get(id);
        if (!entry) continue;
        entry.node.remove();
        entries.delete(id);
        itemJSON.delete(id);
        fullTexts.delete(id);
      }
      if (removed.length) order = order.filter((id) => entries.has(id));

      for (const item of message.set || []) {
        const entry = entries.get(item.id);
        itemJSON.set(item.id, JSON.stringify(item));
        if (entry) {
          if (textsChanged(entry.item, item)) fullTexts.delete(item.id);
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
        }
      }
      if (Array.isArray(message.order)) applyOrder(message.order);
    });
    // Older messages arrived: another page may be asked for if the top is still in view.
    if (entries.size > before) olderAsked = false;
    updateCopies();
    maybeLoadOlder();
  }

  function applyText(message) {
    const entry = entries.get(message.id);
    if (!entry || entry.item.kind !== 'assistant') return;
    entry.item.text = (entry.item.text || '') + (message.text || '');
    itemJSON.set(message.id, JSON.stringify(entry.item));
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
      updateCopies();
    });
    maybeLoadOlder();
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
      case 'keys': appKeys = message.all || []; break;
      // The message just sent may still be on its way: from here on the page follows.
      case 'toBottom': scrollToBottom(); updateToBottom(); break;
      case 'tokens': applyTokenReply(message); break;
      case 'drawing': applyDrawing(message); break;
      case 'remotePicture': applyRemotePicture(message); break;
      case 'localPicture': applyLocalPicture(message); break;
      case 'picture': applyPicture(message); break;
      case 'fullText': applyFullText(message); break;
      case 'previewReady': applyPreviewReady(message); break;
      default: break;
    }
  }

  if (host) {
    host.addEventListener('message', (event) => handle(event.data));
  } else {
    window.__receive = handle;
  }

  // What is native over the page would stay over these too.
  const tellCovered = () => post({ type: 'covered', isCovered: zoom.open || previewDialog.open });
  const dialogs = new MutationObserver(tellCovered);
  for (const dialog of [zoom, previewDialog]) dialogs.observe(dialog, { attributes: true, attributeFilter: ['open'] });
  tellCovered();

  post({ type: 'ready' });
})();
