const HUB_BASE = "http://127.0.0.1:17575";

function detectSite(url) {
  if (!url) return null;
  try {
    const u = new URL(url);
    const host = u.hostname.toLowerCase();
    if (host === "gemini.google.com" || host.endsWith(".gemini.google.com")) {
      return "gemini";
    }
    if (host === "chatgpt.com" || host.endsWith(".chatgpt.com") || host === "chat.openai.com") {
      return "chatgpt";
    }
  } catch (_) {
    return null;
  }
  return null;
}

async function getActiveTab() {
  const tabs = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  return tabs && tabs.length ? tabs[0] : null;
}

async function postJson(path, payload) {
  try {
    const res = await fetch(`${HUB_BASE}${path}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    if (!res.ok) return null;
    return await res.json();
  } catch (_) {
    return null;
  }
}

async function syncFocus() {
  const tab = await getActiveTab();
  const site = detectSite(tab?.url);
  await postJson("/focus", {
    active: Boolean(site),
    site: site || "",
    browser: "chromium",
    tabId: tab?.id ?? null,
  });
}

chrome.tabs.onActivated.addListener(() => {
  syncFocus();
});

chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (tab.active && (changeInfo.url || changeInfo.status === "complete")) {
    syncFocus();
  }
});

chrome.windows.onFocusChanged.addListener(() => {
  syncFocus();
});

// Keep focus freshness under 30s timeout while browsing AI pages
setInterval(() => {
  syncFocus();
}, 10000);

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || typeof msg !== "object") return false;

  if (msg.type === "YOGO_STATE") {
    const site = msg.site || detectSite(sender?.tab?.url) || "web";
    const source = `web-${site}`;
    postJson("/state", {
      source,
      state: msg.state,
      detail: msg.detail || site,
    }).then((data) => sendResponse({ ok: Boolean(data), data }));
    return true;
  }

  if (msg.type === "YOGO_FOCUS_PING") {
    syncFocus().then(() => sendResponse({ ok: true }));
    return true;
  }

  if (msg.type === "YOGO_POPUP_STATUS") {
    (async () => {
      const tab = await getActiveTab();
      const site = detectSite(tab?.url);
      let health = null;
      try {
        const res = await fetch(`${HUB_BASE}/health`, { cache: "no-store" });
        if (res.ok) health = await res.json();
      } catch (_) {}
      sendResponse({ ok: Boolean(health), site, health });
    })();
    return true;
  }

  if (msg.type === "YOGO_TEST_ACTION") {
    (async () => {
      const tab = await getActiveTab();
      const site = detectSite(tab?.url);
      if (!tab?.id || !site) {
        sendResponse({ ok: false, error: "not_ai_tab" });
        return;
      }
      chrome.tabs.sendMessage(tab.id, { type: "YOGO_ACTION", action: msg.action }, (resp) => {
        sendResponse(resp || { ok: false, error: chrome.runtime.lastError?.message || "no_response" });
      });
    })();
    return true;
  }

  return false;
});

let pollingActive = false;
let lastActionId = 0;

async function pollLoop() {
  if (pollingActive) return;
  pollingActive = true;

  // Initialize lastActionId without replaying historical actions
  try {
    const initRes = await fetch(`${HUB_BASE}/poll?since=0&timeout=0`, { cache: "no-store" });
    if (initRes.ok) {
      const initData = await initRes.json();
      if (typeof initData.lastId === "number") {
        lastActionId = initData.lastId;
      }
    }
  } catch (_) {}

  while (true) {
    try {
      const res = await fetch(`${HUB_BASE}/poll?since=${lastActionId}&timeout=20`, { cache: "no-store" });
      if (res.ok) {
        const data = await res.json();
        if (typeof data.lastId === "number" && data.lastId > lastActionId) {
          lastActionId = data.lastId;
        }
        const actions = Array.isArray(data.actions) ? data.actions : [];
        if (actions.length > 0) {
          const tab = await getActiveTab();
          const site = detectSite(tab?.url);
          if (tab?.id && site) {
            for (const item of actions) {
              if (item && typeof item.id === "number" && item.id > lastActionId) {
                lastActionId = item.id;
              }
              try {
                await chrome.tabs.sendMessage(tab.id, {
                  type: "YOGO_ACTION",
                  action: item.action,
                });
              } catch (_) {}
            }
          }
        }
      } else {
        await new Promise((r) => setTimeout(r, 1500));
      }
    } catch (_) {
      await new Promise((r) => setTimeout(r, 2000));
    }
  }
}

syncFocus();
pollLoop();
