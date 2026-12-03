const $ = id => document.getElementById(id);
const COPY = {
  zh: {
    hubLabel: "本地连接", siteLabel: "当前 AI 网站", ledLabel: "点阵屏状态", modeLabel: "联动模式",
    btnVoice: "测试语音键", btnSend: "测试发送 / 停止", grant: "允许访问此网站",
    online: "已连接", offline: "未连接", none: "非 AI 页面", unknown: "—", sending: "正在发送…",
    modes: { smart: "智能联动", desktop_only: "仅桌面", web_only: "仅网页", all_recent: "最近活动", paused: "已暂停" },
    states: { thinking: "思考中", running: "运行中", confirm: "等待确认", error: "出错", success: "已完成", idle: "空闲" },
    done: { voice: "已触发语音", send: "已触发发送", stop: "已触发停止" },
    errors: { not_ai_tab: "请切换到已支持的 AI 网站。", keys_disabled: "此页面的网页侧键已停用。",
      need_permission: "请先允许访问此网站。", voice_button_not_found: "页面上没有可用的语音按钮。",
      send_button_not_found: "页面上没有可用的发送按钮或输入框。", no_receiver: "无法连接页面，请刷新标签页。",
      permission_denied: "尚未获得此网站的访问权限。" },
  },
  en: {
    hubLabel: "Local hub", siteLabel: "Active AI site", ledLabel: "LED state", modeLabel: "Linkage mode",
    btnVoice: "Test voice", btnSend: "Test send / stop", grant: "Allow access to this site",
    online: "Connected", offline: "Disconnected", none: "No AI site", unknown: "—", sending: "Sending…",
    modes: { smart: "Smart", desktop_only: "Desktop only", web_only: "Web only", all_recent: "Most recent", paused: "Paused" },
    states: { thinking: "Thinking", running: "Running", confirm: "Awaiting confirmation", error: "Error", success: "Success", idle: "Idle" },
    done: { voice: "Voice triggered", send: "Send triggered", stop: "Stop triggered" },
    errors: { not_ai_tab: "Open a supported AI site.", keys_disabled: "Web side keys are disabled for this page.",
      need_permission: "Allow access to this site first.", voice_button_not_found: "No voice control is available on this page.",
      send_button_not_found: "No send button or composer is available.", no_receiver: "Reload the tab to reconnect the extension.",
      permission_denied: "Access to this site has not been granted." },
  },
};
const SITES = { gemini: "Gemini", glic: "Gemini in Chrome", chatgpt: "ChatGPT", claude: "Claude", deepseek: "DeepSeek",
  kimi: "Kimi", doubao: "Doubao", perplexity: "Perplexity", grok: "Grok", aistudio: "Google AI Studio", qianwen: "Qianwen", yuanbao: "Yuanbao" };
const ZH_SITES = { doubao: "豆包", qianwen: "千问", yuanbao: "腾讯元宝" };
let copy = COPY.zh;
let permissionOrigin;
let refreshing = false;
let feedback;

function showFeedback(hint) {
  const text = feedback?.ok ? copy.done[feedback.action] : copy.errors[feedback?.error];
  $("msg").textContent = text || hint || "";
}

async function refresh() {
  if (refreshing) return;
  refreshing = true;
  try {
    const status = await chrome.runtime.sendMessage({ type: "YOGO_POPUP_STATUS" });
    const config = status?.hubConfig;
    const en = config?.uiLanguage === "en";
    copy = en ? COPY.en : COPY.zh;
    document.documentElement.lang = en ? "en" : "zh-CN";
    for (const id of ["hubLabel", "siteLabel", "ledLabel", "btnVoice", "btnSend", "grant"]) $(id).textContent = copy[id];
    $("hub").textContent = status?.ok ? copy.online : copy.offline;
    $("hub").className = status?.ok ? "online" : "offline";
    $("mode").textContent = copy.modes[config?.linkageMode] || copy.unknown;
    $("mode").title = copy.modeLabel;
    $("mode").setAttribute("aria-label", copy.modeLabel + " · " + $("mode").textContent);
    const site = status?.site;
    $("site").textContent = site === "custom" ? status.host : ((!en && ZH_SITES[site]) || SITES[site] || copy.none);
    const state = status?.health?.resolved;
    $("led").textContent = copy.states[state] || copy.unknown;
    $("led").dataset.state = state || "";
    $("winner").textContent = status?.health?.winner || "";
    permissionOrigin = status?.permissionOrigin;
    $("grant").hidden = !permissionOrigin;
    $("btnVoice").disabled = $("btnSend").disabled = !status?.keys;
    showFeedback(site && !status?.keys && !permissionOrigin ? copy.errors.keys_disabled : "");
  } catch {
    $("hub").textContent = copy.offline;
    $("hub").className = "offline";
    $("led").textContent = $("mode").textContent = copy.unknown;
    $("winner").textContent = "";
    $("btnVoice").disabled = $("btnSend").disabled = true;
  } finally {
    refreshing = false;
  }
}

async function test(action) {
  $("msg").textContent = copy.sending;
  try {
    feedback = await chrome.runtime.sendMessage({ type: "YOGO_TEST_ACTION", action });
  } catch {
    feedback = { error: "no_receiver" };
  }
  showFeedback();
}

$("btnVoice").addEventListener("click", () => test("voice"));
$("btnSend").addEventListener("click", () => test("smart_send_or_stop"));
$("grant").addEventListener("click", async () => {
  if (!permissionOrigin) return;
  try {
    const granted = await chrome.permissions.request({ origins: [permissionOrigin] });
    feedback = granted ? null : { error: "permission_denied" };
  } catch {
    feedback = { error: "permission_denied" };
  }
  refresh();
});
refresh();
setInterval(refresh, 1500);
