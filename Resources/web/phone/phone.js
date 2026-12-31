"use strict";
// ---- Access. The key stays in the address too: an icon on the Home Screen has a storage of its own and only keeps the address. ----
let key = new URLSearchParams(location.search).get("k") || localStorage.getItem("key") || "";
function keep(k) {
  key = k;
  localStorage.setItem("key", k);
  history.replaceState(history.state, "", `/?k=${k}`);
}

const side = document.getElementById("side"), detail = document.getElementById("detail");
const dark = matchMedia("(prefers-color-scheme: dark)");
const known = new Map(); // answers already received, shown at once when going back
let view = { page: "home" }, turn = 0, overview = null, filter = "", tip = "";
let collapsed = new Set(JSON.parse(localStorage.getItem("collapsed") || "[]"));

async function request(path, options = {}) {
  let answer;
  try {
    answer = await fetch(path, { ...options, headers: { Authorization: `Bearer ${key}` } });
  } catch { throw new Error("Il Mac non risponde. Controlla che ClaudeCollection sia aperta e che tu sia sulla rete di casa o con WireGuard attivo."); }
  if (answer.status === 401) throw new Error("Questo telefono non è collegato. Sul Mac premi il pulsante QR, poi “Collega un telefono”, e inquadra il codice.");
  if (!answer.ok) throw new Error("Contenuto non trovato. Torna indietro e aggiorna.");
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
async function picture(project, path) {
  return URL.createObjectURL(await (await request(address("picture", { project, path }))).blob());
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
      el("div", "bar", el("span", "grow cut", "\u00a0ClaudeCollection"), iconTap("arrow.clockwise", "Aggiorna", () => loadSide())),
      limitsPanel(overview.limits), searchField("Cerca", filter, v => { filter = v; drawList(list); }), list);
    drawList(list);
    list.scrollTop = top;
  } else if (old) { drawList(old); }
}

async function loadSide() {
  try {
    overview = await ask("overview");
    if (/^#[0-9a-f]{6}$/.test(overview.accent)) document.documentElement.style.setProperty("--accent", overview.accent);
    drawSide();
    return true;
  } catch (e) {
    side.replaceChildren(state("exclamationmark.triangle", "", e.message, tap("more", () => start(), "Riprova")));
    return false;
  }
}

// ---- Conversation page, the same of the Windows edition, in a frame ----
let frame = null; // { element, project, ready, waiting, onOlder }
function conversation(project, onOlder) {
  const f = { element: el("iframe"), project, isReady: false, waiting: [], onOlder };
  f.element.title = "Contenuto";
  f.element.src = "/conversation.html";
  f.send = message => f.isReady ? f.element.contentWindow.phoneReceive(message) : f.waiting.push(message);
  frame = f;
  return f;
}
const theme = () => ({ type: "theme", dark: dark.matches, accent: overview ? overview.accent : "" });
dark.addEventListener("change", () => frame && frame.send(theme()));

/// The path of a file of the project as the page of the files wants it; null if it is elsewhere.
function inside(project, path) {
  const root = overview.projects[project].path + "/";
  if (path.startsWith(root)) return path.slice(root.length);
  return path.startsWith("/") || /^[a-z]+:/i.test(path) ? null : path.replace(/^\.\//, "");
}
function copy(text) { // the clipboard API needs an encrypted address
  const area = el("textarea");
  area.value = text;
  area.style.cssText = "position:fixed;opacity:0";
  document.body.append(area);
  area.select();
  document.execCommand("copy");
  area.remove();
}
window.phoneHost = {
  picture: path => frame ? picture(frame.project, path) : Promise.reject(new Error()),
  async receive(source, m) {
    const f = frame;
    if (!f || source !== f.element.contentWindow) return;
    switch (m.type) {
      case "ready":
        f.isReady = true;
        f.send(theme());
        f.waiting.splice(0).forEach(f.send);
        break;
      case "tokens": {
        let tokens = [];
        try { tokens = await (await request("/api/tokens", { method: "POST", body: JSON.stringify({ text: m.text, language: m.language, path: m.path }) })).json(); } catch { /* stays without colours */ }
        f.send({ type: "tokens", key: m.key, tokens });
        break;
      }
      case "loadOlder": if (f.onOlder) f.onOlder(); break;
      case "copy": copy(m.text); break;
      case "link":
        if (/^https?:/i.test(m.url)) window.open(m.url, "_blank", "noopener,noreferrer");
        else openFile(f.project, decodeURIComponent(m.url.split("#")[0]));
        break;
      case "file": openFile(f.project, m.path); break;
      case "background": if (m.kind === "agent" && view.page === "chat") go({ page: "agent", project: view.project, chat: view.chat, agent: m.id, title: "Agente", count: 80 }); break;
      case "localPicture": f.send({ type: "localPicture", url: m.url, path: inside(f.project, decodeURIComponent(m.url)) }); break;
      case "remotePicture": f.send({ type: "remotePicture", url: m.url }); break;
      case "draw": f.send({ type: "drawing", key: m.key, svg: null }); break;
      case "preview": f.send({ type: "previewReady", key: m.key, refused: true }); break;
    }
  },
};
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
const refresh = () => iconTap("arrow.clockwise", "Aggiorna", () => show(view));
const lastPart = path => path.split("/").pop();

function projectHead(v) {
  const p = overview.projects[v.project];
  const count = p.chats ? plural(p.chats, "chat", "chat") : "Nessuna chat";
  const meta = [p.isContainer && plural(p.inside, "progetto", "progetti"), count, p.date && `ultima attività ${ago(p.date)}`].filter(Boolean).join(" · ");
  const path = el("div", "path mono", p.path);
  path.hidden = true;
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
    el("div", "bar", bar("").firstChild, el("span", "grow"), iconTap("info.circle", "Mostra percorso", () => { path.hidden = !path.hidden; }), refresh()),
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

const tabs = {
  async chats(v, box, memory) {
    const all = await ask("chats", { project: v.project }, memory);
    if (!all.length) return state("bubble.left.and.bubble.right", "Ancora nessuna chat", "");
    const groups = el("div"), isToday = ms => chatGroup(ms) === "Oggi";
    const draw = text => {
      const t = text.trim().toLowerCase(), found = all.filter(c => `${c.title}\n${c.last}`.toLowerCase().includes(t)), byGroup = new Map();
      for (const c of found) { const g = chatGroup(c.date); byGroup.set(g, [...(byGroup.get(g) || []), c]); }
      groups.replaceChildren(...[...byGroup].map(([name, list]) => el("section", "group", el("h2", "", name), el("div", "card", ...list.map(c =>
        tap("chat", () => go({ page: "chat", project: v.project, chat: c.id, title: c.title, count: 80 }),
          el("span", "round", sym("bubble.left.and.text.bubble.right")),
          el("span", "grow", el("b", "cut", c.title), c.last && c.last !== c.title && el("small", "cut", c.last)),
          activity(c.activity), el("time", "", italian(c.date, isToday(c.date) ? { hour: "2-digit", minute: "2-digit" } : { day: "numeric", month: "short" })))
      )))));
      if (!found.length) groups.append(state("", "", `Nessuna chat corrisponde a “${text}”.`));
    };
    draw("");
    return el("div", "", all.length > 4 && searchField("Filtra chat", "", draw), groups);
  },

  async files(v, box, memory) {
    v.open = v.open || [];
    const list = el("div"), results = el("div");
    results.hidden = true;
    const fileRow = (f, depth, toggle, isOpen) => {
      const icon = el("img");
      icon.alt = "";
      const ext = /\.([A-Za-z0-9]{1,12})$/.exec(f.name);
      icon.src = `/filetype/${f.isDirectory ? "folder" : ext ? ext[1].toLowerCase() : "data"}.png`;
      const row = tap("file", toggle || (() => go({ page: "file", project: v.project, path: f.path })),
        el("span", `arrow${isOpen ? " open" : ""}`, f.isDirectory && toggle && sym("chevron.right")), icon,
        el("span", "grow", el("span", "cut", f.name), el("small", "cut", [depth === null && f.path.includes("/") && f.path.slice(0, -f.name.length - 1), f.date && dateTime(f.date), !f.isDirectory && size(f.size)].filter(Boolean).join(" · "))));
      if (depth) row.style.paddingLeft = `${8 + depth * 18}px`;
      if (f.isDirectory) row.setAttribute("aria-expanded", Boolean(isOpen));
      return row;
    };
    const rows = async (path, depth) => {
      const parts = [];
      for (const f of await ask("files", { project: v.project, path }, memory || depth > 0)) {
        const isOpen = v.open.includes(f.path);
        parts.push(fileRow(f, depth, f.isDirectory ? async () => {
          v.open = isOpen ? v.open.filter(p => p !== f.path) : [...v.open, f.path];
          try { list.replaceChildren(...await rows("", 0)); } catch (e) { list.replaceChildren(state("", "", e.message)); }
        } : null, isOpen));
        if (isOpen) parts.push(...await rows(f.path, depth + 1).catch(() => []));
      }
      return parts;
    };
    const first = await rows("", 0);
    list.replaceChildren(...first);
    let wait = 0, asked = 0;
    const field = searchField("Cerca file nel progetto", "", text => {
      clearTimeout(wait);
      const mine = ++asked;
      list.hidden = Boolean(text.trim());
      results.hidden = !list.hidden;
      if (!text.trim()) return;
      wait = setTimeout(async () => {
        try {
          const found = await ask("search", { project: v.project, text });
          if (mine === asked) results.replaceChildren(...(found.length ? found.map(f => f.isDirectory
            ? fileRow(f, null, () => { const names = f.path.split("/"); v.open = [...new Set([...v.open, ...names.map((_, i) => names.slice(0, i + 1).join("/"))])]; show(v); })
            : fileRow(f, null)) : [state("magnifyingglass", "Nessun risultato", `Nessun file corrisponde a “${text}”.`)]));
        } catch (e) { results.replaceChildren(state("", "", e.message)); }
      }, 300);
    });
    return el("div", "", field, first.length ? list : state("folder", "Cartella vuota", ""), results);
  },

  async git(v, box, memory) {
    v.rows = v.rows || 200;
    const g = await ask("git", { project: v.project, all: v.onlyCurrent ? "0" : "1", rows: v.rows }, memory), f = g.fields;
    if (f.phase !== "ready") {
      return state("arrow.triangle.branch", f.error && f.error.isNoRepository ? "Nessun repository Git" : "Git non disponibile", f.error ? f.error.text : "Git non ha risposto in tempo.");
    }
    const info = el("div", "gitbar");
    if (f.head) info.append(el("span", "", sym("arrow.triangle.branch"), el("b", "", f.head.name || `Detached HEAD su ${f.head.commit.slice(0, 7)}`)));
    if (f.upstream) {
      const { ahead, behind } = f.upstream;
      if (ahead === null || behind === null) info.append(el("span", "dim", "Branch remoto assente"));
      else if (!ahead && !behind) info.append(el("span", "dim", "Up to date"));
      if (ahead) info.append(el("span", "", sym("arrow.up"), `${ahead} da inviare`));
      if (behind) info.append(el("span", "", sym("arrow.down"), `${behind} da ricevere`));
    }
    if (f.operation) info.append(el("span", "warn", sym("exclamationmark.triangle"), `${f.operation} in corso`));
    if (f.isInside && f.repository) info.append(el("span", "dim", sym("folder"), f.repository.name));
    info.append(tap("", () => { v.onlyCurrent = !v.onlyCurrent; show(v); }, v.onlyCurrent ? "Solo branch corrente" : "Tutti i branch"));
    const list = g.rows.map(r => commitRow(r, r.id === (f.head && f.head.commit), f.fileCount, () =>
      go(r.id === "uncommitted" ? { page: "changes", project: v.project } : { page: "commit", project: v.project, commit: r.id, title: r.subject })));
    if (f.history.problem) list.push(state("exclamationmark.triangle", "Cronologia non disponibile", f.history.problem));
    else if (!list.length) list.push(state("clock", "Nessun commit", "In questo repository non ci sono ancora commit."));
    else if (g.rows.length === v.rows) list.push(tap("more", () => { v.rows += 500; show(v); }, "Mostra altri commit"));
    return el("div", "", info, ...list);
  },
};

// ---- Git ----
const lanes = ["#0a84ff", "#ff9f0a", "#30b350", "#bf5af2", "#ff375f", "#40a9b8", "#ac8e68", "#5e5ce6"];
function graph(r, isCurrent, isHollow) {
  const most = 8, step = 12, h = 48, x = c => Math.min(c, most - 1) * step + step / 2 + 3;
  const width = Math.min(r.width, most) * step + 6, s = svg("svg", { width, height: h, viewBox: `0 0 ${width} ${h}`, "aria-hidden": "true" });
  const lines = (list, top, bottom) => {
    for (let i = 0; i < list.length; i += 3) {
      const a = x(list[i]), b = x(list[i + 1]), m = (top + bottom) / 2;
      s.append(svg("path", { d: `M${a} ${top}C${a} ${m} ${b} ${m} ${b} ${bottom}`, fill: "none", stroke: lanes[list[i + 2] % 8], "stroke-width": 2, opacity: Math.max(list[i], list[i + 1]) >= most ? 0.3 : 1 }));
    }
  };
  lines(r.incoming, 0, h / 2);
  lines(r.outgoing, h / 2, h);
  const dot = svg("circle", { cx: x(r.lane), cy: h / 2, r: isCurrent ? 5.5 : 4, "stroke-width": 2 });
  dot.style.fill = isHollow ? "var(--window)" : lanes[r.color % 8];
  dot.style.stroke = isHollow ? lanes[r.color % 8] : isCurrent ? "var(--text)" : "none";
  s.append(dot);
  return s;
}
function commitRow(r, isCurrent, count, open) {
  if (r.id === "uncommitted") {
    return tap("commit", open, graph(r, false, true), el("span", "grow", el("span", "dim", "Uncommitted changes"), el("small", "", plural(count, "file modificato", "file modificati"))));
  }
  const refs = r.refs.slice(0, 2).map(f => el("span", `ref${f.isCurrent ? " on" : ""}`, sym(f.kind === "branch" ? "arrow.triangle.branch" : f.kind === "tag" ? "tag" : "cloud"), el("span", "cut", f.name)));
  if (r.refs.length > 2) refs.push(el("small", "dim", `+${r.refs.length - 2}`));
  return tap("commit", open, graph(r, isCurrent), el("span", "grow", el("span", "top", ...refs, el("span", `cut${isCurrent ? " now" : ""}`, r.subject || "Senza messaggio")),
    el("small", "", el("span", "cut", r.author), el("span", "cut", dateTime(r.date)), el("span", "mono", r.id.slice(0, 7)))));
}
const kinds = { added: ["plus.square", "plus", "Nuovo"], modified: ["pencil", "dim", "Modificato"], deleted: ["minus.square", "minus", "Eliminato"], renamed: ["arrow.right.square", "dim", "Rinominato"],
  conflicted: ["exclamationmark.triangle", "warn", "In conflitto"], permissions: ["lock.square", "dim", "Solo permessi cambiati"], submodule: ["shippingbox", "dim", "Submodule"], nestedRepository: ["shippingbox", "dim", "Altro repository"] };
function changeRow(f, open) {
  const [symbol, color, name] = kinds[f.kind], icon = sym(symbol, color), place = f.oldPath ? `da ${f.oldPath}` : f.folder;
  icon.removeAttribute("aria-hidden");
  icon.setAttribute("role", "img");
  icon.setAttribute("aria-label", name);
  const count = f.isBinary ? el("span", "count dim", "Binario") : (f.added || f.removed) ? el("span", "count", el("span", "plus", `+${f.added}`), " ", el("span", "minus", `−${f.removed}`)) : null;
  return tap("change", open, icon, el("span", "grow", el("span", "cut", f.name), place && el("small", "cut", place)), count);
}
function diffFrame(v, content) {
  if (!content || content.kind === "message" || !content.diff) return state("doc", "", content && content.text || "Nessuna differenza da mostrare.");
  const f = conversation(v.project);
  f.send({ type: "snapshot", fromTop: true, fields: { emptyText: "" }, items: [{ ...content.diff, id: "diff", kind: "diff" }] });
  return f.element;
}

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

async function codeView(v, text) {
  const box = el("div", "code"), rows = text.split("\n");
  if (rows.length > 5000) rows.length = 5000;
  const spans = rows.map((line, i) => { const s = el("span", "", line); box.append(el("div", "", el("i", "", String(i + 1)), s)); return s; });
  if (text.length <= 100000) {
    request("/api/tokens", { method: "POST", body: JSON.stringify({ text, path: v.path }) }).then(a => a.json()).then(tokens => {
      let start = 0, t = 0;
      rows.forEach((line, i) => {
        const end = start + line.length, parts = [];
        let at = start;
        while (t < tokens.length && tokens[t][0] + tokens[t][1] <= start) t++;
        for (let k = t; k < tokens.length && tokens[k][0] < end; k++) {
          const from = Math.max(at, tokens[k][0]), to = Math.min(end, tokens[k][0] + tokens[k][1]);
          if (to <= from) continue;
          parts.push(text.slice(at, from), el("span", `tk-${tokens[k][2]}`, text.slice(from, to)));
          at = to;
        }
        if (parts.length) spans[i].replaceChildren(...parts, text.slice(at, end));
        start = end + 1;
      });
    }).catch(() => {});
  }
  return el("div", "", box, rows.length === 5000 && state("", "", "Il file continua sul Mac."));
}

// Each page gives what stays on top and what is below; `isFrame` has its own scrolling.
const pages = {
  async project(v, memory) { return { top: projectHead(v), body: async () => tabs[v.tab](v, null, memory) }; },
  async limits() { return { top: [bar("Limiti di Claude", "", refresh())], body: async () => { await loadSide(); return limitsPage(overview.limits); } }; },
  async chat(v) {
    const name = overview.projects[v.project].name;
    return { top: [bar(v.title, name, refresh())], body: async () => {
      let shown = new Map(), stamp = "";
      const values = () => ({ project: v.project, chat: v.chat, count: v.count, ...(v.agent && { agent: v.agent }), ...(stamp && { stamp }) });
      const fields = p => ({ hasOlder: p.hasOlder, isBusy: p.isBusy, latestChecklist: p.latestChecklist, emptyText: "Nessun messaggio da mostrare" });
      const read = async () => (await request(address("messages", values()))).json();
      const first = await read();
      stamp = first.stamp;
      shown = new Map(first.items.map(i => [i.id, JSON.stringify(i)]));
      const update = async () => {
        const p = await read();
        if (p.isSame || frame !== f) return;
        stamp = p.stamp;
        const next = new Map(p.items.map(i => [i.id, JSON.stringify(i)]));
        f.send({ type: "fields", fields: fields(p) });
        f.send({ type: "items", set: p.items.filter(i => shown.get(i.id) !== next.get(i.id)), removed: [...shown.keys()].filter(id => !next.has(id)), order: [...next.keys()] });
        shown = next;
      };
      const f = conversation(v.project, () => { v.count += 160; update().catch(() => {}); });
      f.update = update;
      f.send({ type: "snapshot", fields: fields(first), items: first.items });
      return f.element;
    } };
  },
  agent(v) { return pages.chat(v); },
  async file(v) {
    return { top: [bar(lastPart(v.path), v.path.includes("/") ? v.path.slice(0, v.path.lastIndexOf("/")) : overview.projects[v.project].name, refresh())], body: async () => {
      const c = await ask("file", { project: v.project, path: v.path });
      if (c.kind === "picture") { const i = el("img", "picture"); i.alt = lastPart(v.path); i.src = await picture(v.project, v.path); return i; }
      if (c.kind === "none") return state("doc", "", c.text);
      if (/\.(md|markdown)$/i.test(v.path)) {
        const f = conversation(v.project);
        f.send({ type: "snapshot", fromTop: true, fields: { emptyText: "Il file è vuoto", isBusy: true }, items: c.text.trim() ? [{ id: "file", kind: "assistant", text: c.text }] : [] });
        return f.element;
      }
      return c.text ? codeView(v, c.text) : state("doc", "", "Il file è vuoto.");
    } };
  },
  async changes(v, memory) {
    return { top: [bar("Uncommitted changes", overview.projects[v.project].name, refresh())], body: async () => {
      const f = (await ask("git", { project: v.project, all: "0", rows: 1 }, memory)).fields, names = { conflicted: "Conflitti", staged: "Staged", unstaged: "Unstaged" }, parts = [];
      const groups = [...new Set((f.changes || []).map(c => c.group))];
      for (const g of groups) {
        const files = f.changes.filter(c => c.group === g);
        parts.push(el("div", "section", `${names[g] || g} (${files.length})`), ...files.map(c => changeRow(c, () => go({ page: "diff", project: v.project, change: c.id, path: c.path }))));
      }
      return parts.length ? el("div", "", ...parts) : state("checkmark.circle", "", "Nessuna modifica da mostrare.");
    } };
  },
  async commit(v, memory) {
    return { top: [bar(v.title || "Senza messaggio", v.commit.slice(0, 7), refresh())], body: async () => {
      const f = (await ask("git", { project: v.project, commit: v.commit }, memory)).fields, c = f.commit;
      if (!c) return state("exclamationmark.triangle", "Commit non leggibile", f.commitProblem || "");
      return el("div", "", el("div", "about", el("p", "", c.message || "Senza messaggio"),
        c.isMerge && el("p", "dim", `Merge commit: il diff è rispetto al primo parent (${c.parents[0].slice(0, 7)}).`),
        el("p", "dim", `${c.author} <${c.email}>, ${dateTime(c.date)}`), el("p", "dim mono", c.id)),
      el("div", "section", c.files.length ? `File cambiati (${c.files.length})` : "Nessun file cambiato"),
      ...c.files.map(x => changeRow(x, () => go({ page: "diff", project: v.project, commit: v.commit, file: x.id, path: x.path }))));
    } };
  },
  async diff(v) {
    return { top: [bar(lastPart(v.path), v.path, refresh())], body: async () => {
      const f = (await ask("git", { project: v.project, ...(v.commit ? { commit: v.commit, file: v.file } : { change: v.change }) })).fields;
      return diffFrame(v, v.commit ? f.fileContent : f.changeContent);
    } };
  },
};

async function show(v, memory = false) {
  const mine = ++turn;
  view = v;
  frame = null;
  document.body.dataset.page = v.page;
  drawSide();
  if (v.page === "home" || (v.project && !overview.projects[v.project])) {
    if (v.page !== "home") { view = { page: "home" }; document.body.dataset.page = "home"; }
    detail.replaceChildren(state("sidebar.left", "Nessun progetto selezionato", "Scegli un progetto per vedere le sue chat."));
    return;
  }
  const { top, body } = await pages[v.page](v, memory);
  const waiting = el("div", "scroll", spinner());
  detail.replaceChildren(...top, waiting);
  let content;
  try { content = await body(); } catch (e) { content = state("exclamationmark.triangle", "", e.message); }
  if (mine !== turn) return; // another page was opened meanwhile
  if (content.tagName === "IFRAME") waiting.replaceWith(content);
  else { waiting.replaceChildren(content); waiting.scrollTop = memory ? v.scroll || 0 : 0; }
}

function go(v, replaces = false) {
  if (replaces) history.replaceState(v, "");
  else {
    const box = detail.querySelector(".scroll");
    history.replaceState({ ...view, scroll: box ? box.scrollTop : 0 }, "");
    history.pushState(v, "");
  }
  show(v);
}
addEventListener("popstate", e => { if (overview) show(e.state || { page: "home" }, true); });

// An open chat follows what happens on the Mac.
let isUpdating = false;
setInterval(async () => {
  if (document.hidden || isUpdating || !frame || !frame.update) return;
  isUpdating = true;
  try { await frame.update(); } catch { /* the next time, or with Aggiorna */ }
  isUpdating = false;
}, 4000);
document.addEventListener("visibilitychange", () => { if (!document.hidden && overview && view.page === "home") loadSide(); });

async function start() {
  const code = location.hash.slice(1);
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
start();
