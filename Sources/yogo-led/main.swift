import Foundation
import IOKit
import IOKit.hid
import Darwin

private let targetVID = 0x373B        // 14139
private let wiredPID = 0x119B         // 4507 (USB wired, 64-byte HID)
private let wireless24gPID = 0x11FF   // 4607 (2.4G dongle, 32-byte HID)
private let targetUsagePage = 0xFF60  // 65376
private let targetUsage = 0x0061      // 97

private let executableURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).standardizedFileURL
private let configPath: String = {
    if let path = ProcessInfo.processInfo.environment["YOGO_LED_CONFIG"], !path.isEmpty {
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
    let sibling = executableURL.deletingLastPathComponent().appendingPathComponent("led-config.json").path
    if FileManager.default.fileExists(atPath: sibling) { return sibling }
    return (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/YogoAIBridge/led-config.json")
}()
private let hubManaged = ProcessInfo.processInfo.environment["YOGO_HUB_MANAGED"] == "1"
private let logsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs")
private let pidFilePath = (logsDir as NSString).appendingPathComponent("YogoLED.pid")
private let stateFilePath = (logsDir as NSString).appendingPathComponent("YogoLED.state")
private let writerLockPath = (logsDir as NSString).appendingPathComponent("YogoLED.lock")

private var shouldStopFlag: sig_atomic_t = 0

private func clamp<T: Comparable>(_ value: T, to range: ClosedRange<T>) -> T {
    min(max(value, range.lowerBound), range.upperBound)
}

// Keep this catalog and the RGB renderer identical in the standalone driver and control app.
enum LEDEffect: String, CaseIterable {
    case geminiStar = "ai_gemini_star"
    case openaiKnot = "ai_openai_knot"
    case claudeSun = "ai_claude_sun"
    case deepseekWhale = "ai_deepseek_whale"
    case codexCode = "ai_codex_code"
    case antigravityA = "ai_antigravity_a"
    case kimiMoon = "ai_kimi_moon"
    case grokSlash = "ai_grok_slash"
    case perplexityPrism = "ai_perplexity_prism"
    case doubaoPulse = "ai_doubao_pulse"
    case thinkingWave = "thinking_wave"
    case orbitDots = "orbit_dots"
    case spinnerRing = "spinner_ring"
    case questionPulse = "question_pulse"
    case crossFlash = "cross_flash"
    case checkPulse = "check_pulse"
    case solidBreath = "solid_breath"
    case matrixRain = "matrix_rain"
    case audioEQ = "audio_eq"
    case radarSweep = "radar_sweep"
}

enum StaticPattern: String, CaseIterable {
    case gemini = "logo_gemini"
    case openai = "logo_openai"
    case claude = "logo_claude"
    case deepseek = "logo_deepseek"
    case codex = "logo_codex"
    case antigravity = "logo_antigravity"
    case kimi = "logo_kimi"
    case grok = "logo_grok"
    case perplexity = "logo_perplexity"
    case chip = "logo_ai_chip"

    case icon_doubao
    case icon_qwen
    case icon_terminal
    case icon_robot
    case icon_rocket
    case icon_bolt
    case icon_wifi
    case icon_bug
    case icon_shield
    case icon_hourglass
    case pixel_heart
    case pixel_smile
    case pixel_cat
    case pixel_ghost
    case pixel_invader
    case pixel_crown
    case pixel_diamond
    case pixel_music
    case pixel_sword
    case pixel_gamepad
    case mood_coffee
    case mood_fire
    case mood_sun
    case mood_cloud
    case mood_rain
    case mood_snow
    case mood_leaf
    case mood_flower
    case mood_paw
    case mood_star

    var rows: [String] {
        switch self {
        case .gemini: return ["..+...", "..##..", ".#WW#+", "+#WW#.", "..##..", "...+.."]
        case .openai: return ["..##+.", "+#+.##", "W#..+#", "#+..#W", "##.+#+", ".+##.."]
        case .claude: return ["#.+..#", ".##.#.", "++WW#+", ".#WW++", "..#.##", "#.+..#"]
        case .deepseek: return ["....#+", ".###.#", "#W####", "#####.", ".#++..", "......"]
        case .codex: return ["...+..", ".#.+#.", "#..+.#", "#.+..#", ".#+.#.", "..+..."]
        case .antigravity: return ["..WW..", "..##..", ".#..#.", ".#++#.", "#....#", "#+..+#"]
        case .kimi: return ["..#+..", ".##..W", "##....", "##+...", "+#W..+", ".+###."]
        case .grok: return ["..##.W", ".#..W#", "#..W.#", "#.W..#", ".W..#.", "W.##.."]
        case .perplexity: return ["..WW..", ".#++#.", "#+..+#", "#+##+#", ".#++#.", "..WW.."]
        case .chip: return ["..++..", ".####.", "+#WW#+", "+#WW#+", ".####.", "..++.."]
        case .icon_doubao: return [".####.", "#WW++#", "#+..+#", "#....#", ".####.", ".#+..."]
        case .icon_qwen: return ["..W...", ".#W+#.", "#+WW+#", "#.++.#", ".#++#.", "..##.."]
        case .icon_terminal: return ["W++++#", "#....#", ".#....", "..W...", ".#....", "#..+++"]
        case .icon_robot: return ["..+W..", ".####.", "#W##W#", "+####+", ".#++#.", ".####."]
        case .icon_rocket: return ["....+#", "...#W#", "..#W+#", ".####.", "+##+..", "W+...."]
        case .icon_bolt: return ["...+W.", "..+#..", ".+###.", "...##.", "..+#..", ".W...."]
        case .icon_wifi: return [".####.", "#....#", ".++++.", "+....+", "..WW..", "..WW.."]
        case .icon_bug: return [".+..+.", "..WW..", "#.##.#", ".#++#.", "##++##", ".####."]
        case .icon_shield: return ["##WW##", "#++++#", "#+..+#", ".#++#.", ".#WW#.", "..##.."]
        case .icon_hourglass: return ["######", ".#WW#.", "..++..", "..+#..", ".#++#.", "##WW##"]
        case .pixel_heart: return [".##.##", "#W####", "#W+++#", ".#++#.", "..##..", "...#.."]
        case .pixel_smile: return [".++++.", "+W##W+", "##..##", "#.##.#", ".#..#.", "..++.."]
        case .pixel_cat: return ["#....#", "##..##", "#++++#", "#W##W#", ".#+W#.", "..##.."]
        case .pixel_ghost: return ["..##..", ".#++#.", "#W##W#", "#++++#", "######", "#.##.#"]
        case .pixel_invader: return [".+..+.", "#.##.#", "#W##W#", ".####.", ".#..#.", "+....+"]
        case .pixel_crown: return ["W....W", "#.++.#", "##WW##", ".####.", ".#++#.", ".####."]
        case .pixel_diamond: return [".####.", "#+WW+#", "##++##", ".#++#.", "..##..", "...+.."]
        case .pixel_music: return ["..#++W", "..#..#", "..#..#", ".##.##", "#W#+W#", ".#..#."]
        case .pixel_sword: return [".....W", "....W#", "...W#.", "#.+#..", ".##...", "+..#.."]
        case .pixel_gamepad: return ["......", ".####.", "##++##", "#W+W+#", "###.##", "#....#"]
        case .mood_coffee: return [".+.W..", "..+...", "#####+", "#WW#.+", "#####+", ".##..."]
        case .mood_fire: return ["...#..", "..##..", ".#+#.#", "#++###", "#+WW+#", ".####."]
        case .mood_sun: return ["+..+..", "..##.+", ".#WW#.", "+#WW#.", "..##..", "+..+.+"]
        case .mood_cloud: return ["......", "..##..", ".#WW#.", "#W+++#", "#++++#", ".####."]
        case .mood_rain: return ["...+..", "..+#..", ".+W##.", "#WW###", "#++###", ".####."]
        case .mood_snow: return ["#.+..#", ".#+.#.", "++WW++", "++WW++", ".#.++.", "#..+.#"]
        case .mood_leaf: return ["...+W#", "..#+##", ".#+###", "#+###.", "#W##..", "+....."]
        case .mood_flower: return [".##.#.", "#++###", ".+WW+.", "#+WW+#", "##++##", ".#..#."]
        case .mood_paw: return [".W..W.", ".+..+.", "#.##.#", "..++..", ".#++#.", ".####."]
        case .mood_star: return ["..W...", "..W+..", "##++##", ".#++#.", ".#..#.", "#....#"]
        }
    }
}

enum MotionStyle: String, CaseIterable {
    case normal
    case breathe
    case pulse
    case sparkle
    case wave
    case strobe
    case ripple_out
    case ripple_in
    case sweep_h
    case sweep_v
    case radar
    case checker
    case scroll_left
    case scroll_up
    case bounce_v
    case shake
    case flicker
    case aurora_tint
    case curtain_open
    case glitch
}

func staticGridRows(for patternId: String) -> [String] {
    (StaticPattern(rawValue: patternId) ?? .gemini).rows
}

private enum LEDState: String, CodingKey {
    case thinking, running, confirm, error, success, idle, off

    var defaultStyle: StateLedStyle {
        switch self {
        case .thinking:
            return StateLedStyle(effect: "thinking_wave", primaryHex: "#8A5CFF", secondaryHex: "#38BDF8",
                                 brightness: 90)
        case .running:
            return StateLedStyle()
        case .confirm:
            return StateLedStyle(effect: "question_pulse", primaryHex: "#FFC800", secondaryHex: "#FF8C00")
        case .error:
            return StateLedStyle(effect: "cross_flash", primaryHex: "#FF1E1E", secondaryHex: "#FF6B6B",
                                 brightness: 100)
        case .success:
            return StateLedStyle(kind: "preset", effect: "check_pulse", primaryHex: "#00E65A", secondaryHex: "#89FFAF",
                                 brightness: 90, presetMode: 10)
        case .idle:
            return StateLedStyle(kind: "preset", effect: "solid_breath", brightness: 90, presetMode: 6)
        case .off:
            return StateLedStyle(kind: "preset", primaryHex: "#000000", brightness: 0, presetMode: 0)
        }
    }

    func idleDelay(in config: LedConfig) -> Int? {
        guard !hubManaged else { return nil }
        switch self {
        case .thinking, .running: return config.runningMaxSec
        case .confirm, .error: return config.alertIdleSec
        case .success: return config.successIdleSec > 0 ? config.successIdleSec : nil
        case .idle, .off: return nil
        }
    }
}

private typealias RGB = (UInt8, UInt8, UInt8)
private let black: RGB = (0, 0, 0)

private func parseHex(_ hex: String) -> RGB? {
    guard hex.utf8.count == 7, hex.first == "#",
          hex.dropFirst().allSatisfy(\.isHexDigit),
          let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return (UInt8(value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value))
}

private struct StateLedStyle: Codable, Equatable {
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

    var needsLiveDaemon: Bool { kind != "preset" }
    var isAnimated: Bool {
        kind == "effect" || kind == "random"
            || (kind == "static" && (colorMode == "rainbow" || colorMode == "neon" || motionStyle != "normal"))
            || (kind == "custom" && (customFrames.count > 1 || motionStyle != "normal"))
    }
}

private enum LightingCandidate: Equatable {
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
        self = (LEDState(rawValue: decoder.codingPath.last?.stringValue ?? "") ?? .running).defaultStyle
        let c = try decoder.container(keyedBy: CodingKeys.self)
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

private struct LedConfig: Decodable {
    var successIdleSec = 180
    var alertIdleSec = 600
    var runningMaxSec = 1800
    var fps = 8
    var states: [String: StateLedStyle]?

    func style(for state: LEDState) -> StateLedStyle {
        states?[state.rawValue] ?? state.defaultStyle
    }
}

extension LedConfig {
    private enum CodingKeys: String, CodingKey { case successIdleSec, alertIdleSec, runningMaxSec, fps, states }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func bounded(_ key: CodingKeys, _ bounds: ClosedRange<Int>, _ fallback: Int) -> Int {
            if let n = try? c.decode(Int.self, forKey: key) { return clamp(n, to: bounds) }
            guard let n = try? c.decode(Double.self, forKey: key), n.isFinite, n.rounded() == n else { return fallback }
            return Int(clamp(n, to: Double(bounds.lowerBound)...Double(bounds.upperBound)))
        }
        successIdleSec = bounded(.successIdleSec, 0...86400, successIdleSec)
        alertIdleSec = bounded(.alertIdleSec, 1...86400, alertIdleSec)
        runningMaxSec = bounded(.runningMaxSec, 1...86400, runningMaxSec)
        fps = bounded(.fps, 1...20, fps)
        if let entries = try? c.nestedContainer(keyedBy: LEDState.self, forKey: .states) {
            var styles: [String: StateLedStyle] = [:]
            for state in entries.allKeys where state != .off {
                styles[state.rawValue] = try? entries.decode(StateLedStyle.self, forKey: state)
            }
            states = styles
        }
    }
}

private func loadConfig() -> LedConfig {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
          let cfg = try? JSONDecoder().decode(LedConfig.self, from: data) else { return LedConfig() }
    return cfg
}

// Captured fallback 56-byte lighting block (indexes 8..63 of wired write packet, where dot-matrix lives at [30..37])
private let defaultConfig56: [UInt8] = [
    // [0..1] reserved
    0x00, 0x00,
    // [2..29] backlight & sidelight config (28 bytes -> wired [10..37])
    0x03, 0x5A, 0x03, 0x00, 0x00, 0x2F, 0x54, 0xEB, 0x00, 0x00,
    0x01, 0x22, 0x01, 0x01, 0x00, 0xFF, 0x00, 0x00, 0x00,
    0x01, 0x5A, 0x03, 0x01, 0x00, 0xFF, 0x00, 0x00, 0x00,
    // [30..37] dot-matrix section placeholder (8 bytes -> wired [38..45])
    0x06, 0x5A, 0x02, 0x00, 0x01, 0x00, 0x78, 0xFF,
    // [38..55] tail (18 bytes -> wired [46..63])
    0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xFF, 0xFF, 0x00, 0x08, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00,
]

private struct HIDError: Error {
    let message: String
}

private final class ReportCollector {
    var expectedCmd: UInt8 = 0
    var expectedSeq: UInt8 = 0
    var matchedReport: [UInt8]?
}

private let inputReportCallback: IOHIDReportCallback = { context, _, _, _, _, report, len in
    guard let context = context else { return }
    let collector = Unmanaged<ReportCollector>.fromOpaque(context).takeUnretainedValue()
    var bytes = Array(UnsafeBufferPointer(start: report, count: len))
    // Normalize optional report-ID prefix on 2.4G / macOS HID reports
    if bytes.count >= 9 && bytes[0] != 0xAA && bytes[1] == 0xAA {
        bytes = Array(bytes.dropFirst())
    }
    if bytes.count >= 8 && bytes[0] == 0xAA && bytes[1] == collector.expectedCmd && bytes[5] == collector.expectedSeq {
        collector.matchedReport = bytes
    }
}

private struct DetectedDevice {
    let device: IOHIDDevice
    let pid: Int
    let isWireless: Bool
    let reportSize: Int
    let maxDataLen: Int
    let outputReportId: CFIndex
    var transportName: String { isWireless ? "2.4g" : "wired" }
}

private func resolveOutputReportId(device: IOHIDDevice) -> CFIndex {
    let match = [kIOHIDElementTypeKey as String: kIOHIDElementTypeOutput] as CFDictionary
    guard let elements = IOHIDDeviceCopyMatchingElements(device, match, 0) as? [IOHIDElement] else {
        return 0
    }
    for el in elements {
        let rid = IOHIDElementGetReportID(el)
        if rid != 0 {
            return CFIndex(rid)
        }
    }
    return 0
}

private func findYogoHIDDevice(manager: IOHIDManager) -> DetectedDevice? {
    guard let devSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return nil }
    var wiredMatch: DetectedDevice?
    var wirelessMatch: DetectedDevice?

    for dev in devSet {
        let vid = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let up = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
        let u = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
        guard vid == targetVID, up == targetUsagePage, u == targetUsage,
              (pid == wiredPID || pid == wireless24gPID) else {
            continue
        }
        let isWireless = (pid == wireless24gPID)
        let devMaxOut = (IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 0
        let reportSize = (devMaxOut == 32 || devMaxOut == 64) ? devMaxOut : (isWireless ? 32 : 64)
        let maxDataLen = reportSize - 8
        let rid = resolveOutputReportId(device: dev)
        let cand = DetectedDevice(
            device: dev,
            pid: pid,
            isWireless: isWireless,
            reportSize: reportSize,
            maxDataLen: maxDataLen,
            outputReportId: rid
        )
        if isWireless {
            wirelessMatch = cand
        } else {
            wiredMatch = cand
        }
    }
    // Prefer wired USB if both wired & 2.4G dongle are connected simultaneously
    return wiredMatch ?? wirelessMatch
}

// MARK: - Protocol Packet Builders (Shared Between Live HID & --self-test)

private func makeWriteConfigPackets(
    buf64: [UInt8],
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [[UInt8]] {
    let total = 64
    let step = max(8, maxDataLen)
    var out: [[UInt8]] = []
    var offset = 0
    while offset < total {
        let chunkLen = min(step, total - offset)
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x15
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(chunkLen & 0xFF)
        pkt[5] = nextSeq()
        pkt[6] = 0x00
        pkt[7] = 0x00
        for i in 0..<chunkLen {
            pkt[8 + i] = buf64[offset + i]
        }
        out.append(pkt)
        offset += chunkLen
    }
    return out
}

private func makeReadConfigPackets(
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [(offset: Int, len: Int, packet: [UInt8])] {
    let specs: [(Int, Int)] = (maxDataLen <= 24)
        ? [(0, 24), (24, 24), (48, 16)]
        : [(0, 56)]
    return specs.map { (offset, len) in
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x14
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(len & 0xFF)
        pkt[5] = nextSeq()
        return (offset, len, pkt)
    }
}

private func makeLiveFramePackets(
    pixels: [(UInt8, UInt8, UInt8)],
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [[UInt8]] {
    var payload = [UInt8]()
    payload.reserveCapacity(72)
    for i in 0..<36 {
        let (r, g, b) = i < pixels.count ? pixels[i] : (0, 0, 0)
        let v = (UInt16(r >> 3) << 11) | (UInt16(g >> 2) << 5) | UInt16(b >> 3)
        payload.append(UInt8(v & 0xFF))
        payload.append(UInt8((v >> 8) & 0xFF))
    }

    let step = max(8, maxDataLen)
    var packets: [[UInt8]] = []
    var offset = 0
    while offset < 72 {
        let chunkLen = min(step, 72 - offset)
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x3C
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(chunkLen & 0xFF)
        pkt[5] = nextSeq()
        pkt[6] = 0x00
        pkt[7] = 0x00
        for i in 0..<chunkLen {
            pkt[8 + i] = payload[offset + i]
        }
        packets.append(pkt)
        offset += chunkLen
    }
    return packets
}

private final class YogoHIDConnection {
    private var manager: IOHIDManager?
    private var detected: DetectedDevice?
    private let collector = ReportCollector()
    private var inBuf = [UInt8](repeating: 0, count: 64)
    private var seq: UInt8 = UInt8(truncatingIfNeeded: Int(Date().timeIntervalSince1970 * 100) & 0xFF)

    var isWireless: Bool { detected?.isWireless ?? false }
    var transportName: String { detected?.transportName ?? "unknown" }

    func open() -> Result<Void, HIDError> {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matchDict: [String: Any] = [
            kIOHIDVendorIDKey as String: targetVID,
            kIOHIDPrimaryUsagePageKey as String: targetUsagePage,
            kIOHIDPrimaryUsageKey as String: targetUsage,
        ]
        IOHIDManagerSetDeviceMatching(mgr, matchDict as CFDictionary)
        let mgrOpen = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if mgrOpen != kIOReturnSuccess {
            return .failure(HIDError(message: "IOHIDManagerOpen returned 0x\(String(mgrOpen, radix: 16))"))
        }
        guard let found = findYogoHIDDevice(manager: mgr) else {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            return .failure(HIDError(message: "ATK Yogo75 PRO raw HID interface (0xFF60/0x0061, wired 0x119B or 2.4G 0x11FF) not found"))
        }
        let openRes = IOHIDDeviceOpen(found.device, IOOptionBits(kIOHIDOptionsTypeNone))
        if openRes != kIOReturnSuccess {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            return .failure(HIDError(message: "IOHIDDeviceOpen returned 0x\(String(openRes, radix: 16))"))
        }

        let ctx = Unmanaged.passUnretained(collector).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(found.device, &inBuf, inBuf.count, inputReportCallback, ctx)
        IOHIDDeviceScheduleWithRunLoop(found.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        self.manager = mgr
        self.detected = found
        return .success(())
    }

    func close() {
        if let det = detected {
            IOHIDDeviceUnscheduleFromRunLoop(det.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(det.device, IOOptionBits(kIOHIDOptionsTypeNone))
            detected = nil
        }
        if let mgr = manager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }
    }

    private func nextSeq() -> UInt8 {
        let s = seq
        seq &+= 1
        return s
    }

    func sendAndWaitAck(packet: [UInt8], timeoutSec: TimeInterval? = nil) -> Result<[UInt8], HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        let waitSec = timeoutSec ?? (det.isWireless ? 0.60 : 0.20)
        let maxAttempts = det.isWireless ? 2 : 1

        var pkt = packet
        if pkt.count < det.reportSize {
            pkt.append(contentsOf: repeatElement(0, count: det.reportSize - pkt.count))
        } else if pkt.count > det.reportSize {
            pkt = Array(pkt.prefix(det.reportSize))
        }

        for attempt in 0..<maxAttempts {
            collector.expectedCmd = pkt[1]
            collector.expectedSeq = pkt[5]
            collector.matchedReport = nil

            let res = pkt.withUnsafeMutableBytes { raw -> IOReturn in
                guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return kIOReturnError }
                return IOHIDDeviceSetReport(det.device, kIOHIDReportTypeOutput, det.outputReportId, ptr, det.reportSize)
            }
            if res != kIOReturnSuccess {
                if attempt + 1 < maxAttempts {
                    usleep(15_000)
                    continue
                }
                return .failure(HIDError(message: "IOHIDDeviceSetReport(\(det.transportName)) cmd=0x\(String(pkt[1], radix: 16)) returned 0x\(String(res, radix: 16))"))
            }

            let deadline = Date().addingTimeInterval(waitSec)
            while collector.matchedReport == nil && Date() < deadline {
                CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.01, true)
            }

            guard let reply = collector.matchedReport else {
                if attempt + 1 < maxAttempts {
                    pkt[5] = nextSeq()
                    continue
                }
                return .failure(HIDError(message: "Timeout(\(det.transportName)) waiting ACK for cmd=0x\(String(pkt[1], radix: 16)) seq=0x\(String(pkt[5], radix: 16))"))
            }
            if reply.count < 8 || reply[7] != 0x55 {
                let statusByte = reply.count >= 8 ? String(format: "0x%02x", reply[7]) : "short(\(reply.count))"
                return .failure(HIDError(message: "HID NAK(\(det.transportName)) for cmd=0x\(String(pkt[1], radix: 16)) seq=0x\(String(pkt[5], radix: 16)) status=\(statusByte)"))
            }
            return .success(reply)
        }
        return .failure(HIDError(message: "Unexpected retry fallthrough"))
    }

    func unlockSession() -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        var pkt = [UInt8](repeating: 0, count: det.reportSize)
        pkt[0] = 0xAA; pkt[1] = 0x10; pkt[5] = nextSeq()
        return sendAndWaitAck(packet: pkt).map { _ in () }
    }

    /// Reads the live config block. Returns nil if any chunk fails so callers never write back guessed bytes.
    /// `length` is how many bytes were actually read (wired 56, 2.4G 64); bytes beyond it must not be rewritten.
    func readLiveConfig() -> (buf: [UInt8], length: Int)? {
        guard let det = detected else { return nil }
        var buf64 = [UInt8](repeating: 0, count: 64)
        var length = 0
        let reqs = makeReadConfigPackets(maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
        for req in reqs {
            guard case .success(let reply) = sendAndWaitAck(packet: req.packet),
                  reply.count >= 8 + req.len else {
                return nil
            }
            for i in 0..<req.len where (req.offset + i) < 64 {
                buf64[req.offset + i] = reply[8 + i]
            }
            length = max(length, min(64, req.offset + req.len))
        }
        return length > 0 ? (buf64, length) : nil
    }

    func readLiveConfig64() -> [UInt8] {
        readLiveConfig()?.buf ?? (defaultConfig56 + [UInt8](repeating: 0, count: 8))
    }

    func setPresetMode(
        mode: UInt8,
        brightness: UInt8,
        speed: UInt8,
        r: UInt8,
        g: UInt8,
        b: UInt8,
        preserveModeColors: Bool = false
    ) -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        if case .failure(let err) = unlockSession() { return .failure(err) }
        guard let live = readLiveConfig() else {
            return .failure(HIDError(message: "0x14 config read failed; refusing to overwrite keyboard backlight config"))
        }
        var buf64 = live.buf

        // end_sync_dot / prepare (0x3D)
        var pPrep = [UInt8](repeating: 0, count: det.reportSize)
        pPrep[0] = 0xAA; pPrep[1] = 0x3D; pPrep[5] = nextSeq()
        if case .failure(let err) = sendAndWaitAck(packet: pPrep) { return .failure(err) }

        if preserveModeColors {
            buf64[30] = mode
            buf64[31] = clamp(brightness, to: 10...100)
        } else {
            buf64[30] = mode
            buf64[31] = min(brightness, 100)
            buf64[32] = speed
            buf64[33] = 0x00
            buf64[34] = 0x01 // custom RGB enabled
            buf64[35] = r
            buf64[36] = g
            buf64[37] = b
        }

        // Only rewrite bytes we actually read back (wired reads 56 bytes; never zero the unread tail).
        let writePkts = makeWriteConfigPackets(buf64: buf64, maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
            .filter { Int($0[2]) | (Int($0[3]) << 8) < live.length }
        for pkt in writePkts {
            if case .failure(let err) = sendAndWaitAck(packet: pkt) { return .failure(err) }
        }
        return .success(())
    }

    func sendLiveFrame(_ pixels: [(UInt8, UInt8, UInt8)]) -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        let packets = makeLiveFramePackets(pixels: pixels, maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
        for pkt in packets {
            if case .failure(let err) = sendAndWaitAck(packet: pkt) { return .failure(err) }
        }
        return .success(())
    }
}

private func blend(_ a: RGB, _ b: RGB, by fraction: Double, intensity: Double) -> RGB {
    let mix = clamp(fraction, to: 0...1)
    let gain = clamp(intensity, to: 0...1)
    func channel(_ from: UInt8, _ to: UInt8) -> UInt8 {
        let value = Double(from) + (Double(to) - Double(from)) * mix
        return UInt8(clamping: Int((value * gain).rounded()))
    }
    return (channel(a.0, b.0), channel(a.1, b.1), channel(a.2, b.2))
}

private func rgb(_ value: UInt32) -> RGB {
    (UInt8(value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value))
}

private let neonStops = [0xFF1CF7, 0x00F5FF, 0x8A2BE2, 0x39FF14, 0xFF1CF7].map(rgb)

private func signatureStops(for id: String) -> [RGB] {
    let values: [UInt32]
    switch id {
    case "ai_gemini_star", "logo_gemini": values = [0x4285F4, 0x9B72CB, 0xD96570, 0xFFFFFF]
    case "ai_openai_knot", "logo_openai": values = [0x10A37F, 0x34D399, 0xA7F3D0, 0xFFFFFF]
    case "ai_claude_sun", "logo_claude": values = [0xD97757, 0xF4A261, 0xFDE68A, 0xFFF7ED]
    case "ai_deepseek_whale", "logo_deepseek": values = [0x1E40AF, 0x3B82F6, 0x38BDF8, 0xE0F2FE]
    case "ai_codex_code", "logo_codex": values = [0x10B981, 0x22D3EE, 0x818CF8, 0xECFEFF]
    case "ai_antigravity_a", "logo_antigravity": values = [0x6366F1, 0xA855F7, 0x38BDF8, 0xF0F9FF]
    case "ai_kimi_moon", "logo_kimi": values = [0x60A5FA, 0xC4B5FD, 0xFDE047, 0xF8FAFC]
    case "ai_grok_slash", "logo_grok": values = [0xF97316, 0xEF4444, 0xFACC15, 0xFFFFFF]
    case "ai_perplexity_prism", "logo_perplexity": values = [0x0EA5E9, 0x2DD4BF, 0xA78BFA, 0xECFEFF]
    case "ai_doubao_pulse": values = [0x3B82F6, 0xEC4899, 0xF59E0B, 0xFFFFFF]
    case "logo_ai_chip": values = [0x06B6D4, 0x8B5CF6, 0xF472B6, 0xFFFFFF]
    case "icon_doubao": values = [0x246BFD, 0x48DEFF, 0xFF46AD, 0xFFE9A6]
    case "icon_qwen": values = [0x5436ED, 0x994BFF, 0xFF69DC, 0xD7FCFF]
    case "icon_terminal": values = [0x037B69, 0x19D78B, 0x95FA36, 0xDFFFF7]
    case "icon_robot": values = [0x375EF3, 0x18BEFD, 0x4BFFD4, 0xFDE16D]
    case "icon_rocket": values = [0x4631C6, 0x458BFF, 0xFF5699, 0xFFF781]
    case "icon_bolt": values = [0xFF7321, 0xFFAB19, 0xFFE137, 0xFFFBD2]
    case "icon_wifi": values = [0x056AFF, 0x08B8FF, 0x16FFBA, 0xE5FFF2]
    case "icon_bug": values = [0x7B30C9, 0xF54570, 0xFF7F32, 0xD5FF74]
    case "icon_shield": values = [0x154BD4, 0x367CF8, 0x00F7CE, 0xF4FFAD]
    case "icon_hourglass": values = [0x8735D0, 0xCA55E8, 0xFFAC36, 0xFFF1A3]
    case "pixel_heart": values = [0xD80D56, 0xFF286C, 0xFF80AA, 0xFFF0FE]
    case "pixel_smile": values = [0xF79412, 0xFFCB25, 0xFFE65E, 0xFFFFF3]
    case "pixel_cat": values = [0xAE4AEF, 0xEF69AF, 0xFFAB60, 0xFFF6CF]
    case "pixel_ghost": values = [0x4125CF, 0x815DFF, 0x26E4FF, 0xF7EFFF]
    case "pixel_invader": values = [0x008D85, 0x23D955, 0xAFFF48, 0xFAF7A8]
    case "pixel_crown": values = [0xEB5628, 0xFF9C16, 0xF6D835, 0xFFF8B5]
    case "pixel_diamond": values = [0x164FCF, 0x2989FF, 0x42EFEE, 0xF2FEFF]
    case "pixel_music": values = [0x7736F2, 0xBC43FF, 0xFF49BA, 0xFFE2F6]
    case "pixel_sword": values = [0x236FC3, 0x24C8E0, 0x71FF8A, 0xFAFFF6]
    case "pixel_gamepad": values = [0x3456CE, 0x6D76FF, 0xFD4A94, 0xFDF5AA]
    case "mood_coffee": values = [0xAC3C23, 0xEF7F36, 0xFFC76B, 0xFFFFCD]
    case "mood_fire": values = [0xD92C27, 0xFF5F15, 0xFFA326, 0xFFF6AC]
    case "mood_sun": values = [0xF88317, 0xFCB83A, 0xFFDE41, 0xFFFAD2]
    case "mood_cloud": values = [0x477CDE, 0x68B3F9, 0xACE9FF, 0xF9FFFF]
    case "mood_rain": values = [0x1741B8, 0x008EED, 0x32D8FF, 0xCCFBFF]
    case "mood_snow": values = [0x5975ED, 0x40B4FD, 0x86F4FF, 0xF7FCFF]
    case "mood_leaf": values = [0x008145, 0x39CD54, 0x96F529, 0xE8FFAE]
    case "mood_flower": values = [0xCE266E, 0xFD58A3, 0xFF9BBB, 0xFFF387]
    case "mood_paw": values = [0x9C44C7, 0xD764DB, 0xFF977F, 0xFFF5CF]
    case "mood_star": values = [0xEB6C31, 0xFFB71B, 0xFFE74B, 0xFDFED5]
    case "thinking_wave": values = [0x7C3AED, 0x06B6D4, 0xF472B6, 0xE0F2FE]
    case "orbit_dots": values = [0x3B82F6, 0x93C5FD, 0xF97316, 0xFDE047]
    case "spinner_ring": values = [0x06B6D4, 0x8B5CF6, 0xEC4899, 0xFFFFFF]
    case "question_pulse": values = [0xF59E0B, 0xFDE047, 0xFB923C, 0xFFFBEB]
    case "cross_flash": values = [0xDC2626, 0xFF2E63, 0xF97316, 0xFFE4E6]
    case "check_pulse": values = [0x16A34A, 0x34D399, 0xA3E635, 0xECFDF5]
    case "solid_breath": values = [0x6366F1, 0xEC4899, 0xF59E0B, 0x38BDF8]
    case "matrix_rain": values = [0x064E3B, 0x10B981, 0x4ADE80, 0xECFDF5]
    case "audio_eq": values = [0x22C55E, 0xA3E635, 0xFACC15, 0xF97316, 0xEF4444, 0xEC4899]
    case "radar_sweep": values = [0x0D9488, 0x2DD4BF, 0xFACC15, 0xFFFFFF]
    default: return signatureStops(for: "ai_gemini_star")
    }
    return values.map(rgb)
}

private func wrapped(_ t: Double) -> Double { t - floor(t) }

private func paletteSample(_ stops: [RGB], t: Double, level: Double) -> RGB {
    guard !stops.isEmpty else { return black }
    let position = clamp(t, to: 0...1) * Double(stops.count - 1)
    let left = Int(position)
    return blend(stops[left], stops[min(left + 1, stops.count - 1)],
                 by: position - Double(left), intensity: level)
}

private func hsvToRgb(h: Double, s: Double, v: Double) -> RGB {
    let hue = wrapped(h) * 6
    func channel(_ offset: Double) -> UInt8 {
        let k = (offset + hue).truncatingRemainder(dividingBy: 6)
        let value = v * (1 - s * clamp(min(k, 4 - k), to: 0...1))
        return UInt8(clamping: Int((255 * value).rounded()))
    }
    return (channel(5), channel(3), channel(1))
}

private func animationCycle(elapsed: Double, period: Double, direction: String) -> Double {
    let rawCycle = max(0, elapsed).truncatingRemainder(dividingBy: period) / period
    switch direction {
    case "reverse": return (1 - rawCycle).truncatingRemainder(dividingBy: 1)
    case "pingpong": return rawCycle < 0.5 ? rawCycle * 2 : (1 - rawCycle) * 2
    default: return rawCycle
    }
}

private func wrappedDist(_ d: Double) -> Double { d - floor(d + 0.5) }

private func gaussianBand(_ d: Double, width: Double) -> Double {
    exp(-pow(wrappedDist(d) / width, 2))
}

private extension MotionStyle {
    func apply(to pixels: [RGB], cycle: Double) -> [RGB] {
        guard self != .normal else { return pixels }
        let angle = 2 * Double.pi * cycle
        // Sample the periodic grid between adjacent LED centers along one axis.
        func sample(_ x: Int, _ y: Int, offset: Double, vertical: Bool = false) -> RGB {
            let position = Double(vertical ? y : x) + offset
            let left = Int(floor(position))
            let a = (left % 6 + 6) % 6
            let b = (a + 1) % 6
            return blend(pixels[vertical ? a * 6 + x : y * 6 + a],
                         pixels[vertical ? b * 6 + x : y * 6 + b],
                         by: position - floor(position), intensity: 1)
        }
        func highlight(_ pixel: RGB, level: Double, whiteMix: Double) -> RGB {
            guard pixel != black else { return black }
            let shaded = blend(pixel, black, by: 0, intensity: level)
            return blend(shaded, (255, 255, 255), by: whiteMix, intensity: 1)
        }
        func sheen(_ pixel: RGB, band: Double) -> RGB {
            highlight(pixel, level: 0.38 + 0.62 * band, whiteMix: 0.26 * band)
        }
        return pixels.enumerated().map { index, pixel in
            let x = index % 6, y = index / 6
            let dx = Double(x) - 2.5, dy = Double(y) - 2.5
            let level: Double
            switch self {
            case .normal: return pixel
            case .scroll_left: return sample(x, y, offset: 6 * cycle)
            case .scroll_up: return sample(x, y, offset: 6 * cycle, vertical: true)
            case .bounce_v: return sample(x, y, offset: -sin(angle), vertical: true)
            case .shake: return sample(x, y, offset: sin(3 * angle) * (0.5 + 0.5 * cos(angle)))
            case .breathe: level = 0.34 + 0.66 * (0.5 + 0.5 * cos(angle))
            case .pulse:
                let b = max(gaussianBand(cycle - 0.16, width: 0.08), 0.82 * gaussianBand(cycle - 0.36, width: 0.09))
                return highlight(pixel, level: 0.34 + 0.66 * b, whiteMix: 0.18 * b)
            case .sparkle:
                let seed = wrapped(sin(Double(index + 1) * 78.233) * 43758.5453)
                let tw = pow(0.5 + 0.5 * sin(2 * .pi * (cycle * 2 + seed)), 2)
                return highlight(pixel, level: 0.42 + 0.58 * tw, whiteMix: 0.28 * max(0, tw - 0.5))
            case .wave: return sheen(pixel, band: gaussianBand(cycle - Double(x + y) / 10, width: 0.18))
            case .strobe: level = (cycle < 0.12 || (0.22..<0.34).contains(cycle)) ? 1.0 : 0.28
            case .ripple_out, .ripple_in:
                let radius = hypot(dx, dy) / 4
                return sheen(pixel, band: gaussianBand(cycle + (self == .ripple_in ? radius : -radius), width: 0.18))
            case .sweep_h: return sheen(pixel, band: gaussianBand(cycle - Double(x) / 6, width: 0.18))
            case .sweep_v: return sheen(pixel, band: gaussianBand(cycle - Double(y) / 6, width: 0.18))
            case .radar:
                let lag = wrapped(cycle - atan2(dy, dx) / (2 * .pi))
                return sheen(pixel, band: exp(-3.2 * lag))
            case .checker:
                let parity = (x + y).isMultiple(of: 2) ? 1.0 : -1.0
                level = 0.42 + 0.58 * (0.5 + 0.5 * parity * cos(angle))
            case .flicker:
                let seed = Double(index) * 2.39
                level = 0.72 + 0.14 * sin(3 * angle + seed) + 0.09 * sin(7 * angle - seed) + 0.05 * cos(11 * angle + dy)
            case .aurora_tint:
                let r = Double(pixel.0), g = Double(pixel.1), b = Double(pixel.2)
                let peak = max(r, g, b), delta = peak - min(r, g, b)
                guard peak > 0 else { return black }
                let hue: Double
                if delta == 0 { hue = 0 }
                else if peak == r { hue = (g - b) / delta / 6 }
                else if peak == g { hue = ((b - r) / delta + 2) / 6 }
                else { hue = ((r - g) / delta + 4) / 6 }
                return hsvToRgb(h: hue + cycle, s: max(delta / peak, 0.45), v: peak / 255)
            case .curtain_open:
                let edge = (1 - cos(angle)) * 1.8
                level = 0.24 + 0.76 * clamp(edge - abs(dx) + 0.5, to: 0...1)
            case .glitch:
                let lag = wrapped(cycle - Double(y) / 6)
                guard lag < 0.18 else { return pixel }
                let peak = sin(.pi * lag / 0.18)
                let shifted = sample(x, y, offset: (y.isMultiple(of: 2) ? 1 : -1) * 1.6 * peak)
                let value = max(shifted.0, shifted.1, shifted.2)
                let accent: RGB = y.isMultiple(of: 2) ? (0, value, value) : (value, 0, value)
                return blend(shifted, accent, by: 0.9 * peak, intensity: 1)
            }
            return blend(pixel, black, by: 0, intensity: level)
        }
    }
}

private func rotateGrid(_ pixels: [RGB], degrees: Int) -> [RGB] {
    guard degrees != 0 else { return pixels }
    return (0..<36).map { index in
        let x = index % 6, y = index / 6
        switch degrees {
        case 90: return pixels[(5 - x) * 6 + y]
        case 180: return pixels[35 - index]
        case 270: return pixels[x * 6 + 5 - y]
        default: return pixels[index]
        }
    }
}

private struct FrameRenderer {
    private static let gemini = Array(StaticPattern.gemini.rows.joined())
    private static let whale = Array(StaticPattern.deepseek.rows.joined())
    private static let codex = Array(StaticPattern.codex.rows.joined())
    private static let lift = Array(StaticPattern.antigravity.rows.joined())
    private static let moon = Array(StaticPattern.kimi.rows.joined())
    private static let grok = Array(StaticPattern.grok.rows.joined())
    private static let prism = Array(StaticPattern.perplexity.rows.joined())
    private static let bubble = Array([".####.", "#....#", "#+..+#", "#....#", ".####.", ".#...."].joined())
    private static let rainOffsets = [2, 5, 1, 4, 0, 3]
    private static let question = Array([".####.", "#....#", "...##.", "..#...", "......", "..#..."].joined())
    private static let check = Array(["......", ".....#", "....#.", "#..#..", ".##...", "......"].joined())

    private let staticGrid: [Character]?
    private let effect: LEDEffect
    private let mode: String
    private let stops: [RGB]
    private let primary: RGB
    private let secondary: RGB
    private let brightness: Double
    private let motion: MotionStyle
    private let direction: String
    private let rotation: Int
    private let period: Double
    private let frames: [[RGB]]

    init(_ style: StateLedStyle) {
        staticGrid = style.kind == "static" ? Array(staticGridRows(for: style.staticPattern).joined()) : nil
        effect = LEDEffect(rawValue: style.effect) ?? .geminiStar
        mode = style.colorMode
        stops = signatureStops(for: style.kind == "static" ? style.staticPattern : style.effect)
        primary = parseHex(style.primaryHex) ?? black
        secondary = parseHex(style.secondaryHex) ?? black
        brightness = Double(style.brightness) / 100.0
        motion = MotionStyle(rawValue: style.motionStyle) ?? .normal
        direction = style.direction
        rotation = style.rotation
        period = style.effectivePeriod
        frames = style.kind == "custom" ? style.customFrames.prefix(4).map { hexes in
            let pixels = hexes.prefix(36).map { parseHex($0) ?? black }
            return pixels + Array(repeating: black, count: 36 - pixels.count)
        } : []
    }

    func frame(at elapsed: TimeInterval) -> [RGB] {
        let cycle = animationCycle(elapsed: elapsed, period: period, direction: direction)
        let pixels = motion.apply(to: baseFrame(cycle: cycle), cycle: cycle)
        let output = brightness == 1 ? pixels : pixels.map { blend($0, black, by: 0, intensity: brightness) }
        return rotateGrid(output, degrees: rotation)
    }

    private func baseFrame(cycle: Double) -> [RGB] {
        if !frames.isEmpty {
            let position = cycle * Double(frames.count)
            let index = min(Int(position), frames.count - 1)
            let next = (index + 1) % frames.count
            return zip(frames[index], frames[next]).map {
                blend($0, $1, by: position - Double(index), intensity: 1)
            }
        }

        let angle = 2 * Double.pi * cycle
        let pulse = 0.5 + 0.5 * cos(angle)
        let orbitX = 2.1 * cos(angle), orbitY = 2.1 * sin(angle)
        func pixel(at index: Int) -> RGB {
            let x = Double(index % 6), y = Double(index / 6)
            let spatial = (x + y) / 10
            func color(_ tint: Double, _ level: Double, signature position: Double? = nil) -> RGB {
                switch mode {
                case "rainbow":
                    return hsvToRgb(h: x * 0.11 + y * 0.08 - cycle, s: 0.92, v: level)
                case "neon":
                    return paletteSample(neonStops, t: wrapped(x * 0.14 - y * 0.10 + cycle), level: level)
                case "signature":
                    return paletteSample(stops, t: position ?? (0.56 * spatial + 0.44 * tint), level: level)
                default:
                    return blend(primary, secondary, by: tint, intensity: level)
                }
            }
            func glyph(_ mark: Character, level: Double) -> RGB {
                switch mark {
                case "#": return color(0, level, signature: spatial * 0.68)
                case "+": return color(1, level, signature: 0.42 + spatial * 0.4)
                case "W": return color(0.5, level, signature: 0.88 + spatial * 0.12)
                default: return black
                }
            }
            if let staticGrid { return glyph(staticGrid[index], level: 1) }
            let dx = x - 2.5, dy = y - 2.5
            let radius = hypot(dx, dy), bearing = atan2(dy, dx)
            switch effect {
            case .geminiStar:
                switch Self.gemini[index] {
                case "W": return glyph("W", level: 0.84 + 0.16 * pulse)
                case "+", "#":
                    let tip = radius > 2
                    return color(tip ? 0.85 : 0.1, tip ? 0.28 + 0.72 * pulse : 0.60 + 0.40 * pulse)
                default: return black
                }
            case .openaiKnot:
                // Six interlocking lobes rotate around a two-by-two open center.
                let lobe = 6 * (bearing - angle)
                let ridge = 2.04 + 0.40 * cos(lobe)
                let band = max(0, 1 - abs(radius - ridge) / 0.92)
                return color(0.5 + 0.5 * sin(lobe), band * (0.78 + 0.22 * cos(lobe)))
            case .claudeSun:
                let rays = 0.5 + 0.5 * cos(9 * bearing + 0.45 * sin(angle))
                let crest = 0.5 + 0.5 * cos(2.4 * radius - angle)
                return color(crest, radius < 1 ? 1 : pow(rays, 0.7) * (0.26 + 0.74 * crest))
            case .deepseekWhale:
                let row = index / 6 - (sin(angle) < -0.35 ? 1 : 0)
                if row >= 0 {
                    let mark = Self.whale[row * 6 + index % 6]
                    if mark != "." { return glyph(mark, level: 0.88 + 0.12 * pulse) }
                }
                let wave = 4.95 + 0.48 * sin(angle - 1.3 * x)
                return color(1, max(0, 1 - abs(y - wave) / 0.7) * 0.63)
            case .codexCode:
                let mark = Self.codex[index]
                if mark == "#" { return color(0, 0.84) }
                guard mark == "+" else { return black }
                let cursor = 0.5 + 0.5 * cos(angle - y * .pi / 3)
                return color(1, 0.20 + 0.80 * cursor)
            case .antigravityA:
                let mark = Self.lift[index]
                if mark == "." && y >= 4 && abs(dx) < 1.5 {
                    let exhaust = 0.5 + 0.5 * sin(angle + y * 1.8)
                    return color(1, 0.68 * exhaust)
                }
                return glyph(mark, level: mark == "+" ? 0.4 + 0.6 * pulse : 0.92)
            case .kimiMoon:
                let mark = Self.moon[index]
                if index == 11 { return color(1, 0.15 + 0.85 * pow(pulse, 3)) }
                return glyph(mark, level: 0.78 + 0.22 * pulse)
            case .grokSlash:
                if Self.grok[index] == "W" {
                    let beam = 0.5 + 0.5 * cos(angle + x * .pi / 3)
                    return color(1, 0.30 + 0.70 * beam)
                }
                return glyph(Self.grok[index], level: 0.73)
            case .perplexityPrism:
                let facet = (dx * dy >= 0 ? pulse : 1 - pulse)
                return glyph(Self.prism[index], level: 0.35 + 0.65 * facet)
            case .doubaoPulse:
                let mark = Self.bubble[index]
                if mark == "+" { return color(1, 0.22 + 0.78 * pulse) }
                let ripple = 0.5 + 0.5 * cos(angle - radius * 1.8)
                return glyph(mark, level: 0.55 + 0.45 * ripple)
            case .thinkingWave:
                let wave = angle - x * .pi / 3
                let distance = abs(dy - 1.8 * sin(wave))
                return color(0.5 + 0.5 * cos(wave), max(0, 1 - distance / 1.6))
            case .orbitDots:
                let first = hypot(dx - orbitX, dy - orbitY)
                let second = hypot(dx + orbitX, dy + orbitY)
                let level = max(0, 1 - min(first, second) / 1.65)
                let planet = first < second ? 0.0 : 1.0
                return color(planet, level, signature: (2 * planet + 1 - level) / 3)
            case .spinnerRing:
                let ring = max(0, 1 - abs(hypot(dx, dy) - 2.2))
                let trail = (cycle - atan2(dy, dx) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                return color(1 - trail, ring * (0.08 + 0.92 * pow(1 - trail, 2)))
            case .questionPulse:
                guard Self.question[index] == "#" else { return black }
                return color(y / 5, 0.45 + 0.55 * pulse)
            case .crossFlash:
                guard abs(dx) == abs(dy) else { return black }
                return color(abs(dx) / 2.5 * pulse, 0.18 + 0.82 * pow(pulse, 3))
            case .checkPulse:
                guard Self.check[index] == "#" else { return black }
                return color(x / 5, 0.35 + 0.65 * pulse)
            case .solidBreath:
                return color(0.5 - 0.5 * sin(angle), 0.20 + 0.80 * pulse,
                             signature: spatial + 0.15 * sin(angle) * sin(.pi * spatial))
            case .matrixRain:
                // Deterministic column offsets and integer speeds loop at the period boundary.
                let head = cycle * (index % 3 == 0 ? 12 : 6) + Double(Self.rainOffsets[index % 6])
                let trail = (head - y + 6).truncatingRemainder(dividingBy: 6)
                let headGlow = exp(-trail)
                return color(headGlow, exp(-1.05 * trail), signature: 0.85 * headGlow + 0.15 * spatial)
            case .audioEQ:
                let height = 3.1 + 1.5 * sin(angle + 1.75 * x) + 1.1 * cos(2 * angle - x)
                let fill = clamp(height - (5 - y), to: 0...1)
                let row = (5 - y) / 5
                return color(row, fill, signature: row)
            case .radarSweep:
                guard radius <= 3.1 else { return black }
                let lag = (cycle - bearing / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                return color(1 - lag, radius < 1 ? 0.82 : exp(-5 * lag))
            }
        }
        return (0..<36).map(pixel)
    }
}

private extension YogoHIDConnection {
    var productID: Int { detected?.pid ?? 0 }

    func apply(_ style: StateLedStyle) -> Result<Void, HIDError> {
        if style.kind == "preset" {
            let (r, g, b) = parseHex(style.primaryHex) ?? black
            return setPresetMode(mode: UInt8(style.presetMode), brightness: UInt8(style.brightness),
                                 speed: UInt8(style.speed), r: r, g: g, b: b,
                                 preserveModeColors: style.presetMode == 6)
        }
        return unlockSession().flatMap {
            if let live = readLiveConfig()?.buf, live[30] == 0x00 || live[31] == 0x00 {
                if case .failure(let err) = setPresetMode(
                    mode: live[30] == 0x00 ? 0x06 : live[30],
                    brightness: max(live[31], 0x5A),
                    speed: live[32], r: live[35], g: live[36], b: live[37],
                    preserveModeColors: true
                ) {
                    return .failure(err)
                }
            }
            return sendLiveFrame(FrameRenderer(style).frame(at: 0))
        }
    }
}

private func writeStateFile(_ state: String) {
    try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
    try? state.write(toFile: stateFilePath, atomically: true, encoding: .utf8)
}

private func writePidFile(_ pid: pid_t) throws {
    try "\(pid)\n".write(toFile: pidFilePath, atomically: true, encoding: .utf8)
}

private func registeredPID() -> pid_t? {
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8) else { return nil }
    return pid_t(raw.trimmingCharacters(in: .whitespacesAndNewlines))
}

/// Guards against PID reuse: only signal a process whose executable is actually yogo-led.
private func isYogoLedProcess(_ pid: Int32) -> Bool {
    var buf = [CChar](repeating: 0, count: 4096)
    let n = proc_pidpath(pid, &buf, UInt32(buf.count))
    guard n > 0 else { return false }
    let path = String(cString: buf)
    guard path == executableURL.resolvingSymlinksInPath().path || path.hasSuffix("/yogo-led") else { return false }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) != size || info.pbi_status != UInt32(SZOMB)
}

private final class LEDFileLock {
    private let fd: Int32

    init(_ path: String) throws {
        fd = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        if fd < 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    @discardableResult func acquire(nonblocking: Bool = false) throws -> Bool {
        while flock(fd, LOCK_EX | (nonblocking ? LOCK_NB : 0)) != 0 {
            if errno == EINTR { continue }
            if nonblocking && errno == EWOULDBLOCK { return false }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return true
    }

    func unlock() { _ = flock(fd, LOCK_UN) }
    deinit { Darwin.close(fd) }
}

// Serialize the interval between releasing the HID lock and registering a child.
private func withHandoff<T>(_ body: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
    let gate = try LEDFileLock(writerLockPath + ".handoff")
    try gate.acquire()
    defer { gate.unlock() }
    return try body()
}

// Returns with the HID lock held. Also wait out an older daemon which predates flock.
private func stopExistingDaemon(_ writer: LEDFileLock) throws {
    let old = registeredPID().flatMap { $0 > 1 && $0 != getpid() && isYogoLedProcess($0) ? $0 : nil }
    func send(_ sig: Int32, to pid: pid_t) throws {
        if kill(pid, sig) != 0 && errno != ESRCH { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
    if let old { try send(SIGTERM, to: old) }
    let start = ProcessInfo.processInfo.systemUptime
    let deadline = start + 2
    var locked = false
    var escalated = false
    while true {
        if !locked { locked = try writer.acquire(nonblocking: true) }
        let oldActive = old.map { registeredPID() == $0 && isYogoLedProcess($0) } ?? false
        if locked && !oldActive { break }
        if oldActive, let old, !escalated, ProcessInfo.processInfo.systemUptime >= deadline {
            try send(SIGKILL, to: old)
            escalated = true
        }
        // Never hang forever on a lock held by an unregistered writer.
        if ProcessInfo.processInfo.systemUptime - start > 6 {
            if locked { writer.unlock() }
            throw HIDError(message: "HID writer lock busy (another yogo-led instance did not exit)")
        }
        usleep(20_000)
    }
    if registeredPID() != nil { try FileManager.default.removeItem(atPath: pidFilePath) }
}

private func withCommandWriter(_ body: (LEDFileLock) throws -> Void) throws {
    try withHandoff {
        let writer = try LEDFileLock(writerLockPath)
        try stopExistingDaemon(writer)
        defer { writer.unlock() }
        try body(writer)
    }
}

private func installSignalHandlers() {
    signal(SIGPIPE, SIG_IGN)
    signal(SIGTERM) { _ in shouldStopFlag = 1 }
    signal(SIGINT) { _ in shouldStopFlag = 1 }
}

private func spawnDetached(args: [String], releasing writer: LEDFileLock, previewStyle: StateLedStyle? = nil) throws {
    let exePath = executableURL.path
    let argvStrings = [exePath] + args
    var cArgs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
    cArgs.append(nil)
    defer {
        for ptr in cArgs where ptr != nil { free(ptr) }
    }

    var envStrings = ["HOME=\(NSHomeDirectory())", "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
                      "YOGO_LED_CHILD=1", "YOGO_LED_CONFIG=\(configPath)"]
    if let managed = ProcessInfo.processInfo.environment["YOGO_HUB_MANAGED"] {
        envStrings.append("YOGO_HUB_MANAGED=\(managed)")
    }
    // The caller may replace or unlink the preview file as soon as the launcher returns.
    if let previewStyle {
        let json = try JSONEncoder().encode(previewStyle)
        envStrings.append("YOGO_LED_PREVIEW_STYLE=" + String(decoding: json, as: UTF8.self))
    }
    var cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
    cEnv.append(nil)
    defer {
        for ptr in cEnv where ptr != nil { free(ptr) }
    }

    var fileActions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&fileActions)
    posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
    defer { posix_spawn_file_actions_destroy(&fileActions) }

    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    defer { posix_spawnattr_destroy(&attr) }

    var childPid: pid_t = 0
    writer.unlock()
    let rc = posix_spawn(&childPid, exePath, &fileActions, &attr, &cArgs, &cEnv)
    guard rc == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc)) }
    try writePidFile(childPid)
}

private func wait(until deadline: TimeInterval) {
    while shouldStopFlag == 0 {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return }
        usleep(useconds_t(min(remaining, 0.05) * 1_000_000))
    }
}

private struct FramePlayback {
    let style: StateLedStyle
    let pool: [LightingCandidate]
    let switchInterval: TimeInterval
    let preview: Bool
    private(set) var candidate: LightingCandidate?
    private(set) var nextSwitchElapsed: TimeInterval
    private(set) var candidateStart: TimeInterval = 0
    private(set) var renderer: FrameRenderer
    private(set) var activeStyle: StateLedStyle

    init(_ style: StateLedStyle, initialID: String? = nil, preview: Bool = false) {
        self.style = style
        self.preview = preview
        pool = style.kind == "random" ? LightingCandidate.pool(style.randomPool) : []
        if !pool.isEmpty {
            candidate = pool.first { $0.id == initialID } ?? LightingCandidate.pick(from: pool)
        }
        let seconds = Double(style.randomSwitchSec)
        switchInterval = pool.isEmpty || seconds == 0 ? .infinity : seconds
        nextSwitchElapsed = switchInterval
        activeStyle = candidate?.applying(to: style) ?? style
        renderer = FrameRenderer(activeStyle)
    }

    mutating func rotateIfDue(at elapsed: TimeInterval) -> Bool {
        guard elapsed >= nextSwitchElapsed else { return false }
        let shared = preview ? candidate.map { LightingCandidate.nextPreview(in: pool, after: $0) } : nil
        let next = shared ?? LightingCandidate.pick(from: pool, excluding: candidate)
        candidate = next
        activeStyle = next.applying(to: style)
        renderer = FrameRenderer(activeStyle)
        candidateStart = elapsed
        nextSwitchElapsed = elapsed + switchInterval
        return true
    }
}

private func renderFrames(_ style: StateLedStyle, on conn: YogoHIDConnection, fps: Int,
                          duration: TimeInterval?, initialID: String? = nil, preview: Bool = false,
                          alreadyApplied: Bool = false) throws {
    var playback = FramePlayback(style, initialID: initialID, preview: preview)
    let start = ProcessInfo.processInfo.systemUptime
    let deadline = duration.map { start + $0 } ?? .infinity
    var lastSent: [RGB]? = alreadyApplied ? playback.renderer.frame(at: 0) : nil
    var nextUnlock = playback.activeStyle.isAnimated ? start + 3.0 : .infinity
    var nextFrame = (alreadyApplied && !playback.activeStyle.isAnimated) ? .infinity : start

    if !alreadyApplied {
        try conn.unlockSession().get()
    }

    while shouldStopFlag == 0 {
        let now = ProcessInfo.processInfo.systemUptime
        guard now < deadline else { return }
        let elapsed = now - start
        let rotated = playback.rotateIfDue(at: elapsed)
        if rotated {
            lastSent = nil
            nextFrame = now
            nextUnlock = playback.activeStyle.isAnimated ? now + 3.0 : .infinity
            _ = conn.unlockSession()
        } else if playback.activeStyle.isAnimated && now >= nextUnlock {
            _ = conn.unlockSession()
            nextUnlock = now + 3.0
        }
        guard shouldStopFlag == 0 else { return }
        if rotated || now >= nextFrame {
            let pixels = playback.renderer.frame(at: elapsed - playback.candidateStart)
            var sentOK = true
            if lastSent == nil || !pixels.elementsEqual(lastSent!, by: ==) {
                // Only record a frame as shown once every chunk is ACKed; otherwise re-unlock and retry soon.
                if case .success = conn.sendLiveFrame(pixels) {
                    lastSent = pixels
                } else {
                    sentOK = false
                    _ = conn.unlockSession()
                }
            }
            if !sentOK {
                nextFrame = now + 0.5
            } else if playback.activeStyle.isAnimated {
                let effectiveFps = conn.isWireless ? min(fps, 6) : fps
                nextFrame = now + 1 / Double(max(1, effectiveFps))
            } else {
                nextFrame = .infinity
            }
        }
        wait(until: min(nextFrame, nextUnlock, deadline, start + playback.nextSwitchElapsed))
    }
}

private enum DaemonMode {
    case state(LEDState)
    case preview(StateLedStyle, duration: TimeInterval, restore: Bool)
    case waitIdle(seconds: Int)
}

private func runDaemon(_ mode: DaemonMode, initialID: String? = nil) throws {
    let writer: LEDFileLock? = try withHandoff {
        let lock = try LEDFileLock(writerLockPath)
        if ProcessInfo.processInfo.environment["YOGO_LED_CHILD"] == "1" {
            guard registeredPID() == getpid() else { return nil }
            try lock.acquire()
        } else {
            try stopExistingDaemon(lock)
        }
        installSignalHandlers()
        try writePidFile(getpid())
        return lock
    }
    guard let writer else { return }
    defer {
        if registeredPID() == getpid() { try? FileManager.default.removeItem(atPath: pidFilePath) }
        writer.unlock()
    }

    guard shouldStopFlag == 0 else { return }

    let cfg = loadConfig()
    let conn = YogoHIDConnection()
    defer { conn.close() }

    switch mode {
    case .preview(let style, let duration, let restore):
        let deadline = ProcessInfo.processInfo.systemUptime + duration
        if style.needsLiveDaemon {
            do {
                try conn.open().get()
                let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
                try renderFrames(style, on: conn, fps: cfg.fps, duration: remaining, initialID: initialID,
                                 preview: true, alreadyApplied: true)
            } catch {
                if !restore { throw error }
                // The launcher already applied a frame. Keep the timer if the device briefly disappears.
            }
        }
        guard restore else { return }
        wait(until: deadline)
    case .state(let st):
        try conn.open().get()
        let style = cfg.style(for: st)
        let delay = st.idleDelay(in: cfg)
        if style.needsLiveDaemon {
            try renderFrames(style, on: conn, fps: cfg.fps, duration: delay.map(Double.init), initialID: initialID, alreadyApplied: true)
        } else {
            try conn.apply(style).get()
            if let delay {
                wait(until: ProcessInfo.processInfo.systemUptime + Double(delay))
            }
        }
        guard delay != nil else { return }
    case .waitIdle(let seconds):
        wait(until: ProcessInfo.processInfo.systemUptime + Double(clamp(seconds, to: 0...86400)))
    }

    guard shouldStopFlag == 0, registeredPID() == getpid() else { return }
    conn.close()
    try conn.open().get()
    let idleConfig = loadConfig()
    let idleStyle = idleConfig.style(for: .idle)
    let first = FramePlayback(idleStyle)
    try conn.apply(first.activeStyle).get()
    guard shouldStopFlag == 0 else { return }
    writeStateFile(LEDState.idle.rawValue)
    if idleStyle.needsLiveDaemon {
        try renderFrames(idleStyle, on: conn, fps: idleConfig.fps, duration: nil, initialID: first.candidate?.id, alreadyApplied: true)
    }
}

private func runSelfTest() throws {
    // Independent open file descriptions must contend even inside one test process.
    let testLock = FileManager.default.temporaryDirectory.appendingPathComponent("YogoLED-\(UUID()).lock")
    defer { try? FileManager.default.removeItem(at: testLock) }
    let launcher = try LEDFileLock(testLock.path)
    let child = try LEDFileLock(testLock.path)
    try launcher.acquire()
    let overlapped = try child.acquire(nonblocking: true)
    precondition(!overlapped)
    launcher.unlock()
    let handedOff = try child.acquire(nonblocking: true)
    precondition(handedOff)
    child.unlock()

    var sequence: UInt8 = 0x10
    func next() -> UInt8 {
        defer { sequence &+= 1 }
        return sequence
    }

    var buf64 = defaultConfig56 + [UInt8](repeating: 0, count: 8)
    buf64.replaceSubrange(30..<38, with: [0x0A, 0x5A, 0x02, 0x00, 0x01, 0x00, 0xE6, 0x5A])

    let wiredWrite = makeWriteConfigPackets(buf64: buf64, maxDataLen: 56, reportSize: 64, nextSeq: next)
    precondition(wiredWrite.count == 2 && wiredWrite.allSatisfy { $0.count == 64 })
    precondition(wiredWrite[0][1] == 0x15 && wiredWrite[0][2] == 0 && wiredWrite[0][4] == 56)
    precondition(wiredWrite[0][38..<46].elementsEqual(buf64[30..<38]))
    precondition(wiredWrite[1][1] == 0x15 && wiredWrite[1][2] == 0x38 && wiredWrite[1][4] == 8)

    let wifiWrite = makeWriteConfigPackets(buf64: buf64, maxDataLen: 24, reportSize: 32, nextSeq: next)
    precondition(wifiWrite.count == 3 && wifiWrite.allSatisfy { $0.count == 32 })
    precondition(wifiWrite[0][2] == 0 && wifiWrite[0][4] == 24)
    precondition(wifiWrite[1][2] == 24 && wifiWrite[1][4] == 24)
    precondition(wifiWrite[1][14..<22].elementsEqual(buf64[30..<38]))
    precondition(wifiWrite[2][2] == 48 && wifiWrite[2][4] == 16)

    let frame = FrameRenderer(LEDState.running.defaultStyle).frame(at: 0)
    let wiredLive = makeLiveFramePackets(pixels: frame, maxDataLen: 56, reportSize: 64, nextSeq: next)
    precondition(wiredLive.count == 2 && wiredLive.allSatisfy { $0.count == 64 })
    precondition(wiredLive[0][4] == 56 && wiredLive[1][2] == 56 && wiredLive[1][4] == 16)

    let wifiLive = makeLiveFramePackets(pixels: frame, maxDataLen: 24, reportSize: 32, nextSeq: next)
    precondition(wifiLive.count == 3 && wifiLive.allSatisfy { $0.count == 32 })
    precondition(wifiLive[0][2] == 0 && wifiLive[0][4] == 24)
    precondition(wifiLive[1][2] == 24 && wifiLive[1][4] == 24)
    precondition(wifiLive[2][2] == 48 && wifiLive[2][4] == 24)

    let wiredRead = makeReadConfigPackets(maxDataLen: 56, reportSize: 64, nextSeq: next)
    let wifiRead = makeReadConfigPackets(maxDataLen: 24, reportSize: 32, nextSeq: next)
    precondition(wiredRead.count == 1 && wiredRead[0].len == 56 && wiredRead[0].packet.count == 64)
    precondition(wifiRead.map(\.len) == [24, 24, 16] && wifiRead.allSatisfy { $0.packet.count == 32 })

    precondition(LEDEffect.allCases.count == 20)
    for effect in LEDEffect.allCases {
        let style = StateLedStyle(effect: effect.rawValue)
        let pixels = FrameRenderer(style).frame(at: style.periodSec / 4)
        precondition(pixels.count == 36 && pixels.contains { $0 != black }, effect.rawValue)
    }

    precondition(StaticPattern.allCases.count == 40)
    for pattern in StaticPattern.allCases {
        precondition(pattern.rows.count == 6 && pattern.rows.allSatisfy { $0.count == 6 && $0.allSatisfy("#+W.".contains) })
        let style = StateLedStyle(kind: "static", staticPattern: pattern.rawValue,
                                  colorMode: "custom", primaryHex: "#FF0000", secondaryHex: "#0000FF", brightness: 50)
        precondition(style.needsLiveDaemon && !style.isAnimated)
        let pixels = FrameRenderer(style).frame(at: 3)
        let tones: [Character: RGB] = ["#": (128,0,0), "+": (0,0,128), "W": (64,0,64), ".": black]
        precondition(pixels.count == 36 && pixels.contains { $0 != black })
        precondition(zip(pattern.rows.joined(), pixels).allSatisfy { tones[$0.0]! == $0.1 })
    }
    func distinctColors(_ pixels: [RGB]) -> Int {
        Set(pixels.filter { $0 != black }.map { Int($0.0) << 16 | Int($0.1) << 8 | Int($0.2) }).count
    }
    for candidate in LightingCandidate.pool("all30") {
        var style = candidate.applying(to: StateLedStyle())
        style.brightness = 100
        let time = style.periodSec / 4
        let signature = FrameRenderer(style).frame(at: time)
        precondition(distinctColors(signature) >= 3, candidate.id)
        for mode in ["rainbow", "neon"] {
            style.colorMode = mode
            let renderer = FrameRenderer(style)
            let colors = renderer.frame(at: time)
            precondition(style.isAnimated && distinctColors(colors) >= 3, candidate.id + mode)
            precondition(!colors.elementsEqual(renderer.frame(at: 0), by: ==))
            precondition(renderer.frame(at: 0).elementsEqual(renderer.frame(at: style.periodSec), by: ==))
            if style.kind == "static" {
                precondition(zip(signature, colors).allSatisfy { ($0 == black) == ($1 == black) })
            }
        }
    }
    let eq = FrameRenderer(StateLedStyle(effect: "audio_eq", brightness: 100))
    var sawPinkPeak = false
    for tick in 0..<36 {
        let pixels = eq.frame(at: 1.8 * Double(tick) / 36)
        precondition(pixels.suffix(6).allSatisfy { $0.1 > $0.2 && $0.2 > $0.0 })
        precondition(pixels.suffix(6).contains { $0 == (0x22, 0xC5, 0x5E) })
        for (red, green, blue) in pixels.prefix(6) where red > 20 {
            precondition(red > blue && blue > green)
            sawPinkPeak = true
        }
        precondition(pixels[6..<12].filter { $0 != black }.allSatisfy { $0.0 >= $0.1 && $0.0 >= $0.2 })
    }
    precondition(sawPinkPeak)
    for mode in ["signature", "rainbow", "neon", "custom"] {
        let style = StateLedStyle(colorMode: mode)
        let decoded = try JSONDecoder().decode(StateLedStyle.self, from: JSONEncoder().encode(style))
        precondition(decoded == style)
    }
    let oldStyle = try JSONDecoder().decode(LedConfig.self, from: Data(
        #"{"states":{"error":{"kind":"effect","effect":"star_breath"}}}"#.utf8)).style(for: .error)
    precondition(oldStyle.effect == "ai_gemini_star" && oldStyle.staticPattern == "logo_gemini")
    precondition(oldStyle.randomPool == "all30" && oldStyle.randomSwitchSec == 12)
    precondition(oldStyle.motionStyle == "normal" && oldStyle.direction == "forward")
    precondition(oldStyle.rotation == 0 && oldStyle.speedScale == 1)
    let palettes = StaticPattern.allCases.map { pattern in
        let stops = signatureStops(for: pattern.rawValue)
        precondition(stops.count == 4)
        return stops.map { Int($0.0) << 16 | Int($0.1) << 8 | Int($0.2) }
    }
    precondition(Set(palettes).count == 40)

    let drawing = StateLedStyle(kind: "custom", brightness: 100, periodSec: 2,
                                customFrames: [["#FF4000", "#20CCFF", "#80FF10"]])
    let dynamic = StateLedStyle(effect: "thinking_wave", periodSec: 2)
    precondition(MotionStyle.allCases.count == 20)
    // Sample the cascade between LED centers as well as at its crest.
    let redRow = Array(repeating: RGB(255, 0, 0), count: 6)
    let cascade = MotionStyle.sweep_v.apply(to: redRow + Array(repeating: black, count: 30), cycle: 0.08)
    precondition(cascade[0].0 >= 220 && cascade[0].1 >= 40 && cascade[6] == black)
    precondition(MotionStyle.sweep_v.apply(to: redRow, cycle: 0.5)[0].0 >= 96)
    for motion in MotionStyle.allCases {
        for var style in [drawing, dynamic, StateLedStyle(kind: "static", periodSec: 2)] {
            style.motionStyle = motion.rawValue
            let forward = FrameRenderer(style)
            let samples = (0..<16).map { forward.frame(at: Double($0) / 8) }
            precondition(samples.allSatisfy { $0.count == 36 && $0.contains { $0 != black } })
            if motion != .normal {
                precondition(style.isAnimated && samples.contains { !$0.elementsEqual(samples[0], by: ==) }, motion.rawValue)
            }
            style.direction = "reverse"
            precondition(FrameRenderer(style).frame(at: 0.25).elementsEqual(forward.frame(at: 1.75), by: ==))
            style.direction = "pingpong"
            let pingpong = FrameRenderer(style)
            for time in [0.25, 1.75] {
                precondition(pingpong.frame(at: time).elementsEqual(forward.frame(at: 0.5), by: ==))
            }
        }
    }
    for (angle, destination) in [(90, 5), (180, 35), (270, 30)] {
        var rotated = drawing
        rotated.rotation = angle
        precondition(FrameRenderer(rotated).frame(at: 0)[destination] == (255, 64, 0))
    }
    var scaled = dynamic
    scaled.speedScale = 0.15
    let slow = scaled.effectivePeriod
    let slowFrame = FrameRenderer(scaled).frame(at: 0.25)
    scaled.speedScale = 3.5
    precondition(slow > 5 * scaled.effectivePeriod && !slowFrame.elementsEqual(FrameRenderer(scaled).frame(at: 0.25), by: ==))
    let limits = try JSONDecoder().decode(StateLedStyle.self, from: Data(
        #"{"speedScale":40,"periodSec":0.1,"rotation":-90,"motionStyle":"unknown","direction":"other"}"#.utf8))
    precondition(limits.speedScale == 3.5 && limits.periodSec == 0.5 && limits.effectivePeriod == 0.30)
    precondition(limits.rotation == 270 && limits.motionStyle == "normal" && limits.direction == "forward")
    let random = StateLedStyle(kind: "random")
    precondition(oldStyle.colorMode == "custom" && random.colorMode == "signature")
    precondition(random.needsLiveDaemon && random.isAnimated)
    for (name, count) in [("all30", 60), ("ai_logos", 20), ("dynamic20", 20), ("static10", 40)] {
        let pool = LightingCandidate.pool(name)
        precondition(Set(pool.map(\.id)).count == count && pool.count == count)
        if name == "ai_logos" { precondition(pool.allSatisfy { $0.id.hasPrefix("ai_") || $0.id.hasPrefix("logo_") }) }
    }
    for item in LightingCandidate.pool("all30") {
        var playback = FramePlayback(random, initialID: item.id)
        precondition(playback.candidate == item && !playback.rotateIfDue(at: 11.99))
        let pixels = playback.renderer.frame(at: 0.45)
        precondition(pixels.count == 36 && pixels.contains { $0 != black }, item.id)
        precondition(playback.rotateIfDue(at: 12) && playback.candidate != item)
    }
    var linked = FramePlayback(random, initialID: "logo_gemini", preview: true)
    var seen = Set<String>()
    for step in 1...linked.pool.count {
        precondition(seen.insert(linked.candidate!.id).inserted)
        precondition(linked.rotateIfDue(at: Double(step * random.randomSwitchSec)))
    }
    precondition(linked.candidate?.id == "logo_gemini")
    var fixed = random
    fixed.randomSwitchSec = 0
    var fixedPlayback = FramePlayback(fixed, initialID: "logo_gemini", preview: true)
    precondition(FramePlayback(fixed).nextSwitchElapsed == .infinity && !fixedPlayback.rotateIfDue(at: 86400))
    precondition(fixedPlayback.candidate?.id == "logo_gemini" && FramePlayback(random).nextSwitchElapsed == 12)
    let options = PreviewOptions(["5", "logo_gemini", "--no-restore"])
    precondition(options?.candidateID == "logo_gemini" && options?.duration == 5 && options?.restore == false)
    precondition(PreviewOptions([])?.restore == !hubManaged && PreviewOptions(["nan"]) == nil)
    precondition(PreviewOptions([])?.needsDaemon(for: LEDState.idle.defaultStyle) == !hubManaged)
    precondition(options?.needsDaemon(for: fixed) == true && options?.needsDaemon(for: LEDState.idle.defaultStyle) == false)
    let still = StateLedStyle(kind: "custom")
    precondition(still.needsLiveDaemon && !still.isAnimated && !LEDState.off.defaultStyle.needsLiveDaemon)

    let custom = StateLedStyle(kind: "custom", brightness: 100, periodSec: 2,
                               customFrames: [["#FF0000"], ["#00FF00"]])
    let renderer = FrameRenderer(custom)
    let red = renderer.frame(at: 0)
    precondition(red.count == 36 && red[0] == (255, 0, 0) && red.dropFirst().allSatisfy { $0 == black })
    precondition(renderer.frame(at: 0.5)[0] == (128, 128, 0))
    precondition(custom.isAnimated)
    precondition(renderer.frame(at: 1)[0] == (0, 255, 0))

    let decoder = JSONDecoder()
    let bounded = try decoder.decode(LedConfig.self, from: Data(
        #"{"successIdleSec":9223372036854775807,"alertIdleSec":-1,"runningMaxSec":1e30,"fps":"8"}"#.utf8))
    precondition(bounded.successIdleSec == 86400 && bounded.alertIdleSec == 1 && bounded.runningMaxSec == 86400 && bounded.fps == 8)
    precondition(LEDState.success.idleDelay(in: bounded) == (hubManaged ? nil : 86400))
    let legacyJSON = #"{"successIdleSec":7,"alertIdleSec":11,"runningMaxSec":17,"fps":9}"#
    let legacy = try decoder.decode(LedConfig.self, from: Data(legacyJSON.utf8))
    precondition(legacy.successIdleSec == 7 && legacy.alertIdleSec == 11 && legacy.runningMaxSec == 17 && legacy.fps == 9)
    precondition(legacy.states == nil && legacy.style(for: .success) == LEDState.success.defaultStyle)

    let partial = try decoder.decode(LedConfig.self, from: Data(#"{"states":{"idle":{"brightness":42}}}"#.utf8))
    var expectedIdle = LEDState.idle.defaultStyle
    expectedIdle.brightness = 42
    expectedIdle.colorMode = "custom"
    precondition(partial.style(for: .idle) == expectedIdle)

    let currentData = try Data(contentsOf: URL(fileURLWithPath: configPath))
    let current = try decoder.decode(LedConfig.self, from: currentData)
    precondition(current.states != nil, "Expected a v2 states dictionary in \(configPath)")
    print("SELF_TEST_OK wired=(64B,2pkts) wireless24g=(32B,3pkts) effects=20 statics=40 motions=20 randomPools=60/20/20/40 speed=ok direction=ok rotation=ok legacy=ok custom=ok palettes=4 spectrumEQ=ok flock=ok preview=ok ttl=ok")
}

private func applyOnce(_ style: StateLedStyle, initialID: String? = nil) throws -> (transport: String, candidateArgs: [String]) {
    let conn = YogoHIDConnection()
    try conn.open().get()
    defer { conn.close() }
    let first = FramePlayback(style, initialID: initialID)
    try conn.apply(first.activeStyle).get()
    return (conn.transportName, first.candidate.map { [$0.id] } ?? [])
}

private func printJSON(_ value: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

private struct PreviewOptions {
    let duration: TimeInterval
    let candidateID: String?
    let restore: Bool

    func needsDaemon(for style: StateLedStyle) -> Bool { style.needsLiveDaemon || restore }

    init?(_ options: [String]) {
        let positional = options.filter { $0 != "--no-restore" }
        guard positional.count <= 2, let seconds = TimeInterval(positional.first ?? "5"), seconds.isFinite else { return nil }
        duration = clamp(seconds, to: 1...15)
        candidateID = positional.dropFirst().first
        restore = !hubManaged && !options.contains("--no-restore")
    }
}

private func usage() -> Int32 {
    fputs("""
        Usage: yogo-led [thinking|running|confirm|error|success|idle|off|onboard]
               yogo-led --status | --list-effects | --list-statics | --list-motions | --self-test
               yogo-led --preview-json <path> [durationSec [candidateId]] [--no-restore]
               yogo-led --daemon <state> | --preview-daemon <path> <durationSec> | --wait-idle <seconds>

        """, stderr)
    return 2
}

private func runCommand(_ args: [String]) throws -> Int32 {
    let command = (args.dropFirst().first ?? LEDState.running.rawValue).lowercased()
    switch command {
    case "--self-test":
        try runSelfTest()
    case "--status":
        let conn = YogoHIDConnection()
        let connected = (try? conn.open().get()) != nil
        defer { conn.close() }
        try printJSON(["connected": connected, "transport": connected ? conn.transportName : "disconnected",
                       "pid": conn.productID])
    case "--list-motions":
        try printJSON(MotionStyle.allCases.map(\.rawValue))
    case "--list-statics":
        try printJSON(StaticPattern.allCases.map(\.rawValue))
    case "--list-effects":
        try printJSON(LEDEffect.allCases.map(\.rawValue))
    case "onboard", "release":
        try withCommandWriter { _ in
            let onboardStyle = StateLedStyle(kind: "preset", effect: "solid_breath", brightness: 90, presetMode: 6)
            let first = try applyOnce(onboardStyle)
            writeStateFile(LEDState.idle.rawValue)
            print("OK ack=0x55 transport=\(first.transport) state=onboard mode=0x6")
        }
    case "--daemon":
        guard (3...4).contains(args.count), let st = LEDState(rawValue: args[2].lowercased()) else { return usage() }
        try runDaemon(.state(st), initialID: args.dropFirst(3).first)
    case "--wait-idle":
        guard args.count == 3, let seconds = Int(args[2]) else { return usage() }
        try runDaemon(.waitIdle(seconds: seconds))
    case "--preview-json", "--preview-daemon":
        let isDaemon = command == "--preview-daemon"
        guard args.count >= (isDaemon ? 4 : 3), let options = PreviewOptions(Array(args.dropFirst(3))) else { return usage() }
        let path = args[2]
        let data: Data
        if isDaemon, let json = ProcessInfo.processInfo.environment["YOGO_LED_PREVIEW_STYLE"] {
            data = Data(json.utf8)
        } else {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        }
        let style = try JSONDecoder().decode(StateLedStyle.self, from: data)
        if isDaemon {
            try runDaemon(.preview(style, duration: options.duration, restore: options.restore), initialID: options.candidateID)
            return 0
        }
        try withCommandWriter { writer in
            let first = try applyOnce(style, initialID: options.candidateID)
            if options.needsDaemon(for: style) {
                let flags = options.restore ? [] : ["--no-restore"]
                try spawnDetached(args: ["--preview-daemon", path, "\(options.duration)"] + first.candidateArgs + flags,
                                  releasing: writer, previewStyle: style)
            }
            print("OK ack=0x55 transport=\(first.transport) preview=1")
        }
    default:
        guard let st = LEDState(rawValue: command) else { return usage() }
        try withCommandWriter { writer in
            let cfg = loadConfig()
            let style = cfg.style(for: st)
            let first = try applyOnce(style)
            writeStateFile(st.rawValue)
            if style.needsLiveDaemon {
                try spawnDetached(args: ["--daemon", st.rawValue] + first.candidateArgs, releasing: writer)
                print("OK ack=0x55 transport=\(first.transport) state=\(st.rawValue) live=6x6 daemon=spawned")
            } else if let delay = st.idleDelay(in: cfg) {
                try spawnDetached(args: ["--wait-idle", "\(delay)"], releasing: writer)
                print("OK ack=0x55 transport=\(first.transport) state=\(st.rawValue) mode=0x\(String(style.presetMode, radix: 16)) bright=\(style.brightness) idleIn=\(delay)s")
            } else {
                print("OK ack=0x55 transport=\(first.transport) state=\(st.rawValue) kind=\(style.kind)")
            }
        }
    }
    return 0
}

do {
    exit(try runCommand(CommandLine.arguments))
} catch {
    fputs("ERR: \((error as? HIDError)?.message ?? error.localizedDescription)\n", stderr)
    exit(1)
}
