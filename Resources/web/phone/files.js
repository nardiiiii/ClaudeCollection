"use strict";
// The File tab of a project and the page of a file: both follow the disk, and act on it when the Mac allows.
(function () {
  const parentOf = path => (path.includes("/") ? path.slice(0, path.lastIndexOf("/")) : "");
  const newItems = () => [
    { label: "Nuovo file", symbol: "doc.badge.plus", value: "file" },
    { label: "Nuova cartella", symbol: "folder.badge.plus", value: "folder" },
  ];

  // Names a new file or folder in `folder` ("" is the project), then tells `after` what was done.
  async function create(project, folder, isFolder, after) {
    const name = await Sheet.prompt({ title: isFolder ? "Nuova cartella" : "Nuovo file", placeholder: "Nome", button: "Crea" });
    if (!name) return;
    const result = await act("file.create", { project, folder, name, isFolder });
    if (result) after("create", result, [folder]);
  }

  // Walks the folders with menus until the user picks where `f` goes; null if cancelled.
  async function chooseFolder(project, f) {
    let here = parentOf(f.path);
    for (;;) {
      let subfolders;
      try { subfolders = (await ask("files", { project, path: here })).filter(x => x.isDirectory && x.path !== f.path); }
      catch (e) { await Sheet.tell({ title: "Cartelle non disponibili", text: e.message }); return null; }
      const items = [{ label: "Sposta qui", symbol: "checkmark", value: { here: true }, isDisabled: here === parentOf(f.path) }];
      if (here) items.push({ label: "Cartella superiore", symbol: "arrow.up", value: { up: true } });
      for (const sub of subfolders) items.push({ label: sub.name, symbol: "folder", value: { path: sub.path } });
      const choice = await Sheet.menu({ title: here ? lastPart(here) : overview.projects[project].name, items });
      if (!choice) return null;
      if (choice.here) return here;
      here = choice.up ? parentOf(here) : choice.path;
    }
  }

  // The actions of a file or folder. `after(kind, result, folders)` runs when one of them is done.
  async function fileMenu(project, f, after) {
    const items = f.isDirectory ? newItems() : [];
    items.push(
      { label: "Rinomina…", symbol: "pencil", value: "rename" },
      { label: "Duplica", symbol: "plus.square.on.square", value: "duplicate" },
      { label: "Sposta…", symbol: "folder", value: "move" },
      { label: "Sposta nel Cestino", symbol: "trash", value: "trash", isDestructive: true });
    const choice = await Sheet.menu({ title: f.name, items });
    const folder = parentOf(f.path);
    if (choice === "file" || choice === "folder") return create(project, f.path, choice === "folder", after);
    if (choice === "rename") {
      const name = await Sheet.prompt({ title: "Rinomina", value: f.name, selectsName: !f.isDirectory, button: "Rinomina" });
      if (!name || name === f.name) return;
      const result = await act("file.rename", { project, path: f.path, name, version: f.version });
      if (result) after("rename", result, [folder]);
    } else if (choice === "duplicate") {
      const result = await act("file.duplicate", { project, path: f.path });
      if (result) after("duplicate", result, [folder]);
    } else if (choice === "move") {
      const to = await chooseFolder(project, f);
      if (to === null) return;
      const result = await act("file.move", { project, path: f.path, folder: to, version: f.version });
      if (result) after("move", result, [folder, to]);
    } else if (choice === "trash") {
      const yes = await Sheet.confirm({
        title: `Spostare “${f.name}” nel Cestino?`,
        text: `Potrai recuperarlo dal Cestino del Mac.${f.isDirectory ? " La cartella verrà spostata con tutto quello che contiene." : ""}`,
        button: "Sposta nel Cestino",
        isDestructive: true,
      });
      if (!yes) return;
      const result = await act("file.trash", { project, path: f.path, version: f.version, confirmed: true });
      if (result) after("trash", result, [folder]);
    }
  }

  tabs.files = (v, memory) => {
    v.open = v.open || [];
    v.search = v.search || "";
    const project = v.project;
    const loaded = new Map(); // folder path -> its entries, read once and then kept up to date by the news
    let useMemory = memory, dead = false, painting = 0, wait = 0, asked = 0, found = [];
    let pending = null, draining = null;

    const root = el("div");
    const list = el("div"), results = el("div");
    const newRow = el("div", "", tap("new-chat", () => newMenu(), sym("plus"), "Nuovo"));
    const field = searchField("Cerca file nel progetto", v.search, text => search(text));
    const input = field.querySelector("input");
    newRow.hidden = !Live.canWrite;
    list.hidden = Boolean(v.search.trim());
    results.hidden = !list.hidden;
    root.append(field, newRow, list, results);

    const listing = path => ask("files", { project, path }, useMemory);
    async function entriesOf(path) {
      if (!loaded.has(path)) loaded.set(path, await listing(path));
      return loaded.get(path);
    }
    // A folder that no longer exists goes, with what was inside it.
    function forget(path) {
      for (const p of [...loaded.keys()]) if (p === path || p.startsWith(`${path}/`)) loaded.delete(p);
      v.open = v.open.filter(p => p !== path && !p.startsWith(`${path}/`));
    }
    // An open folder whose parent no longer lists it is gone too.
    function prune() {
      for (const p of [...v.open]) {
        const parent = loaded.get(parentOf(p));
        if (parent && !parent.some(f => f.path === p)) forget(p);
      }
    }

    // A row of the list, with its action button; depth null is a result of the search.
    function line(f, depth, toggle, isOpen) {
      const icon = el("img");
      icon.alt = "";
      const ext = /\.([A-Za-z0-9]{1,12})$/.exec(f.name);
      icon.src = `/filetype/${f.isDirectory ? "folder" : ext ? ext[1].toLowerCase() : "data"}.png`;
      const row = tap("file", toggle || (() => go({ page: "file", project, path: f.path })),
        el("span", `arrow${isOpen ? " open" : ""}`, f.isDirectory && toggle && sym("chevron.right")), icon,
        el("span", "grow", el("span", "cut", f.name), el("small", "cut", [depth === null && f.path.includes("/") && f.path.slice(0, -f.name.length - 1), f.date && dateTime(f.date), !f.isDirectory && size(f.size)].filter(Boolean).join(" · "))));
      if (depth) row.style.paddingLeft = `${8 + depth * 18}px`;
      if (f.isDirectory) row.setAttribute("aria-expanded", Boolean(isOpen));
      const wrap = el("div", "file-line", row);
      if (Live.canWrite) wrap.append(iconTap("ellipsis", `Azioni per ${f.name}`, () => fileMenu(project, f, afterAction)));
      return wrap;
    }
    async function rowsOf(path, depth) {
      const parts = [];
      for (const f of await entriesOf(path)) {
        const isOpen = f.isDirectory && v.open.includes(f.path);
        parts.push(line(f, depth, f.isDirectory ? () => toggle(f) : null, isOpen));
        if (isOpen) parts.push(...await rowsOf(f.path, depth + 1).catch(e => { if (e.status === 404) forget(f.path); return []; }));
      }
      return parts;
    }
    async function paint() {
      const mine = ++painting, scroller = list.closest(".scroll"), top = scroller ? scroller.scrollTop : 0;
      let rows;
      try { rows = await rowsOf("", 0); }
      catch (e) { if (mine === painting && !dead) list.replaceChildren(state("", "", e.message)); return; }
      if (mine !== painting || dead) return;
      list.replaceChildren(...(rows.length ? rows : [state("folder", "Cartella vuota", "")]));
      if (scroller) scroller.scrollTop = top;
    }
    async function toggle(f) {
      v.open = v.open.includes(f.path) ? v.open.filter(p => p !== f.path) : [...v.open, f.path];
      await paint();
    }
    // Opens the folders above a result of the search, and the folder itself, then shows the tree again.
    function reveal(path) {
      const names = path.split("/");
      v.open = [...new Set([...v.open, ...names.map((_, i) => names.slice(0, i + 1).join("/"))])];
      input.value = "";
      search("");
      paint();
    }

    // ---- Search: 300 ms after the last letter; an answer that is no longer wanted is ignored ----
    function search(text) {
      clearTimeout(wait);
      v.search = text;
      asked++;
      list.hidden = Boolean(text.trim());
      results.hidden = !list.hidden;
      if (text.trim()) wait = setTimeout(findNow, 300);
    }
    async function findNow() {
      const mine = ++asked, text = v.search;
      if (!text.trim()) return;
      try {
        const answer = await ask("search", { project, text });
        if (mine !== asked || dead) return;
        found = answer;
        showFound();
      } catch (e) { if (mine === asked && !dead) results.replaceChildren(state("", "", e.message)); }
    }
    function showFound() {
      if (!v.search.trim()) return;
      results.replaceChildren(...(found.length
        ? found.map(f => line(f, null, f.isDirectory ? () => reveal(f.path) : null, false))
        : [state("magnifyingglass", "Nessun risultato", `Nessun file corrisponde a “${v.search}”.`)]));
    }

    // ---- News from the Mac: one refresh at a time; what arrives meanwhile is merged and done after ----
    function changed(news) {
      const before = pending || { all: false, names: false, folders: [] };
      pending = {
        all: before.all || Boolean(news.all),
        names: before.names || Boolean(news.names),
        folders: [...new Set([...before.folders, ...(news.folders || [])])],
      };
      if (!draining) draining = drain();
      return draining;
    }
    async function drain() {
      while (pending) {
        const news = pending;
        pending = null;
        await applyNews(news).catch(() => {});
      }
      draining = null;
    }
    async function applyNews(news) {
      const targets = news.all ? [...loaded.keys()] : news.folders.filter(p => loaded.has(p));
      for (const p of targets) {
        if (dead) return;
        try { loaded.set(p, await listing(p)); }
        catch (e) { if (e.status === 404) forget(p); }
      }
      if (dead) return;
      prune();
      await paint();
      if ((news.names || news.all) && v.search.trim()) await findNow();
    }
    const afterAction = (kind, result, folders) => changed({ all: false, folders, names: true });

    async function newMenu() {
      const choice = await Sheet.menu({ title: overview.projects[project].name, items: newItems() });
      if (choice) create(project, "", choice === "folder", afterAction);
    }

    return {
      view: { view: "files", project },
      async body() {
        await paint();
        useMemory = false;
        return root;
      },
      onEvent(name, data) { if (name === "files.changed") changed(data); },
      resume() { return changed({ all: true, names: true, folders: [] }); },
      onAccess() { newRow.hidden = !Live.canWrite; paint(); showFound(); },
      dispose() { dead = true; clearTimeout(wait); },
    };
  };

  pages.file = v => {
    const name = lastPart(v.path), item = { name, path: v.path, isDirectory: false, version: null };
    const notice = el("div", "link", sym("exclamationmark.triangle"), el("span", "", "Il file è stato eliminato o spostato. Qui vedi l'ultima versione letta."));
    notice.hidden = true;
    const toStart = tap("more", () => guard(() => readParts(1)), "Torna all'inizio");
    const toEnd = tap("more", () => guard(() => goEnd()), "Vai alla fine");
    const head = el("div", "", notice, toStart, toEnd);
    const codeBox = el("div");
    const sentinel = el("div");
    const moreButton = tap("more", () => loadMore(), "Mostra altro");
    const alertBox = el("div");
    const tail = el("div", "", sentinel, moreButton, alertBox);
    const root = el("div", "", head, codeBox, tail);

    let parts = [], mode = "", version = null, doc = null, dead = false, seq = 0, busy = false, observer = null, scrollEl = null, running = null, again = false;
    let isEnd = false; // the end is on screen: it is followed while the file grows, as a log does

    const lastNext = () => (parts.length ? parts[parts.length - 1].next : null);
    // Without an offset it is the start; the version, once there is one, says which file the parts belong to.
    function readFrom(offset, sendVersion) {
      const values = { project: v.project, path: v.path };
      if (offset !== undefined) values.offset = offset;
      if (sendVersion !== undefined && sendVersion !== null) values.version = sendVersion;
      return request(address("file", values)).then(a => a.json());
    }
    function fail(e) {
      if (dead) return;
      if (e.status === 404) notice.hidden = false;
      else alertBox.replaceChildren(state("exclamationmark.triangle", "", e.message));
    }
    const guard = action => { alertBox.replaceChildren(); return Promise.resolve().then(action).catch(fail); };

    // Colours the words of a part; the Mac finds them, the page only paints.
    function colour(text, rows, spans) {
      request("/api/tokens", { method: "POST", body: JSON.stringify({ text, path: v.path }) }).then(a => a.json()).then(tokens => {
        let start = 0, t = 0;
        rows.forEach((line, i) => {
          const end = start + line.length, pieces = [];
          let at = start;
          while (t < tokens.length && tokens[t][0] + tokens[t][1] <= start) t++;
          for (let k = t; k < tokens.length && tokens[k][0] < end; k++) {
            const from = Math.max(at, tokens[k][0]), to = Math.min(end, tokens[k][0] + tokens[k][1]);
            if (to <= from) continue;
            pieces.push(text.slice(at, from), el("span", `tk-${tokens[k][2]}`, text.slice(from, to)));
            at = to;
          }
          if (pieces.length) spans[i].replaceChildren(...pieces, text.slice(at, end));
          start = end + 1;
        });
      }).catch(() => {});
    }
    function codePart(a) {
      const text = a.text, rows = text.split("\n");
      if (a.next !== null && text.endsWith("\n")) rows.pop(); // the empty row after the last newline of a part
      const box = el("div", "code");
      const spans = rows.map((line, i) => {
        const s = el("span", "", line);
        box.append(el("div", "", el("i", "", i === 0 && a.continuesLine ? "" : String(a.firstLine + i)), s));
        return s;
      });
      if (text.length <= 100000) colour(text, rows, spans);
      return { el: box, start: a.start, next: a.next };
    }
    function updateHead() {
      toStart.hidden = !(parts.length && parts[0].start !== 0);
      toEnd.hidden = lastNext() === null;
      moreButton.hidden = lastNext() === null;
    }
    // Shows nothing but `node`, of the kind given.
    function render(node, kind) {
      doc = null;
      parts = [];
      mode = kind;
      codeBox.replaceChildren(node);
      updateHead();
    }
    function addPart(a) {
      const part = codePart(a);
      parts.push(part);
      codeBox.append(part.el);
      if (parts.length > 20) { // the top part goes; the screen stays where it was
        const gone = parts.shift(), height = gone.el.offsetHeight;
        gone.el.remove();
        if (scrollEl) scrollEl.scrollTop -= height;
      }
      updateHead();
    }
    // Its frame scrolls by itself and takes the whole page.
    function fill() { root.className = codeBox.className = "fill"; tail.hidden = true; }
    function renderMarkdown(a) {
      const fields = { emptyText: "Il file è vuoto", isBusy: true };
      const items = a.text.trim() ? [{ id: "file", kind: "assistant", text: a.text }] : [];
      if (mode === "markdown" && doc) return doc.send({ type: "snapshot", keeps: true, fields, items });
      const f = conversation(v.project);
      f.send({ type: "snapshot", fromTop: true, fields, items });
      render(f.element, "markdown");
      fill();
      doc = f;
    }
    // Reads the file again from the start, with up to `count` parts, keeping the scroll position.
    async function readParts(count, from = 0, tries = 0) {
      const mine = ++seq, top = scrollEl.scrollTop;
      const first = await readFrom(from);
      if (mine !== seq || dead) return;
      item.version = version = first.version;
      if (first.kind === "picture") {
        const image = el("img", "picture");
        image.alt = name;
        image.src = await picture(v.project, v.path);
        if (mine === seq && !dead) render(image, "picture");
        return;
      }
      if (first.kind === "none") return render(state("doc", "", first.text), "none");
      if (/\.(md|markdown)$/i.test(v.path) && first.start === 0 && first.next === null) return renderMarkdown(first);
      const read = [first];
      try {
        while (read[read.length - 1].next !== null && read.length < count) {
          read.push(await readFrom(read[read.length - 1].next, version));
          if (mine !== seq || dead) return;
        }
      } catch (e) {
        if (e.status === 409 && tries < 3) return readParts(count, from, tries + 1); // the file changed meanwhile: start again
        throw e;
      }
      if (mine !== seq || dead) return;
      if (first.next === null && first.text === "") return render(state("doc", "", "Il file è vuoto."), "none");
      parts = [];
      codeBox.replaceChildren();
      mode = "code";
      isEnd = false;
      for (const a of read) addPart(a);
      scrollEl.scrollTop = top;
    }
    // The last part of the file, as the end of the file.
    async function goEnd(isRefresh = false) {
      const mine = ++seq, top = scrollEl.scrollTop, sticks = !isRefresh || scrollEl.scrollHeight - top - scrollEl.clientHeight < 40;
      const a = await readFrom("end");
      if (mine !== seq || dead) return;
      if (a.kind !== "text") return readParts(1);
      item.version = version = a.version;
      parts = [];
      codeBox.replaceChildren();
      mode = "code";
      addPart(a);
      isEnd = true;
      scrollEl.scrollTop = sticks ? scrollEl.scrollHeight : top;
    }
    async function loadMore() {
      if (busy || dead || lastNext() === null) return;
      busy = true;
      const mine = seq;
      try {
        const a = await readFrom(lastNext(), version);
        if (mine !== seq || dead) return;
        notice.hidden = true;
        alertBox.replaceChildren();
        addPart(a);
      } catch (e) {
        if (e.status === 409) reread(); // changed meanwhile: start again from the first part
        else fail(e);
      } finally {
        busy = false;
      }
      watch();
    }
    // The sentinel is checked again after each part, so that a short screen keeps loading.
    function watch() {
      if (!observer) return;
      observer.unobserve(sentinel);
      if (lastNext() !== null) observer.observe(sentinel);
    }
    // One read at a time; a request that comes meanwhile is done once more after it.
    function reread() {
      if (running) { again = true; return running; }
      running = (async () => {
        do {
          again = false;
          try {
            await (isEnd ? goEnd(true) : readParts(Math.max(1, Math.min(20, parts.length)), parts.length ? parts[0].start : 0));
            notice.hidden = true;
          }
          catch (e) { if (!dead) fail(e); }
        } while (again && !dead);
        running = null;
      })();
      return running;
    }
    const afterFile = (kind, result) => {
      if (kind === "trash") return history.back();
      go({ page: "file", project: v.project, path: result.path }, kind !== "duplicate");
    };

    return {
      view: { view: "file", project: v.project, path: v.path },
      top: () => [bar(name, parentOf(v.path) || overview.projects[v.project].name, refresh(),
        Live.canWrite && iconTap("ellipsis", "Azioni", () => fileMenu(v.project, item, afterFile)))],
      async body() {
        scrollEl = page.element;
        observer = new IntersectionObserver(entries => { if (entries.some(e => e.isIntersecting)) loadMore(); }, { root: scrollEl, rootMargin: "600px" });
        await readParts(1);
        watch();
        return root;
      },
      onEvent(name, data) {
        if (name !== "file.changed") return;
        if (data.isMissing) { notice.hidden = false; return; }
        notice.hidden = true;
        if (data.version !== version) reread();
      },
      resume() { return reread(); },
      onAccess() { /* drawAccess has just redrawn the top with the new permission */ },
      dispose() {
        dead = true;
        seq++;
        if (observer) observer.disconnect();
        observer = null;
      },
    };
  };
})();
