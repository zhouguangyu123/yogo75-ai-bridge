import SwiftUI

// Use the property-wrapper spelling with Command Line Tools SDKs that omit SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>

enum AppLang: String, Codable, CaseIterable, Identifiable {
    case zh, en
    var id: Self { self }
}

extension HubStore {
    func L(_ zh: String, _ en: String) -> String { lang == .zh ? zh : en }
}

struct Choice: Identifiable {
    let id: String
    let zh: String
    let en: String
    let isAI: Bool
    init(_ id: String, _ zh: String, _ en: String, isAI: Bool = false) {
        self.isAI = isAI
        self.id = id
        self.zh = zh
        self.en = en
    }
}

let stateChoices = [
    Choice("thinking", "思考中", "Thinking"), Choice("running", "运行中", "Running"),
    Choice("confirm", "等待确认", "Confirmation"), Choice("error", "报错中断", "Error"),
    Choice("success", "任务完成", "Success"), Choice("idle", "空闲待机", "Idle")
]
let kindChoices = [
    Choice("effect", "动态 (20)", "Dynamic (20)"),
    Choice("static", "静态 (40)", "Static (40)"),
    Choice("random", "随机", "Random"),
    Choice("preset", "板载 (6)", "Presets (6)"),
    Choice("custom", "自定义", "Custom")
]
let staticCategoryChoices = [
    Choice("all", "全部 40", "All 40"), Choice("ai", "AI Logo", "AI"), Choice("tech", "科技", "Tech"),
    Choice("pixel", "像素", "Pixel"), Choice("mood", "心情", "Mood")
]

extension HubStore {
    var resetLabel: String { L("恢复默认", "Reset") }
    var resetStateLabel: String { L("重置当前状态", "Reset current state") }
    var resetAllLabel: String { L("全部恢复默认", "Reset all states") }
    var advancedLabel: String { L("高级参数与全局播放", "Advanced & global") }

    func speedLabel(_ style: StateLedStyle) -> String {
        let speed = style.speedScale
        let label = speed < 1 ? L("慢", "Slow") : (speed > 1 ? L("快", "Fast") : L("标准", "Standard"))
        let format = abs(speed * 10 - (speed * 10).rounded()) < 0.001 ? "%.1f" : "%.2f"
        return label + " " + String(format: format, speed) + String(format: "× · %.1fs", style.effectivePeriod)
    }
}

let randomPoolChoices = [
    Choice("all30", "全部 60 种 (动态+静态)", "All 60 (Dynamic + Static)", isAI: false),
    Choice("ai_logos", "仅 AI Logo (20 种)", "AI Logos Only (20)", isAI: true),
    Choice("dynamic20", "仅动态灯效 (20 种)", "20 Dynamic Only"),
    Choice("static10", "仅静态图案 (40 种)", "40 Static Only")
]
let colorModeChoices = [
    Choice("signature", "招牌色", "Signature"),
    Choice("rainbow", "彩虹流光", "Rainbow"),
    Choice("neon", "赛博霓虹", "Neon"),
    Choice("custom", "自选双色", "Custom")
]
let effectChoices = [
    Choice(LEDEffect.geminiStar.rawValue, "Gemini 星芒", "Gemini Star", isAI: true),
    Choice(LEDEffect.openaiKnot.rawValue, "ChatGPT 花结", "ChatGPT Knot", isAI: true),
    Choice(LEDEffect.claudeSun.rawValue, "Claude 暖阳", "Claude Sunburst", isAI: true),
    Choice(LEDEffect.deepseekWhale.rawValue, "DeepSeek 蓝鲸", "DeepSeek Whale", isAI: true),
    Choice(LEDEffect.codexCode.rawValue, "Codex 代码", "Codex </>", isAI: true),
    Choice(LEDEffect.antigravityA.rawValue, "Antigravity A", "Antigravity Lift", isAI: true),
    Choice(LEDEffect.kimiMoon.rawValue, "Kimi 新月", "Kimi Moon", isAI: true),
    Choice(LEDEffect.grokSlash.rawValue, "Grok 斜环", "Grok Slash", isAI: true),
    Choice(LEDEffect.perplexityPrism.rawValue, "Perplexity 棱镜", "Perplexity Prism", isAI: true),
    Choice(LEDEffect.doubaoPulse.rawValue, "豆包气泡", "Doubao Pulse", isAI: true),
    Choice(LEDEffect.thinkingWave.rawValue, "思考脑波", "Thinking Wave"),
    Choice(LEDEffect.orbitDots.rawValue, "双星轨道", "Dual Orbit"),
    Choice(LEDEffect.spinnerRing.rawValue, "极光加载环", "Aurora Spinner"),
    Choice(LEDEffect.questionPulse.rawValue, "问号脉冲 ?", "Question Pulse"),
    Choice(LEDEffect.crossFlash.rawValue, "红叉警示 ×", "Cross Flash"),
    Choice(LEDEffect.checkPulse.rawValue, "对勾呼吸 ✓", "Check Pulse"),
    Choice(LEDEffect.solidBreath.rawValue, "柔光呼吸", "Soft Breath"),
    Choice(LEDEffect.matrixRain.rawValue, "黑客矩阵雨", "Matrix Rain"),
    Choice(LEDEffect.audioEQ.rawValue, "AI 语音律动", "Voice EQ"),
    Choice(LEDEffect.radarSweep.rawValue, "雷达扫描波", "Radar Sweep")
]
let staticPatternChoices = [
    Choice(StaticPattern.gemini.rawValue, "Gemini 星芒", "Gemini Star", isAI: true),
    Choice(StaticPattern.openai.rawValue, "ChatGPT 花结", "ChatGPT Knot", isAI: true),
    Choice(StaticPattern.claude.rawValue, "Claude 太阳", "Claude Sun", isAI: true),
    Choice(StaticPattern.deepseek.rawValue, "DeepSeek 蓝鲸", "DeepSeek Whale", isAI: true),
    Choice(StaticPattern.codex.rawValue, "Codex <>", "Codex Brackets", isAI: true),
    Choice(StaticPattern.antigravity.rawValue, "Antigravity A", "Antigravity A", isAI: true),
    Choice(StaticPattern.kimi.rawValue, "Kimi 新月", "Kimi Crescent", isAI: true),
    Choice(StaticPattern.grok.rawValue, "Grok 斜环", "Grok Slash", isAI: true),
    Choice(StaticPattern.perplexity.rawValue, "Perplexity 棱镜", "Perplexity Prism", isAI: true),
    Choice(StaticPattern.chip.rawValue, "AI 芯片核心", "AI Core Chip", isAI: true),
    Choice(StaticPattern.icon_doubao.rawValue, "豆包气泡", "Doubao Bubble", isAI: true),
    Choice(StaticPattern.icon_qwen.rawValue, "通义千问", "Qwen Lotus", isAI: true),
    Choice(StaticPattern.icon_terminal.rawValue, "终端 >_", "Terminal"),
    Choice(StaticPattern.icon_robot.rawValue, "AI 机器人", "Robot"),
    Choice(StaticPattern.icon_rocket.rawValue, "火箭升空", "Rocket"),
    Choice(StaticPattern.icon_bolt.rawValue, "闪电算力", "Lightning"),
    Choice(StaticPattern.icon_wifi.rawValue, "无线信号", "Signal"),
    Choice(StaticPattern.icon_bug.rawValue, "调试甲虫", "Debug Bug"),
    Choice(StaticPattern.icon_shield.rawValue, "安全护盾", "Shield"),
    Choice(StaticPattern.icon_hourglass.rawValue, "沙漏计时", "Hourglass"),
    Choice(StaticPattern.pixel_heart.rawValue, "像素爱心", "Heart"),
    Choice(StaticPattern.pixel_smile.rawValue, "开心笑脸", "Smile"),
    Choice(StaticPattern.pixel_cat.rawValue, "像素小猫", "Pixel Cat"),
    Choice(StaticPattern.pixel_ghost.rawValue, "街机幽灵", "Ghost"),
    Choice(StaticPattern.pixel_invader.rawValue, "像素外星人", "Invader"),
    Choice(StaticPattern.pixel_crown.rawValue, "王者皇冠", "Crown"),
    Choice(StaticPattern.pixel_diamond.rawValue, "璀璨钻石", "Diamond"),
    Choice(StaticPattern.pixel_music.rawValue, "音符律动", "Music Note"),
    Choice(StaticPattern.pixel_sword.rawValue, "像素光剑", "Sword"),
    Choice(StaticPattern.pixel_gamepad.rawValue, "游戏手柄", "Gamepad"),
    Choice(StaticPattern.mood_coffee.rawValue, "续命咖啡", "Coffee"),
    Choice(StaticPattern.mood_fire.rawValue, "能量火焰", "Flame"),
    Choice(StaticPattern.mood_sun.rawValue, "晴空暖阳", "Sunny"),
    Choice(StaticPattern.mood_cloud.rawValue, "云朵漂浮", "Cloud"),
    Choice(StaticPattern.mood_rain.rawValue, "蓝雨滴", "Raindrop"),
    Choice(StaticPattern.mood_snow.rawValue, "雪花结晶", "Snowflake"),
    Choice(StaticPattern.mood_leaf.rawValue, "青翠嫩叶", "Leaf"),
    Choice(StaticPattern.mood_flower.rawValue, "樱花绽放", "Blossom"),
    Choice(StaticPattern.mood_paw.rawValue, "小爪印", "Paw Print"),
    Choice(StaticPattern.mood_star.rawValue, "幸运星", "Lucky Star")
]
let motionStyleChoices = [
    Choice(MotionStyle.normal.rawValue, "原速常亮", "Normal"),
    Choice(MotionStyle.breathe.rawValue, "柔光呼吸", "Breathe"),
    Choice(MotionStyle.pulse.rawValue, "双拍心跳", "Heartbeat"),
    Choice(MotionStyle.sparkle.rawValue, "星尘闪烁", "Sparkle"),
    Choice(MotionStyle.wave.rawValue, "对角扫光", "Diagonal Scan"),
    Choice(MotionStyle.strobe.rawValue, "双闪警示", "Double Strobe"),
    Choice(MotionStyle.ripple_out.rawValue, "中心扩散波", "Ripple Out"),
    Choice(MotionStyle.ripple_in.rawValue, "向心聚能波", "Ripple In"),
    Choice(MotionStyle.sweep_h.rawValue, "横向流光", "Horizontal Sweep"),
    Choice(MotionStyle.sweep_v.rawValue, "纵向瀑布", "Vertical Cascade"),
    Choice(MotionStyle.radar.rawValue, "雷达旋扫", "Radar Fade"),
    Choice(MotionStyle.checker.rawValue, "棋盘交替", "Checker Pulse"),
    Choice(MotionStyle.scroll_left.rawValue, "向左滚动", "Scroll Left"),
    Choice(MotionStyle.scroll_up.rawValue, "向上滚动", "Scroll Up"),
    Choice(MotionStyle.bounce_v.rawValue, "弹性跳动", "Vertical Bounce"),
    Choice(MotionStyle.shake.rawValue, "能量微震", "Energy Jitter"),
    Choice(MotionStyle.flicker.rawValue, "火焰摇曳", "Flame Flicker"),
    Choice(MotionStyle.aurora_tint.rawValue, "极光变幻", "Aurora Shift"),
    Choice(MotionStyle.curtain_open.rawValue, "中心帷幕", "Curtain Reveal"),
    Choice(MotionStyle.glitch.rawValue, "赛博故障", "Cyber Glitch")
]
let directionChoices = [
    Choice("forward", "正向", "Fwd"), Choice("reverse", "反向", "Rev"), Choice("pingpong", "往返", "Ping-Pong")
]
let presets = [
    Choice("10", "今日心情", "Today's mood"), Choice("5", "终端", "Terminal"),
    Choice("2", "扫描", "Scan"), Choice("1", "幽灵", "Ghost"),
    Choice("6", "板载原图", "Original artwork"), Choice("0", "熄屏", "Display off")
]
let desktopChoices = [
    Choice("antigravity", "Antigravity", "Antigravity"), Choice("codex", "Codex", "Codex"),
    Choice("claude-code", "Claude Code", "Claude Code"), Choice("desktop-ai", "通用桌面 AI", "Desktop AI")
]
let siteChoices = [
    Choice("gemini", "Gemini", "Gemini"), Choice("chatgpt", "ChatGPT", "ChatGPT"), Choice("claude", "Claude", "Claude"),
    Choice("deepseek", "DeepSeek", "DeepSeek"), Choice("kimi", "Kimi", "Kimi"), Choice("doubao", "豆包", "Doubao"),
    Choice("perplexity", "Perplexity", "Perplexity"), Choice("grok", "Grok", "Grok"), Choice("aistudio", "AI Studio", "AI Studio"),
    Choice("qianwen", "通义千问", "Qianwen"), Choice("yuanbao", "元宝", "Yuanbao")
]
