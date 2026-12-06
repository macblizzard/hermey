// Hermey Sign-in — the browser half of a login card.
//
// The bridge sends {type:"fill", fields:[{name, value}]} and this puts the values on the page. It never
// reports what they were: the reply is {id, ok}. Nothing here logs a value, stores one, or sends one
// anywhere except into the form.
//
// Connection: loopback WebSocket to the bridge. No native-messaging host, so there is nothing to install
// per browser and no second credential to leak. If the bridge is down the worker retries with backoff.
//
// The port is **hermeyd's browser channel** — its own listener, `HERMEYD_BROWSER_PORT`, 8790 by
// default — not the service port (8788) and not the retired Python bridge's 8787. Dialling the wrong
// one registers nothing: `/v1/browser/targets` stays empty and every card fails with "no browser
// connected". The installer writes the host's real port into `chrome.storage.local.browserPort`.

const DEFAULT_BROWSER_PORT = 8790;
let browserPort = DEFAULT_BROWSER_PORT;
const bridgeUrl = () => `ws://127.0.0.1:${browserPort}/v1/browser/ws`;
const RETRY_MIN_MS = 1000;
const RETRY_MAX_MS = 30000;
// While the worker is awake, a ping every 20 s: MV3 parks an idle worker and that drops the socket
// mid-login. The alarm below wakes it again, but the minimum repeating period there is a minute, so
// this is what keeps a live login from ever seeing the gap.
const KEEPALIVE_MS = 20000;

let socket = null;
let retryMs = RETRY_MIN_MS;
let lastError = "";

// Runs in the page. Kept as a standalone function so chrome.scripting can serialise it.
function fillFields(fields) {
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const setValue = (el, value) => {
    const proto = el instanceof HTMLTextAreaElement
      ? HTMLTextAreaElement.prototype
      : HTMLInputElement.prototype;
    // The native setter, then the events a framework listens for. Plain `el.value = …` leaves React
    // and friends believing the field is still empty, which looks exactly like a rejected password.
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    el.focus();
  };
  const OTP =
    "input[autocomplete*=one-time-code i], input[name*=otp i], input[name*=code i]," +
    " input[id*=otp i], input[id*=token i]";
  const pickers = {
    password: "input[type=password]",
    username:
      "input[type=text], input[type=email], input[name*=user i], input[name*=email i]," +
      " input[id*=user i], input[id*=email i]",
    // A card may name its fields `email` (opencode.ai asks for one), and the password picker is the
    // wrong place for it: it typed an address into nothing and the login looked half-done.
    email:
      "input[type=email], input[autocomplete*=email i], input[name*=email i]," +
      " input[id*=email i], input[type=text]",
    "one-time code": OTP,
    // Same boxes, under the names a bot reaches for.
    otp: OTP,
    code: OTP,
    totp: OTP,
  };
  const typed = [];
  for (const field of fields) {
    if (!field || !field.name || !field.value) continue;
    if (field.name === "choice") {
      const wanted = String(field.value).toLowerCase();
      const clickable = Array.from(
        document.querySelectorAll("button, a, [role=button], input[type=submit]")
      ).filter(visible);
      const match = clickable.find((el) =>
        (el.innerText || el.value || "").toLowerCase().includes(wanted)
      );
      if (match) {
        match.click();
        typed.push(field.name);
      }
      continue;
    }
    // A one-time code is often six boxes, not one field (Doctolib's Keycloak does exactly this). Typing
    // the whole code into the first box is silently wrong, so spread it when the page asks that way.
    if (field.name === "one-time code") {
      const boxes = Array.from(document.querySelectorAll(
        'input[autocomplete*=one-time-code i], input[name*=otp i], input[id*=otp i]'
      )).filter(visible);
      const chars = String(field.value).replace(/\s/g, "").split("");
      if (boxes.length > 1 && chars.length >= 1) {
        const perBox = boxes.length >= chars.length
          ? chars.map((c) => c)
          : [chars.join("")];
        boxes.forEach((box, index) => {
          if (perBox[index] !== undefined) setValue(box, perBox[index]);
        });
        typed.push(field.name);
        continue;
      }
    }
    const selector = pickers[field.name] || "input[type=text]";
    const el = Array.from(document.querySelectorAll(selector)).filter(visible)[0];
    if (el) {
      setValue(el, field.value);
      typed.push(field.name);
    }
  }
  // A count and the names it set, never a value: the host reports what actually landed, so a page
  // with no matching field is a failure instead of a success that looks like one.
  return { filled: typed.length, set: typed };
}


// Reports what the active page shows, so a scripted login can decide the next step without the bot
// reading the page itself: how many password boxes, whether a one-time code is being asked for, and the
// visible buttons with their text.
function probePage() {
  // Semantic, not textual: a login form is recognised by its fields (autocomplete/type) and its submit
  // control, and the way in is a link whose href says login. Matching button TEXT only works on sites you
  // have already seen, in the language you happen to speak — it does not generalise, and it filled a search
  // box on one site because "a visible text field" was the whole test.
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const inputs = Array.from(document.querySelectorAll("input")).filter(visible);
  const describe = (el) => ({
    type: el.type || "text",
    name: el.name || el.id || "",
    autocomplete: (el.autocomplete || "").toLowerCase(),
    placeholder: el.placeholder || "",
  });
  const fields = inputs.map(describe);
  const isSearch = (f) => f.type === "search" || /^(q|s|query|search|term)$/i.test(f.name) ||
    /search|suche|recherche/i.test(f.name + " " + f.placeholder);
  const isUsername = (f) =>
    !isSearch(f) && (f.autocomplete.includes("username") || f.type === "email" ||
      /email|user|login|identifier|e-?mail/i.test(f.name + " " + f.placeholder));
  const isOtp = (f) => f.autocomplete.includes("one-time-code") || /otp|code|token/i.test(f.name);
  const form = document.querySelector("form");
  const submit = form
    ? form.querySelector('button[type=submit], input[type=submit], button:not([type])')
    : document.querySelector('button[type=submit], input[type=submit]');
  const links = Array.from(document.querySelectorAll("a[href]"))
    .filter(visible)
    .map((a) => ({ text: (a.innerText || "").trim().slice(0, 40), href: a.getAttribute("href") || "" }))
    .filter((l) => /log ?in|sign ?in|anmelden|einloggen|connexion|accedi|auth|sso|oauth/i
      .test(l.href + " " + l.text))
    .slice(0, 6);
  return {
    url: location.href,
    title: document.title,
    formPresent: Boolean(form),
    // Deliberately narrow: a page with text boxes is not a sign-in page. Doctolib's homepage has a search
    // form with two, and treating that as a login form put the owner's email into a search field.
    usernameFields: fields.filter(isUsername).length,
    searchFields: fields.filter(isSearch).length,
    buttons: Array.from(document.querySelectorAll("button, a[role=button]")).filter(visible)
      .map((b) => (b.innerText || "").trim().slice(0, 30)).filter(Boolean).slice(0, 8),
    passwordFields: inputs.filter((el) => el.type === "password").length,
    otpBoxes: fields.filter(isOtp).length,
    submitLabel: submit ? (submit.innerText || submit.value || "").trim().slice(0, 30) : "",
    loginLinks: links,
    fields: fields.slice(0, 8),
  };
}

// Follow an auth-ish link by its href rather than its label, so the language of the page does not matter.
function clickHref(hrefPart) {
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const wanted = String(hrefPart || "").toLowerCase();
  const link = Array.from(document.querySelectorAll("a[href]")).filter(visible)
    .find((a) => ((a.getAttribute("href") || "") + " " + (a.innerText || "")).toLowerCase().includes(wanted));
  if (!link) return false;
  link.click();
  return true;
}

// Submit the form the way a human would: its own submit control, else Enter in the field.
function submitForm() {
  const form = document.querySelector("form");
  const control = form
    ? form.querySelector('button[type=submit], input[type=submit], button:not([type])')
    : null;
  if (control) { control.click(); return true; }
  const field = Array.from(document.querySelectorAll("input")).find((el) => el.offsetParent !== null);
  if (field) {
    field.focus();
    form?.requestSubmit ? form.requestSubmit() : null;
    return true;
  }
  return false;
}

// Clicks the first visible button whose text matches, so a login can advance a step. Matching is on the
// page's own labels — the caller passes a locale it expects to see.
function clickButton(match) {
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const wanted = String(match || "").toLowerCase();
  const candidates = Array.from(document.querySelectorAll("button, input[type=submit], a[role=button]"))
    .filter(visible)
    .map((el) => ({ el, text: (el.innerText || el.value || "").trim().toLowerCase() }))
    .filter((row) => row.text && row.text.includes(wanted));
  if (!candidates.length) return false;
  candidates[0].el.click();
  return true;
}

async function applyFill(fields) {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  if (!tab || tab.id === undefined) return { ok: false, filled: 0, set: [] };
  const [result] = await chrome.scripting.executeScript({
    target: { tabId: tab.id },
    func: fillFields,
    args: [fields],
  });
  const out = (result && result.result) || { filled: 0, set: [] };
  // `filled` is the number of fields that really took a value. Zero is a failure the caller must see:
  // it is the difference between "the password is in the box" and "this page has no password box yet".
  return { ok: out.filled > 0, filled: out.filled, set: out.set || [] };
}

function send(payload) {
  if (socket && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(payload));
}

function connect() {
  if (socket && (socket.readyState === WebSocket.OPEN || socket.readyState === WebSocket.CONNECTING)) {
    return;
  }
  try {
    socket = new WebSocket(bridgeUrl());
  } catch (err) {
    scheduleRetry();
    return;
  }
  socket.onopen = () => {
    retryMs = RETRY_MIN_MS;
    lastError = "";
    chrome.storage.local.set({ connected: true });
    send({ type: "hello", label: (navigator.userAgent || "browser").slice(0, 60) });
  };
  socket.onmessage = async (event) => {
    let message;
    try {
      message = JSON.parse(event.data);
    } catch (err) {
      return;
    }
    if (!message.type || !message.id) return;
    // Answer immediately, before touching the page: a ping that returns proves the socket and the
    // listener are alive, which separates "messages are not arriving" from "this branch is failing".
    if (message.type === "ping") {
      send({ id: message.id, ok: true, ready: true });
      return;
    }
    let reply = { ok: false };
    try {
      if (message.type === "fill") {
        const out = await applyFill(message.fields || []);
        reply = { ok: out.ok, filled: out.filled, set: out.set };
      } else if (message.type === "probe") {
        const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
        const [out] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: probePage });
        reply = { ok: true, page: (out && out.result) || null };
      } else if (message.type === "goto") {
        const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
        await chrome.tabs.update(tab.id, { url: String(message.url || "") });
        reply = { ok: true };
      } else if (message.type === "clickHref") {
        const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
        const [out] = await chrome.scripting.executeScript({
          target: { tabId: tab.id }, func: clickHref, args: [message.match || ""],
        });
        reply = { ok: Boolean(out && out.result) };
      } else if (message.type === "submit") {
        const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
        const [out] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: submitForm });
        reply = { ok: Boolean(out && out.result) };
      } else if (message.type === "click") {
        const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
        const [out] = await chrome.scripting.executeScript({
          target: { tabId: tab.id }, func: clickButton, args: [message.match || ""],
        });
        reply = { ok: Boolean(out && out.result) };
      }
    } catch (err) {
      reply = { ok: false };
    }
    // The reply carries the id, a boolean and, for a probe, the page's shape. Never a value.
    send({ id: message.id, ...reply });
  };
  socket.onclose = () => {
    chrome.storage.local.set({ connected: false });
    discoverPort();
    scheduleRetry();
  };
  socket.onerror = () => {
    lastError = "bridge unreachable";
    chrome.storage.local.set({ connected: false, lastError });
    discoverPort();
  };
}

// A host that moved `HERMEYD_BROWSER_PORT` should not need a support ticket: the service port
// publishes the real one on `/v1/health`. Asked once, and only after the default port was quiet.
let portAsked = false;
async function discoverPort() {
  if (portAsked) return;
  portAsked = true;
  try {
    const reply = await fetch("http://127.0.0.1:8788/v1/health", { cache: "no-store" });
    const body = await reply.json();
    const port = Number(body && body.browser_port);
    if (Number.isInteger(port) && port > 0 && port !== browserPort) {
      browserPort = port;
      retryMs = RETRY_MIN_MS;
      connect();
    }
  } catch (err) {
    // hermeyd is not up at all; the retry loop already covers that, and the next attempt asks again.
    portAsked = false;
  }
}

function scheduleRetry() {
  setTimeout(connect, retryMs);
  retryMs = Math.min(retryMs * 2, RETRY_MAX_MS);
}

chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
// One minute is Chrome's minimum for a repeating alarm. Half a minute is silently refused, which left the
// worker with no way back after MV3 suspended it — the socket then dropped and stayed dropped until some
// other event happened to wake it.
chrome.alarms?.create?.("hermey-keepalive", { periodInMinutes: 1 });
chrome.alarms?.onAlarm?.addListener((alarm) => {
  if (alarm.name === "hermey-keepalive") connect();
});
// The host's real port wins over the built-in default. Read before the first connect so a host that
// moved `HERMEYD_BROWSER_PORT` never gets a socket to a closed port.
chrome.storage?.local?.get?.("browserPort", (stored) => {
  const port = Number(stored && stored.browserPort);
  if (Number.isInteger(port) && port > 0) browserPort = port;
  connect();
});
// Keep the socket from looking idle while the worker is awake (see KEEPALIVE_MS).
setInterval(() => {
  if (socket && socket.readyState === WebSocket.OPEN) {
    send({ type: "ping", id: `keepalive-${Date.now()}` });
  }
}, KEEPALIVE_MS);
