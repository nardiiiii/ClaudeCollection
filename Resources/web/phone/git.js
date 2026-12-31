"use strict";
// The Git tab of a project and its pages: changes, commit and diff. The Mac runs Git and sends what it finds; this page shows it and asks for pushes and pulls.
(() => {
  const lanes = ["#0a84ff", "#ff9f0a", "#30b350", "#bf5af2", "#ff375f", "#40a9b8", "#ac8e68", "#5e5ce6"];
  const titled = (node, text) => Object.assign(node, { title: text });
  const unavailable = f => state("arrow.triangle.branch", f.error && f.error.isNoRepository ? "Nessun repository Git" : "Git non disponibile", f.error ? f.error.text : "Git non ha risposto in tempo.");
  /// Redraws keep the place of the page: its scrolling element is the one around the box.
  function keepingPlace(box, draw) {
    const scroller = box.closest(".scroll"), at = scroller ? scroller.scrollTop : 0;
    draw();
    if (scroller) scroller.scrollTop = at;
  }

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
  /// A reference (branch, tag, remote branch). The full ones wrap instead of being cut.
  function refChip(f, full) {
    const icon = sym(f.kind === "branch" ? "arrow.triangle.branch" : f.kind === "tag" ? "tag" : "cloud");
    return el("span", `ref${f.isCurrent ? " on" : ""}${full ? " full" : ""}`, icon, el("span", full ? "" : "cut", f.name));
  }
  function commitRow(r, isCurrent, count, open) {
    if (r.id === "uncommitted") {
      return tap("commit", open, graph(r, false, true), el("span", "grow", el("span", "dim", "Uncommitted changes"), el("small", "", plural(count, "file modificato", "file modificati"))));
    }
    const refs = r.refs.slice(0, 2).map(f => refChip(f, false));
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

  // ---- The tab: the list of commits, with the bar above it ----
  tabs.git = v => {
    v.rows = v.rows || 200;
    const box = el("div", "", spinner()), info = el("div", "gitbar"), rowsBox = el("div"), follow = () => ({ view: "git", project: v.project, all: v.onlyCurrent ? 0 : 1, rows: v.rows });
    let fields = null, list = [], cells = [], transfer = null, shown = false, tail = el("div");
    rowsBox.append(tail);

    // The list is on screen once the Mac says it is ready; until then the box shows the state or the spinner.
    function ready() {
      if (!fields || fields.phase === "loading") return false;
      if (fields.phase !== "ready") { shown = false; box.replaceChildren(unavailable(fields)); return false; }
      if (!shown) { box.replaceChildren(info, rowsBox); shown = true; }
      return true;
    }
    function paintInfo() {
      if (!ready()) return;
      const { head, upstream: up, operation, repository } = fields, t = transfer && transfer.kind ? transfer : null, busy = Boolean(t && t.isRunning), items = [];
      const canMove = Live.canWrite && head && head.kind === "branch" && !busy;
      if (head) items.push(el("span", "", sym("arrow.triangle.branch"), el("b", "", head.name || `Detached HEAD su ${head.commit.slice(0, 7)}`)));
      if (up) {
        const { ahead, behind } = up;
        if (ahead === null || behind === null) items.push(el("span", "dim", "Branch remoto assente"));
        else {
          if (!ahead && !behind) items.push(titled(el("span", "dim", "Up to date"), `Confronto con ${up.name}, secondo l'ultimo fetch: l'app non contatta il remote da sola.`));
          if (ahead && !canMove) items.push(el("span", "", sym("arrow.up"), `${ahead} da inviare`));
          if (behind && !canMove) items.push(el("span", "", sym("arrow.down"), `${behind} da ricevere`));
          if (canMove && ahead) items.push(titled(tap("move", () => move("push"), sym("arrow.up"), `Push (${ahead})`), `Esegue git push di ${ahead} commit su ${up.name}. Il numero segue l'ultimo fetch.`));
          if (canMove && behind) items.push(titled(tap("move", () => move("pull"), sym("arrow.down"), `Pull (${behind})`), `Esegue git pull di ${behind} commit da ${up.name} (solo fast-forward). Il numero segue l'ultimo fetch.`));
        }
      }
      if (operation) items.push(el("span", "warn", sym("exclamationmark.triangle"), `${operation} in corso`));
      if (fields.problem) items.push(el("span", "dim", sym("exclamationmark.triangle"), "Non aggiornato"));
      if (fields.isInside && repository) items.push(el("span", "dim", sym("folder"), repository.name));
      if (busy) items.push(el("span", "", el("span", "spin"), t.kind === "push" ? "Invio in corso…" : "Ricezione in corso…"));
      if (t && !busy && t.problem) items.push(el("div", "git-problem", sym("exclamationmark.triangle"), el("p", "", t.problem), Live.canWrite && tap("", dismiss, "Chiudi")));
      items.push(tap("", () => { v.onlyCurrent = !v.onlyCurrent; Live.follow(follow()); paintInfo(); }, v.onlyCurrent ? "Solo branch corrente" : "Tutti i branch"));
      info.replaceChildren(...items);
    }
    // Rows from `from` on are rebuilt; the ones before are kept.
    function paintRows(from) {
      if (!ready()) return;
      for (const cell of cells.splice(from)) cell.remove();
      const count = fields.fileCount, current = fields.head && fields.head.commit;
      for (const r of list.slice(from)) {
        const cell = commitRow(r, r.id === current, count, () => go(r.id === "uncommitted" ? { page: "changes", project: v.project }
          : { page: "commit", project: v.project, commit: r.id, title: r.subject, refs: r.refs }));
        cells.push(cell);
        rowsBox.insertBefore(cell, tail);
      }
    }
    function paintTail() {
      if (!ready()) return;
      const h = fields.history;
      let next;
      if (h.problem) next = state("exclamationmark.triangle", "Cronologia non disponibile", h.problem);
      else if (!list.length) next = h.isLoaded ? state("clock", "Nessun commit", "In questo repository non ci sono ancora commit.") : spinner();
      else if (list.length >= v.rows) next = tap("more", () => { v.rows += 500; Live.follow(follow()); }, "Mostra altri commit");
      else next = el("div");
      tail.replaceWith(next);
      tail = next;
    }
    // Pushes and pulls ask first, as on the Mac; the result comes as a git.transfer event.
    async function move(kind) {
      const { name: upstream, ahead, behind } = fields.upstream, branch = fields.head.name, count = kind === "push" ? ahead : behind;
      const asked = kind === "push"
        ? { title: "Inviare i commit?", text: `Invierai ${plural(count, "commit", "commit")} di “${branch}” a “${upstream}”. Saranno visibili a chi usa il repository.`, button: "Push" }
        : { title: "Ricevere i commit?", text: `Riceverai ${plural(count, "commit", "commit")} di “${upstream}” in “${branch}”. I file del progetto sul Mac cambieranno.`, button: "Pull" };
      if (await Sheet.confirm(asked)) await act(`git.${kind}`, { project: v.project, branch, confirmed: true });
    }
    async function dismiss() {
      if (await act("git.dismissTransfer", { project: v.project })) { transfer = null; paintInfo(); }
    }

    return {
      view: follow(),
      async body() { return box; },
      onEvent(name, data) {
        keepingPlace(box, () => {
          if (name === "git.snapshot") {
            fields = data.fields;
            list = data.rows;
            if (!ready()) return;
            paintInfo(); paintRows(0); paintTail();
          } else if (name === "git.changed" && fields) {
            const before = shown, headBefore = JSON.stringify([fields.head, fields.fileCount]);
            Object.assign(fields, data.fields);
            if (!ready()) return;
            if (!before || JSON.stringify([fields.head, fields.fileCount]) !== headBefore) paintRows(0);
            paintInfo(); paintTail();
          } else if (name === "git.history" && fields) {
            list = list.slice(0, data.from).concat(data.rows);
            paintRows(data.from); paintTail();
          } else if (name === "git.transfer" && fields) {
            transfer = data;
            paintInfo();
          }
        });
      },
      onAccess: () => paintInfo(),
    };
  };

  // ---- Changes not in a commit yet: a live list ----
  pages.changes = v => {
    const box = el("div", "", spinner()), names = { conflicted: "Conflitti", staged: "Staged", unstaged: "Unstaged" };
    let fields = null;
    const draw = () => {
      if (!fields || fields.phase === "loading") return;
      if (fields.phase !== "ready") { box.replaceChildren(unavailable(fields)); return; }
      const changes = fields.changes || [], parts = [];
      for (const g of new Set(changes.map(c => c.group))) {
        const files = changes.filter(c => c.group === g);
        parts.push(el("div", "section", `${names[g] || g} (${files.length})`), ...files.map(c => changeRow(c, () => go({ page: "diff", project: v.project, change: c.id, path: c.path }))));
      }
      box.replaceChildren(parts.length ? el("div", "", ...parts) : state("checkmark.circle", "", "Nessuna modifica da mostrare."));
    };
    return {
      view: { view: "git", project: v.project, all: 0, rows: 1 },
      top: () => [bar("Uncommitted changes", overview.projects[v.project].name, refresh())],
      async body() { return box; },
      onEvent(name, data) {
        if (name === "git.snapshot") { fields = data.fields; keepingPlace(box, draw); }
        else if (name === "git.changed" && fields) {
          Object.assign(fields, data.fields);
          if (data.fields.changes || data.fields.phase) keepingPlace(box, draw);
        }
      },
    };
  };

  // ---- A commit: read once, with all its references ----
  pages.commit = (v, memory) => ({
    view: { view: "none" },
    top: () => [bar(v.title || "Senza messaggio", v.commit.slice(0, 7), refresh())],
    async body() {
      const f = (await ask("git", { project: v.project, commit: v.commit }, memory)).fields, c = f.commit;
      if (!c) return state("exclamationmark.triangle", "Commit non leggibile", f.commitProblem || "");
      const refs = (v.refs || []).map(ref => refChip(ref, true));
      return el("div", "", el("div", "about", el("p", "", c.message || "Senza messaggio"),
        refs.length > 0 && el("div", "refs", ...refs),
        c.isMerge && el("p", "dim", `Merge commit: il diff è rispetto al primo parent (${c.parents[0].slice(0, 7)}).`),
        el("p", "dim", `${c.author} <${c.email}>, ${dateTime(c.date)}`), el("p", "dim mono", c.id)),
      el("div", "section", c.files.length ? `File cambiati (${c.files.length})` : "Nessun file cambiato"),
      ...c.files.map(x => changeRow(x, () => go({ page: "diff", project: v.project, commit: v.commit, file: x.id, path: x.path }))));
    },
  });

  // ---- A diff: one conversation frame per page, read again while the changes move ----
  pages.diff = v => {
    const f = conversation(v.project), box = el("div", "fill"), notice = el("div", "link"), empty = el("div", "state");
    let sent = false, seen = false, lastKey = "", reading = null, again = false;
    notice.setAttribute("role", "status");
    notice.hidden = true;
    f.element.hidden = true;
    box.append(notice, f.element, empty);

    // What the Mac says now; a change that is gone leaves the last diff on screen.
    async function read() {
      try {
        const data = (await ask("git", v.commit ? { project: v.project, commit: v.commit, file: v.file } : { project: v.project, change: v.change })).fields;
        paint(v.commit ? data.fileContent : data.changeContent);
        notice.hidden = true;
      } catch (e) {
        notice.textContent = e.status === 404 ? "Questa modifica non c'è più." : e.message;
        notice.hidden = false;
      }
    }
    function paint(content) {
      const diff = content && content.diff;
      if (diff) {
        const key = JSON.stringify(diff);
        if (key !== lastKey) {
          lastKey = key;
          f.send({ type: "snapshot", ...(sent ? { keeps: true } : { fromTop: true }), fields: { emptyText: "" }, items: [{ ...diff, id: "diff", kind: "diff" }] });
          sent = true;
        }
      }
      f.element.hidden = !diff;
      empty.hidden = Boolean(diff);
      empty.replaceChildren(...state("doc", "", content && content.text || "Nessuna differenza da mostrare.").childNodes);
    }
    // One request at a time: a change while one is running asks again when it ends.
    function reread() {
      if (reading) { again = true; return reading; }
      reading = (async () => { do { again = false; await read(); } while (again); reading = null; })();
      return reading;
    }

    return {
      view: v.commit ? { view: "none" } : { view: "git", project: v.project, all: 0, rows: 1 },
      resume: reread,
      top: () => [bar(lastPart(v.path), v.path, refresh())],
      async body() { await reread(); return box; },
      onEvent(name, data) {
        if (name === "git.snapshot") { if (seen) reread(); seen = true; } // the first one comes with the page
        else if (name === "git.refreshed") reread();
      },
    };
  };
})();
