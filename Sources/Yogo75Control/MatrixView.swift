import SwiftUI

// Software effects follow the LED driver’s RGB interpolation and glyph masks.
func clamp<T: Comparable>(_ value: T, to range: ClosedRange<T>) -> T {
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

typealias RGB = (UInt8, UInt8, UInt8)
private let black: RGB = (0, 0, 0)

func parseHex(_ hex: String) -> RGB? {
    guard hex.utf8.count == 7, hex.first == "#",
          hex.dropFirst().allSatisfy(\.isHexDigit),
          let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
    return (UInt8(value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value))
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

func signatureStops(for id: String) -> [RGB] {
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

struct FrameRenderer {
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

extension StaticPattern {
    var templateFrame: [String] {
        let colors = signatureStops(for: rawValue).map { String(format: "#%02X%02X%02X", $0.0, $0.1, $0.2) }
        return rows.joined().enumerated().map { index, mark in
            switch mark {
            case "#": return colors[index % 6 < 3 ? 0 : 1]
            case "+": return colors[2]
            case "W": return colors[3]
            default: return "#000000"
            }
        }
    }
}

extension StateLedStyle {
    var ambientColor: Color {
        if kind == "preset" { return presetMode == 0 ? .clear : Color(hex: primaryHex) }
        if kind == "custom" {
            let ink = customFrames.first?.compactMap(parseHex).first { $0 != black }
            return ink.map(Color.init(pixel:)) ?? .clear
        }
        return swatchColors.first ?? accent
    }

    var swatchColors: [Color] {
        switch colorMode {
        case "rainbow": return (0...6).map { Color(pixel: hsvToRgb(h: Double($0)/6, s: 0.92, v: 1)) }
        case "neon": return neonStops.map(Color.init(pixel:))
        case "custom": return [Color(hex: primaryHex), Color(hex: secondaryHex)]
        default: return signatureStops(for: kind == "static" ? staticPattern : effect).map(Color.init(pixel:))
        }
    }
}

// Retain elapsed playback time while paused, including across unrelated view updates.
private struct PreviewTimeline<Content: View>: View {
    let animated: Bool
    let paused: Bool
    @ViewBuilder let content: (TimeInterval) -> Content
    @ViewState private var start = Date()
    @ViewState private var stoppedAt: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: paused || !animated)) { tick in
            content(max(0, (stoppedAt ?? tick.date).timeIntervalSince(start)))
        }
        .onAppear { if paused { stoppedAt = Date() } }
        .onChange(of: paused) { stop in
            let now = Date()
            if stop { stoppedAt = now }
            else if let stoppedAt {
                start.addTimeInterval(now.timeIntervalSince(stoppedAt))
                self.stoppedAt = nil
            }
        }
    }
}

struct PaletteStrip: View {
    let style: StateLedStyle
    var paused = false

    var body: some View {
        let cycling = style.colorMode == "rainbow" || style.colorMode == "neon"
        PreviewTimeline(animated: cycling, paused: paused) { elapsed in
            let cycle = animationCycle(elapsed: elapsed, period: style.effectivePeriod, direction: style.direction)
            let colors: [Color] = cycling ? (0...16).map { index in
                let t = Double(index) / 16
                let rgb = style.colorMode == "rainbow"
                    ? hsvToRgb(h: t - cycle, s: 0.92, v: 1)
                    : paletteSample(neonStops, t: wrapped(t + cycle), level: 1)
                return Color(pixel: rgb)
            } : style.swatchColors
            Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
        }.frame(maxWidth: .infinity).frame(height: 8).accessibilityHidden(true)
    }
}

extension Color {
    init(pixel: RGB) {
        self.init(.sRGB, red: Double(pixel.0)/255, green: Double(pixel.1)/255, blue: Double(pixel.2)/255)
    }
    init(hex: String) { self.init(pixel: parseHex(hex) ?? (0, 0, 0)) }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

struct MatrixFace: View {
    let pixels: [RGB]
    var body: some View {
        Canvas { context, size in
            let pitch = min(size.width, size.height) / 6
            for (index, rgb) in pixels.prefix(36).enumerated() {
                let rect = CGRect(x: CGFloat(index % 6)*pitch, y: CGFloat(index / 6)*pitch,
                                  width: pitch, height: pitch).insetBy(dx: pitch * 0.12, dy: pitch * 0.12)
                let path = Path(roundedRect: rect, cornerRadius: pitch * 0.18)
                context.fill(path, with: .color(Color(white: 0.12)))
                if rgb != (0,0,0) { context.fill(path, with: .color(Color(pixel: rgb))) }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// Onboard animations live in firmware. These silhouettes identify the selected preset.
func presetPixels(_ style: StateLedStyle, time: Double) -> [RGB] {
    let step = Int(time * Double(max(1, style.speed))) % 6
    return (0..<36).map { i in
        let x = i % 6, y = i / 6
        let lit: Bool
        switch style.presetMode {
        case 10: lit = (y == 1 && (x == 1 || x == 4)) || (y == 3 && (x == 0 || x == 5)) || (y == 4 && (1...4).contains(x))
        case 5: lit = x == 1 + abs(y - 2) && y < 5 || (y == 4 && x >= 3 && step < 4)
        case 2: lit = y == step || y == (step + 5) % 6
        case 1: lit = (1...4).contains(x) && y > 0 && !(y == 2 && (x == 2 || x == 4)) && (y < 5 || x % 2 == step % 2)
        case 6: lit = abs(Double(x)-2.5) + abs(Double(y)-2.5) <= 3
        default: lit = false
        }
        return lit ? blend(parseHex(style.primaryHex) ?? black, black, by: 0, intensity: Double(style.brightness)/100) : black
    }
}

// Resolve random mode once so the matrix, palette strip and ambient light agree.
struct MatrixPreview<Content: View>: View {
    let style: StateLedStyle
    var rerollSeed = 0
    var paused = false
    var rotationStart = 0
    var onCandidateChange: ((String) -> Void)?
    @ViewBuilder let content: (StateLedStyle) -> Content
    @ViewState private var candidate: LightingCandidate?

    var body: some View {
        content(style.kind == "random" ? (candidate ?? LightingCandidate.pool(style.randomPool)[0]).applying(to: style) : style)
            .onChange(of: rerollSeed) { _ in pickCandidate() }
            .onChange(of: style.randomPool) { _ in pickCandidate() }
            .task(id: "\(style.kind)/\(style.randomPool)/\(style.randomSwitchSec)/\(rerollSeed)/\(paused)/\(rotationStart)") {
                guard style.kind == "random" else { return }
                if let candidate, LightingCandidate.pool(style.randomPool).contains(candidate) {
                    onCandidateChange?(candidate.id)
                } else { pickCandidate() }
                guard !paused, style.randomSwitchSec > 0 else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(style.randomSwitchSec)) } catch { return }
                    pickCandidate(rotating: true)
                }
            }
    }

    private func pickCandidate(rotating: Bool = false) {
        guard style.kind == "random" else { return }
        let pool = LightingCandidate.pool(style.randomPool)
        let next = rotating ? candidate.map { LightingCandidate.nextPreview(in: pool, after: $0) } : nil
        let selection = next ?? LightingCandidate.pick(from: pool, excluding: candidate)
        candidate = selection
        onCandidateChange?(selection.id)
    }
}

/// Compact animated face used by palette tiles; shares the paused timeline semantics of LiveMatrix.
struct AnimatedMatrixFace: View {
    let style: StateLedStyle
    var paused = false

    var body: some View {
        let renderer = FrameRenderer(style)
        PreviewTimeline(animated: style.isAnimated, paused: paused) { t in
            MatrixFace(pixels: renderer.frame(at: t))
        }
    }
}

struct LiveMatrix: View {
    let style: StateLedStyle
    var paused: Bool = false

    var body: some View {
        let renderer = FrameRenderer(style)
        PreviewTimeline(animated: style.isAnimated || style.kind == "preset", paused: paused) { t in
            MatrixFace(pixels: style.kind == "preset" ? presetPixels(style, time: t) : renderer.frame(at: t))
        }
        .padding(10)
        .background(Color(hex: "#080B10"), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(
            LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .shadow(color: style.ambientColor.opacity(0.32), radius: 14)
    }
}
