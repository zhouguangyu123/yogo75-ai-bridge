import Foundation

struct HubConfig: Codable, Equatable {
    var uiLanguage: AppLang = .zh
    var linkageMode = "smart"
    var webSideKeysEnabled = true
    var axProbeEnabled = true
    var enabledDesktopSources = Dictionary(uniqueKeysWithValues: desktopChoices.map { ($0.id, true) })
    var enabledWebSites = Dictionary(uniqueKeysWithValues: (siteChoices.map(\.id) + ["glic"]).map { ($0, true) })
    var customWebDomains: [String] = []
}

struct StateLedStyle: Codable, Equatable {
    var kind = "effect"
    var effect = "ai_gemini_star"
    var staticPattern = "logo_gemini"
    var randomPool = "all30"
    var randomSwitchSec = 12
    var colorMode = "signature"
    var primaryHex = "#0078FF"
    var secondaryHex = "#5AD2FF"
    var brightness = 95
    var periodSec = 2.0
    var motionStyle = "normal"
    var direction = "forward"
    var speedScale = 1.0
    var rotation = 0
    var effectivePeriod: Double { clamp(periodSec / speedScale, to: 0.30...30.0) }
    var presetMode = 1
    var speed = 2
    var customFrames = [["#000000"]]

    var isAnimated: Bool {
        kind == "effect" || kind == "random"
            || (kind == "static" && (colorMode == "rainbow" || colorMode == "neon" || motionStyle != "normal"))
            || (kind == "custom" && (customFrames.count > 1 || motionStyle != "normal"))
    }
    var isBlankCustom: Bool {
        kind == "custom" && editableFrames.allSatisfy { frame in frame.allSatisfy { $0 == "#000000" } }
    }
    var isPresetOff: Bool {
        kind == "preset" && presetMode == 0
    }
    var usesPalette: Bool {
        kind == "effect" || kind == "static" || kind == "random"
    }
    var usesPresetPrimaryColor: Bool {
        kind == "preset" && presetMode != 6 && presetMode != 0
    }

    static func defaultStyle(for state: String) -> Self {
        switch state {
        case "thinking":
            return StateLedStyle(effect: "thinking_wave", primaryHex: "#8A5CFF", secondaryHex: "#38BDF8",
                                 brightness: 90)
        case "running":
            return StateLedStyle()
        case "confirm":
            return StateLedStyle(effect: "question_pulse", primaryHex: "#FFC800", secondaryHex: "#FF8C00")
        case "error":
            return StateLedStyle(effect: "cross_flash", primaryHex: "#FF1E1E", secondaryHex: "#FF6B6B",
                                 brightness: 100)
        case "success":
            return StateLedStyle(kind: "preset", effect: "check_pulse", primaryHex: "#00E65A", secondaryHex: "#89FFAF",
                                 brightness: 90, presetMode: 10)
        case "idle":
            return StateLedStyle(kind: "preset", effect: "solid_breath", brightness: 90, presetMode: 6)
        default: return StateLedStyle()
        }
    }
    mutating func resetToDefault(for state: String) {
        self = .defaultStyle(for: state)
    }

    mutating func roll() {
        func another(_ choices: [Choice], excluding id: String) -> String {
            choices.filter { $0.id != id }.randomElement()?.id ?? id
        }
        if kind == "preset" {
            presetMode = Int(another(presets.filter { $0.id != "0" }, excluding: String(presetMode))) ?? presetMode
            return
        }
        switch kind {
        case "effect": effect = another(effectChoices, excluding: effect)
        case "static": staticPattern = another(staticPatternChoices, excluding: staticPattern)
        case "random": randomPool = another(randomPoolChoices, excluding: randomPool)
        case "custom":
            let pattern = StaticPattern.allCases.randomElement()!
            let frame = pattern.templateFrame
            if customFrames.isEmpty { customFrames = [frame] } else { customFrames[0] = frame }
        default: break
        }
    }

    static let blank = Array(repeating: "#000000", count: 36)
    var editableFrames: [[String]] {
        if customFrames.isEmpty { return [Self.blank] }
        return customFrames.prefix(4).map { frame in
            let valid = frame.prefix(36).map { parseHex($0) == nil ? "#000000" : $0.uppercased() }
            return valid + Self.blank.prefix(36 - valid.count)
        }
    }
}

enum LightingCandidate: Equatable {
    case effect(LEDEffect)
    case pattern(StaticPattern)

    var id: String {
        switch self {
        case .effect(let effect): return effect.rawValue
        case .pattern(let pattern): return pattern.rawValue
        }
    }

    static func pool(_ name: String) -> [Self] {
        let effects = LEDEffect.allCases.map(Self.effect)
        let patterns = StaticPattern.allCases.map(Self.pattern)
        switch name {
        case "dynamic20": return effects
        case "static10": return patterns
        case "ai_logos": return effects.filter { $0.id.hasPrefix("ai_") } + patterns.filter { $0.id.hasPrefix("logo_") }
        default: return effects + patterns
        }
    }

    // All four catalogs are nonempty. Exclude the previous item even on a manual reroll.
    static func pick(from pool: [Self], excluding current: Self? = nil) -> Self {
        pool.filter { $0 != current }.randomElement() ?? pool[0]
    }

    // A random first pick identifies a reproducible preview cycle on both sides of the process boundary.
    static func nextPreview(in pool: [Self], after current: Self) -> Self {
        func order(_ item: Self) -> UInt64 {
            item.id.utf8.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
        let cycle = pool.sorted { order($0) < order($1) }
        let index = cycle.firstIndex(of: current) ?? -1
        return cycle[(index + 1) % cycle.count]
    }

    func applying(to source: StateLedStyle) -> StateLedStyle {
        var style = source
        switch self {
        case .effect(let effect):
            style.kind = "effect"
            style.effect = effect.rawValue
        case .pattern(let pattern):
            style.kind = "static"
            style.staticPattern = pattern.rawValue
        }
        return style
    }
}

extension StateLedStyle {
    init(from decoder: Decoder) throws {
        // Dictionary entries inherit their own state's defaults. A standalone preview starts with running's style.
        self = Self.defaultStyle(for: decoder.codingPath.last?.stringValue ?? "running")
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        let mode = try? c.decode(String.self, forKey: .colorMode)
        colorMode = mode.flatMap { ["signature", "rainbow", "neon", "custom"].contains($0) ? $0 : nil } ?? "custom"
        if let name = try? c.decode(String.self, forKey: .kind), ["effect", "static", "random", "preset", "custom"].contains(name) {
            kind = name
        }
        if let name = try? c.decode(String.self, forKey: .effect) {
            let normalized = name == "star_breath" ? LEDEffect.geminiStar.rawValue : name
            if LEDEffect(rawValue: normalized) != nil { effect = normalized }
        }
        if let id = try? c.decodeIfPresent(String.self, forKey: .staticPattern),
           StaticPattern(rawValue: id) != nil { staticPattern = id }
        if let pool = try? c.decodeIfPresent(String.self, forKey: .randomPool),
           ["all30", "ai_logos", "dynamic20", "static10"].contains(pool) { randomPool = pool }
        randomSwitchSec = clamp((try? c.decodeIfPresent(Int.self, forKey: .randomSwitchSec)) ?? randomSwitchSec, to: 0...60)
        if let hex = try? c.decode(String.self, forKey: .primaryHex), parseHex(hex) != nil { primaryHex = hex }
        if let hex = try? c.decode(String.self, forKey: .secondaryHex), parseHex(hex) != nil { secondaryHex = hex }
        brightness = clamp((try? c.decode(Int.self, forKey: .brightness)) ?? brightness, to: 0...100)
        periodSec = clamp((try? c.decode(Double.self, forKey: .periodSec)) ?? periodSec, to: 0.5...12)
        if let id = try? c.decodeIfPresent(String.self, forKey: .motionStyle), MotionStyle(rawValue: id) != nil {
            motionStyle = id
        }
        if let id = try? c.decodeIfPresent(String.self, forKey: .direction), ["forward", "reverse", "pingpong"].contains(id) {
            direction = id
        }
        speedScale = clamp((try? c.decodeIfPresent(Double.self, forKey: .speedScale)) ?? speedScale, to: 0.15...3.5)
        let degrees = (try? c.decodeIfPresent(Int.self, forKey: .rotation)) ?? rotation
        let positiveDegrees = (degrees % 360 + 360) % 360
        rotation = ((positiveDegrees + 45) / 90 * 90) % 360
        presetMode = clamp((try? c.decode(Int.self, forKey: .presetMode)) ?? presetMode, to: 0...255)
        speed = clamp((try? c.decode(Int.self, forKey: .speed)) ?? speed, to: 1...5)
        if let frames = try? c.decode([[String]].self, forKey: .customFrames), !frames.isEmpty {
            customFrames = frames.prefix(4).map { frame in
                frame.prefix(36).map { parseHex($0) == nil ? "#000000" : $0 }
            }
        }
    }
}

struct LedConfig: Codable, Equatable {
    var successIdleSec = 180
    var alertIdleSec = 600
    var runningMaxSec = 1800
    var fps = 8
    var states: [String: StateLedStyle] = [:]
}

extension StaticPattern {
    var category: String {
        if rawValue.hasPrefix("logo_") || self == .icon_doubao || self == .icon_qwen { return "ai" }
        if rawValue.hasPrefix("icon_") { return "tech" }
        return rawValue.hasPrefix("pixel_") ? "pixel" : "mood"
    }
}

extension LedConfig {
    mutating func resetAllToDefaults() {
        self = LedConfig(states: states)
        for state in stateChoices {
            states[state.id] = .defaultStyle(for: state.id)
        }
    }

    mutating func shuffleLighting() {
        // Only shuffle the 5 active AI states; preserve "idle" so onboard 0x06 / Fn+Right Shift battery display stays intact.
        let targets = stateChoices.map(\.id).filter { $0 != "idle" }
        // A static logo and its animated counterpart count as the same design.
        var designs = Set<Substring>()
        let candidates = LightingCandidate.pool("all30").shuffled().filter { item in
            let parts = item.id.split(separator: "_")
            let design = ["ai", "logo"].contains(parts[0]) ? parts[1] : item.id[...]
            return designs.insert(design).inserted
        }
        let modes = ["signature", "rainbow", "neon"].shuffled()
        for (index, id) in targets.enumerated() {
            var style = candidates[index].applying(to: states[id] ?? .defaultStyle(for: id))
            style.colorMode = modes[index % modes.count]
            style.brightness = max(style.brightness, 70)
            states[id] = style
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        successIdleSec = clamp((try? c.decode(Int.self, forKey: .successIdleSec)) ?? 180, to: 0...86400)
        alertIdleSec = clamp((try? c.decode(Int.self, forKey: .alertIdleSec)) ?? 600, to: 1...86400)
        runningMaxSec = clamp((try? c.decode(Int.self, forKey: .runningMaxSec)) ?? 1800, to: 1...86400)
        fps = clamp((try? c.decode(Int.self, forKey: .fps)) ?? 8, to: 1...20)
        states = (try? c.decode([String: StateLedStyle].self, forKey: .states)) ?? [:]
        for state in stateChoices where states[state.id] == nil {
            states[state.id] = .defaultStyle(for: state.id)
        }
    }
}

// The hub replaces individual state styles atomically. Use the same granularity for local rebases.
struct LedChanges {
    private static let globals: [(String, WritableKeyPath<LedConfig, Int>)] = [
        ("fps", \.fps), ("successIdleSec", \.successIdleSec),
        ("alertIdleSec", \.alertIdleSec), ("runningMaxSec", \.runningMaxSec)
    ]
    private var values: [String: Int] = [:]
    private let states: [String: StateLedStyle]

    init(_ edited: LedConfig, since base: LedConfig) {
        for (key, path) in Self.globals where edited[keyPath: path] != base[keyPath: path] {
            values[key] = edited[keyPath: path]
        }
        states = edited.states.filter { base.states[$0.key] != $0.value }
    }
    var keys: Set<String> { Set(values.keys).union(states.keys.map { "states." + $0 }) }

    func applying(to current: LedConfig, excluding: Set<String> = []) -> LedConfig {
        var result = current
        for (key, path) in Self.globals where !excluding.contains(key) {
            if let value = values[key] { result[keyPath: path] = value }
        }
        for (state, value) in states where !excluding.contains("states." + state) {
            result.states[state] = value
        }
        return result
    }
    func requestBody(baseRevision: Int) throws -> Data {
        var patch: [String: Any] = values
        if !states.isEmpty {
            patch["states"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(states))
        }
        return try JSONSerialization.data(withJSONObject: ["patch": patch, "baseRevision": baseRevision])
    }
}

struct Health: Codable {
    struct Hardware: Codable {
        let connected: Bool?
        let transport: String?
        let pid: Int?
        let error: String?
    }
    struct Source: Codable {
        let state, detail: String
        let ts: Double
    }
    struct WebFocus: Codable {
        let active: Bool
        let site, browser: String
        let tabId: Int?
        let ts: Double
    }
    let ok: Bool
    let ledBin, resolved, winner, lastEmitted: String
    let output: String?
    let ledRevision: Int?
    let daemonAlive: Bool
    let hardware: Hardware
    let hubConfig: HubConfig
    let sources: [String: Source]
    let webFocus: WebFocus
}
