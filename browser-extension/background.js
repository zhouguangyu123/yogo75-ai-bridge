const HUB_BASE = "http://127.0.0.1:17575";
const SITE_HOSTS = {
  "gemini.google.com": "gemini",
  "chatgpt.com": "chatgpt", "chat.openai.com": "chatgpt",
  "claude.ai": "claude",
  "chat.deepseek.com": "deepseek",
  "kimi.com": "kimi", "kimi.moonshot.cn": "kimi",
  "www.doubao.com": "doubao", "doubao.com": "doubao",
  "www.perplexity.ai": "perplexity", "perplexity.ai": "perplexity",
  "grok.com": "grok",
  "aistudio.google.com": "aistudio",
  "tongyi.aliyun.com": "qianwen", "www.qianwen.com": "qianwen", "qianwen.com": "qianwen",
  "yuanbao.tencent.com": "yuanbao",
};

let hubConfig = {
  uiLanguage: "zh", linkageMode: "smart", webSideKeysEnabled: true,
  enabledWebSites: Object.fromEntries([...Object.values(SITE_HOSTS), "glic"].map(site => [site, true])),
  customWebDomains: [],
};
const focusedFrames = new Map();
const CUSTOM_SCRIPT = "yogo-custom-domains";

function webUrl(value) {
  try {
    const url = new URL(value);
    return ["https:", "http:"].includes(url.protocol) ? url : null;
  } catch {
    return null;
  }
}

function customHosts() {
  return new Set(hubConfig.customWebDomains.map(domain => {
    const value = domain.trim();
    return webUrl(value.includes("://") ? value : "https://" + value)?.hostname.toLowerCase().replace(/\.$/, "");
  }).filter(host => host && !host.includes("*")));
}

function detectSite(url) {
  const page = webUrl(url);
  if (!page) return null;
  const host = page.hostname.toLowerCase().replace(/\.$/, "");
  if (page.protocol === "https:" && Object.hasOwn(SITE_HOSTS, host)) return SITE_HOSTS[host];
  return customHosts().has(host) ? "custom" : null;
}

function siteEnabled(site) {
  return site === "custom" ? hubConfig.customWebDomains.length > 0 : hubConfig.enabledWebSites[site] === true;
}

function keysEnabled(site) {
  return siteEnabled(site) && hubConfig.webSideKeysEnabled &&
    !["desktop_only", "paused"].includes(hubConfig.linkageMode);
}

function frameSite(sender) {
  const site = detectSite(sender.url || sender.tab?.url);
  if (site === "gemini" && sender.tab?.url?.startsWith("chrome://glic/")) return "glic";
  return site;
}

function originPattern(url) {
  // Chrome host permissions apply to all ports on the chosen scheme and hostname.
  return url.protocol + "//" + url.hostname + "/*";
}

async function hubJson(path, payload) {
  try {
    const options = { cache: "no-store", signal: AbortSignal.timeout(path.startsWith("/poll") ? 25000 : 5000) };
    if (payload !== undefined) {
      options.method = "POST";
      options.headers = { "Content-Type": "application/json" };
      options.body = JSON.stringify(payload);
    }
    const response = await fetch(HUB_BASE + path, options);
    return response.ok ? await response.json() : null;
  } catch {
    return null;
  }
}

async function updateCustomScripts() {
  const candidates = [...customHosts()].flatMap(host => ["https://" + host + "/*", "http://" + host + "/*"]);
  const granted = await Promise.all(candidates.map(async origin =>
    await chrome.permissions.contains({ origins: [origin] }) ? origin : null));
  const matches = granted.filter(Boolean).sort();
  const [existing] = await chrome.scripting.getRegisteredContentScripts({ ids: [CUSTOM_SCRIPT] });
  const previous = existing?.matches || [];
  if (JSON.stringify(matches) === JSON.stringify([...previous].sort())) return;
  if (!matches.length) {
    await chrome.scripting.unregisterContentScripts({ ids: [CUSTOM_SCRIPT] });
    return;
  }
  const script = { id: CUSTOM_SCRIPT, matches, js: ["content.js"], allFrames: true, runAt: "document_idle" };
  if (existing) await chrome.scripting.updateContentScripts([script]);
  else await chrome.scripting.registerContentScripts([script]);

  // Registration handles future documents. Attach once to already-open, newly granted pages.
  const added = matches.filter(origin => !previous.includes(origin));
  if (added.length) {
    for (const tab of await chrome.tabs.query({ url: added })) {
      try {
        await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["content.js"] });
      } catch { /* The tab may have closed or navigated. */ }
    }
  }
}

let registryWork = Promise.resolve();
function syncCustomScripts() {
  registryWork = registryWork.then(updateCustomScripts).catch(err => console.warn("YOGO custom sites", err));
  return registryWork;
}

let configRequest;
let domainsSeen;
function refreshConfig() {
  if (configRequest) return configRequest;
  configRequest = hubJson("/hub-config").then(config => {
    if (!config) return;
    hubConfig = config;
    const domains = JSON.stringify(config.customWebDomains);
    if (domains !== domainsSeen) {
      domainsSeen = domains;
      syncCustomScripts();
    }
  }).finally(() => { configRequest = null; });
  return configRequest;
}

async function activeTarget() {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  const frame = focusedFrames.get(tab?.id);
  let site = detectSite(tab?.url);
  if (tab?.url?.startsWith("chrome://glic/") && frame?.site === "glic") site = "glic";
  const url = webUrl(tab?.url);
  const origin = site === "custom" ? originPattern(url) : null;
  const access = !origin || await chrome.permissions.contains({ origins: [origin] });
  const focused = tab && (await chrome.windows.get(tab.windowId)).focused;
  return {
    site, tabId: tab?.id ?? null, host: url?.hostname, frameId: frame?.site === site ? frame.frameId : 0,
    permissionOrigin: access ? null : origin, keys: Boolean(focused && access && keysEnabled(site)),
  };
}

// Serialize focus writes so a late response from the old tab cannot re-enable its keys.
let focusPending = false;
let focusWork;
function syncFocus() {
  focusPending = true;
  if (!focusWork) {
    focusWork = (async () => {
      await startup;
      while (focusPending) {
        focusPending = false;
        const target = await activeTarget();
        await hubJson("/focus", { active: target.keys, site: target.site || "", browser: "chromium", tabId: target.tabId });
      }
    })().catch(() => {}).finally(() => { focusWork = null; });
  }
  return focusWork;
}

async function runAction(action) {
  const target = await activeTarget();
  if (!target.site) return { ok: false, error: "not_ai_tab" };
  if (!target.keys) return { ok: false, error: target.permissionOrigin ? "need_permission" : "keys_disabled" };
  // all_frames observers can report state. Only one frame should click the control.
  let result;
  for (const frameId of new Set([target.frameId, 0])) {
    try {
      result = await chrome.tabs.sendMessage(target.tabId, { type: "YOGO_ACTION", action }, { frameId });
      if (result?.ok) return result;
    } catch { /* A focused child frame may have navigated away. */ }
  }
  return result || { ok: false, error: "no_receiver" };
}

async function handleMessage(msg, sender) {
  await startup;
  const site = frameSite(sender);
  switch (msg.type) {
    case "YOGO_SITE":
      return { site };
    case "YOGO_STATE": {
      if (!site || !siteEnabled(site)) return { ok: true, ignored: true };
      const data = await hubJson("/state", { source: "web-" + site, state: msg.state, detail: msg.detail || site });
      return { ok: Boolean(data?.ok), data };
    }
    case "YOGO_FOCUS_PING":
      if (site && msg.focused && sender.tab?.id != null) {
        focusedFrames.set(sender.tab.id, { site, frameId: sender.frameId ?? 0 });
      }
      await syncFocus();
      return { ok: true };
    case "YOGO_POPUP_STATUS": {
      const [target, health] = await Promise.all([activeTarget(), hubJson("/health")]);
      return { ...target, ok: Boolean(health), health, hubConfig: health?.hubConfig || hubConfig };
    }
    case "YOGO_TEST_ACTION":
      return runAction(msg.action);
  }
}

chrome.runtime.onMessage.addListener((msg, sender, respond) => {
  if (!msg?.type?.startsWith("YOGO_")) return false;
  handleMessage(msg, sender).then(respond, () => respond({ ok: false, error: "no_receiver" }));
  return true;
});
chrome.tabs.onActivated.addListener(syncFocus);
chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (change.url || change.status === "loading") focusedFrames.delete(id);
  if (tab.active && (change.url || change.status === "complete")) syncFocus();
});
chrome.tabs.onRemoved.addListener(id => focusedFrames.delete(id));
chrome.windows.onFocusChanged.addListener(syncFocus);
function permissionsChanged() {
  syncCustomScripts().then(syncFocus);
}
chrome.permissions.onAdded.addListener(permissionsChanged);
chrome.permissions.onRemoved.addListener(permissionsChanged);

async function pollLoop() {
  let lastId = null;
  while (true) {
    const initial = lastId === null;
    const path = "/poll?since=" + (lastId ?? 0) + "&timeout=" + (initial ? 0 : 20);
    const data = await hubJson(path);
    if (!data) {
      await new Promise(resolve => setTimeout(resolve, 1500));
      continue;
    }
    lastId = data.lastId;
    if (!initial) {
      for (const item of data.actions) {
        try { await runAction(item.action); } catch { /* The target window closed. */ }
      }
    }
  }
}

const startup = refreshConfig();
startup.then(syncFocus);
startup.then(pollLoop);
setInterval(() => refreshConfig().then(syncFocus), 10000);
