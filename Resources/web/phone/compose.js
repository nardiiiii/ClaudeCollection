"use strict";
// The lower part of a chat on the phone: background tasks, requests, queue, message box, settings and activity.
// The Mac decides everything: here the state is only shown, and choices go back through `act`.
(function () {
  const busy = new Set(); // requests whose answer is on its way: their buttons stay off until the Mac answers
  let counter = 0;
  const json = value => JSON.stringify(value) ?? "null";
  const UNCERTAIN = "Non so se l'azione è riuscita: controlla la chat prima di riprovare.";

  // Under the field: the text stays there, so the user can decide whether to send it again.
  function sendProblem(r) {
    if (r.state === "refused") return r.message;
    if (r.state === "unknown") return "Il messaggio non è arrivato: controlla il collegamento e invialo di nuovo.";
    return "Non so se il messaggio è arrivato: controlla la chat prima di inviarlo di nuovo.";
  }

  // Other actions have no field to show it in, so the problem goes into a dialog.
  function tellIfFailed(r) {
    if (r.state === "done") return;
    const text = r.state === "refused" ? r.message : r.state === "unknown" ? "L'azione non è arrivata: controlla il collegamento e riprova." : UNCERTAIN;
    Sheet.tell({ title: "Azione non riuscita", text });
  }

  function make({ act, project, chat, title, toBottom }) {
    let chatId = chat || null; // set by chat.open when the chat is new
    let current = null; // the last fields received
    let canWriteNow = false, sending = false, disposed = false, shownSending = false;
    let startedAt = null, timer = null;
    const seen = {}; // last JSON drawn per section: a section is redrawn only when it changes
    const cards = new Map(); // request id -> card, kept between updates so that ticked options survive

    const target = () => (chatId ? { project, chat: chatId } : { project });
    const draftKey = () => `draft:${chatId || project}`;
    const saveDraft = () => (input.value ? sessionStorage.setItem(draftKey(), input.value) : sessionStorage.removeItem(draftKey()));
    const fresh = (name, value) => { const s = json(value); if (seen[name] === s) return false; seen[name] = s; return true; };

    // ---- Elements, made once: the field is never rebuilt, so what the user types stays ----
    const tasksBox = el("div", "cp-tasks");
    const requestsBox = el("div", "cp-requests");
    const queueBox = el("div", "cp-queue");
    const input = el("textarea", "cp-input");
    Object.assign(input, { rows: 1, enterKeyHint: "enter" });
    input.setAttribute("aria-label", "Messaggio per Claude");
    input.value = sessionStorage.getItem(draftKey()) || "";
    const suggestText = el("span", "cut dim grow");
    const suggestRow = el("div", "cp-suggest", suggestText, tap("cp-use", useSuggestion, "Usa"));
    const send = tap("cp-send", submit, sym("arrow.up"));
    send.setAttribute("aria-label", "Invia");
    const stop = iconTap("stop.fill", "Interrompi", interrupt);
    const errorLine = el("p", "cp-error");
    errorLine.setAttribute("role", "alert");
    errorLine.hidden = true;
    const box = el("div", "cp-box", suggestRow, el("div", "cp-row", input, stop, send), errorLine);
    const note = el("p", "cp-note", "Questa chat è aperta nel terminale sul Mac.");
    const settings = el("div", "cp-settings");
    const activityText = el("span", "cut grow");
    const activitySecs = el("span", "dim");
    const activityLine = el("div", "cp-activity", el("span", "spin"), activityText, activitySecs);
    activityLine.setAttribute("role", "status");
    activityLine.hidden = true;
    const element = el("section", "cp-root", tasksBox, requestsBox, queueBox, box, note, settings, activityLine);
    if (title) element.setAttribute("aria-label", title);
    input.addEventListener("input", () => { errorLine.hidden = true; fit(); saveDraft(); paintBox(); });
    // Tab or → on an empty field takes the suggestion, as on the Mac.
    input.addEventListener("keydown", event => {
      if ((event.key === "Tab" || event.key === "ArrowRight") && !input.value && current && current.suggestion) {
        event.preventDefault();
        useSuggestion();
      }
    });

    // ---- Sections ----
    function drawTasks(list) {
      tasksBox.hidden = !list.length;
      tasksBox.replaceChildren(...list.map(task => tap("cp-chip cp-task",
        event => event.currentTarget.dispatchEvent(new CustomEvent("task", { detail: task, bubbles: true })),
        sym(task.kind === "agent" ? "person.crop.circle" : "terminal"),
        el("span", "cut", task.title),
        task.status && el("small", "cut dim", task.status),
        task.outcome === "running" && el("span", "spin"))));
    }

    // Cards are kept by id: a redraw would lose the options the user has ticked.
    function drawRequests(list) {
      const ids = new Set(list.map(r => r.id));
      for (const [id, card] of cards) {
        if (ids.has(id)) continue;
        card.element.remove();
        cards.delete(id);
        busy.delete(id);
      }
      for (const req of list) {
        let card = cards.get(req.id);
        if (!card) {
          card = requestCard(req);
          cards.set(req.id, card);
          requestsBox.append(card.element);
        }
        card.req = req;
        card.refresh();
      }
      requestsBox.hidden = !list.length;
    }

    function requestCard(first) {
      const id = first.id;
      const card = { req: first, element: null, refresh: null };
      const shown = el("div", "cp-shown");
      let shownKey = null;
      const pendingNote = el("p", "cp-note", "Rispondi sul Mac");
      const form = first.kind === "question" ? questionForm(first, card) : null;
      const actions = el("div", "cp-actions");
      const buttons = [];
      const add = (button, needsDiff = false) => { buttons.push({ button, needsDiff }); return button; };
      const decide = async (decision, extra = {}) => {
        busy.add(id);
        card.refresh();
        const r = await act("chat.answer", { ...target(), request: id, decision, ...extra });
        if (r.state === "done") return; // the card goes once Claude stops asking
        busy.delete(id);
        card.refresh();
        tellIfFailed(r);
      };
      let answerButton = null;
      if (form) {
        answerButton = add(tap("cp-button primary", () => decide("answer", { answers: form.answers() }), "Invia risposta"));
        actions.append(answerButton, add(tap("cp-button", () => decide("deny"), "Non rispondere")));
      } else if (first.kind === "plan") {
        actions.append(
          add(tap("cp-button primary", () => decide("allow"), "Approva")),
          add(tap("cp-button", () => decide("deny"), "Continua a pianificare")));
      } else {
        // As on the Mac: the allow buttons wait for the differences, the deny one never does.
        actions.append(add(tap("cp-button primary", () => decide("allow"), "Approva"), true));
        if (first.similar) {
          const label = first.similar.kind === "acceptEdits" ? "Approva e accetta le modifiche ai file in questa chat" : "Approva simili in questa chat";
          actions.append(add(tap("cp-button", () => decide("allowSimilar"), label), true));
        }
        actions.append(add(tap("cp-button danger", () => decide("deny"), "Rifiuta")));
      }

      card.refresh = () => {
        const req = card.req, off = busy.has(id);
        const key = json([req.details, req.plan, req.diff, req.isDiffPending, req.similar]);
        if (key !== shownKey) { shownKey = key; shown.replaceChildren(...showParts(req)); }
        for (const { button, needsDiff } of buttons) button.disabled = off || (needsDiff && Boolean(req.isDiffPending));
        if (answerButton) answerButton.disabled = off || !form.complete();
        if (form) form.setDisabled(off || !canWriteNow);
        actions.hidden = !canWriteNow;
        pendingNote.hidden = canWriteNow;
      };
      card.element = el("div", "cp-card",
        el("div", "cp-head", first.symbol && sym(first.symbol), el("b", "cp-title", first.title)),
        shown, form && form.element, actions, pendingNote);
      card.refresh();
      return card;
    }

    function showParts(req) {
      const parts = [];
      if (req.kind === "plan" && req.plan) parts.push(el("div", "cp-plan", req.plan));
      else if (req.diff) parts.push(diffBlock(req.diff));
      else if (req.details && req.kind !== "question") parts.push(el("pre", "cp-code", req.details));
      if (req.isDiffPending) parts.push(el("p", "cp-note cp-busy", el("span", "spin"), "Preparo le differenze…"));
      if (req.similar && req.similar.kind === "rules") {
        parts.push(el("p", "cp-note", "“Approva simili” vale solo in questa chat, per:"), el("pre", "cp-code", req.similar.description));
      } else if (req.similar && req.similar.kind === "acceptEdits") {
        parts.push(el("p", "cp-note", "Con la seconda scelta, tutte le modifiche ai file in questa chat saranno accettate."));
      }
      return parts;
    }

    // Lines come as [sign, old number, new number, text]: the numbers are not shown on the phone.
    function diffBlock(d) {
      const head = el("div", "cp-diff-head", el("span", "mono", d.shownPath), el("span", "plus", `+${d.added}`), el("span", "minus", `−${d.removed}`));
      if (d.unavailable) {
        return el("div", "cp-diff", head, el("p", "cp-note", d.unavailable === "binary" ? "File binario" : "Le differenze sono troppo grandi: aprilo sul Mac."));
      }
      const lines = el("div", "cp-lines");
      d.hunks.forEach((hunk, i) => {
        if (i) lines.append(el("div", "cp-hunk"));
        for (const [sign, , , text] of hunk) {
          lines.append(el("div", `cp-diffline${sign === "+" ? " cp-add" : sign === "-" ? " cp-del" : ""}`, el("span", "cp-sign", sign), text));
        }
      });
      return el("div", "cp-diff", head, el("div", "cp-scroll", lines));
    }

    // The question form keeps its own state in the controls, which are made once and never redrawn.
    function questionForm(req, card) {
      const tag = ++counter;
      const inputs = [];
      const groups = (req.questions || []).map((q, qi) => {
        const name = `cp-q${tag}-${qi}`;
        const free = el("input");
        Object.assign(free, { type: "text", placeholder: "Altra risposta", autocapitalize: "off", autocomplete: "off", spellcheck: false });
        const choices = (q.options || []).map(option => {
          const box = el("input");
          box.type = q.allowsSeveral ? "checkbox" : "radio";
          box.name = name;
          box.value = option.label;
          const preview = option.preview ? el("pre", "cp-code cp-preview", option.preview) : null;
          if (preview) preview.hidden = true;
          const label = el("label", "cp-option", box, el("span", "", option.label, option.description && el("small", "dim", option.description)));
          inputs.push(box);
          return { box, preview, element: el("div", "cp-opt", label, preview) };
        });
        // As on the Mac: one choice clears the free text, and free text clears a single choice.
        const sync = () => { for (const c of choices) if (c.preview) c.preview.hidden = !c.box.checked; card.refresh(); };
        choices.forEach(c => c.box.addEventListener("change", () => { if (!q.allowsSeveral && c.box.checked) free.value = ""; sync(); }));
        free.addEventListener("input", () => { if (free.value && !q.allowsSeveral) for (const c of choices) c.box.checked = false; sync(); });
        inputs.push(free);
        const answer = () => [...choices.filter(c => c.box.checked).map(c => c.box.value), free.value.trim()].filter(Boolean).join(", ");
        return {
          text: q.text,
          answer,
          element: el("fieldset", "cp-q", el("legend", "", q.text), ...choices.map(c => c.element), el("label", "cp-free", el("span", "", "Altro"), free)),
        };
      });
      return {
        element: el("div", "cp-form", ...groups.map(g => g.element)),
        answers: () => Object.fromEntries(groups.map(g => [g.text, g.answer()])),
        complete: () => groups.every(g => g.answer() !== ""),
        setDisabled: off => { for (const i of inputs) i.disabled = off; },
      };
    }

    function drawQueue(list) {
      queueBox.hidden = !list.length;
      queueBox.replaceChildren(...(list.length ? [el("div", "cp-caption", "In coda")] : []), ...list.map(m => {
        const row = el("div", "cp-queued", el("span", "cut grow", m.text));
        if (canWriteNow) {
          const now = tap("cp-button", async () => tellIfFailed(await act("chat.sendQueued", { ...target(), message: m.id })),
            m.isRequested ? "Invio…" : "Invia subito");
          now.disabled = Boolean(m.isRequested);
          row.append(now, iconTap("xmark", "Togli dalla coda", async () => tellIfFailed(await act("chat.unqueue", { ...target(), message: m.id }))));
        }
        return row;
      }));
    }

    function drawSettings(f) {
      const chips = [];
      if (f.mode) chips.push(canWriteNow && f.modes ? tap("cp-chip", pickMode, sym(f.mode.symbol), f.mode.label) : el("span", "cp-chip", sym(f.mode.symbol), f.mode.label));
      if (f.model) {
        const name = f.model.name || "Modello";
        chips.push(canWriteNow && f.models && f.models.length ? tap("cp-chip", pickModel, name) : el("span", "cp-chip", name));
      }
      if (f.context) chips.push(el("span", f.context.isNearlyFull ? "cp-chip cp-warn" : "cp-chip", `Contesto ${f.context.percentage}%`));
      const skips = Boolean(f.mode && f.mode.skipsEveryRequest);
      settings.hidden = !chips.length && !skips;
      settings.replaceChildren(el("div", "cp-chips", ...chips));
      if (skips) settings.append(el("p", "cp-note cp-warn", sym("exclamationmark.triangle"), el("span", "", "Accesso completo: Claude non chiede conferme")));
    }

    async function pickMode() {
      const f = current || {};
      const choice = await Sheet.menu({
        title: "Permessi",
        items: (f.modes || []).map(m => ({ value: m.value, label: m.label, symbol: m.symbol, isOn: Boolean(f.mode) && f.mode.value === m.value })),
      });
      if (choice == null || (f.mode && choice === f.mode.value)) return;
      tellIfFailed(await act("chat.setMode", { ...target(), mode: choice }));
    }

    async function pickModel() {
      const f = current || {};
      const choice = await Sheet.menu({
        title: "Modello",
        items: (f.models || []).map(m => ({ value: m.value, label: m.name, note: m.isDefault ? "Predefinito" : "", isOn: Boolean(f.model) && f.model.value === m.value })),
      });
      if (choice == null || (f.model && choice === f.model.value)) return;
      tellIfFailed(await act("chat.setModel", { ...target(), model: choice }));
    }

    function drawActivity(a) {
      activityLine.hidden = !a;
      if (!a) { startedAt = null; clearInterval(timer); timer = null; return; }
      activityText.textContent = a.text;
      startedAt = a.startedAt;
      showSeconds();
      if (!timer) timer = setInterval(showSeconds, 1000);
    }

    function showSeconds() {
      if (startedAt) activitySecs.textContent = `${Math.max(0, Math.floor((Date.now() - startedAt) / 1000))} s`;
    }

    // ---- Message box ----
    function fit() {
      input.style.height = "auto";
      input.style.height = `${input.scrollHeight}px`;
    }

    function paintBox() {
      const f = current, text = input.value.trim();
      // Without a live chat, or when the Mac cannot take the message now, sending still works: the Mac decides.
      const mayTry = !f || f.isLive !== true || Boolean(f.canSend || f.canQueue);
      send.disabled = sending || !text || !mayTry;
      if (sending !== shownSending) {
        shownSending = sending;
        send.replaceChildren(sending ? el("span", "spin") : sym("arrow.up"));
      }
      input.readOnly = sending;
      input.placeholder = (f && f.suggestion) || "Scrivi a Claude";
      suggestRow.hidden = Boolean(input.value) || !(f && f.suggestion);
      if (f && f.suggestion) suggestText.textContent = f.suggestion;
      stop.hidden = !(f && f.canInterrupt);
      box.hidden = !canWriteNow || Boolean(f && f.surface === "terminal");
      note.hidden = !(canWriteNow && f && f.surface === "terminal");
    }

    function useSuggestion() {
      if (!current || !current.suggestion) return;
      input.value = current.suggestion;
      input.focus();
      fit();
      saveDraft();
      paintBox();
    }

    async function submit() {
      const text = input.value.trim();
      if (!text || sending) return;
      sending = true;
      errorLine.hidden = true;
      paintBox();
      const result = chatId ? await deliver(text, false) : await openAndSend(text, false);
      sending = false;
      if (result.state === "done") {
        input.value = "";
        sessionStorage.removeItem(draftKey());
        fit();
        toBottom();
      } else if (result.state !== "cancelled") {
        errorLine.textContent = sendProblem(result);
        errorLine.hidden = false;
      }
      paintBox();
    }

    // "Scrivi comunque" repeats the send with confirmed; declining keeps the text in the field.
    async function deliver(text, confirmed) {
      const r = await act("chat.send", { ...target(), text, ...(confirmed ? { confirmed: true } : {}) });
      if (r.state === "refused" && r.code === "inUse") {
        const again = await Sheet.confirm({ title: "Chat già in uso", text: r.message, button: "Scrivi comunque" });
        return again ? deliver(text, true) : { state: "cancelled" };
      }
      return r;
    }

    // A new chat: open it, send the text, then tell the page which chat it is.
    async function openAndSend(text, confirmed) {
      const opened = await act("chat.open", { project, ...(confirmed ? { confirmed: true } : {}) });
      if (opened.state === "refused" && opened.code === "inUse") {
        const again = await Sheet.confirm({ title: "Chat già in uso", text: opened.message, button: "Scrivi comunque" });
        return again ? openAndSend(text, true) : { state: "cancelled" };
      }
      if (opened.state !== "done") {
        tellIfFailed(opened);
        return { state: "cancelled" };
      }
      chatId = opened.result.chat;
      sessionStorage.removeItem(`draft:${project}`);
      saveDraft(); // if the send fails, the text stays as the draft of the new chat
      const result = await deliver(text, false);
      if (result.state === "done") sessionStorage.removeItem(draftKey()); // before the page of the new chat reads it
      element.dispatchEvent(new CustomEvent("opened", { detail: { chat: chatId }, bubbles: true }));
      return result;
    }

    async function interrupt() {
      tellIfFailed(await act("chat.interrupt", target()));
    }

    // ---- Updates: the page calls this several times a second, so each section is compared first ----
    function update(fields, writable) {
      if (disposed) return;
      current = fields || null;
      canWriteNow = Boolean(writable);
      const f = current || {};
      if (fresh("tasks", f.tasks)) drawTasks(f.tasks || []);
      drawRequests(f.pending || []);
      if (fresh("queue", [f.queue, canWriteNow])) drawQueue(f.queue || []);
      if (fresh("settings", [f.mode, f.modes, f.model, f.models, f.context, canWriteNow])) drawSettings(f);
      if (fresh("activity", f.activity)) drawActivity(f.activity);
      paintBox();
    }

    function dispose() {
      disposed = true;
      clearInterval(timer);
      timer = null;
    }

    fit();
    paintBox();
    return { element, update, dispose };
  }

  window.Compose = { make };
})();
