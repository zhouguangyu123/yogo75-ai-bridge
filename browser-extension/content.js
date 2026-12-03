(() => {
  const host = location.hostname.toLowerCase();
  const SITE = host.includes("gemini.google.com")
    ? "gemini"
    : host.includes("chatgpt.com") || host.includes("chat.openai.com")
      ? "chatgpt"
      : "";

  if (!SITE) return;
  document.documentElement.dataset.yogoBridge = SITE;

  function isVisible(el) {
    if (!el || el.disabled || el.getAttribute("aria-disabled") === "true") return false;
    const style = getComputedStyle(el);
    if (style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 4 && rect.height > 4;
  }

  function queryFirst(selectors) {
    for (const sel of selectors) {
      const nodes = document.querySelectorAll(sel);
      for (const n of nodes) {
        const btn = n.closest("button") || n;
        if (isVisible(btn)) return btn;
      }
    }
    return null;
  }

  function findStopButton() {
    if (SITE === "gemini") {
      return queryFirst([
        'button[aria-label*="Stop" i]',
        'button[aria-label*="停止"]',
        'button[aria-label*="取消"]',
        'button.send-button.stop',
        'button .stop-icon',
        'mat-icon[fonticon="stop"]',
        'mat-icon[fonticon="stop_circle"]',
        'mat-icon[data-mat-icon-name="stop"]',
      ]);
    }
    return queryFirst([
      'button[data-testid="stop-button"]',
      'button[aria-label*="Stop streaming" i]',
      'button[aria-label*="Stop generating" i]',
      'button[aria-label*="停止"]',
    ]);
  }

  function findSendButton() {
    if (SITE === "gemini") {
      return queryFirst([
        'button[aria-label*="Send" i]:not(.stop)',
        'button[aria-label*="发送"]:not(.stop)',
        'button.send-button:not(.stop)',
        'mat-icon[fonticon="send"]',
      ]);
    }
    return queryFirst([
      'button[data-testid="send-button"]',
      'button[aria-label*="Send prompt" i]',
      'button[aria-label*="发送"]',
    ]);
  }

  function findVoiceButton() {
    if (SITE === "gemini") {
      return queryFirst([
        'button[aria-label*="Microphone" i]',
        'button[aria-label*="麦克风"]',
        'button[aria-label*="语音"]',
        'button[aria-label*="Voice" i]',
        'button[aria-label*="Live" i]',
        'button[aria-label*="实时对话"]',
        'mat-icon[fonticon="mic"]',
        'mat-icon[data-mat-icon-name="mic"]',
        'mat-icon[fonticon="gemini_live"]',
        'mat-icon[data-mat-icon-name="gemini_live"]',
      ]);
    }
    return queryFirst([
      'button[data-testid="composer-speech-button"]',
      'button[aria-label*="Dictate" i]',
      'button[aria-label*="听写"]',
      'button[aria-label*="语音"]',
      'button[aria-label*="Microphone" i]',
      'button[aria-label*="voice" i]',
    ]);
  }

  function findComposer() {
    const selectors = SITE === "gemini"
      ? [
          'div.ql-editor[contenteditable="true"]',
          'rich-textarea [contenteditable="true"]',
          '[contenteditable="true"][role="textbox"]',
        ]
      : [
          "#prompt-textarea",
          'div[contenteditable="true"][id="prompt-textarea"]',
          'textarea[data-id="root"]',
          'div[contenteditable="true"]',
        ];
    for (const sel of selectors) {
      const el = document.querySelector(sel);
      if (el) return el;
    }
    return null;
  }

  function hasErrorBanner() {
    const errNode = document.querySelector(
      '[role="alert"], .error-message, .text-token-text-danger, [data-testid*="error" i]'
    );
    if (!errNode) return false;
    const rect = errNode.getBoundingClientRect();
    return rect.width > 10 && rect.height > 10;
  }

  let currentState = "";
  let settleTimer = null;
  let scanTimer = null;
  let lastHeartbeat = 0;

  function sendState(state, detail) {
    const now = Date.now();
    if (state === currentState && !(state === "running" && now - lastHeartbeat >= 45000)) {
      return;
    }
    currentState = state;
    if (state === "running") {
      lastHeartbeat = now;
    }
    try {
      chrome.runtime.sendMessage({
        type: "YOGO_STATE",
        site: SITE,
        state,
        detail: detail || SITE,
      });
    } catch (_) {}
  }

  function evaluateDomState() {
    const stopBtn = findStopButton();
    if (stopBtn) {
      if (settleTimer) {
        clearTimeout(settleTimer);
        settleTimer = null;
      }
      sendState("running", `${SITE}:stop_visible`);
      return;
    }

    if (currentState === "running" && !settleTimer) {
      settleTimer = setTimeout(() => {
        settleTimer = null;
        if (findStopButton()) {
          sendState("running", `${SITE}:stop_still_visible`);
          return;
        }
        if (hasErrorBanner()) {
          sendState("error", `${SITE}:error_banner`);
        } else {
          sendState("success", `${SITE}:completed`);
        }
      }, 600);
    }
  }

  const observer = new MutationObserver(() => {
    if (scanTimer) return;
    scanTimer = setTimeout(() => {
      scanTimer = null;
      evaluateDomState();
    }, 150);
  });

  if (document.body) {
    observer.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["aria-label", "class", "disabled", "data-testid"],
    });
  }

  setInterval(() => {
    if (currentState === "running") {
      evaluateDomState();
    }
  }, 15000);

  function triggerEnterSubmit(composer) {
    if (!composer) return false;
    composer.focus();
    const evOpts = {
      key: "Enter",
      code: "Enter",
      keyCode: 13,
      which: 13,
      bubbles: true,
      cancelable: true,
    };
    composer.dispatchEvent(new KeyboardEvent("keydown", evOpts));
    composer.dispatchEvent(new KeyboardEvent("keyup", evOpts));
    return true;
  }

  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || msg.type !== "YOGO_ACTION") return false;
    if (msg.action === "voice") {
      const btn = findVoiceButton();
      if (btn) {
        btn.click();
        sendResponse({ ok: true, action: "voice", via: "button" });
      } else {
        sendResponse({ ok: false, action: "voice", error: "voice_button_not_found" });
      }
      return true;
    }

    if (msg.action === "smart_send_or_stop") {
      const stopBtn = findStopButton();
      if (stopBtn) {
        stopBtn.click();
        sendResponse({ ok: true, action: "stop", via: "button" });
        return true;
      }
      const sendBtn = findSendButton();
      if (sendBtn) {
        sendBtn.click();
        sendResponse({ ok: true, action: "send", via: "button" });
        return true;
      }
      const composer = findComposer();
      const sent = triggerEnterSubmit(composer);
      sendResponse({ ok: sent, action: "send", via: sent ? "enter" : "not_found" });
      return true;
    }

    sendResponse({ ok: false, error: `unknown_action:${msg.action}` });
    return true;
  });

  function pingFocus() {
    try {
      chrome.runtime.sendMessage({ type: "YOGO_FOCUS_PING", site: SITE });
    } catch (_) {}
  }

  window.addEventListener("focus", pingFocus);
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) pingFocus();
  });

  pingFocus();
  evaluateDomState();
})();
