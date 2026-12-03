# YOGO 75 PRO × AI 控制台（macOS 开源版）

![YOGO 75 PRO AI Bridge](docs/hero-banner.png)

> 把 **ATK YOGO 75 PRO** 机械键盘变成 **macOS AI 编程物理控制台**：在 Antigravity / Codex 窗口内用**旋钮盲调推理等级、侧键一键语音与智能发停**；切出 AI 秒级无感还原音量与一键锁屏；**`6×6` 点阵屏根据 AI 实时状态自动切换灯效与像素动画**，空闲后自动切回你原本的自定义图案。

**纯原生 Swift + Python · 零第三方依赖 · 不依赖 ATK HUB 网页常驻**

---

## 核心功能

### 1. 右侧旋钮与双侧键「按应用智能切换」
`YogoAIBridge` 作为轻量菜单栏常驻应用运行，实时识别当前前台窗口：

| 按键 / 控件 | 在 **Antigravity / Codex** 内 | 切到其他应用（浏览器、微信、终端等） |
|---|---|---|
| **旋钮左 / 右旋转** | 步进调节 **推理等级 (`Low ↔ Medium ↔ High ↔ Extra`)**，1.5s 自动收起弹窗 | macOS 原生 **音量- / 音量+** |
| **旋钮按下** | 打开 / 关闭 **模型选择器 (`⌘ + /`)** | macOS 原生 **静音** |
| **右侧上键** | **一键语音输入 (`⌃ + M`)** | 保持系统原功能（**显示桌面** / `Fn + F11`） |
| **右侧下键** | **智能发送 / 打断**：空闲时发回车提交；生成中自动点击 Stop / 发 `⌃ + C` 停止 | 立即触发 macOS 原生 **锁屏**（`SACLockScreenImmediate`） |

### 2. `6×6` 点阵屏随 AI 状态自动联动（零 Flash 损耗）
`yogo-led` 逆向并直连键盘 `0xFF60 / 0x0061` 厂商 HID 通道，**无需开启“输入监控”权限**，也**无需保持 `hub.atk.pro` 打开**：

| Antigravity Hook 状态 | 点阵屏显示效果 | 说明 |
|---|---|---|
| **`running`（运行中）** | **Gemini 星芒 `✦` 蓝光呼吸灯** | 8 FPS 平滑呼吸闪烁（`0x3C` RAM 显存直推，不磨损板载 Flash） |
| **`confirm`（需要确认）** | **黄色大问号 `?` 脉冲提醒** | 当 Agent 调用 `ask_question` 或提交需审核的 Artifact 时亮起 |
| **`error`（失败 / 报错）** | **红色巨大叉 `×` 警示闪烁** | 工具调用报错或生成异常终止时立即告警 |
| **`success`（任务完成）** | **绿色 · 今日心情** | 回复完成后自动切换，提示本轮结束 |
| **`idle`（长时间空闲）** | **自动切回你的自定义原图 (`mode=0x06`)** | 完成任务默认 **180 秒（3 分钟）** 无新任务自动无损还原，可在配置中随时调整 |

---

## 快速安装

### 环境要求
- macOS 13+（Apple Silicon / Intel 均可）
- Xcode Command Line Tools（系统自带 `swiftc`，未安装可执行 `xcode-select --install`）
- **ATK YOGO 75 PRO 连接模式**：
  - **有线 USB**（`VID=0x373B`, `PID=0x119B`, 64B HID）：旋钮/侧键 + `6×6` 点阵屏全面支持
  - **2.4G 无线接收器**（`VID=0x373B`, `PID=0x11FF`, 32B HID）：旋钮/侧键 + `6×6` 点阵屏无线同步全面支持（需插入 2.4G 接收器）
  - **蓝牙 BLE**（`ATK Yogo75 Pro-1`）：仅支持旋钮与侧键映射；蓝牙固件未开放 `0xFF60` 厂商灯效通道，无法通过无线变更点阵屏

### 一键编译安装
```bash
git clone https://github.com/zhouguangyu123/yogo75-ai-bridge.git
cd yogo75-ai-bridge
./scripts/install.sh
```

脚本会自动完成以下工作：
1. 生成配置目录 `~/Library/Application Support/YogoAIBridge/`（`rules.json`、`led-config.json`、`antigravity-led-hook.py`）
2. 编译独立点阵控制 CLI 到 `~/.local/bin/yogo-led`
3. 编译并代码签名菜单栏程序到 `/Applications/YogoAIBridge.app`

---

## 配置步骤

### 第一步：授予 macOS 系统权限（仅 `YogoAIBridge.app` 需要）
打开 **系统设置 → 隐私与安全性**，分别在以下两栏中添加 `/Applications/YogoAIBridge.app` 并勾选启用：
- **辅助功能（Accessibility）** —— 用于读取/操作 Antigravity 推理等级滑块 (`AXSlider`) 与停止按钮
- **输入监控（Input Monitoring）** —— 用于在 Antigravity / Codex 前台时拦截并重写旋钮与侧键事件

> **重要安全提示**：如日后升级、卸载或重新编译 `/Applications/YogoAIBridge.app`，**请先从顶部菜单栏 `Y75` 图标退出应用**，再去系统设置中增删权限条目，避免 macOS 窗口服务锁死点击响应。

### 第二步（推荐）：ATK HUB `Mac Base` 层侧键映射
打开一次 [ATK HUB 网页驱动](https://hub.atk.pro) 切到 `Mac Base` 层：
- **旋钮**：保持默认（`音量-` / `音量+` / `静音`）
- **右侧上键**：保持 `一键返回桌面（Win）`（macOS 下识别为 `keyCode=103`）
- **右侧下键**：改为 `PRTSC`（macOS 下识别为 `keyCode=105`，空闲/切出 AI 时由 `YogoAIBridge` 接管为**一键锁屏**）

改完保存后即可**关闭 ATK HUB 网页**，后续不再依赖浏览器。

### 第三步：接入 Antigravity 全局 Hooks（点阵屏自动变灯）
在 `~/.gemini/config/hooks.json` 中合并以下配置（路径与 `install.sh` 输出一致）：

```json
{
  "hooks": {
    "SessionStart": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "~/Library/Application Support/YogoAIBridge/antigravity-led-hook.py", "timeout": 5 }] }],
    "PreInvocation": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "~/Library/Application Support/YogoAIBridge/antigravity-led-hook.py", "timeout": 5 }] }],
    "PreToolUse": [{ "matcher": "*", "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "~/Library/Application Support/YogoAIBridge/antigravity-led-hook.py", "timeout": 5 }] }],
    "PostToolUse": [{ "matcher": "*", "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "~/Library/Application Support/YogoAIBridge/antigravity-led-hook.py", "timeout": 5 }] }],
    "Stop": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "~/Library/Application Support/YogoAIBridge/antigravity-led-hook.py", "timeout": 5 }] }]
  }
}
```
> 若 Antigravity 不展开 `~`，请填入 `/Users/<你的用户名>/Library/Application Support/YogoAIBridge/antigravity-led-hook.py`。

### 第四步（可选扩展）：接入桌面 Codex 与网页 Gemini / ChatGPT（Chrome & Ego Lite）

1. **启动统一本地状态总线（含 Codex 会话自动监听）**：
   ```bash
   python3 hub/yogo-ai-hub.py
   ```
   监听 `http://127.0.0.1:17575`，自动增量读取 `~/.codex/sessions/*/*/*/*.jsonl` 同步桌面/CLI Codex 状态，并与 Antigravity Hook 按优先级仲裁点阵屏；未运行状态总线时 Antigravity Hook 会自动退回直连 `yogo-led`。
2. **加载网页版扩展（Chrome 与 Ego Lite 通用）**：
   - 打开 `chrome://extensions` → 开启右上角 **开发者模式** → 点击 **加载已解压的扩展程序** → 选择仓库中的 [`browser-extension/`](browser-extension/) 目录。
   - 访问 [Gemini](https://gemini.google.com) 或 [ChatGPT](https://chatgpt.com)：点阵屏自动随生成状态联动（蓝星运行 / 绿灯完成 / 红叉报错）；在 AI 标签页下按键盘右侧**上键**触发语音、**下键**触发智能发停（切回普通网页瞬间还原显示桌面与一键锁屏；网页下旋钮保持系统音量）。

---

## 自定义配置（免重编，热生效）

- **快捷键与辅助功能规则** (`~/Library/Application Support/YogoAIBridge/rules.json`)：
  修改 `rules.json` 后会在下次按键时自动热加载，**无需重编 App**（不会触发 TCC 权限失效）。支持自定义 `topAction`、`bottomAction`、`autoClosePopoverMs` 等。
- **点阵屏超时与帧率** (`~/Library/Application Support/YogoAIBridge/led-config.json`)：
  ```json
  {
    "successIdleSec": 180,
    "alertIdleSec": 600,
    "runningMaxSec": 1800,
    "fps": 8
  }
  ```
- **命令行手动调试点阵屏**：
  ```bash
  ~/.local/bin/yogo-led running   # Gemini 蓝光呼吸
  ~/.local/bin/yogo-led confirm   # 黄色大问号 ?
  ~/.local/bin/yogo-led error     # 红色巨大叉 ×
  ~/.local/bin/yogo-led success   # 绿色今日心情（到点自动还原）
  ~/.local/bin/yogo-led idle      # 立即切回你的自定义原图
  ```

---

## 目录结构

```text
yogo75-ai-bridge/
├── Sources/
│   ├── YogoAIBridge/main.swift   # 菜单栏桥接器（CGEventTap + AX 推理等级调节 + 锁屏）
│   └── yogo-led/main.swift       # 原生 HID 6×6 点阵控制与后台呼吸守护进程
├── hooks/
│   └── antigravity-led-hook.py   # Antigravity Hooks 状态转发脚本
├── hub/
│   └── yogo-ai-hub.py            # 本地统一状态总线 + Codex 会话监听服务 (:17575)
├── browser-extension/            # Chrome / Ego Lite MV3 扩展（网页 Gemini & ChatGPT）
│   ├── manifest.json
│   ├── background.js
│   ├── content.js
│   ├── popup.html
│   └── popup.js
├── config/
│   ├── rules.example.json        # 快捷键与 AX 识别规则模板
│   └── led-config.example.json   # 点阵屏动画帧率与回切延时配置
├── scripts/
│   ├── install.sh                # 一键编译安装脚本
│   └── uninstall.sh              # 干净卸载脚本
├── docs/
│   ├── HID-PROTOCOL.md           # ATK YOGO 75 PRO HID 点阵协议逆向文档
│   └── hero-banner.png           # 项目宣传横幅
├── promo/
│   └── render_promo.swift        # 原生 Swift 1080p60 宣传视频与配乐生成器
├── CHANGELOG.md                  # 版本更新日志
└── LICENSE                       # MIT License
```

## 更新日志

- **v1.3.0 (2026-12-03)**：新增统一本地状态总线 `yogo-ai-hub.py`（自动监听桌面 Codex JSONL）+ Chrome/Ego Lite 通用 MV3 扩展，接入网页 Gemini 与 ChatGPT 点阵灯效及侧键语音/发停。
- **v1.2.1 (2026-12-02)**：修复旋钮单格双跳（幂等 `AXValue` 优先 + `10ms` 轮询，禁止与 `ArrowKey` 叠加）；放开 `findReasoningSliderFast` 多窗口扫描消除首次 `~1.2s` 回退；`rotaryDebounceMs` 设为 `95ms`；收紧确认灯 Hook 防误触。
- **v1.2.0 (2026-12-02)**：缓存活动 `AXSlider` + 轻量反序 DFS，连续拧旋钮 0 次整树扫描（降至 `~20–45ms`）。
- **v1.1.0 (2026-12-02)**：新增 2.4G 无线接收器支持（`PID=0x11FF`, 32B 拆包 + `--self-test`）、修复纯文本确认黄色 `?` Hook 识别，补充蓝牙 BLE 限制说明。
- **v1.0.0 (2026-12-02)**：首个开源版本发布（菜单栏旋钮/侧键桥接、`0xFF60` 零 Flash 损耗点阵直驱、协议文档与一键安装脚本）。

👉 查看详细改动与技术说明：[完整更新日志 CHANGELOG.md](CHANGELOG.md)

## 深入阅读与卸载
- 协议细节与字节结构：[docs/HID-PROTOCOL.md](docs/HID-PROTOCOL.md)
- 宣传视频生成器：`swiftc -O -framework AVFoundation -framework CoreGraphics -framework CoreText -framework CoreMedia -framework VideoToolbox -framework AppKit promo/render_promo.swift -o promo/render_promo && ./promo/render_promo`
- 卸载：运行 `./scripts/uninstall.sh`（加 `--purge` 连同配置目录一并删除）

## 开源协议
[MIT License](LICENSE) © 2026 [zhouguangyu123](https://github.com/zhouguangyu123)
