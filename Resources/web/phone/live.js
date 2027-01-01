"use strict";
// Live stream from the Mac and actions for the phone page. Plain JavaScript, no libraries.
// The key goes only in the Authorization header: an address can end up in logs and history.
(() => {
  const DELAYS = [500, 1000, 2000, 4000, 8000]; // then 8 s for ever
  const SILENCE = 12000; // nothing received for this long: the stream is given up
  const GRACE = 1500; // a live state is kept this long while a new stream says hello
  const OFFLINE = 12000; // not live for this long: "offline", still trying
  const ACTION_TIMEOUT = 15000; // the POST is abandoned after this and asked about instead
  const QUESTION_TIMEOUT = 6000;

  const UNLINKED = "Questo telefono non è più collegato. Sul Mac premi il pulsante QR, poi “Collega un telefono”, e inquadra il codice.";
  const BYE = {
    revoked: UNLINKED,
    disabled: "Sul Mac la consultazione dal telefono è stata disattivata.",
    replaced: "Il portale è aperto in troppe schede. Tocca Aggiorna per riprendere qui.",
  };
  const CLOSED_BY_MAC = "Il collegamento è stato chiuso dal Mac.";
  const READ_ONLY = "Questo telefono può solo leggere. Il permesso si dà dal Mac.";
  const UNLINKED_ACTION = "Questo telefono non è più collegato.";

  let keyOf = () => "";
  let sendEvent = () => {};
  let sendState = () => {};
  let unlinked = () => {}; // the iPhone app checks by itself whether it is still linked
  let patience = 30000; // for the outcome of an action while the Mac does not answer: the app may be looking for it
  let view = null; // parameters of the followed view
  let overview = null; // version of the lists already received
  let canWrite = false;
  let state = { kind: "retrying", since: null };
  let heard = null; // Date.now() of the last thing received
  let stream = null; // the only stream whose answers still count; older ones are ignored
  let attempt = 0;
  let ended = false; // no attempts until follow or refresh
  let retryTimer = 0, graceTimer = 0, offlineTimer = 0, watchTimer = 0;

  function setState(kind, reason) {
    if (state.kind === kind && state.reason === reason) return;
    state = kind === "ended" ? { kind, since: heard, reason } : { kind, since: heard };
    sendState(state);
  }

  // Starts the countdown to "offline"; it keeps running until the page is live again.
  function arm() {
    if (offlineTimer || state.kind === "offline") return;
    offlineTimer = setTimeout(() => {
      offlineTimer = 0;
      if (!ended && state.kind !== "live") setState("offline");
    }, OFFLINE);
  }

  function clearTimers() {
    clearTimeout(retryTimer);
    clearTimeout(graceTimer);
    clearTimeout(offlineTimer);
    retryTimer = graceTimer = offlineTimer = 0;
  }

  // Ends the current stream, if any; its pending answers are then ignored.
  function finish() {
    const s = stream;
    stream = null;
    clearInterval(watchTimer);
    watchTimer = 0;
    if (s) s.abort.abort();
  }

  function close(reason) {
    finish();
    clearTimers();
    ended = true;
    setState("ended", reason);
  }

  function drop() {
    setState(state.kind === "offline" ? "offline" : "retrying");
    arm();
  }

  function fail(s) {
    if (stream !== s) return;
    finish();
    drop();
    if (ended || document.hidden) return;
    const delay = DELAYS[Math.min(attempt, DELAYS.length - 1)];
    attempt += 1;
    retryTimer = setTimeout(() => {
      retryTimer = 0;
      open();
    }, delay);
  }

  function address() {
    const values = { ...view };
    if (overview !== null && values.overview === undefined) values.overview = overview;
    const params = new URLSearchParams();
    for (const [name, value] of Object.entries(values)) {
      if (value !== undefined && value !== null) params.set(name, String(value));
    }
    return `/api/live?${params}`;
  }

  function open() {
    if (document.hidden || ended || !view) return;
    finish();
    const s = { abort: new AbortController(), live: false, last: Date.now() };
    stream = s;
    // One check per second, and only while a stream is open.
    watchTimer = setInterval(() => {
      if (stream === s && Date.now() - s.last > SILENCE) fail(s);
    }, 1000);
    read(s).catch(() => fail(s));
  }

  // New stream for the current view. A live page keeps "live" for a moment, so that
  // a quick change of view does not flash "retrying".
  function reopen() {
    clearTimeout(retryTimer);
    retryTimer = 0;
    ended = false;
    attempt = 0;
    if (state.kind === "ended") setState("retrying");
    if (document.hidden) return;
    if (state.kind !== "live") {
      arm();
    } else if (!graceTimer) {
      graceTimer = setTimeout(() => {
        graceTimer = 0;
        if (!(stream && stream.live)) drop();
      }, GRACE);
    }
    open();
  }

  function touch(s) {
    s.last = heard = Date.now();
  }

  async function read(s) {
    const response = await fetch(address(), {
      headers: { Authorization: `Bearer ${keyOf()}`, Accept: "text/event-stream" },
      cache: "no-store",
      signal: s.abort.signal,
    });
    if (stream !== s) return;
    if (response.status === 401) {
      unlinked();
      return close(UNLINKED);
    }
    if (response.status === 404 && view.view !== "none") {
      // The view no longer exists: say so, then follow only the lists.
      finish();
      sendEvent("gone", { reason: "Contenuto non trovato." });
      view = { view: "none" };
      return reopen();
    }
    if (!response.ok || !response.body) return fail(s);

    const reader = response.body.getReader();
    const decoder = new TextDecoder(); // keeps a character split between two chunks
    let buffer = "";
    for (;;) {
      const { value, done } = await reader.read();
      if (stream !== s) return;
      if (done) break;
      touch(s);
      // A CRLF split between two chunks stays until the next one arrives.
      buffer = (buffer + decoder.decode(value, { stream: true })).replace(/\r\n/g, "\n");
      let at;
      while ((at = buffer.indexOf("\n\n")) >= 0) {
        const block = buffer.slice(0, at);
        buffer = buffer.slice(at + 2);
        dispatch(s, block);
        if (stream !== s) return;
      }
    }
    fail(s);
  }

  function dispatch(s, block) {
    let name = "message", data = "";
    for (const line of block.split("\n")) {
      if (line.startsWith("event:")) name = line.slice(6).trim();
      else if (line.startsWith("data:")) data = data ? `${data}\n${line.slice(5).replace(/^ /, "")}` : line.slice(5).replace(/^ /, "");
    }
    let body;
    try {
      body = JSON.parse(data);
    } catch {
      return; // heartbeats (lines with ":") and broken data
    }
    if (name === "hello") {
      if (typeof body?.canWrite === "boolean") canWrite = body.canWrite;
      s.live = true;
      attempt = 0;
      clearTimeout(graceTimer);
      clearTimeout(offlineTimer);
      graceTimer = offlineTimer = 0;
      setState("live");
    } else if (name === "overview" && body?.version != null) {
      overview = body.version;
    } else if (name === "access" && typeof body?.canWrite === "boolean") {
      canWrite = body.canWrite;
    }
    sendEvent(name, body);
    if (stream !== s) return;
    if (name === "bye") {
      if (body?.reason === "revoked") unlinked();
      close(BYE[body?.reason] || CLOSED_BY_MAC);
    }
  }

  // Visibility: a hidden page makes no attempts; a visible one reconnects at once.
  function hide() {
    finish();
    clearTimers();
  }

  function show() {
    if (view && !ended && !document.hidden) reopen();
  }

  function follow(next) {
    view = { ...next };
    reopen();
  }

  function refresh() {
    if (view) reopen();
  }

  function stop() {
    ended = true;
    finish();
    clearTimers();
  }

  function start(options) {
    keyOf = options.key;
    sendEvent = options.onEvent;
    sendState = options.onState;
    unlinked = options.onUnlinked || unlinked;
    patience = options.patience || patience;
    document.addEventListener("visibilitychange", () => (document.hidden ? hide() : show()));
    addEventListener("pageshow", (event) => {
      if (event.persisted) show();
    });
    addEventListener("online", () => show());
    sendState(state);
  }

  // ---- Actions ----
  function newId() {
    // crypto.randomUUID does not exist on plain HTTP; getRandomValues does.
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
  }

  // An answer is an object with a state, or one of the bare words of the contract.
  function reply(text) {
    const word = text.trim();
    if (/^(running|done|refused|unknown|interrupted)$/.test(word)) return { state: word };
    try {
      const value = JSON.parse(text);
      return value && typeof value.state === "string" ? value : null;
    } catch {
      return null;
    }
  }

  async function call(path, init, ms) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), ms);
    try {
      const response = await fetch(path, {
        ...init,
        cache: "no-store",
        headers: { ...init.headers, Authorization: `Bearer ${keyOf()}` },
        signal: controller.signal,
      });
      return { status: response.status, text: await response.text() };
    } finally {
      clearTimeout(timer);
    }
  }

  const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  // The POST was not answered, or the Mac is still working: ask for the outcome.
  // The POST itself is never sent again.
  async function settle(id) {
    const started = Date.now();
    let failingSince = 0;
    for (;;) {
      let answer = null;
      try {
        const response = await call(`/api/action?id=${id}`, {}, QUESTION_TIMEOUT);
        if (response.status === 200) answer = reply(response.text);
      } catch {
        answer = null;
      }
      if (answer) {
        failingSince = 0;
        if (answer.state !== "running") return answer;
        if (Date.now() - started >= 60000) return { state: "lost" };
        await pause(1000);
      } else {
        if (!failingSince) failingSince = Date.now();
        if (Date.now() - failingSince >= patience) return { state: "lost" };
        await pause(2000);
      }
    }
  }

  async function perform(name, params) {
    const id = newId();
    const body = JSON.stringify({ id, name, params });
    let answer = null;
    try {
      const response = await call("/api/action", { method: "POST", headers: { "Content-Type": "application/json" }, body }, ACTION_TIMEOUT);
      if (response.status === 403) {
        canWrite = false;
        return { state: "refused", code: "readOnly", message: READ_ONLY };
      }
      if (response.status === 401) return { state: "refused", code: "unlinked", message: UNLINKED_ACTION };
      if (response.status === 200) answer = reply(response.text);
    } catch {
      answer = null;
    }
    if (answer && answer.state !== "running") return answer;
    return settle(id);
  }

  // Never rejects: whatever goes wrong, the outcome is "lost".
  async function act(name, params = {}) {
    try {
      return await perform(name, params);
    } catch {
      return { state: "lost" };
    }
  }

  window.Live = {
    start,
    follow,
    refresh,
    stop,
    act,
    get canWrite() {
      return canWrite;
    },
    get state() {
      return state;
    },
  };
})();
