/*
 * EME SalesBot embed: a corner button that opens the sales chat on any website.
 *
 *   <script src="https://eme.world/site/salesbot/embed.js" data-profile="PROFILE_ID" async></script>
 *
 * Script attributes (all optional):
 *   data-profile id of the sales emeprofile that answers (required)
 *   data-label   text on the button (default "Chat with <salesperson's name>")
 *   data-open    open on arrival, on screens at least 900px wide
 *
 * On the page:
 *   - Any element with  data-chat-open                 opens the chat.
 *   - Add               data-prompt="Question text"    to also send that message.
 *   - window.emeChat.open(prompt?), .close(), .send(text)
 *   - Every message sent this way fires "eme-chat:send" on window, with event.detail.text.
 */
(function () {
  "use strict";

  var script = document.currentScript;
  if (!script || window.emeChat) return;

  var appUrl = new URL("index.html", script.src);
  var profile = script.getAttribute("data-profile");
  if (!profile) {
    console.error("EME chat: add data-profile=\"<sales profile id>\" to the embed script");
    return;
  }
  var customLabel = script.getAttribute("data-label");
  var autoOpen = script.hasAttribute("data-open");
  appUrl.searchParams.set("profile", profile);
  appUrl.searchParams.set("embed", location.origin);

  var CSS =
    ":host { all: initial; }" +
    ".launch { position: fixed; right: 22px; bottom: 22px; z-index: 2147483000; display: inline-flex; align-items: center; gap: 10px;" +
    "  padding: 12px 18px 12px 14px; border: 0; border-radius: 999px; background: #0a1a33; color: #eef1f7;" +
    "  font: 500 15px/1 Jost, system-ui, sans-serif; cursor: pointer; box-shadow: 0 10px 28px rgba(10,26,51,.28);" +
    "  transition: transform .15s ease, box-shadow .15s ease; }" +
    ".launch:hover { transform: translateY(-2px); box-shadow: 0 14px 32px rgba(10,26,51,.34); }" +
    ".launch:focus-visible { outline: 3px solid #8fa8d8; outline-offset: 3px; }" +
    ".launch svg { width: 22px; height: 22px; flex: none; }" +
    ".launch img { width: 34px; height: 34px; margin: -6px 0 -6px -6px; border-radius: 50%; object-fit: cover; flex: none; border: 2px solid #eef1f7; }" +
    ".launch img ~ svg { display: none; }" +
    ".launch[aria-expanded='true'] { display: none; }" +
    ".panel { position: fixed; right: 22px; bottom: 22px; z-index: 2147483001; width: 380px; max-width: calc(100vw - 24px);" +
    "  height: 560px; max-height: calc(100vh - 44px); overflow: hidden; background: #f7f6f4; border-radius: 16px;" +
    "  box-shadow: 0 24px 60px rgba(10,26,51,.32); }" +
    ".panel[hidden] { display: none; }" +
    ".panel iframe { display: block; width: 100%; height: 100%; border: 0; }" +
    "@media (max-width: 520px) {" +
    "  .launch { right: 14px; bottom: 14px; }" +
    "  .panel { right: 0; bottom: 0; width: 100vw; max-width: 100vw; height: 100vh; height: 100dvh; max-height: 100dvh; border-radius: 0; }" +
    "}" +
    "@media (prefers-reduced-motion: reduce) { .launch { transition: none; } }" +
    "@media print { .launch, .panel { display: none !important; } }";

  var launcher, panel, frame;
  var ready = false; // the chat in the iframe is connected and can take messages
  var queue = [];

  // The salesperson's picture on the button. Asks for the name and picture only, so no chat is started.
  // Without an answer the button keeps its icon.
  var salesperson = null;
  function loadSalesperson() {
    var url = new URL("/site/mediadb/services/chat/publicsalesperson.json", script.src);
    url.searchParams.set("profile", profile);
    fetch(url.href)
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        salesperson = data && data.salesperson;
        showSalesperson();
      })
      .catch(function () {});
  }

  // "Chat with <name>" once the name is known, "Chat" until then
  function label() {
    if (customLabel) return customLabel;
    return salesperson && salesperson.name ? "Chat with " + salesperson.name : "Chat";
  }

  function setLabel() {
    launcher.querySelector("span").textContent = label();
    panel.setAttribute("aria-label", label());
    if (frame) frame.title = label();
  }

  function showSalesperson() {
    if (!launcher || !salesperson) return;
    setLabel();
    if (!salesperson.avatar || launcher.querySelector("img")) return;
    var face = document.createElement("img");
    face.alt = "";
    face.addEventListener("error", function () { face.remove(); });
    face.src = new URL(salesperson.avatar, script.src).href;
    launcher.insertBefore(face, launcher.firstChild);
  }

  function build() {
    if (launcher) return;
    var host = document.createElement("div");
    var root = host.attachShadow({ mode: "open" });
    var style = document.createElement("style");
    style.textContent = CSS;

    launcher = document.createElement("button");
    launcher.type = "button";
    launcher.className = "launch";
    launcher.setAttribute("aria-expanded", "false");
    launcher.innerHTML =
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' +
      '<path d="M4 5h16v11H9l-5 4z"/><path d="M8 10h8M8 13h5"/></svg><span></span>';
    launcher.addEventListener("click", function () { open(); });

    panel = document.createElement("div");
    panel.className = "panel";
    panel.setAttribute("role", "dialog");
    panel.hidden = true;
    panel.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });

    root.appendChild(style);
    root.appendChild(launcher);
    root.appendChild(panel);
    document.body.appendChild(host);
    setLabel();
    showSalesperson();
  }

  function show() {
    build();
    // Loaded on first open only, so a page view alone never starts a chat
    if (!frame) {
      frame = document.createElement("iframe");
      frame.title = label();
      frame.allow = "clipboard-write";
      frame.src = appUrl.href;
      panel.appendChild(frame);
    }
    panel.hidden = false;
    launcher.setAttribute("aria-expanded", "true");
  }

  function post(text) {
    frame.contentWindow.postMessage({ type: "eme-chat:send", text: text }, appUrl.origin);
  }

  function send(text) {
    text = (text || "").trim();
    if (!text) return;
    show();
    if (ready) post(text); else queue.push(text);
    window.dispatchEvent(new CustomEvent("eme-chat:send", { detail: { text: text } }));
  }

  function open(prompt) {
    show();
    if (prompt) send(prompt); else frame.focus();
  }

  function close() {
    if (!panel || panel.hidden) return;
    panel.hidden = true;
    launcher.setAttribute("aria-expanded", "false");
    launcher.focus();
  }

  window.addEventListener("message", function (e) {
    if (!frame || e.source !== frame.contentWindow || e.origin !== appUrl.origin || !e.data) return;
    if (e.data.type === "eme-chat:ready") {
      ready = true;
      queue.splice(0).forEach(post);
    } else if (e.data.type === "eme-chat:close") {
      close();
    }
  });

  document.addEventListener("click", function (e) {
    var trigger = e.target.closest && e.target.closest("[data-chat-open]");
    if (!trigger) return;
    e.preventDefault();
    open(trigger.getAttribute("data-prompt"));
  });

  window.emeChat = { open: open, close: close, send: send };

  function start() {
    build();
    loadSalesperson();
    // open on arrival; small screens keep the button so the page stays readable
    if (autoOpen && window.matchMedia("(min-width: 900px)").matches) show();
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
  else start();
})();
