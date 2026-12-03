(() => {
  // A dynamic registration and immediate injection may meet in the same document.
  if (globalThis.__yogoContentStarted) return;
  globalThis.__yogoContentStarted = true;

  const SITE_ADAPTERS = {
    gemini: {
      stop: ["button.send-button.stop", "button .stop-icon", 'mat-icon:is([fonticon="stop"], [fonticon="stop_circle"], [data-mat-icon-name="stop"])'],
      send: ["button.send-button:not(.stop)", 'mat-icon[fonticon="send"]'],
      voice: ['mat-icon:is([fonticon="mic"], [data-mat-icon-name="mic"], [fonticon="gemini_live"], [data-mat-icon-name="gemini_live"])'],
      composer: ["rich-textarea [contenteditable=true]", ".ql-editor[contenteditable=true]"],
      badge: ["thinking-indicator", 'model-thoughts[aria-busy="true"]'],
    },
    chatgpt: {
      stop: ['[data-testid="stop-button"]'], send: ['[data-testid="send-button"]'],
      voice: ['[data-testid="composer-speech-button"]', '[data-testid="composer-voice-button"]'],
      composer: ["#prompt-textarea", 'textarea[data-id="root"]'],
      badge: ['[data-testid="reasoning-status"][aria-busy="true"]'],
      error: [".text-token-text-danger"],
    },
    claude: {
      stop: ['[data-testid="stop-response"]'], send: ['[data-testid="send-button"]'],
      voice: ['[data-testid="voice-input-button"]'], composer: [".ProseMirror[contenteditable=true]"],
      badge: ['[data-testid="thinking-block"][data-is-streaming="true"]'],
    },
    deepseek: {
      stop: ['[data-testid="stop-generation"]', ".ds-icon-button.stop-button"],
      send: ['[data-testid="send-button"]', ".ds-icon-button.send-button"], composer: ["#chat-input"],
      badge: ['[class*="thinking" i][data-loading="true"]'],
    },
    kimi: {
      stop: [".stop-button", ".stop-btn"], send: [".send-button", ".send-btn"],
      voice: [".voice-input-button"], composer: [".chat-input-editor[contenteditable=true]"],
    },
    doubao: {
      stop: ['[data-testid="chat_input_local_break_button"]'], send: ['[data-testid="chat_input_send_button"]'],
      voice: ['[data-testid="chat_input_voice_button"]'], composer: ['textarea[data-testid="chat_input_input"]'],
    },
    perplexity: {
      stop: ['[data-testid="stop-generating"]'], send: ['[data-testid="submit-button"]'],
      voice: ['[data-testid="voice-mode-button"]'], composer: ["#ask-input", 'textarea[placeholder*="Ask" i]'],
    },
    grok: {
      stop: ['[data-testid="stop-button"]'], send: ['[data-testid="send-button"]'],
      voice: ['[data-testid="voice-mode-button"]'], composer: ['textarea[aria-label*="Grok" i]'],
    },
    aistudio: {
      stop: ['ms-run-button button[aria-label*="stop" i]', 'ms-run-button .stop-icon'],
      send: ['ms-run-button button', 'button[aria-label="Run" i]'],
      voice: ['button[aria-label*="microphone" i]'], composer: ["ms-prompt-input-wrapper textarea"],
    },
    qianwen: {
      stop: ['[data-testid="stop-answer"]', '[class*="stopButton"]'], send: ['[data-testid="send-button"]', '[class*="sendButton"]'],
      voice: ['[class*="voiceInputButton"]'], composer: ["textarea#chat-input", ".tiptap[contenteditable=true]"],
    },
    yuanbao: {
      stop: [".agent-chat__input-box__stop", ".agent-chat__input-box__stop-button"],
      send: [".agent-chat__input-box__send", ".agent-chat__input-box__send-btn"],
      voice: [".agent-chat__input-box__voice"], composer: [".ql-editor[contenteditable=true]"],
    },
    custom: {},
  };

  const CONTROLS = 'button, [role="button"], input[type="submit"], input[type="button"]';
  const GENERIC = {
    stop: ['[data-testid="stop-button"]', '[data-action="stop"]', 'button.stop-button'],
    send: ['[data-testid="send-button"]', '[data-action="send"]', 'button.send-button:not(.stop)'],
    voice: ['[data-action="voice"]', '[data-testid="voice-button"]'],
    composer: ['[contenteditable="true"][role="textbox"]', "textarea", '[contenteditable="true"]'],
    badge: ['[data-state="thinking" i]', '[data-status="thinking" i]', '[data-state="reasoning" i]',
      '[data-thinking="true"]', '[data-testid="thinking-indicator"]', '[data-testid="reasoning-indicator"]',
      '.thinking-badge.active', '.thinking-indicator.active', '[data-testid="thinking-badge"][data-active="true"]'],
    error: ['.error-message', '[data-testid*="error" i]', '[data-status="error"]'],
  };
  const NAMES = {
    stop: /^(?:stop(?:$| (?:generat|stream|respon|answer|output|run))|cancel (?:generation|response)|停止(?:$|生成|回答|输出|响应|回复|运行)|中[停止]生成|结束生成)/i,
    send: /^(?:send(?:$| (?:message|prompt|query|request))|submit(?:$| (?:prompt|query))|发送|提问|提交问题)/i,
    voice: /(?:microphone|dictat|voice(?: input| mode| chat)?|speech input|^live$|麦克风|语音|听写|实时对话)/i,
  };
  const THINKING_TEXT = /^(?:(?:deep\s+)?think(?:ing)?\b|reasoning\b|clarifying\b|正在思考|深度思考|思考中|正在推理|推理中|正在澄清)/i;
  const INACTIVE = '[data-active="false"], [data-state="idle"], [data-state="complete"], [data-state="completed"], [data-is-streaming="false"]';
  const NON_STATUS = 'button, [role="button"], [role="switch"], summary, textarea, [contenteditable="true"], .markdown, [data-message-author-role="user"], pre, code, script, style';

  function visible(el) {
    if (!el || el.closest('[hidden], [inert], [aria-hidden="true"]')) return false;
    const rect = el.getBoundingClientRect();
    if (rect.width <= 2 || rect.height <= 2) return false;
    const css = getComputedStyle(el);
    return css.display !== "none" && css.visibility !== "hidden" && css.opacity !== "0";
  }

  function first(selectors, accept, control = false) {
    for (const selector of selectors) {
      for (const node of document.querySelectorAll(selector)) {
        const el = control ? node.closest(CONTROLS) || node : node;
        if (accept(el)) return el;
      }
    }
    return null;
  }

  function available(el) {
    return !el.matches(":disabled") && !el.closest('[aria-disabled="true"]') && visible(el);
  }

  function labelledControl(kind) {
    for (const el of document.querySelectorAll(CONTROLS)) {
      const labels = [el.getAttribute("aria-label"), el.title, el.getAttribute("data-tooltip"),
        el.value, el.textContent?.trim(), el.querySelector("svg title")?.textContent];
      if (labels.some(label => label && label.length < 100 && NAMES[kind].test(label.trim())) && available(el)) return el;
    }
    return null;
  }

  function hasThinkingHint() {
    const hints = document.querySelectorAll(
      '[role="status"], [aria-live], [aria-label], [data-testid*="think" i], [class*="think" i], [class*="reason" i], span, small, p, div'
    );
    for (let i = hints.length - 1; i >= 0; i--) {
      const el = hints[i];
      const label = el.getAttribute("aria-label") || (!el.firstElementChild && el.textContent.trim());
      if (label && label.length <= 96 && THINKING_TEXT.test(label) &&
          !el.closest(NON_STATUS) && !el.closest(INACTIVE) && visible(el)) return true;
    }
    return false;
  }

  function start(site) {
    const adapter = SITE_ADAPTERS[site === "glic" ? "gemini" : site];
    if (!adapter) return;
    document.documentElement.dataset.yogoBridge = site;
    const selectors = kind => [...(adapter[kind] || []), ...GENERIC[kind]];
    const control = kind => first(selectors(kind), available, true) || labelledControl(kind);

    function activity() {
      if (first(selectors("badge"), el => !el.closest(INACTIVE) && visible(el))) return "thinking";
      if (control("stop")) return "running";
      return hasThinkingHint() ? "thinking" : null;
    }

    function hasError() {
      if (first(selectors("error"), visible)) return true;
      return first(['[role="alert"]', '[aria-live="assertive"]'], el =>
        /error|fail|went wrong|unable to|try again|出错|错误|失败|异常|重试/i.test(el.textContent) && visible(el));
    }

    let current = "";
    let lastReport = 0;
    let settleTimer;
    let scanTimer;
    let reports = Promise.resolve();
    function report(state) {
      const now = Date.now();
      if (state === current && now - lastReport < 45000) return;
      current = state;
      lastReport = now;
      const message = { type: "YOGO_STATE", site, state, detail: site + ":" + state };
      reports = reports.then(() => chrome.runtime.sendMessage(message)).catch(() => {});
    }

    function evaluate() {
      const busy = activity();
      if (busy) {
        clearTimeout(settleTimer);
        settleTimer = null;
        report(busy);
      } else if ((current === "thinking" || current === "running") && !settleTimer) {
        settleTimer = setTimeout(() => {
          settleTimer = null;
          report(activity() || (hasError() ? "error" : "success"));
        }, 600);
      }
    }

    const observer = new MutationObserver(() => {
      if (!scanTimer) scanTimer = setTimeout(() => { scanTimer = null; evaluate(); }, 100);
    });
    observer.observe(document.documentElement, {
      childList: true, subtree: true, attributes: true, characterData: true,
      attributeFilter: ["class", "style", "title", "hidden", "disabled", "aria-disabled", "aria-hidden",
        "aria-label", "aria-busy", "data-state", "data-status", "data-active", "data-loading",
        "data-testid", "data-thinking", "data-is-streaming"],
    });
    setInterval(() => { if (current === "thinking" || current === "running") evaluate(); }, 15000);

    function performAction(action) {
      if (action === "voice") {
        const button = control("voice");
        if (!button) return { ok: false, error: "voice_button_not_found" };
        button.click();
        return { ok: true, action: "voice", via: "button" };
      }
      if (action !== "smart_send_or_stop") return { ok: false, error: "unknown_action" };
      const stop = control("stop");
      const button = stop || control("send");
      if (button) {
        button.click();
        return { ok: true, action: stop ? "stop" : "send", via: "button" };
      }
      const composer = first(selectors("composer"), available);
      if (!composer) return { ok: false, error: "send_button_not_found" };
      composer.focus();
      const options = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true };
      for (const type of ["keydown", "keyup"]) composer.dispatchEvent(new KeyboardEvent(type, options));
      return { ok: true, action: "send", via: "enter" };
    }

    chrome.runtime.onMessage.addListener((msg, _sender, respond) => {
      if (msg?.type !== "YOGO_ACTION") return false;
      respond(performAction(msg.action));
      return false;
    });

    function pingFocus() {
      const focused = document.hasFocus() && document.activeElement?.tagName !== "IFRAME";
      chrome.runtime.sendMessage({ type: "YOGO_FOCUS_PING", site, focused }).catch(() => {});
    }
    window.addEventListener("focus", pingFocus);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) pingFocus(); });
    pingFocus();
    evaluate();
  }

  // The worker recognizes both manifest hosts and user-granted custom hosts using the frame's URL.
  chrome.runtime.sendMessage({ type: "YOGO_SITE" }).then(reply => {
    if (reply?.site) start(reply.site);
    else delete globalThis.__yogoContentStarted;
  }).catch(() => { delete globalThis.__yogoContentStarted; });
})();
