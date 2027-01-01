"use strict";
// The page of the phone: sidebar, navigation and chats. files.js and git.js add their own pages; live.js brings the news.
// ---- Access. The key stays in the address too: an icon on the Home Screen has a storage of its own and only keeps the address. ----
// In the iPhone app the real key never gets here: `collectionApp.token` stands for it, and the app swaps it on the way to the Mac.
const app = window.collectionApp || null;
const tell = message => window.webkit.messageHandlers.app.postMessage(message);
let key = app ? app.token : new URLSearchParams(location.search).get("k") || localStorage.getItem("key") || "";
function keep(k) {
  if (app) return;
  key = k;
  localStorage.setItem("key", k);
  history.replaceState(history.state, "", `/?k=${k}`);
}

const side = document.getElementById("side"), detail = document.getElementById("detail");
const dark = matchMedia("(prefers-color-scheme: dark)");
const known = new Map(); // answers already received, shown at once when going back
let view = { page: "home" }, page = null, turn = 0, overview = null, filter = "", tip = "";
let collapsed = new Set(JSON.parse(localStorage.getItem("collapsed") || "[]"));

async function request(path, options = {}) {
  let answer;
  try {
    answer = await fetch(path, { ...options, headers: { Authorization: `Bearer ${key}` } });
  } catch { throw new Error("Il Mac non risponde. Controlla che ClaudeCollection sia aperta e che tu sia sulla rete di casa o con WireGuard attivo."); }
  if (answer.status === 401) throw new Error("Questo telefono non è collegato. Sul Mac premi il pulsante QR, poi “Collega un telefono”, e inquadra il codice.");
  if (!answer.ok) throw Object.assign(new Error("Contenuto non trovato. Torna indietro e aggiorna."), { status: answer.status });
  return answer;
}
const address = (path, values) => `/api/${path}?${new URLSearchParams(values)}`;
async function ask(path, values = {}, fromMemory = false) {
  const a = address(path, values);
  if (fromMemory && known.has(a)) return known.get(a);
  const value = await (await request(a)).json();
  if (known.size > 60) known.delete(known.keys().next().value);
  known.set(a, value);
  return value;
}
/// As a data address: the frames are isolated and cannot use what belongs to this page.
async function picture(project, path) {
  const blob = await (await request(address("picture", { project, path }))).blob();
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => reject(new Error("Immagine non disponibile."));
    reader.readAsDataURL(blob);
  });
}

// ---- Helpers ----
function el(tag, cls, ...content) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  e.append(...content.filter(c => c !== null && c !== undefined && c !== false));
  return e;
}
function sym(name, cls = "") {
  const e = el("span", `sym ${cls}`);
  e.style.webkitMaskImage = e.style.maskImage = `url("/symbol/${name}.png")`;
  e.setAttribute("aria-hidden", "true");
  return e;
}
function tap(cls, action, ...content) {
  const b = el("button", cls, ...content);
  b.type = "button";
  b.addEventListener("click", action);
  return b;
}
function iconTap(name, label, action) {
  const b = tap("icon-button", action, sym(name));
  b.setAttribute("aria-label", label);
  return b;
}
function svg(tag, values) {
  const e = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [k, v] of Object.entries(values)) e.setAttribute(k, v);
  return e;
}
function state(symbol, title, text, action) {
  return el("div", "state", symbol && sym(symbol), title && el("b", "", title), text, action);
}
const spinner = () => el("div", "state", el("span", "spin"));
const italian = (d, o) => new Date(d).toLocaleString("it-IT", o);
const dateTime = d => italian(d, { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
const plural = (n, one, many) => n === 1 ? `1 ${one}` : `${n} ${many}`;
function ago(ms) {
  const f = new Intl.RelativeTimeFormat("it", { numeric: "auto" }), s = (ms - Date.now()) / 1000, a = Math.abs(s);
  for (const [unit, size] of [["year", 31536000], ["month", 2592000], ["week", 604800], ["day", 86400], ["hour", 3600], ["minute", 60]]) {
    if (a >= size) return f.format(Math.round(s / size), unit);
  }
  return "adesso";
}
function size(n) {
  if (n === null) return "";
  for (const u of ["byte", "KB", "MB", "GB"]) { if (n < 1000 || u === "GB") return `${n.toLocaleString("it-IT", { maximumFractionDigits: u === "byte" ? 0 : 1 })} ${u}`; n /= 1000; }
}
function activity(a) {
  if (a === "working") { const s = el("span", "spin"); s.setAttribute("role", "img"); s.setAttribute("aria-label", "Al lavoro"); return s; }
  if (a === "waiting") { const s = sym("questionmark.bubble.fill", "warn"); s.removeAttribute("aria-hidden"); s.setAttribute("role", "img"); s.setAttribute("aria-label", "Claude aspetta una risposta"); return s; }
  return null;
}
function searchField(placeholder, value, changed) {
  const input = el("input");
  Object.assign(input, { type: "search", placeholder, value, autocapitalize: "off", autocomplete: "off", spellcheck: false });
  input.setAttribute("aria-label", placeholder);
  input.addEventListener("input", () => changed(input.value));
  return el("label", "search", sym("magnifyingglass"), input);
}

// ---- Sidebar ----
function limitsPanel(l) {
  if (!l || !l.isAvailable) return el("div", "limits dim", "Nessun limite di abbonamento");
  const w = l.windows[l.critical ?? 0], risk = `r-${w.isOld ? "old" : w.state || "old"}`;
  const track = el("div", `track ${risk}`);
  if (w.used !== undefined) {
    const used = el("i"), even = el("u");
    used.style.width = `${Math.min(100, w.used)}%`;
    even.style.left = `calc(${w.even}% - 1px)`;
    track.append(used, even);
  }
  return tap("limits", () => go({ page: "limits" }),
    el("div", "line", sym("claude"), el("span", "dim grow", w.name), el("b", "", w.percent || "–")), track,
    el("div", `line ${risk}`, el("span", `cut ${w.state && w.state !== "ok" ? "risk" : "dim"}`, w.words), w.burst && el("span", "dim mono", w.burst)));
}

function projectRow(id, options = {}) {
  const p = overview.projects[id];
  const caption = options.isTree && p.isContainer && !p.chats ? "" : [options.isTree ? "" : p.location, p.date ? ago(p.date) : "Nessuna chat"].filter(Boolean).join(" · ");
  return tap("entry", () => go({ page: "project", project: id, tab: localStorage.getItem("tab") || "chats" }, view.page !== "home"),
    sym((p.isContainer ? "square.grid.2x2" : "folder") + (p.chats ? ".fill" : ""), "tint"),
    el("span", "grow", el("span", "cut", p.name), caption && el("small", "dim cut", caption)),
    activity(p.activity), p.chats > 0 && el("span", "badge", String(p.chats)));
}

function drawList(box) {
  const text = filter.trim().toLowerCase();
  const matches = id => { const p = overview.projects[id]; return `${p.name}\n${p.location}`.toLowerCase().includes(text); };
  const place = (id, ...content) => el("div", `project${view.project === id ? " on" : ""}`, ...content);
  const pad = () => el("span", "arrow");
  const parts = [];
  const favorites = overview.favorites.filter(matches);
  if (favorites.length) parts.push(el("div", "section", "Preferiti"), ...favorites.map(id => place(id, pad(), projectRow(id))));
  const rows = overview.rows, shown = [];
  let hiddenBelow = Infinity;
  rows.forEach((r, i) => {
    if (text) { // the levels above a match stay
      let isShown = r.project && matches(r.project);
      for (let j = i + 1; !isShown && j < rows.length && rows[j].depth > r.depth; j++) isShown = rows[j].project && matches(rows[j].project);
      if (isShown) shown.push([r, i]);
      return;
    }
    if (r.depth > hiddenBelow) return;
    hiddenBelow = collapsed.has(r.key) ? r.depth : Infinity;
    shown.push([r, i]);
  });
  if (shown.length) parts.push(el("div", "section", favorites.length ? "Altri progetti" : "Progetti"));
  for (const [r, i] of shown) {
    const isParent = i + 1 < rows.length && rows[i + 1].depth > r.depth, isOpen = Boolean(text) || !collapsed.has(r.key);
    const arrow = isParent ? tap(`arrow${isOpen ? " open" : ""}`, () => {
      if (text) return;
      collapsed.has(r.key) ? collapsed.delete(r.key) : collapsed.add(r.key);
      localStorage.setItem("collapsed", JSON.stringify([...collapsed]));
      drawList(box);
    }, sym("chevron.right")) : pad();
    if (isParent) { arrow.setAttribute("aria-label", `${isOpen ? "Comprimi" : "Espandi"} ${r.name}`); arrow.setAttribute("aria-expanded", isOpen); }
    const line = place(r.project || r.key, arrow, r.project ? projectRow(r.project, { isTree: !r.isFlat }) : el("span", "entry dim", sym("square.grid.2x2"), el("span", "cut", r.name)));
    line.style.paddingLeft = `${r.depth * 14}px`;
    parts.push(line);
  }
  if (!parts.length) parts.push(state("magnifyingglass", "Nessun risultato", text ? `Nessun progetto corrisponde a “${filter}”.` : "Nessun progetto trovato."));
  box.replaceChildren(...parts);
}

function drawSide() {
  const old = side.querySelector(".scroll"), top = old ? old.scrollTop : 0, list = el("div", "scroll");
  if (!side.contains(document.activeElement) || document.activeElement.tagName !== "INPUT") {
    side.replaceChildren(
      ...(tip ? [el("div", "tip", tip)] : []),
      el("div", "bar", el("span", "grow cut", "\u00a0ClaudeCollection"), iconTap("arrow.clockwise", "Aggiorna", () => reload()),
        app && iconTap("gearshape", "Impostazioni", () => tell({ type: "settings" }))), links[0],
      limitsPanel(overview.limits), searchField("Cerca", filter, v => { filter = v; drawList(list); }), list);
    drawList(list);
    list.scrollTop = top;
  } else if (old) { drawList(old); }
}

function takeOverview(value) {
  overview = value;
  if (/^#[0-9a-f]{6}$/.test(overview.accent)) document.documentElement.style.setProperty("--accent", overview.accent);
  drawSide();
}
async function loadSide() {
  try {
    takeOverview(await ask("overview"));
    return true;
  } catch (e) {
    if (overview) throw e; // what is on screen stays, with the state of the link above it
    side.replaceChildren(state("exclamationmark.triangle", "", e.message, tap("more", () => start(), "Riprova")));
    return false;
  }
}

// ---- State of the link: what is on screen may be old, and it is said ----
const links = [el("div", "link"), el("div", "link")];
for (const l of links) { l.setAttribute("role", "status"); l.hidden = true; }
function drawLink() {
  const s = Live.state, isWatched = s.kind !== "live" || !page || page.isWatched !== false;
  const at = s.since ? italian(s.since, new Date(s.since).toDateString() === new Date().toDateString() ? { hour: "2-digit", minute: "2-digit" } : { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) : "";
  const old = at && ` Dati delle ${at}.`;
  const text = s.kind === "live" ? (isWatched ? "" : "Questa pagina non si aggiorna da sola: usa Aggiorna.")
    : s.kind === "retrying" ? (at ? `Riconnessione…${old}` : "")
    : s.kind === "offline" ? `Non collegato al Mac.${old}` : s.reason;
  for (const l of links) {
    l.hidden = !text;
    l.replaceChildren(...(text ? [s.kind === "retrying" ? el("span", "spin") : sym("exclamationmark.triangle"), el("span", "grow", text),
      s.kind !== "retrying" && tap("", () => reload(), s.kind === "live" ? "Aggiorna" : "Riprova")].filter(Boolean) : []));
  }
}

// ---- News from the Mac ----
let hasMissed = false; // the link was lost: something may have changed meanwhile
function receive(name, data) {
  switch (name) {
    case "hello":
      if (page) page.isWatched = data.isWatched;
      drawLink();
      drawAccess(); // the permission may have changed meanwhile
      if (hasMissed && page && page.resume) page.resume();
      hasMissed = false;
      return;
    case "overview":
      takeOverview(data);
      if (view.project && !overview.projects[view.project]) { show(view); return; } // renamed or removed on the Mac
      drawTop();
      break;
    case "access": drawAccess(); return;
    case "gone":
      if (page && page.element) { page.element.replaceWith(el("div", "scroll", state("exclamationmark.triangle", "Contenuto non disponibile", data.reason))); page.dispose(); page = null; }
      return;
  }
  if (page && page.onEvent) page.onEvent(name, data);
}
function linkChanged(s) {
  if (s.kind !== "live" && s.since) hasMissed = true;
  drawLink();
}
// A hidden page is not followed, and nothing says what it missed.
document.addEventListener("visibilitychange", () => { if (document.hidden) hasMissed = true; });
addEventListener("online", () => { hasMissed = true; });
let shownAccess = null;
function drawAccess() {
  if (shownAccess === Live.canWrite) return;
  shownAccess = Live.canWrite;
  drawTop();
  if (page && page.onAccess) page.onAccess();
}
/// By hand, also when nothing arrives by itself.
async function reload() {
  Live.refresh();
  try {
    await loadSide();
    if (page && page.resume) await page.resume();
  } catch { /* the state of the link says it */ }
}

/// Asks the Mac to do something, and says what went wrong. Nil unless it was done.
async function act(name, params, title = "Azione non riuscita") {
  const r = await Live.act(name, params);
  if (r.state === "done") return r.result || {};
  await Sheet.tell({ title, text: r.state === "refused" ? r.message : r.state === "unknown" ? "La richiesta non è arrivata al Mac: controlla il collegamento e riprova."
    : "Non so se l'azione è riuscita: controlla prima di riprovare." });
  return null;
}

// ---- Conversation page, the same of the Windows edition, in a frame isolated from this page and from the key ----
let frame = null; // { element, project, isReady, waiting, onOlder, chat, agent }
function isolated(source, title) {
  const f = { element: el("iframe"), isReady: false, waiting: [] };
  f.element.setAttribute("sandbox", "allow-scripts");
  f.element.title = title;
  f.element.src = source;
  f.send = message => f.isReady ? f.element.contentWindow.postMessage(message, "*") : f.waiting.push(message);
  f.ready = () => { f.isReady = true; f.waiting.splice(0).forEach(f.send); };
  return f;
}
function conversation(project, options = {}) {
  frame = Object.assign(isolated("/conversation.html", "Contenuto"), { project }, options);
  frame.waiting.push(theme());
  return frame;
}
const theme = () => ({ type: "theme", dark: dark.matches, accent: overview ? overview.accent : "" });
dark.addEventListener("change", () => frame && frame.send(theme()));

// Diagrams are drawn in a hidden frame of their own, made with the first one.
let drawer = null, drawings = 0;
const drawing = new Map();
function draw(f, m) {
  if (!drawer) {
    drawer = isolated("/diagram.html", "Diagrammi");
    drawer.element.className = "drawer";
    drawer.element.setAttribute("aria-hidden", "true");
    document.body.append(drawer.element);
  }
  const id = `d${++drawings}`;
  drawing.set(id, { frame: f, key: m.key });
  drawer.send({ type: "draw", key: id, source: m.source, dark: m.dark });
}

/// The path of a file of the project as the page of the files wants it; null if it is elsewhere.
function inside(project, path) {
  const root = overview.projects[project].path + "/";
  if (path.startsWith(root)) return path.slice(root.length);
  return path.startsWith("/") || /^[a-z]+:/i.test(path) ? null : path.replace(/^\.\//, "");
}
function decoded(address) { try { return decodeURIComponent(address); } catch { return address; } }
function copy(text) { // the clipboard API needs an encrypted address
  if (app) { tell({ type: "copy", text: String(text) }); return; }
  const area = el("textarea");
  area.value = text;
  area.style.cssText = "position:fixed;opacity:0";
  document.body.append(area);
  area.select();
  document.execCommand("copy");
  area.remove();
}
addEventListener("message", event => {
  const m = event.data;
  if (!m || typeof m !== "object") return;
  if (drawer && event.source === drawer.element.contentWindow) {
    if (m.type === "ready") drawer.ready();
    const d = m.type === "drawing" && drawing.get(m.key);
    if (d) { drawing.delete(m.key); if (d.frame === frame) frame.send({ type: "drawing", key: d.key, svg: m.svg }); }
  } else if (frame && event.source === frame.element.contentWindow) { fromFrame(frame, m); }
});
/// What the conversation asks for. It shows text written by others, so nothing here writes on the Mac.
async function fromFrame(f, m) {
  switch (m.type) {
    case "ready": f.ready(); break;
    case "tokens": {
      let tokens = [];
      try { tokens = await (await request("/api/tokens", { method: "POST", body: JSON.stringify({ text: m.text, language: m.language, path: m.path }) })).json(); } catch { /* stays without colours */ }
      f.send({ type: "tokens", key: m.key, tokens });
      break;
    }
    case "picture": f.send({ type: "picture", key: m.key, url: await picture(f.project, m.path).catch(() => null) }); break;
    case "fullText": {
      const text = f.chat ? await request(address("text", { project: f.project, chat: f.chat, item: m.id, key: m.key, ...(f.agent && { agent: f.agent }) }))
        .then(a => a.json()).then(a => a.text).catch(() => null) : null;
      f.send({ type: "fullText", id: m.id, key: m.key, text });
      break;
    }
    case "loadOlder": if (f.onOlder) f.onOlder(); break;
    case "copy": copy(m.text); break;
    case "link":
      if (/^https?:/i.test(m.url)) window.open(m.url, "_blank", "noopener,noreferrer");
      else openFile(f.project, decoded(m.url.split("#")[0]));
      break;
    case "file": openFile(f.project, m.path); break;
    case "background": openTask(m.id, m.kind); break;
    case "localPicture": f.send({ type: "localPicture", url: m.url, path: inside(f.project, decoded(m.url)) }); break;
    case "remotePicture": // the address can carry data out, so it is shown whole first
      f.send({ type: "remotePicture", url: m.url, refused: true });
      if (/^https?:/i.test(m.url) && await Sheet.confirm({ title: "Aprire l'immagine?", text: `Si trova su internet e si aprirà in un'altra scheda. Chi la ospita saprà che l'hai aperta.\n\n${m.url}`, button: "Apri" })) {
        window.open(m.url, "_blank", "noopener,noreferrer");
      }
      break;
    case "draw": draw(f, m); break;
    case "preview": f.send({ type: "previewReady", key: m.key, refused: true }); break;
  }
}
function openTask(id, kind) {
  if (view.page !== "chat" || !view.chat) return;
  go({ page: kind === "agent" ? "agent" : "shell", project: view.project, chat: view.chat, item: id, count: 80 });
}
function openFile(project, path) {
  const p = inside(project, path);
  if (p) go({ page: "file", project, path: p.replace(/:\d+$/, "") });
}

// ---- Pages of the detail ----
function bar(title, subtitle, ...actions) {
  const back = tap("back", () => history.back(), sym("chevron.left"));
  back.setAttribute("aria-label", "Indietro");
  return el("div", "bar", back, el("div", "grow", el("div", "cut", title), subtitle && el("small", "cut", subtitle)), ...actions);
}
const refresh = () => iconTap("arrow.clockwise", "Aggiorna", () => reload());
const lastPart = path => path.split("/").pop();

function projectHead(v) {
  const p = overview.projects[v.project];
  const count = p.chats ? plural(p.chats, "chat", "chat") : "Nessuna chat";
  const meta = [p.isContainer && plural(p.inside, "progetto", "progetti"), count, p.date && `ultima attività ${ago(p.date)}`].filter(Boolean).join(" · ");
  const path = el("div", "path mono", p.path);
  path.hidden = !v.showsPath;
  const star = p.isFavorite && sym("star.fill");
  if (star) star.style.color = "var(--star)";
  const tabs = el("div", "tabs");
  tabs.setAttribute("role", "tablist");
  for (const [id, name, symbol] of [["chats", "Chat", "claude"], ["files", "File", "doc"], ["git", "Git", "arrow.triangle.branch"]]) {
    const b = tap("", () => { localStorage.setItem("tab", id); go({ page: "project", project: v.project, tab: id }, true); }, sym(symbol), name);
    b.setAttribute("role", "tab");
    b.setAttribute("aria-selected", v.tab === id);
    tabs.append(b);
  }
  return [
    el("div", "bar", bar("").firstChild, el("span", "grow"), iconTap("info.circle", "Mostra percorso", () => { v.showsPath = path.hidden; path.hidden = !path.hidden; }), refresh()),
    el("div", "header", el("div", "tile", sym(p.isContainer ? "square.grid.2x2.fill" : "folder.fill")),
      el("div", "grow", el("h1", "cut", p.name), el("p", "dim", meta)), star),
    path, tabs, el("div", "rule")];
}

function chatGroup(ms) { // the same groups of the Mac
  const day = d => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime(), d = new Date(ms), now = new Date();
  const days = Math.round((day(now) - day(d)) / 86400000);
  if (days <= 0) return "Oggi";
  if (days === 1) return "Ieri";
  if (days < 7) return "Ultimi 7 giorni";
  if (days < 30) return "Ultimi 30 giorni";
  const s = italian(ms, { month: "long", year: "numeric" });
  return s[0].toUpperCase() + s.slice(1);
}

// Each tab, as each page, gives: `view` to follow, `body` with what to show, `onEvent` for the news, and `resume` to read again
// after the link was lost. All but `body` are optional. files.js and git.js add theirs.
const tabs = {
  chats(v, memory) {
    let all = [], text = v.filter || "";
    const groups = el("div"), box = el("div"), isToday = ms => chatGroup(ms) === "Oggi", values = { project: v.project };
    const draw = () => {
      const t = text.trim().toLowerCase(), found = all.filter(c => `${c.title}\n${c.last}`.toLowerCase().includes(t)), byGroup = new Map();
      for (const c of found) { const g = chatGroup(c.date); byGroup.set(g, [...(byGroup.get(g) || []), c]); }
      groups.replaceChildren(...[...byGroup].map(([name, list]) => el("section", "group", el("h2", "", name), el("div", "card", ...list.map(c =>
        tap("chat", () => go({ page: "chat", project: v.project, chat: c.id, title: c.title, count: 80 }),
          el("span", "round", sym("bubble.left.and.text.bubble.right")),
          el("span", "grow", el("b", "cut", c.title), c.last && c.last !== c.title && el("small", "cut", c.last)),
          activity(c.activity), el("time", "", italian(c.date, isToday(c.date) ? { hour: "2-digit", minute: "2-digit" } : { day: "numeric", month: "short" })))
      )))));
      if (!all.length) groups.append(state("bubble.left.and.bubble.right", "Ancora nessuna chat", ""));
      else if (!found.length) groups.append(state("", "", `Nessuna chat corrisponde a “${text}”.`));
      field.hidden = all.length <= 4 && !text;
      add.hidden = !Live.canWrite;
    };
    const field = searchField("Filtra chat", text, value => { v.filter = text = value; draw(); });
    const add = tap("new-chat", () => go({ page: "chat", project: v.project, chat: null, title: "Nuova chat", count: 80 }), sym("square.and.pencil"), "Nuova chat");
    box.append(add, field, groups);
    const take = list => { all = list; draw(); };
    return {
      view: { view: "project", project: v.project },
      async body() { take(await ask("chats", values, memory)); return box; },
      onEvent(name, data) { if (name === "chats") { known.set(address("chats", values), data.chats); take(data.chats); } },
      async resume() { take(await ask("chats", values)); },
      onAccess: draw,
    };
  },
};

// ---- Limits ----
function chart(c) {
  const w = 360, h = 190, left = 4, right = 30, top = 8, bottom = 20;
  const x = t => left + (t - c.start) / (c.end - c.start) * (w - left - right), y = n => top + (1 - Math.min(100, n) / 100) * (h - top - bottom);
  const s = svg("svg", { viewBox: `0 0 ${w} ${h}`, class: `chart r-${c.isOld ? "old" : c.state}`, role: "img", "aria-label": "Andamento della settimana" });
  const line = (points, color, dash, width = 2) => {
    const good = points.filter(p => p[1] !== null);
    if (good.length > 1) { const l = svg("polyline", { points: good.map(p => `${x(p[0])},${y(p[1])}`).join(" "), fill: "none", "stroke-width": width, ...(dash && { "stroke-dasharray": dash }) }); l.style.stroke = color; s.append(l); }
  };
  for (const n of [0, 50, 100]) {
    line([[c.start, n], [c.end, n]], "var(--line)", "", 1);
    const t = svg("text", { x: w - right + 4, y: y(n) + 3 }); t.textContent = `${n}%`; s.append(t);
  }
  line(c.even, "var(--faint)", "3 3", 1.5);
  line(c.projection, "var(--risk)", "4 3");
  line(c.usedLine, "var(--risk)", "", 2.5);
  line([[c.now, 0], [c.now, 100]], "var(--dim)", "", 1);
  for (const d of c.days) { const t = svg("text", { x: (x(d.from) + x(d.to)) / 2, y: h - 5, "text-anchor": "middle" }); t.textContent = d.label; s.append(t); }
  return s;
}
function limitsPage(l) {
  if (!l || !l.isAvailable) return state("", "", "Nessun limite di abbonamento");
  const risk = w => `r-${w.isOld ? "old" : w.state || "old"}`, read = l.windows.filter(w => w.used !== undefined);
  return el("div", "pad", l.age && el("p", "dim", `Letti ${l.age}`), ...read.map(w => el("div", `verdict ${risk(w)}`, el("b", "", w.one), el("span", "", w.two))),
    ...l.windows.map(w => {
      const long = el("div", "long");
      if (w.used !== undefined) {
        const used = el("i"), more = el("s"), even = el("u"), u = Math.min(100, w.used), end = Math.min(100, w.state === "out" ? 100 : w.projected ?? u);
        used.style.width = `${u}%`; more.style.left = `${u}%`; more.style.width = `${Math.max(0, end - u)}%`; even.style.left = `${w.even}%`;
        long.append(used, more, even);
      }
      return el("div", `ruler ${risk(w)}`, el("div", "line", el("b", "grow", w.name), el("span", "mono", w.percent || "–")), long, el("div", "dim", [w.pace, w.reset, w.bar].filter(Boolean).join(" · ") || w.words));
    }), l.chart && chart(l.chart), el("p", "dim", "I limiti riguardano tutto l'account, anche l'uso fuori da questa app."));
}

// ---- Chats ----
/// A chat, or the conversation of an agent. The first news is the whole of it, then only what changes.
function chatPage(v) {
  const isAgent = v.page === "agent", name = overview.projects[v.project].name, waiting = spinner(), box = el("div", "fill", waiting);
  let fields = null, composer = null;
  const f = conversation(v.project, { chat: v.chat, agent: isAgent ? v.item : null, onOlder: () => { v.count += 160; follow(); } });
  f.element.hidden = true;
  box.append(f.element);
  const view = () => v.chat ? { view: isAgent ? "agent" : "chat", project: v.project, chat: v.chat, count: v.count, ...(isAgent && { item: v.item }) } : { view: "none" };
  const follow = () => Live.follow(view());
  // What stays in the frame. Requests, queue and activity are outside it: only there they can be answered.
  const shown = () => ({ hasOlder: fields.hasOlder && v.count < 20000, isBusy: fields.isBusy, latestChecklist: fields.latestChecklist, isLoadingHistory: fields.isLoadingHistory,
    emptyText: fields.isLoadingHistory ? "" : "Nessun messaggio da mostrare" });
  const update = () => {
    if (composer) composer.update(fields, Live.canWrite);
    if (fields && fields.title && fields.title !== v.title) { v.title = fields.title; history.replaceState({ ...history.state, title: v.title }, ""); drawTop(); }
  };
  if (!isAgent) {
    composer = Compose.make({ act: Live.act, project: v.project, chat: v.chat, title: "Scrivi a Claude", toBottom: () => {} });
    composer.element.addEventListener("task", e => openTask(e.detail.id, e.detail.kind));
    composer.element.addEventListener("opened", e => go({ page: "chat", project: v.project, chat: e.detail.chat, title: v.title, count: 80 }, true));
    box.append(composer.element);
  }
  if (!v.chat) { waiting.replaceWith(el("div", "scroll", state("bubble.left.and.text.bubble.right", "Nuova chat", `Scrivi il primo messaggio: Claude lavorerà in ${name}.`))); update(); }
  return {
    view: view(),
    top: () => [bar(v.title || (isAgent ? "Agente" : "Chat"), name, !isAgent && v.chat && Live.canWrite && iconTap("pencil", "Rinomina", rename), refresh())],
    async body() { return box; },
    onEvent(name, data) {
      if (name === "chat.snapshot") {
        fields = data.fields;
        waiting.remove();
        f.element.hidden = false;
        f.send({ type: "snapshot", keeps: true, fields: shown(), items: data.items });
      } else if (!fields) { return; }
      else if (name === "chat.text") f.send({ type: "text", id: data.id, text: data.text });
      else if (name === "chat.items") f.send({ type: "items", set: data.set, removed: data.removed, order: data.order });
      else if (name === "chat.changed") {
        Object.assign(fields, data.fields);
        f.send({ type: "fields", fields: shown() });
      } else { return; }
      update();
    },
    onAccess: update,
    dispose() { if (composer) composer.dispose(); },
  };
  async function rename() {
    const title = await Sheet.prompt({ title: "Rinomina la chat", value: v.title, button: "Rinomina" });
    if (!title || title === v.title) return;
    const done = await act("chat.rename", { project: v.project, chat: v.chat, title });
    if (done && page && page.v === v) { v.title = done.title || title; if (fields) fields.title = v.title; history.replaceState({ ...history.state, title: v.title }, ""); drawTop(); }
  }
}

/// Text for a terminal: without colours, and with only the last state of what is written over itself.
function plain(text) {
  return text.replace(/\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Z0-9]|\x1b[=>]/g, "").replace(/\r+\n/g, "\n").replace(/[^\n]*\r/g, "");
}
/// What a command in the background writes.
function shellPage(v) {
  const most = 2000000, output = el("pre", "shell"), text = document.createTextNode(""), scroll = el("div", "scroll", output), info = el("div", "gitbar");
  const older = tap("more", readOlder, "Mostra l'inizio"), body = el("div", "fill", info, scroll);
  let raw = "", start = 0, last = null;
  output.append(text);
  scroll.prepend(older);
  older.hidden = true;
  const draw = () => {
    const atEnd = scroll.scrollHeight - scroll.scrollTop - scroll.clientHeight < 40;
    text.data = plain(raw) || (last && last.isMissing ? "L'output non è più disponibile." : last && last.outcome === "running" ? "Ancora nessun output." : "Nessun output.");
    older.hidden = !start;
    if (atEnd) scroll.scrollTop = scroll.scrollHeight;
  };
  const drawInfo = () => {
    if (!last) return;
    info.replaceChildren(el("span", "", last.outcome === "running" ? el("span", "spin") : sym("terminal"), last.status), el("span", "dim mono cut", last.command),
      ...(last.canStop && Live.canWrite ? [tap("", stop, "Interrompi")] : []));
  };
  async function readOlder() {
    older.disabled = true;
    try {
      const part = await (await request(address("shell", { project: v.project, chat: v.chat, item: v.item, before: start }))).json();
      const height = scroll.scrollHeight;
      raw = part.text + raw;
      start = part.start;
      text.data = plain(raw);
      older.hidden = !start || raw.length > most;
      scroll.scrollTop += scroll.scrollHeight - height;
    } catch (e) { Sheet.tell({ title: "Output non disponibile", text: e.message }); }
    older.disabled = false;
  }
  async function stop() {
    if (await Sheet.confirm({ title: "Interrompere il comando?", text: last.command, button: "Interrompi", isDestructive: true })) {
      await act("chat.stopTask", { project: v.project, chat: v.chat, item: v.item });
    }
  }
  return {
    view: { view: "shell", project: v.project, chat: v.chat, item: v.item },
    top: () => [bar(last ? last.title : "Comando", overview.projects[v.project].name, refresh())],
    async body() { return body; },
    onEvent(name, data) {
      if (name !== "shell.output") return;
      last = { ...last, ...data };
      if (typeof data.text === "string") {
        if (data.isAppend) raw += data.text; else { raw = data.text; start = data.start; }
        if (raw.length > most * 1.5) { start += new TextEncoder().encode(raw.slice(0, raw.length - most)).length; raw = raw.slice(-most); }
        draw();
      }
      drawInfo();
      drawTop();
    },
    onAccess: drawInfo,
  };
}

// Each page is as a tab, plus `top` with what stays above. A `body` of class "fill" has its own scrolling.
const pages = {
  project(v, memory) { return { top: () => projectHead(v), ...tabs[v.tab](v, memory) }; },
  limits() {
    const box = el("div"), draw = () => { box.replaceChildren(limitsPage(overview.limits)); return box; };
    return { top: () => [bar("Limiti di Claude", "", refresh())], async body() { return draw(); }, onEvent(name) { if (name === "overview") draw(); } };
  },
  chat: chatPage, agent: chatPage, shell: shellPage,
};

const topBox = el("div", "top");
function drawTop() { if (page && page.top) topBox.replaceChildren(...page.top().filter(Boolean)); }

async function show(v, memory = false) {
  const mine = ++turn;
  if (page && page.dispose) page.dispose();
  [view, page, frame] = [v, null, null];
  document.body.dataset.page = v.page;
  drawSide();
  if (v.page === "home" || !pages[v.page] || (v.project && !overview.projects[v.project])) {
    if (v.page !== "home") { view = { page: "home" }; document.body.dataset.page = "home"; }
    detail.replaceChildren(links[1], state("sidebar.left", "Nessun progetto selezionato", "Scegli un progetto per vedere le sue chat."));
    Live.follow({ view: "none" });
    return;
  }
  const made = pages[v.page](v, memory);
  page = Object.assign(made, { v, dispose: made.dispose || (() => {}), element: el("div", "scroll", spinner()) });
  drawTop();
  detail.replaceChildren(topBox, links[1], page.element);
  Live.follow(page.view || { view: "none" });
  drawLink();
  let content;
  try { content = await page.body(); } catch (e) { content = state("exclamationmark.triangle", "", e.message); }
  if (mine !== turn || page !== made) return; // another page was opened meanwhile
  if (content.classList.contains("fill")) { made.element.replaceWith(content); made.element = content; }
  else { made.element.replaceChildren(content); made.element.scrollTop = memory ? v.scroll || 0 : 0; }
}

function go(v, replaces = false) {
  if (replaces) history.replaceState(v, "");
  else {
    const box = detail.querySelector(".scroll"), { ...left } = view;
    history.replaceState({ ...left, scroll: box ? box.scrollTop : 0 }, "");
    history.pushState(v, "");
  }
  show(v);
}
addEventListener("popstate", e => { if (overview) show(e.state || { page: "home" }, true); });

async function start() {
  const code = app ? "" : location.hash.slice(1);
  if (code) {
    history.replaceState(null, "", "/");
    const answer = await fetch("/api/pair", { method: "POST", headers: { Authorization: `Bearer ${code}` } }).catch(() => null);
    if (answer && answer.ok) {
      keep((await answer.json()).key);
      tip = "Telefono collegato. Per avere l'icona, tocca Condividi e poi “Aggiungi alla schermata Home”.";
    } else if (!key) {
      side.replaceChildren(state("qrcode", "Codice scaduto o già usato", "Sul Mac premi “Collega un telefono” e inquadra il nuovo codice."));
      return;
    }
  }
  if (key) keep(key);
  side.replaceChildren(spinner());
  if (await loadSide()) show(history.state && history.state.page ? history.state : view);
}
/// The app found the Mac again, maybe at another address.
if (app) app.found = () => overview ? reload() : start();
// The other scripts add their pages first.
addEventListener("DOMContentLoaded", () => {
  Live.start({ key: () => key, onEvent: receive, onState: linkChanged, onUnlinked: app && (() => tell({ type: "unlinked" })), patience: app ? 90000 : 30000 });
  start();
});
