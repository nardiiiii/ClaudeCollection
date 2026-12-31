"use strict";
// Dialogs from the bottom of the screen (centred from 820px), built on <dialog>: the browser handles focus, Esc and the backdrop.
// Each call returns a promise that settles when the dialog closes; closing without a choice gives the "no" answer.
(function () {
  let count = 0;

  // build(done) returns what goes in the dialog; `done` closes it with an answer.
  function show(title, fallback, build) {
    return new Promise(resolve => {
      const d = el("dialog", "sh-dialog");
      let answer = fallback;
      const done = value => { answer = value; d.close(); };
      const { content = [], actions = [], submit, opened } = build(done);
      const head = el("h2", "sh-title", title);
      head.id = `sh-title-${++count}`;
      d.setAttribute("aria-labelledby", head.id);
      // A form, so that Enter in a text field submits it; a disabled submit button blocks Enter.
      const card = el("form", "sh-card", head, el("div", "sh-body", ...content), el("div", "sh-actions", ...actions));
      card.addEventListener("submit", event => { event.preventDefault(); if (submit) submit(); });
      d.append(card);
      // The card fills the dialog, so a click that reaches the dialog itself is on the backdrop.
      d.addEventListener("click", event => { if (event.target === d) done(fallback); });
      d.addEventListener("close", () => { d.remove(); resolve(answer); }, { once: true });
      document.body.append(d);
      d.showModal();
      if (opened) opened();
    });
  }

  function confirm({ title, text, button, isDestructive = false }) {
    return show(title, false, done => ({
      content: [text && el("p", "", text)],
      // Annulla comes first, so it gets the focus: the safe choice is the default.
      actions: [
        tap("sh-button", () => done(false), "Annulla"),
        tap(`sh-button sh-primary${isDestructive ? " sh-red" : ""}`, () => done(true), button),
      ],
    }));
  }

  function prompt({ title, text, value = "", placeholder = "", button, selectsName = false }) {
    return show(title, null, done => {
      const input = el("input", "sh-input");
      Object.assign(input, { type: "text", value, placeholder, autocapitalize: "off", autocomplete: "off", spellcheck: false });
      input.setAttribute("aria-label", placeholder || title);
      const ok = el("button", "sh-button sh-primary", button);
      ok.type = "submit";
      const sync = () => { ok.disabled = !input.value.trim(); };
      input.addEventListener("input", sync);
      sync();
      return {
        content: [text && el("p", "", text), input],
        actions: [tap("sh-button", () => done(null), "Annulla"), ok],
        submit: () => { const v = input.value.trim(); if (v) done(v); },
        opened: () => {
          input.focus();
          // For a file name the extension is kept out of the selection, so that typing replaces only the name.
          if (selectsName) {
            const dot = input.value.lastIndexOf(".");
            input.setSelectionRange(0, dot > 0 ? dot : input.value.length);
          }
        },
      };
    });
  }

  function menu({ title, items = [] }) {
    return show(title, null, done => ({
      content: [el("div", "sh-list", ...items.map(item => {
        const row = tap(`sh-item${item.isDestructive ? " sh-red" : ""}`, () => done(item.value),
          item.symbol && sym(item.symbol),
          el("span", "sh-grow", el("span", "", item.label), item.note && el("small", "", item.note)),
          item.isOn && sym("checkmark", "sh-check"));
        row.disabled = Boolean(item.isDisabled);
        if (item.isOn) row.setAttribute("aria-current", "true");
        return row;
      }))],
      actions: [tap("sh-button", () => done(null), "Annulla")],
    }));
  }

  function tell({ title, text }) {
    return show(title, undefined, done => ({
      content: [text && el("p", "", text)],
      actions: [tap("sh-button sh-primary", () => done(undefined), "OK")],
    })).then(() => undefined);
  }

  window.Sheet = { confirm, prompt, menu, tell };
})();
