# 更新日志（Changelog）

本文档记录 `yogo75-ai-bridge` 的功能迭代、协议适配与问题修复记录。

---

## v1.2.1 (2026-12-02)

### 修复（Bug Fixes）
- **收紧 `Stop` 确认灯识别防止说明文误触发**：更新 [hooks/antigravity-led-hook.py](hooks/antigravity-led-hook.py)，过滤状态图例/Markdown 列表及表格行并收紧匹配短语，避免展示说明文字时误亮黄色 `?`。
- **修复旋钮单格双跳（直接从高滑到低）**：将 [Sources/YogoAIBridge/main.swift](Sources/YogoAIBridge/main.swift) 的滑块调节主路径改为**幂等 `AXValue` 绝对设值优先 + `10ms` 步进早退轮询（最多 `120ms`）**；一旦调用 `AXIncrement` / `AXDecrement` 返回成功，禁止再补发相对方向键 `ArrowKey`，彻底消除 Electron 延迟刷新导致的 `+2` 双跳。
- **消除首次弹菜单 `~1.2s` 回退**：放开 `findReasoningSliderFast` 的节点预算至完整 `maxNodes` 并按「当前聚焦窗口优先 → 其他窗口」顺序遍历，避免节点上限过小遗漏滑块后回退到全树扫描。
- **手感微调**：将默认 `rotaryDebounceMs` 从 `60ms` 调优至 `95ms`。

---

## v1.2.0 (2026-12-02)

### 性能优化（Performance）
- **旋钮毫秒级响应**：在 `YogoAIBridge` 中缓存活动 `AXSlider` 句柄（`cachedSliderByPID`），连续旋转时实现 **0 次全树扫描**，单步延迟从 `~800–1000ms` 降至 `~20–45ms`。
- **轻量反序 DFS + 快速连拧合并**：新增 `findReasoningSliderFast`（单节点仅 1 次 `kAXRoleAttribute` IPC 并剪枝叶子节点）与开窗期格数合并（`pendingDeltaByPID`）。
- **下调等待参数**：将默认 `menuOpenDelayMs` 降至 `130ms`、`menuOpenGuardMs` 降至 `280ms`。

---

## v1.1.0 (2026-12-02)

### 新增与修复（Features & Fixes）
- **补全 2.4G 无线接收器灯效协议**：[Sources/yogo-led/main.swift](Sources/yogo-led/main.swift) 统一支持 **有线 USB（`PID=0x119B`, 64B）** 与 **2.4G 接收器（`PID=0x11FF`, 32B / 3 包拆包）**，支持前导 Report-ID 归一化、2.4G 帧率自动限流 `≤ 6 FPS`、`0.60s` ACK 重试与 `--self-test` 离线自测。
- **修复确认等待灯色与误报**：修复 [hooks/antigravity-led-hook.py](hooks/antigravity-led-hook.py) 对纯文本 `Stop` 确认问句与 `fullyIdle: false`（工具仍在运行）的识别逻辑，确保等待确认时稳定显示黄色问号 `?` 脉冲，任务未全停时维持蓝色呼吸灯。
- **完善协议与三模说明**：更新 [docs/HID-PROTOCOL.md](docs/HID-PROTOCOL.md) 与 [README.md](README.md)，补充 2.4G 拆包细节与蓝牙 BLE（`MaxOutputReportSize=2`，硬件未开放 `0xFF60/0x0061`）限制说明。

---

## v1.0.0 (2026-12-02)

### 首个开源版本（Initial Release）
- 发布 `YogoAIBridge.app` 菜单栏桥接器：按应用智能切换旋钮调节推理等级 / 音量、侧键语音 (`⌃+M`)、智能发送/打断及非 AI 前台一键锁屏。
- 发布 `yogo-led` 原生 HID 控制端：`0x3C` RAM 显存直推实时像素动画（零 Flash 损耗），任务结束 180 秒后自动发送 `mode=0x06` 无损切回自定义原图。
- 提供 [docs/HID-PROTOCOL.md](docs/HID-PROTOCOL.md) 协议文档、`scripts/install.sh` 一键安装脚本、`scripts/uninstall.sh` 卸载脚本与 `promo/render_promo.swift` 宣传渲染工具。
