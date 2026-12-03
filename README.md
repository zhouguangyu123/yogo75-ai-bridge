# YOGO 75 PRO × AI 控制台 · v2.0.0

让键盘的 6×6 点阵显示 AI 正在思考、执行、等待确认还是已经完成。打开原生 macOS 控制台，可以看到当前由哪个来源控灯，为六种状态分别设置图案，并在调色时直接看键盘上的效果。

![灯效工作室中文版，左侧是点阵预览与短滑块，右侧是动态灯效库](docs/screenshots/lighting-dynamic20-zh.png)

**v2.0.0 · 2026-12-03** · SwiftUI + Python 标准库 · macOS 13+。工作室以 1180×820 双栏窗口打开，默认使用简体中文，右上角的 **中 / EN** 可即时切换语言。

## 安装与首次启动

准备一把 ATK YOGO 75 PRO、一台 Mac、Python 3 和带 SwiftUI SDK 的近期 Xcode Command Line Tools（可用 `xcode-select --install` 安装）。有线 USB 和 2.4G 接收器支持点阵灯与按键。蓝牙模式可用旋钮和侧键，固件仅在 USB / 2.4G 模式提供点阵 HID 通道。

```bash
git clone https://github.com/zhouguangyu123/yogo75-ai-bridge.git
cd yogo75-ai-bridge
./scripts/install.sh
open /Applications/Yogo75Control.app
open /Applications/YogoAIBridge.app
```

安装脚本编译并签名两个 App，安装驱动 `~/.local/bin/yogo-led`，并注册用户 LaunchAgent `io.github.zhouguangyu123.yogo75.hub`。总线随登录启动，可在总览中确认「本地总线在线」，也可运行 `curl -fsS http://127.0.0.1:17575/health`。在同一仓库运行安装脚本即可升级，三个已有的 JSON 配置会保留。

| 组件 | 用途与设置 |
|---|---|
| Yogo75Control.app | 灯效编辑、来源管理和联动模式。使用桌面 / Glic 探针时，在「系统设置 → 隐私与安全性 → 辅助功能」允许此 App，并保持控制台运行。 |
| YogoAIBridge.app | 菜单栏中的 Y75 负责旋钮、侧键与前台应用识别。启用按键映射时，在「辅助功能」和「输入监控」允许此 App。 |
| 本地总线、Hooks 与扩展 | 位于 `~/Library/Application Support/YogoAIBridge/`。同目录下的 `hub-config.json`、`led-config.json` 和 `rules.json` 分别保存来源、灯效与按键设置。 |

## 选择灯效

在「灯效与自定义」选择状态，然后挑选图案。新安装的默认样式如下。五个活动状态使用招牌多色，基础周期为 2.0 秒。空闲时，板载模式 `0x06` 显示键盘保存的原图。

| 思考 thinking | 运行 running | 确认 confirm | 报错 error | 完成 success | 空闲 idle |
|---|---|---|---|---|---|
| 思考脑波 | Gemini 星芒 | 问号脉冲 | 红叉警示 | 对勾呼吸 | 板载原图 |

| 工作室功能 | 使用方法 |
|---|---|
| 动态灯效 · 20 款 | 前 10 款是 AI Logo，后 10 款是通用动画。左侧 184×184 预览舞台显示选中的效果，可随时暂停或播放。 |
| 静态图案 · 40 款 | 按 AI Logo（12）、科技图标（8）、像素趣玩（10）、心情自然（10）筛选 6×6 图案。 |
| 板载与自定义 | 选择 6 个固件预设之一，或在像素画板导入 40 个多色模板中的一个，逐格编辑 1–4 帧。 |
| 配色 | 招牌多色 `signature` 沿图案的 3–4 种标志色渐变。也可选彩虹流光 `rainbow`、赛博霓虹 `neon` 或自选双色 `custom`。 |
| 动效与速度 | 从「原速常亮」到「赛博故障」共 20 种动效。扫光使用高斯高亮带，保留亮带之间的底色。短滑块可调亮度和 0.25×–3.0× 播放速度，另可设正向、反向、往返及 90° 步进旋转。板载预设使用固件速度档位。 |
| 实时控灯与保存 | 编辑停顿 150 ms 后发送实机预览。一次只发送一个请求，期间的编辑合并为最新样式。「保存并生效」会重新应用当前状态，包括空闲时的 `idle`。 |
| 随机模式 | 可从全部 60 款、AI Logo 20 款、动态 20 款或静态 40 款中抽取。轮换间隔 1–60 秒，设为 0 则每次触发只抽一次。「随机选一个」调整当前状态，「全状态随机」同时为六个状态搭配图案。 |
| 恢复默认与高级设置 | 「恢复默认 / Reset」可重置当前状态，或同时恢复六个状态和全局播放设置，点击「保存并生效」写入。展开「高级参数与全局播放」可调基础周期（0.5–12 秒）、帧率及待机时间。 |

![静态图案库的分类筛选与点阵预览](docs/screenshots/lighting-static40-zh.png)

| 彩虹流光 | 赛博霓虹 | 自选双色 |
|---|---|---|
| ![彩虹流光预览](docs/screenshots/lighting-rainbow-zh.png) | ![赛博霓虹预览](docs/screenshots/lighting-neon-zh.png) | ![自选双色预览](docs/screenshots/lighting-custom-zh.png) |

<details>
<summary>English lighting controls</summary>

![English lighting editor with state, pattern, palette and motion controls](docs/screenshots/lighting-en.png)

</details>

## AI 来源与联动

| 来源 | 状态如何进入总线 | 如何启用 |
|---|---|---|
| Antigravity | Hook 区分思考、工具执行、等待确认、错误与完成 | 在 `~/.gemini/config/hooks.json` 合并下方示例，并注册使用的事件。 |
| Codex 桌面 / CLI | 总线增量读取 `~/.codex/sessions/` 下的本地 JSONL 会话事件 | 在「AI 来源管理」启用 Codex。 |
| Claude Code | 提问、工具调用、权限通知、Stop 等 Hook 事件 | 点「复制 Claude Code Hook 配置」，合并到 `~/.claude/settings.json` 的 `hooks`。 |
| ChatGPT、Claude、Cursor、Windsurf、Trae 桌面版 | AX 探针读取前台窗口的生成 / 停止控件 | 启用「通用桌面 AI」「AX 侧边栏探针」，授予控制台辅助功能权限。 |
| Chrome / Ego Lite 网页 | MV3 扩展识别 Gemini、ChatGPT、Claude、DeepSeek、Kimi、豆包、Perplexity、Grok、Google AI Studio、千问与元宝共 11 个内置站点，也可添加域名 | 点「复制扩展路径」，在浏览器扩展管理页开启开发者模式，选择「加载已解压的扩展程序」。对新增域名，在该站点打开扩展弹窗并允许访问。 |
| Chrome 内置 Gemini（Glic） | AX 探针识别侧边栏活动 | 启用「Chrome Glic 侧边栏」和 AX 探针。 |

![AI 来源管理，含桌面与网页开关、自定义域名与快速设置](docs/screenshots/sources-zh.png)

![中文控制台总览，显示键盘连接、当前 AI 状态与五种联动模式](docs/screenshots/overview-zh.png)

在「总览与智能联动」选择五种模式之一。**智能联动**在桌面任务忙碌时优先显示桌面状态，其余时间按状态优先级决定。**仅桌面**和**仅网页**限定来源，**最近活动优先**跟随最后上报的来源，**暂停**显示空闲样式。

以 Antigravity 的 `PreToolUse` 为例，下列命令能处理安装路径中的空格。同一命令也可注册到 `SessionStart`、`PreInvocation`、`PostToolUse` 和 `Stop`。保留已有事件配置，仅为相应事件追加 Hook。

```json
{
  "hooks": {
    "PreToolUse": [{
      "matcher": "*",
      "hooks": [{
        "name": "yogo75-status-led",
        "type": "command",
        "command": "python3 \"$HOME/Library/Application Support/YogoAIBridge/antigravity-led-hook.py\"",
        "timeout": 5
      }]
    }]
  }
}
```

## 旋钮与侧键

在 ATK HUB 的 Mac Base 层保留旋钮默认设置，上侧键设为显示桌面（`keyCode=103`），下侧键设为 PRTSC（`keyCode=105`）。保存后可关闭 ATK HUB。

| 控件 | Antigravity / Codex | 普通应用 |
|---|---|---|
| 旋转 / 按下旋钮 | 步进调节推理等级 / 打开或关闭模型选择器 | 音量 / 静音 |
| 上侧键 | 语音输入（⌃M） | 显示桌面 |
| 下侧键 | 发送或打断当前生成 | 锁屏 |

在支持的 AI 网页打开「网页侧键联动」后，上下侧键分别尝试语音、发送或停止，取决于网页提供的控件。网页中旋钮继续控制系统音量。

### 原厂硬件功能零干扰说明（对照 ATK YOGO 75 PRO 官方说明书）

| 硬件控件 / 快捷键 | 原厂功能 | 本工具协同方式 |
|---|---|---|
| 右侧 **① `6×6` 像素显示屏** | `Fn+右Shift` 查电量 / `Fn+↑↓←→` 亮度、颜色、动效 | AI 空闲默认切回 `mode=0x06` 板载原图并发送 `0x3D` 退出实时同步；若想随时用 `Fn+右Shift` 查电量，建议「空闲待机」保持 `板载 (0x06)` 或在总览切到「暂停联动」 |
| 右侧 **② 旋钮** | 音量- / 音量+ / 按下静音 | 仅在聚焦 Antigravity / Codex 窗口时接管推理等级与模型切换，其余所有应用与浏览器均保持原厂音量/静音 |
| 右侧 **③ 上圆侧键 / ④ 下圆侧键** | 一键返回桌面 / 一键锁屏 | 仅在目标 AI 桌面窗口或启用网页侧键的 AI 标签页内映射语音与发送/停止；切出即瞬时还原桌面与锁屏 |
| 键盘主区 **`Fn` 组合键** | `Fn+1/2/3` 蓝牙通道、`Fn+Q/W/E/R/A/S/D/F` / `Fn+Ins` 轴下灯、媒体键、系统切换拨钮 | 写入 `0x15` 配置前先回读实时 `[0..55]` 配置块，只局部覆写字节 `[30..37]`（像素屏段），完整保留轴下灯与所有硬件快捷键 |

## 命令行、配置与卸载

```bash
~/.local/bin/yogo-led --list-effects
~/.local/bin/yogo-led --list-statics
~/.local/bin/yogo-led --list-motions
~/.local/bin/yogo-led running
~/.local/bin/yogo-led idle
```

驱动优先读取 `YOGO_LED_CONFIG` 指定的文件，其次读取用户 Application Support 中的 `led-config.json`，也可读取可执行文件旁的同名文件。总线可分别通过 `HUB_CONFIG_PATH`、`LED_CONFIG_PATH`、`RULES_PATH` 指定配置。源码中的示例位于 [config/](config/)。

仅构建控制台可运行 `./scripts/build-control.sh`，产物位于 `build/Yogo75Control.app`。使用 `./scripts/uninstall.sh` 卸载两个 App、驱动、总线、LaunchAgent、Hooks 与扩展文件；加 `--purge` 可同时删除用户配置。最后从浏览器移除已加载的扩展，并清理自行添加的 Hook 条目。

[完整更新日志](CHANGELOG.md) · [HID 点阵协议](docs/HID-PROTOCOL.md) · [宣传视频生成器](promo/render_promo.swift) · [MIT License](LICENSE)
