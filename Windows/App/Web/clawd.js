/* Clawd at the bottom of the conversation, on the edge of the message box, acting out what Claude is doing.
 * rich/clawd/clawd.js draws him; the engine says what to act out. The menu and the wardrobe are native. */
(function () {
  'use strict';

  const host = window.chrome && window.chrome.webview;
  const post = (message) => { if (host) host.postMessage(message); };
  const canvas = document.getElementById('clawd');
  const context = canvas.getContext('2d');
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const { size } = Clawd;

  let isShown = false;
  let outfit = '';
  let chat = null;
  let doing = null;
  let stage = null;
  let room = 0;
  let space = -1; // what the row of the agents was last told to leave him
  let pieces = []; // x, y, width, height and colour of each rectangle, all in a row
  const visited = new Set(); // the chats he has already turned up in

  // One of his pixels, in those of the page: whole on the screen, or the edges blur.
  const unit = () => Math.max(1, Math.round(1.4 * devicePixelRatio)) / devicePixelRatio;
  // As wide as the message box, less what the button at the centre may need.
  const roomNow = () => Clawd.roomIn((Math.min(1200, innerWidth - 32) - 220) / unit());

  function draw(next) {
    if (!next) return; // nothing has changed
    pieces = next;
    const u = unit(), dots = u * devicePixelRatio;
    const width = (size.width + room * size.helper) * u, height = size.height * u;
    canvas.width = Math.round(width * devicePixelRatio);
    canvas.height = Math.round(height * devicePixelRatio);
    canvas.style.width = `${width}px`;
    canvas.style.height = `${height}px`;
    for (let i = 0; i < pieces.length; i += 5) {
      const x = Math.round(pieces[i] * dots), y = Math.round(pieces[i + 1] * dots);
      context.fillStyle = pieces[i + 4];
      context.fillRect(x, y, Math.round((pieces[i] + pieces[i + 2]) * dots) - x, Math.round((pieces[i + 1] + pieces[i + 3]) * dots) - y);
    }
  }

  // The row of the agents is native and shares the space above the message box: it stops before him and his minis.
  function reserve() {
    const helpers = stage ? Math.min((doing.helpers || []).length, room) : 0;
    const width = stage ? Math.ceil((size.width + helpers * size.helper) * unit()) + 28 : 0; // 16 from the edge, 12 of air
    if (width !== space) post({ type: 'clawdSpace', width: space = width });
  }

  function update() {
    place();
    reserve();
  }

  function place() {
    const wanted = isShown && doing !== null;
    document.body.classList.toggle('has-clawd', wanted);
    canvas.hidden = !wanted;
    if (!wanted) { stage = null; return; }
    if (stage) return;
    room = roomNow();
    stage = Clawd.stage(doing, outfit, room, !visited.has(chat));
    visited.add(chat);
  }

  function resize() {
    if (!stage) return;
    room = roomNow();
    draw(stage.resize(room, reduceMotion.matches));
    reserve();
  }

  // The page is hidden with the window: the browser itself slows these ticks down then.
  setInterval(() => {
    if (stage && !document.hidden) draw(stage.frame(performance.now(), document.hasFocus(), reduceMotion.matches));
  }, size.frame);
  addEventListener('resize', resize);

  // The canvas lets everything through, so that the messages under it stay within reach: only what is painted counts.
  function hit(event) {
    if (!stage || event.target.closest('dialog')) return null;
    const box = canvas.getBoundingClientRect(), u = unit();
    const x = (event.clientX - box.left) / u, y = (event.clientY - box.top) / u;
    for (let i = 0; i < pieces.length; i += 5) {
      if (x >= pieces[i] && x < pieces[i] + pieces[i + 2] && y >= pieces[i + 1] && y < pieces[i + 1] + pieces[i + 3]) return { x, y };
    }
    return null;
  }
  function take(name, act) {
    addEventListener(name, (event) => {
      const at = hit(event);
      if (!at) return;
      event.preventDefault();
      event.stopPropagation();
      act(at, event);
    }, true);
  }
  take('click', (at) => stage.click(at.x, at.y, reduceMotion.matches));
  take('contextmenu', (at, event) => post({ type: 'clawdMenu', x: event.clientX, y: event.clientY }));

  function handle(message) {
    if (!message || typeof message !== 'object') return;
    switch (message.type) {
      case 'snapshot':
        if (message.chat !== chat) stage = null;
        chat = message.chat;
        doing = (message.fields && message.fields.clawd) || null;
        if (stage && doing) stage.hear(doing);
        update();
        break;
      case 'fields':
        if (!message.fields || !message.fields.clawd) break;
        doing = message.fields.clawd;
        if (stage) stage.hear(doing);
        update();
        break;
      case 'clawd':
        isShown = message.isShown === true;
        outfit = message.outfit || '';
        if (stage) stage.wear(outfit);
        update();
        break;
      case 'clawdWardrobe':
        post({ type: 'clawdWardrobe', key: message.key, shown: Clawd.wardrobe(message.view || {}) });
        break;
      default: break;
    }
  }
  if (host) host.addEventListener('message', (event) => handle(event.data));
  else window.__clawd = handle;
})();
