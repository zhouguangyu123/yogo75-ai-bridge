const hubEl = document.getElementById("hub");
const siteEl = document.getElementById("site");
const ledEl = document.getElementById("led");
const msgEl = document.getElementById("msg");

function refresh() {
  chrome.runtime.sendMessage({ type: "YOGO_POPUP_STATUS" }, (resp) => {
    if (!resp || !resp.ok) {
      hubEl.textContent = "未连接";
      hubEl.className = "val bad";
      siteEl.textContent = resp?.site || "非 AI 页面";
      ledEl.textContent = "-";
      return;
    }
    hubEl.textContent = "已连接 (:17575)";
    hubEl.className = "val ok";
    siteEl.textContent = resp.site ? resp.site.toUpperCase() : "非 AI 页面";
    const resolved = resp.health?.resolved || "idle";
    const winner = resp.health?.winner ? ` (${resp.health.winner})` : "";
    ledEl.textContent = `${resolved}${winner}`;
  });
}

function sendTest(action) {
  msgEl.textContent = "发送中...";
  chrome.runtime.sendMessage({ type: "YOGO_TEST_ACTION", action }, (resp) => {
    msgEl.textContent = resp?.ok
      ? `成功: ${resp.action} (${resp.via})`
      : `未触发: ${resp?.error || "请在 Gemini/ChatGPT 标签页测试"}`;
  });
}

document.getElementById("btnVoice").addEventListener("click", () => sendTest("voice"));
document.getElementById("btnSend").addEventListener("click", () => sendTest("smart_send_or_stop"));

refresh();
