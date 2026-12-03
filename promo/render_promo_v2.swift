import AppKit
import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import VideoToolbox

// MARK: - Video & Music Constants (1920x1080 @ 60fps, 49.5s, 128 BPM)

private let W: Int = 1920
private let H: Int = 1080
private let FPS: Int32 = 60
private let DURATION_SEC: Double = 49.5
private let TOTAL_FRAMES: Int = Int(DURATION_SEC * Double(FPS)) // 2970 frames

private let BPM: Double = 128.0
private let BEAT_SEC: Double = 60.0 / BPM // 0.46875s exact!

// Beat-locked Act Boundaries (generous 12 beats = 5.625s per hardware demo, exact downbeat cuts!)
private let INTRO_END: Double  = 4.0 * BEAT_SEC   // 1.875s  (4-beat countdown -> DROP!)
private let DEMO1_END: Double  = 16.0 * BEAT_SEC  // 7.500s  (① 6x6 Display: 12 beats = 5.625s)
private let DEMO2_END: Double  = 28.0 * BEAT_SEC  // 13.125s (② Knob: 12 beats = 5.625s)
private let DEMO3_END: Double  = 40.0 * BEAT_SEC  // 18.750s (③ Desktop Key Voice: 12 beats = 5.625s)
private let ACT1_END: Double   = 52.0 * BEAT_SEC  // 24.375s (④ Lock Key Send/Stop: 12 beats = 5.625s)
private let ACT2_END: Double   = 64.0 * BEAT_SEC  // 30.000s (Act 2 Multi-AI Hub: 12 beats = 5.625s)
private let ACT3_END: Double   = 80.0 * BEAT_SEC  // 37.500s (Act 3 60-Pattern Studio: 16 beats = 7.500s)
private let ACT4_END: Double   = 92.0 * BEAT_SEC  // 43.125s (Act 4 20 Motions: 12 beats = 5.625s)
private let WIPE_END: Double   = 98.0 * BEAT_SEC  // 45.9375s (Act 5 ZH<->EN Wipe 6 beats -> Grand Finale!)

private let deviceRGB = CGColorSpaceCreateDeviceRGB()

// MARK: - Math & Easing Helpers

private func clamp01(_ x: Double) -> Double { max(0.0, min(1.0, x)) }
private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func easeOutCubic(_ t: Double) -> Double { let u = 1.0 - clamp01(t); return 1.0 - u * u * u }
private func easeOutBack(_ t: Double) -> Double {
    let x = clamp01(t)
    let c1 = 1.70158
    let c3 = c1 + 1.0
    return 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0)
}
private func easeInOutCubic(_ t: Double) -> Double {
    let x = clamp01(t)
    return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
}
private func actEnv(_ t: Double, start: Double, end: Double, fadeIn: Double = 0.28, fadeOut: Double = 0.28) -> Double {
    if t < start || t > end { return 0.0 }
    let a = fadeIn > 0 ? clamp01((t - start) / fadeIn) : 1.0
    let b = fadeOut > 0 ? clamp01((end - t) / fadeOut) : 1.0
    return easeInOutCubic(min(a, b))
}

private struct RGBA {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1.0

    var cgColor: CGColor {
        CGColor(red: CGFloat(clamp01(r)), green: CGFloat(clamp01(g)), blue: CGFloat(clamp01(b)), alpha: CGFloat(clamp01(a)))
    }
    func scaled(_ f: Double, alpha: Double? = nil) -> RGBA {
        RGBA(r: r * f, g: g * f, b: b * f, a: alpha ?? a)
    }
    func withAlpha(_ na: Double) -> RGBA {
        RGBA(r: r, g: g, b: b, a: na)
    }
    static func mix(_ c1: RGBA, _ c2: RGBA, _ t: Double) -> RGBA {
        let k = clamp01(t)
        return RGBA(
            r: lerp(c1.r, c2.r, k),
            g: lerp(c1.g, c2.g, k),
            b: lerp(c1.b, c2.b, k),
            a: lerp(c1.a, c2.a, k)
        )
    }
    static func hsv(h: Double, s: Double, v: Double, a: Double = 1.0) -> RGBA {
        let hh = ((h.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
        let i = Int(floor(hh))
        let f = hh - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        switch i % 6 {
        case 0: return RGBA(r: v, g: t, b: p, a: a)
        case 1: return RGBA(r: q, g: v, b: p, a: a)
        case 2: return RGBA(r: p, g: v, b: t, a: a)
        case 3: return RGBA(r: p, g: q, b: v, a: a)
        case 4: return RGBA(r: t, g: p, b: v, a: a)
        default: return RGBA(r: v, g: p, b: q, a: a)
        }
    }
}

private let cTeal   = RGBA(r: 0.22, g: 0.90, b: 0.78)
private let cBlue   = RGBA(r: 0.14, g: 0.58, b: 1.00)
private let cCyan   = RGBA(r: 0.24, g: 0.88, b: 1.00)
private let cAmber  = RGBA(r: 1.00, g: 0.74, b: 0.18)
private let cOrange = RGBA(r: 1.00, g: 0.48, b: 0.20)
private let cRed    = RGBA(r: 1.00, g: 0.24, b: 0.34)
private let cGreen  = RGBA(r: 0.16, g: 0.92, b: 0.54)
private let cPurple = RGBA(r: 0.68, g: 0.40, b: 1.00)
private let cPink   = RGBA(r: 1.00, g: 0.30, b: 0.70)
private let cWhite  = RGBA(r: 0.96, g: 0.98, b: 1.00)
private let cMuted  = RGBA(r: 0.62, g: 0.70, b: 0.80)
private let cOff    = RGBA(r: 0.05, g: 0.06, b: 0.09)

// MARK: - Rich 6x6 Multi-Color Pattern & Motion Engine

private enum MatrixPattern {
    case gemini, chatgpt, claude, deepseek, pixelCat, voiceEQ, rainbowHeart, neonBolt, luckyStar, confirmQ, errorX, successSmile, idleDiamond
}

private enum MatrixMotion {
    case breathe, sweepV, bounce, aurora, glitch
}

private func basePatternGrid(_ pattern: MatrixPattern, t: Double) -> [[RGBA]] {
    var g = Array(repeating: Array(repeating: cOff, count: 6), count: 6)
    func paint(_ rows: [String], palette: [Character: RGBA]) {
        for (r, row) in rows.enumerated() where r < 6 {
            for (c, ch) in row.enumerated() where c < 6 {
                if let col = palette[ch] { g[r][c] = col }
            }
        }
    }
    switch pattern {
    case .gemini:
        paint(["..CC..", ".CBBP.", "CWWWWP", "BWWWWP", ".BPPV.", "..VV.."],
              palette: ["C": cCyan, "B": cBlue, "P": cPurple, "V": cPink, "W": RGBA(r: 0.76, g: 0.95, b: 1.0)])
    case .chatgpt:
        paint([".TTTT.", "T.GG.T", "TG..GT", "TG..GT", "T.GG.T", ".TTTT."], palette: ["T": cTeal, "G": cGreen])
    case .claude:
        paint(["..AA..", "O.AA.O", ".OWWO.", ".OWWO.", "O.AA.O", "..AA.."],
              palette: ["O": cOrange, "A": cAmber, "W": RGBA(r: 1.0, g: 0.93, b: 0.76)])
    case .deepseek:
        paint([".CCCC.", "CBBBB.", "CBBWBB", "CBBBBB", ".BBBB.", "..CC.."], palette: ["C": cCyan, "B": cBlue, "W": cWhite])
    case .pixelCat:
        paint(["P....P", "PP..PP", "PPPPPP", "PWPPWP", "PPKKPP", ".PPPP."], palette: ["P": cAmber, "W": cCyan, "K": cPink])
    case .voiceEQ:
        let heights = [
            2 + Int(round(1.5 + 1.5 * sin(t * 9.5 + 0.0))),
            2 + Int(round(2.0 + 2.0 * sin(t * 9.5 + 1.1))),
            2 + Int(round(2.0 + 2.0 * sin(t * 9.5 + 2.2))),
            2 + Int(round(2.0 + 2.0 * sin(t * 9.5 + 3.1))),
            2 + Int(round(1.8 + 1.8 * sin(t * 9.5 + 4.0))),
            2 + Int(round(1.5 + 1.5 * sin(t * 9.5 + 5.0))),
        ]
        for c in 0..<6 {
            let hh = max(1, min(6, heights[c]))
            for r in (6 - hh)..<6 {
                let u = Double(5 - r) / 5.0
                g[r][c] = RGBA.mix(cTeal, RGBA.mix(cCyan, cPink, u), u)
            }
        }
    case .rainbowHeart:
        let mask = [".XX.XX", "XXXXXX", "XXXXXX", ".XXXX.", "..XX..", "......"]
        for (r, row) in mask.enumerated() {
            for (c, ch) in row.enumerated() where ch == "X" {
                g[r][c] = RGBA.hsv(h: Double(c + r) * 0.09 + t * 0.45, s: 0.88, v: 1.0)
            }
        }
    case .neonBolt:
        paint(["...CC.", "..CC..", ".CPPP.", "..PPP.", "..PP..", ".MM..."], palette: ["C": cCyan, "P": cPink, "M": cPurple])
    case .luckyStar:
        paint(["..AA..", "..AA..", "AAWWAA", ".AOOA.", ".O..O.", "O....O"], palette: ["A": cAmber, "O": cOrange, "W": cWhite])
    case .confirmQ:
        paint([".AAAA.", "A....A", "...AA.", "..AA..", "......", "..AA.."], palette: ["A": cAmber])
    case .errorX:
        paint(["R....R", ".R..R.", "..RR..", "..RR..", ".R..R.", "R....R"], palette: ["R": cRed])
    case .successSmile:
        paint([".GGGG.", "G....G", "G.GG.G", "G....G", ".G..G.", "..GG.."], palette: ["G": cGreen])
    case .idleDiamond:
        paint(["..PP..", ".PVVP.", "PV..VP", "PV..VP", ".PVVP.", "..PP.."], palette: ["P": cPurple, "V": cPink])
    }
    return g
}

private func applyMotion(to base: [[RGBA]], motion: MatrixMotion, t: Double, speed: Double = 1.0) -> [[RGBA]] {
    var out = Array(repeating: Array(repeating: cOff, count: 6), count: 6)
    let phase = t * speed
    for r in 0..<6 {
        for c in 0..<6 {
            let p = base[r][c]
            let isLit = max(p.r, max(p.g, p.b)) > 0.10
            switch motion {
            case .breathe:
                if isLit {
                    let b = 0.62 + 0.38 * (0.5 + 0.5 * sin(phase * 3.8))
                    out[r][c] = p.scaled(b)
                }
            case .sweepV:
                if isLit {
                    let band = (phase * 1.4).truncatingRemainder(dividingBy: 1.0) * 6.0
                    let dist = min(abs(Double(r) - band), 6.0 - abs(Double(r) - band))
                    let boost = exp(-(dist * dist) / 1.45)
                    out[r][c] = RGBA.mix(p.scaled(0.42 + 0.58 * boost), cWhite, boost * 0.35)
                }
            case .bounce:
                let shift = Int(round(sin(phase * 5.2) * 1.15))
                let sr = r - shift
                if sr >= 0 && sr < 6 {
                    let sp = base[sr][c]
                    if max(sp.r, max(sp.g, sp.b)) > 0.10 {
                        out[r][c] = sp.scaled(0.74 + 0.26 * abs(sin(phase * 5.2)))
                    }
                }
            case .aurora:
                if isLit {
                    let hue = Double(c) * 0.12 + Double(r) * 0.08 + phase * 0.55
                    let aur = RGBA.hsv(h: hue, s: 0.85, v: 1.0)
                    let wave = 0.50 + 0.50 * sin(phase * 4.0 + Double(r) * 0.9 - Double(c) * 0.6)
                    out[r][c] = RGBA.mix(aur.scaled(0.55 + 0.45 * wave), cWhite, wave * 0.20)
                }
            case .glitch:
                let tick = Int(floor(phase * 9.0))
                let rowJitter = ((tick &* 31 &+ r &* 17) % 11 == 0) ? (((tick + r) % 2 == 0) ? 1 : -1) : 0
                let sc = (c + rowJitter + 6) % 6
                let sp = base[r][sc]
                if max(sp.r, max(sp.g, sp.b)) > 0.10 {
                    out[r][c] = (rowJitter != 0)
                        ? RGBA(r: sp.b * 0.4 + 0.6, g: sp.g * 0.9, b: 1.0, a: 1.0)
                        : sp.scaled(0.85 + 0.15 * sin(phase * 12.0 + Double(c)))
                }
            }
        }
    }
    return out
}

// MARK: - Screenshot Loader

private struct Screenshots {
    let overview: CGImage?
    let sources: CGImage?
    let dynamic20: CGImage?
    let static40: CGImage?
    let rainbow: CGImage?
    let neon: CGImage?
    let custom: CGImage?
    let lightingEN: CGImage?

    static func load(repoRoot: String) -> Screenshots {
        let dir = (repoRoot as NSString).appendingPathComponent("docs/screenshots")
        func img(_ name: String) -> CGImage? {
            let p = (dir as NSString).appendingPathComponent(name)
            guard let ns = NSImage(contentsOfFile: p) else { return nil }
            var rect = CGRect(origin: .zero, size: ns.size)
            return ns.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        return Screenshots(
            overview: img("overview-zh.png"),
            sources: img("sources-zh.png"),
            dynamic20: img("lighting-dynamic20-zh.png"),
            static40: img("lighting-static40-zh.png"),
            rainbow: img("lighting-rainbow-zh.png"),
            neon: img("lighting-neon-zh.png"),
            custom: img("lighting-custom-zh.png"),
            lightingEN: img("lighting-en.png")
        )
    }
}

// MARK: - Top-Down CoreGraphics / CoreText Canvas

private var cachedGridImage: CGImage?
private func dotGridImage(w: Int, h: Int) -> CGImage? {
    if let img = cachedGridImage { return img }
    let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: deviceRGB, bitmapInfo: info) else {
        return nil
    }
    ctx.setFillColor(RGBA(r: 0.45, g: 0.72, b: 0.95, a: 0.08).cgColor)
    for y in stride(from: 21, to: h, by: 42) {
        for x in stride(from: 21, to: w, by: 42) {
            ctx.fillEllipse(in: CGRect(x: CGFloat(x) - 1.2, y: CGFloat(y) - 1.2, width: 2.4, height: 2.4))
        }
    }
    cachedGridImage = ctx.makeImage()
    return cachedGridImage
}

private struct Canvas {
    let ctx: CGContext
    let w: CGFloat
    let h: CGFloat

    func rectTop(_ x: CGFloat, _ yTop: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
        CGRect(x: x, y: h - yTop - rh, width: rw, height: rh)
    }
    func pointTop(_ x: CGFloat, _ yTop: CGFloat) -> CGPoint {
        CGPoint(x: x, y: h - yTop)
    }

    func fillRoundedRect(
        _ x: CGFloat, _ yTop: CGFloat, _ rw: CGFloat, _ rh: CGFloat,
        radius: CGFloat, fill: RGBA? = nil, stroke: RGBA? = nil, lineWidth: CGFloat = 1.5
    ) {
        let r = rectTop(x, yTop, rw, rh)
        let rad = min(radius, min(rw, rh) * 0.5)
        let path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
        if let f = fill {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(f.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
        if let s = stroke {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(s.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    func drawGradientBar(_ x: CGFloat, _ yTop: CGFloat, _ rw: CGFloat, _ rh: CGFloat, colors: [RGBA], radius: CGFloat, alpha: Double = 1.0) {
        if alpha <= 0.005 || colors.isEmpty { return }
        let r = rectTop(x, yTop, rw, rh)
        let rad = min(radius, min(rw, rh) * 0.5)
        let path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
        let cgColors = colors.map { $0.withAlpha($0.a * alpha).cgColor } as CFArray
        guard let grad = CGGradient(colorsSpace: deviceRGB, colors: cgColors, locations: nil) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(grad, start: CGPoint(x: r.minX, y: r.midY), end: CGPoint(x: r.maxX, y: r.midY), options: [])
        ctx.restoreGState()
    }

    func drawGlowCircle(cx: CGFloat, cyTop: CGFloat, radius: CGFloat, color: RGBA) {
        if color.a <= 0.003 { return }
        let colors = [color.cgColor, color.withAlpha(color.a * 0.30).cgColor, color.withAlpha(0).cgColor] as CFArray
        let locs: [CGFloat] = [0.0, 0.42, 1.0]
        guard let grad = CGGradient(colorsSpace: deviceRGB, colors: colors, locations: locs) else { return }
        let center = pointTop(cx, cyTop)
        ctx.saveGState()
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    func drawRingPulse(cx: CGFloat, cyTop: CGFloat, baseR: CGFloat, phase: Double, color: RGBA, alpha: Double) {
        let p = clamp01(phase)
        if alpha <= 0.005 || p >= 0.99 { return }
        let r = baseR + CGFloat(easeOutCubic(p)) * 44.0
        let a = (1.0 - p) * 0.85 * alpha
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlpha(a).cgColor)
        ctx.setLineWidth(3.0 * CGFloat(1.0 - p * 0.6))
        ctx.strokeEllipse(in: rectTop(cx - r, cyTop - r, r * 2, r * 2))
        ctx.restoreGState()
    }

    func drawConnectorLine(x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat, color: RGBA, alpha: Double) {
        if alpha <= 0.005 { return }
        let p1 = pointTop(x1, y1)
        let p2 = pointTop(x2, y2)
        let midX = (p1.x + p2.x) * 0.5
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlpha(0.75 * alpha).cgColor)
        ctx.setLineWidth(2.4)
        ctx.setLineDash(phase: 0, lengths: [6, 5])
        ctx.move(to: p1)
        ctx.addLine(to: CGPoint(x: midX, y: p1.y))
        ctx.addLine(to: CGPoint(x: midX, y: p2.y))
        ctx.addLine(to: p2)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setFillColor(color.withAlpha(alpha).cgColor)
        ctx.fillEllipse(in: CGRect(x: p1.x - 4.5, y: p1.y - 4.5, width: 9, height: 9))
        ctx.fillEllipse(in: CGRect(x: p2.x - 4.5, y: p2.y - 4.5, width: 9, height: 9))
        ctx.restoreGState()
    }

    func drawText(
        _ text: String, x: CGFloat, yTop: CGFloat, size: CGFloat, color: RGBA,
        fontName: String = "PingFangSC-Semibold", align: NSTextAlignment = .left, alpha: Double = 1.0
    ) {
        if alpha <= 0.005 { return }
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.withAlpha(color.a * alpha).cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let drawX: CGFloat = (align == .center) ? (x - width * 0.5) : ((align == .right) ? (x - width) : x)
        let baselineCG = (h - yTop) - (ascent - descent) * 0.5
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: baselineCG)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    func drawGlassPill(
        _ text: String, cx: CGFloat, cyTop: CGFloat, padX: CGFloat = 24, height: CGFloat = 46,
        fontSize: CGFloat = 21, accent: RGBA, textColor: RGBA = cWhite, alpha: Double = 1.0,
        fontName: String = "PingFangSC-Semibold"
    ) {
        if alpha <= 0.005 { return }
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ]))
        let tw = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let bw = tw + padX * 2
        fillRoundedRect(
            cx - bw * 0.5, cyTop - height * 0.5, bw, height, radius: height * 0.5,
            fill: RGBA(r: 0.06, g: 0.10, b: 0.16, a: 0.88 * alpha),
            stroke: accent.withAlpha(0.72 * alpha), lineWidth: 1.6
        )
        drawText(text, x: cx, yTop: cyTop, size: fontSize, color: textColor, fontName: fontName, align: .center, alpha: alpha)
    }

    func drawWindowShot(
        _ image: CGImage?, x: CGFloat, yTop: CGFloat, w rw: CGFloat, h rh: CGFloat,
        accent: RGBA, alpha: Double = 1.0, cornerRadius: CGFloat = 18.0, clipRectTop: CGRect? = nil
    ) {
        guard let img = image, alpha > 0.005 else { return }
        let target = rectTop(x, yTop, rw, rh)
        ctx.saveGState()
        if let clipT = clipRectTop {
            ctx.clip(to: rectTop(clipT.minX, clipT.minY, clipT.width, clipT.height))
        }
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: RGBA(r: 0, g: 0, b: 0, a: 0.62 * alpha).cgColor)
        let path = CGPath(roundedRect: target, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(RGBA(r: 0.04, g: 0.06, b: 0.10, a: alpha).cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setAlpha(CGFloat(alpha))
        ctx.interpolationQuality = .high
        ctx.draw(img, in: target)
        ctx.restoreGState()

        ctx.addPath(path)
        ctx.setStrokeColor(accent.withAlpha(0.55 * alpha).cgColor)
        ctx.setLineWidth(2.0)
        ctx.strokePath()
        ctx.restoreGState()
    }

    func drawDotMatrixEnclosure(
        cx: CGFloat, cyTop: CGFloat, size: CGFloat, pixels: [[RGBA]],
        alpha: Double = 1.0, frameAccent: RGBA = cTeal, showScrews: Bool = true
    ) {
        if alpha <= 0.005 { return }
        let pad = size * 0.095
        let x0 = cx - size * 0.5
        let y0 = cyTop - size * 0.5
        let fastSmall = (size < 145)

        drawGlowCircle(cx: cx, cyTop: cyTop, radius: size * (fastSmall ? 0.78 : 0.96), color: frameAccent.withAlpha(0.25 * alpha))
        fillRoundedRect(
            x0, y0, size, size, radius: size * 0.09,
            fill: RGBA(r: 0.065, g: 0.085, b: 0.125, a: 0.97 * alpha),
            stroke: RGBA.mix(RGBA(r: 0.36, g: 0.44, b: 0.56), frameAccent, 0.52).withAlpha(0.75 * alpha),
            lineWidth: max(1.3, size * 0.01)
        )
        if showScrews {
            let sOff = size * 0.072
            let sR = max(1.3, size * 0.020)
            ctx.saveGState()
            ctx.setFillColor(RGBA(r: 0.56, g: 0.64, b: 0.74, a: 0.72 * alpha).cgColor)
            for (sx, sy) in [(x0 + sOff, y0 + sOff), (x0 + size - sOff, y0 + sOff), (x0 + sOff, y0 + size - sOff), (x0 + size - sOff, y0 + size - sOff)] {
                ctx.fillEllipse(in: rectTop(sx - sR, sy - sR, sR * 2, sR * 2))
            }
            ctx.restoreGState()
        }
        fillRoundedRect(
            x0 + pad * 0.58, y0 + pad * 0.58, size - pad * 1.16, size - pad * 1.16, radius: size * 0.055,
            fill: RGBA(r: 0.018, g: 0.024, b: 0.038, a: alpha),
            stroke: RGBA(r: 1, g: 1, b: 1, a: 0.09 * alpha), lineWidth: 1.0
        )

        let innerSize = size - pad * 2.0
        let cell = innerSize / 6.0
        let ledSize = cell * 0.72
        let ledRad = cell * 0.18
        for row in 0..<6 {
            for col in 0..<6 {
                let px = x0 + pad + (CGFloat(col) + 0.5) * cell
                let py = y0 + pad + (CGFloat(row) + 0.5) * cell
                let p = pixels[row][col]
                let lum = max(p.r, max(p.g, p.b))
                if lum > 0.10 {
                    if fastSmall {
                        let hr = cell * 0.72
                        ctx.saveGState()
                        ctx.setFillColor(p.withAlpha(0.24 * alpha * min(1.0, lum)).cgColor)
                        ctx.fillEllipse(in: rectTop(px - hr, py - hr, hr * 2, hr * 2))
                        ctx.restoreGState()
                    } else {
                        drawGlowCircle(cx: px, cyTop: py, radius: cell * 1.05, color: p.withAlpha(0.40 * alpha * min(1.0, lum * 1.15)))
                    }
                }
                fillRoundedRect(px - ledSize * 0.5, py - ledSize * 0.5, ledSize, ledSize, radius: ledRad, fill: p.withAlpha(alpha))
                if lum > 0.20 {
                    let core = ledSize * 0.48
                    fillRoundedRect(px - core * 0.5, py - core * 0.5, core, core, radius: ledRad * 0.6, fill: RGBA.mix(p, cWhite, 0.36).withAlpha(alpha))
                }
            }
        }
    }

    // Authentic ATK YOGO 75 PRO keyboard with interactive animated physical states!
    // Returns anchor CGPoint (top-down) of the currently highlighted control ①②③④ for connector line
    func drawAuthenticYogo75Keyboard(
        cx: CGFloat, cyTop: CGFloat, width kbW: CGFloat,
        knobAngle: Double, knobPress: Double, key3Press: Double, key4Press: Double,
        ripplePhase: Double, activeCallout: Int, pixels: [[RGBA]], accent: RGBA, alpha: Double
    ) -> CGPoint {
        if alpha <= 0.005 { return CGPoint(x: cx, y: cyTop) }
        let kbH = kbW * 0.40
        let x0 = cx - kbW * 0.5
        let y0 = cyTop - kbH * 0.5

        drawGlowCircle(cx: cx, cyTop: cyTop + kbH * 0.06, radius: kbW * 0.54, color: accent.withAlpha(0.18 * alpha))

        // Top rear-edge ports & switches (official ATK YOGO 75 PRO manual)
        let portH: CGFloat = 18
        let portY = y0 - portH + 4
        fillRoundedRect(x0 + kbW * 0.08, portY, kbW * 0.15, portH, radius: 5,
                        fill: RGBA(r: 0.11, g: 0.14, b: 0.20, a: alpha),
                        stroke: cCyan.withAlpha(0.58 * alpha), lineWidth: 1.2)
        drawText("2.4G · USB · BT", x: x0 + kbW * 0.155, yTop: portY - 12, size: 12.5, color: cCyan, fontName: "Menlo-Bold", align: .center, alpha: alpha * 0.92)

        fillRoundedRect(x0 + kbW * 0.27, portY + 2, kbW * 0.07, portH - 2, radius: 4,
                        fill: RGBA(r: 0.18, g: 0.22, b: 0.28, a: alpha),
                        stroke: cMuted.withAlpha(0.65 * alpha), lineWidth: 1.2)
        drawText("TYPE-C", x: x0 + kbW * 0.305, yTop: portY - 12, size: 11.5, color: cMuted, fontName: "Menlo-Bold", align: .center, alpha: alpha * 0.88)

        fillRoundedRect(x0 + kbW * 0.38, portY, kbW * 0.11, portH, radius: 5,
                        fill: RGBA(r: 0.11, g: 0.14, b: 0.20, a: alpha),
                        stroke: cTeal.withAlpha(0.62 * alpha), lineWidth: 1.2)
        drawText("WIN / MAC", x: x0 + kbW * 0.435, yTop: portY - 12, size: 12.5, color: cTeal, fontName: "Menlo-Bold", align: .center, alpha: alpha * 0.92)

        // CNC anodized aluminum chassis
        fillRoundedRect(
            x0, y0, kbW, kbH, radius: kbW * 0.024,
            fill: RGBA(r: 0.115, g: 0.128, b: 0.160, a: 0.99 * alpha),
            stroke: RGBA(r: 0.42, g: 0.50, b: 0.62, a: 0.52 * alpha), lineWidth: 2.2
        )

        let pad = kbW * 0.024
        let trayW = kbW - pad * 2
        let trayH = kbH - pad * 2
        fillRoundedRect(
            x0 + pad, y0 + pad, trayW, trayH, radius: kbW * 0.014,
            fill: RGBA(r: 0.042, g: 0.052, b: 0.078, a: alpha),
            stroke: RGBA(r: 1, g: 1, b: 1, a: 0.07 * alpha), lineWidth: 1.0
        )

        let rightZoneW = trayW * 0.148
        let rightGap = kbW * 0.018
        let keysX = x0 + pad + kbW * 0.008
        let keysY = y0 + pad + kbW * 0.008
        let keysW = trayW - rightZoneW - rightGap - kbW * 0.016
        let keysH = trayH - kbW * 0.016

        let rows: [[(Double, String, Bool)]] = [
            [(1.0, "ESC", false), (1.0, "F1", false), (1.0, "F2", false), (1.0, "F3", false), (1.0, "F4", false),
             (1.0, "F5", false), (1.0, "F6", false), (1.0, "F7", false), (1.0, "F8", false), (1.0, "F9", false),
             (1.0, "F10", false), (1.0, "F11", false), (1.0, "F12", false), (1.0, "DEL", false), (1.0, "INS", true)],
            [(1.0, "`", false), (1.0, "1 BT", true), (1.0, "2 BT", true), (1.0, "3 BT", true), (1.0, "4", false),
             (1.0, "5", false), (1.0, "6", false), (1.0, "7", false), (1.0, "8", false), (1.0, "9", false),
             (1.0, "0", false), (1.0, "-", false), (1.0, "=", false), (2.0, "BS", false)],
            [(1.5, "TAB", false), (1.0, "Q", true), (1.0, "W", true), (1.0, "E", true), (1.0, "R", true),
             (1.0, "T", false), (1.0, "Y", false), (1.0, "U", false), (1.0, "I", false), (1.0, "O", false),
             (1.0, "P", false), (1.0, "[", false), (1.0, "]", false), (1.5, "\\", false)],
            [(1.75, "CAPS", false), (1.0, "A", true), (1.0, "S", true), (1.0, "D", true), (1.0, "F", true),
             (1.0, "G", false), (1.0, "H", false), (1.0, "J", false), (1.0, "K", false), (1.0, "L", false),
             (1.0, ";", false), (1.0, "'", false), (2.25, "ENTER", false)],
            [(2.25, "SHIFT", false), (1.0, "Z", false), (1.0, "X", false), (1.0, "C", false), (1.0, "V", false),
             (1.0, "B", false), (1.0, "N", false), (1.0, "M BAT", true), (1.0, ",", false), (1.0, ".", false),
             (1.0, "/", false), (1.75, "SHF", false), (1.0, "↑", true)],
            [(1.25, "CTRL", false), (1.25, "OPT", false), (1.25, "CMD", false), (6.25, "ATK YOGO 75 PRO", false),
             (1.0, "CMD", false), (1.0, "FN", true), (1.0, "←", true), (1.0, "↓", true), (1.0, "→", true)],
        ]

        let rowH = keysH / 6.0
        let kGap: CGFloat = max(3.0, kbW * 0.0045)
        let uWidth = keysW / 15.0
        for (rIdx, row) in rows.enumerated() {
            var curX = keysX
            let ky = keysY + CGFloat(rIdx) * rowH + kGap * 0.5
            let kh = rowH - kGap
            for (units, label, isFnKey) in row {
                let kw = CGFloat(units) * uWidth - kGap
                let isFnLegend = (label == "FN")
                let baseFill = isFnLegend
                    ? RGBA.mix(RGBA(r: 0.12, g: 0.16, b: 0.24), cTeal, 0.30).withAlpha(alpha)
                    : RGBA(r: 0.145, g: 0.162, b: 0.202, a: alpha)
                let strokeCol = isFnKey ? cTeal.withAlpha(0.36 * alpha) : RGBA(r: 0.34, g: 0.40, b: 0.52, a: 0.25 * alpha)
                fillRoundedRect(curX, ky, kw, kh, radius: max(4, kbW * 0.0055), fill: baseFill, stroke: strokeCol, lineWidth: 1.0)
                if !label.isEmpty {
                    let fSize: CGFloat = (label.count > 4) ? 7.8 : (label.count > 2 ? 8.8 : 10.2)
                    let txtCol = isFnKey ? cTeal.withAlpha(0.88) : cMuted.withAlpha(0.70)
                    drawText(label, x: curX + kw * 0.5, yTop: ky + kh * 0.5, size: fSize, color: txtCol, fontName: "Menlo-Bold", align: .center, alpha: alpha)
                }
                curX += kw + kGap
            }
        }

        // Right Column: ① 6x6 Pixel Display -> ② Volume Knob -> ③ Return Desktop -> ④ Lock Screen
        let rX = x0 + pad + trayW - rightZoneW - kbW * 0.004
        let rCX = rX + rightZoneW * 0.5

        // ① 6x6 Pixel Display
        let matSize = min(rightZoneW * 0.94, trayH * 0.335)
        let matCY = y0 + pad + trayH * 0.195
        drawDotMatrixEnclosure(cx: rCX, cyTop: matCY, size: matSize, pixels: pixels, alpha: alpha, frameAccent: activeCallout == 1 ? cTeal : accent, showScrews: false)
        if activeCallout == 1 {
            fillRoundedRect(rCX - matSize * 0.57, matCY - matSize * 0.57, matSize * 1.14, matSize * 1.14, radius: 13,
                            fill: nil, stroke: cTeal.withAlpha(0.95 * alpha), lineWidth: 3.0)
            drawRingPulse(cx: rCX, cyTop: matCY, baseR: matSize * 0.58, phase: ripplePhase, color: cTeal, alpha: alpha)
        }

        // ② Physical Metal Knob (rotates & depresses!)
        let knobBaseR = min(rightZoneW * 0.33, trayH * 0.125)
        let knobR = knobBaseR * CGFloat(1.0 - knobPress * 0.10)
        let knobCY = y0 + pad + trayH * 0.525 + CGFloat(knobPress * 2.5)
        if activeCallout == 2 {
            drawGlowCircle(cx: rCX, cyTop: knobCY, radius: knobBaseR * 2.3, color: cCyan.withAlpha(0.48 * alpha))
            drawRingPulse(cx: rCX, cyTop: knobCY, baseR: knobBaseR * 1.12, phase: ripplePhase, color: cCyan, alpha: alpha)
        }
        ctx.saveGState()
        let kRect = rectTop(rCX - knobR, knobCY - knobR, knobR * 2, knobR * 2)
        ctx.setFillColor(RGBA.mix(RGBA(r: 0.16, g: 0.20, b: 0.27), cCyan, knobPress * 0.32).withAlpha(alpha).cgColor)
        ctx.fillEllipse(in: kRect)
        ctx.setStrokeColor((activeCallout == 2 ? cCyan : RGBA(r: 0.52, g: 0.60, b: 0.72)).withAlpha(0.95 * alpha).cgColor)
        ctx.setLineWidth(activeCallout == 2 ? 3.2 : 1.8)
        ctx.strokeEllipse(in: kRect)
        // Outer rotation notch marks
        if activeCallout == 2 {
            for k in 0..<8 {
                let ang = Double(k) * .pi * 0.25
                let nx = rCX + cos(CGFloat(ang)) * (knobBaseR + 8)
                let ny = knobCY + sin(CGFloat(ang)) * (knobBaseR + 8)
                ctx.setFillColor(cCyan.withAlpha(0.55 * alpha).cgColor)
                ctx.fillEllipse(in: rectTop(nx - 2, ny - 2, 4, 4))
            }
        }
        let indX = rCX + cos(CGFloat(knobAngle)) * knobR * 0.58
        let indY = knobCY + sin(CGFloat(knobAngle)) * knobR * 0.58
        ctx.setFillColor((knobPress > 0.3 ? cWhite : cTeal).withAlpha(alpha).cgColor)
        ctx.fillEllipse(in: rectTop(indX - 4, indY - 4, 8, 8))
        ctx.restoreGState()

        // ③ Return Desktop key (depresses physically with amber pulse!)
        let btnW = rightZoneW * 0.80
        let btnH = trayH * 0.115
        let btn3Y = y0 + pad + trayH * 0.685 + CGFloat(key3Press * 3.5)
        let hl3 = (activeCallout == 3)
        if hl3 {
            drawGlowCircle(cx: rCX, cyTop: btn3Y + btnH * 0.5, radius: btnW * 0.95, color: cAmber.withAlpha((0.35 + 0.35 * key3Press) * alpha))
            drawRingPulse(cx: rCX, cyTop: btn3Y + btnH * 0.5, baseR: btnW * 0.45, phase: ripplePhase, color: cAmber, alpha: alpha)
        }
        fillRoundedRect(
            rCX - btnW * 0.5, btn3Y, btnW, btnH, radius: 7,
            fill: (hl3 ? RGBA.mix(RGBA(r: 0.16, g: 0.20, b: 0.28), cAmber, 0.28 + 0.38 * key3Press) : RGBA(r: 0.15, g: 0.17, b: 0.22)).withAlpha(alpha),
            stroke: (hl3 ? cAmber : RGBA(r: 0.42, g: 0.48, b: 0.60)).withAlpha((hl3 ? 0.98 : 0.45) * alpha),
            lineWidth: hl3 ? 2.6 : 1.2
        )
        drawText("返回桌面", x: rCX, yTop: btn3Y + btnH * 0.5, size: 10.5, color: hl3 ? cWhite : cMuted, align: .center, alpha: alpha)

        // ④ Lock Screen key (depresses physically with purple/red pulse!)
        let btn4Y = y0 + pad + trayH * 0.835 + CGFloat(key4Press * 3.5)
        let hl4 = (activeCallout == 4)
        if hl4 {
            drawGlowCircle(cx: rCX, cyTop: btn4Y + btnH * 0.5, radius: btnW * 0.95, color: cPurple.withAlpha((0.35 + 0.35 * key4Press) * alpha))
            drawRingPulse(cx: rCX, cyTop: btn4Y + btnH * 0.5, baseR: btnW * 0.45, phase: ripplePhase, color: cPurple, alpha: alpha)
        }
        fillRoundedRect(
            rCX - btnW * 0.5, btn4Y, btnW, btnH, radius: 7,
            fill: (hl4 ? RGBA.mix(RGBA(r: 0.16, g: 0.18, b: 0.28), cPurple, 0.30 + 0.38 * key4Press) : RGBA(r: 0.15, g: 0.17, b: 0.22)).withAlpha(alpha),
            stroke: (hl4 ? cPurple : RGBA(r: 0.42, g: 0.48, b: 0.60)).withAlpha((hl4 ? 0.98 : 0.45) * alpha),
            lineWidth: hl4 ? 2.6 : 1.2
        )
        drawText("锁屏", x: rCX, yTop: btn4Y + btnH * 0.5, size: 10.5, color: hl4 ? cWhite : cMuted, align: .center, alpha: alpha)

        // Numbered ①②③④ badges along right edge
        let badgeX = x0 + kbW + 24
        let badges: [(Int, CGFloat, RGBA)] = [
            (1, matCY, cTeal),
            (2, knobCY, cCyan),
            (3, btn3Y + btnH * 0.5, cAmber),
            (4, btn4Y + btnH * 0.5, cPurple),
        ]
        var anchor = CGPoint(x: badgeX + 18, y: matCY)
        for (idx, by, col) in badges {
            let isAct = (activeCallout == idx)
            let br: CGFloat = isAct ? 17 : 12.5
            ctx.saveGState()
            ctx.setFillColor((isAct ? col : RGBA(r: 0.10, g: 0.14, b: 0.20)).withAlpha(alpha).cgColor)
            ctx.fillEllipse(in: rectTop(badgeX - br, by - br, br * 2, br * 2))
            ctx.setStrokeColor(col.withAlpha((isAct ? 1.0 : 0.55) * alpha).cgColor)
            ctx.setLineWidth(isAct ? 2.2 : 1.2)
            ctx.strokeEllipse(in: rectTop(badgeX - br, by - br, br * 2, br * 2))
            ctx.restoreGState()
            drawText("\(idx)", x: badgeX, yTop: by, size: isAct ? 16 : 12.5, color: isAct ? RGBA(r: 0.02, g: 0.04, b: 0.06) : col, fontName: "Menlo-Bold", align: .center, alpha: alpha)
            if isAct { anchor = CGPoint(x: badgeX + br + 4, y: by) }
        }
        return anchor
    }
}

// MARK: - Backdrop & Progress Bar

private func drawBackdrop(canvas: Canvas, t: Double, accent: RGBA, pulse: Double) {
    let bgTop = RGBA(r: 0.024, g: 0.036, b: 0.062)
    let bgBot = RGBA(r: 0.046, g: 0.066, b: 0.110)
    if let grad = CGGradient(colorsSpace: deviceRGB, colors: [bgTop.cgColor, bgBot.cgColor] as CFArray, locations: [0.0, 1.0]) {
        canvas.ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: canvas.h), end: CGPoint(x: 0, y: 0), options: [])
    }
    if let grid = dotGridImage(w: W, h: H) {
        canvas.ctx.saveGState()
        canvas.ctx.setAlpha(0.85)
        canvas.ctx.draw(grid, in: CGRect(x: 0, y: 0, width: canvas.w, height: canvas.h))
        canvas.ctx.restoreGState()
    }
    let sway = CGFloat(sin(t * 0.65)) * 120.0
    canvas.drawGlowCircle(cx: 400 + sway, cyTop: 210, radius: 520 + CGFloat(pulse) * 80, color: accent.withAlpha(0.14 + 0.07 * pulse))
    canvas.drawGlowCircle(cx: 1520 - sway, cyTop: 840, radius: 540 + CGFloat(pulse) * 70, color: cPurple.withAlpha(0.10 + 0.06 * pulse))
}

private func drawBottomBeatProgress(canvas: Canvas, t: Double, accent: RGBA, label: String) {
    let frac = clamp01(t / DURATION_SEC)
    let barX: CGFloat = 80
    let barW: CGFloat = CGFloat(W) - 160
    let barY: CGFloat = CGFloat(H) - 32
    canvas.fillRoundedRect(barX, barY, barW, 4, radius: 2, fill: RGBA(r: 1, g: 1, b: 1, a: 0.10))
    canvas.drawGradientBar(barX, barY, max(8, barW * CGFloat(frac)), 4, colors: [cTeal, accent, cPurple], radius: 2, alpha: 0.92)
    canvas.drawText("YOGO 75 PRO · AI CONTROL CENTER v2.0.0", x: barX, yTop: barY - 16, size: 13, color: cMuted, fontName: "Menlo-Bold", align: .left, alpha: 0.65)
    canvas.drawText(label, x: barX + barW, yTop: barY - 16, size: 13, color: accent, fontName: "PingFangSC-Semibold", align: .right, alpha: 0.88)
}

// MARK: - Live Hardware Demo Panel Helper (Act 1B ①②③④ Animated Demos!)

private func drawHardwareDemoPanel(
    canvas: Canvas, activeCallout: Int, t: Double, localT: Double, segDur: Double, alpha: Double
) {
    let px: CGFloat = 1135
    let py: CGFloat = 200
    let pw: CGFloat = 710
    let ph: CGFloat = 574
    let accent: RGBA = [cTeal, cCyan, cAmber, cPurple][activeCallout - 1]
    let fade = easeOutCubic(localT / 0.28)
    let a = alpha * fade

    canvas.fillRoundedRect(
        px, py, pw, ph, radius: 24,
        fill: RGBA(r: 0.052, g: 0.076, b: 0.128, a: 0.94 * a),
        stroke: accent.withAlpha(0.75 * a), lineWidth: 2.2
    )

    // Panel Header
    let headers: [(String, String)] = [
        ("① 6×6 点阵像素屏 · 实时状态动画", "原厂背光 & Fn+M 查电完全保留"),
        ("② 物理金属旋钮 · 双模式智能切换", "桌面原生调音量 · AI 前台盲调推理档"),
        ("③ 返回桌面键（上侧键）· 一键语音", "桌面原生回桌面 · AI 前台秒启语音输入"),
        ("④ 锁屏键（下侧键）· 智能发/停", "桌面原生锁屏 · AI 前台一键发送/秒停"),
    ]
    let hdr = headers[activeCallout - 1]
    canvas.fillRoundedRect(px + 26, py + 24, 6, 52, radius: 3, fill: accent.withAlpha(a))
    canvas.drawText(hdr.0, x: px + 46, yTop: py + 38, size: 28, color: cWhite, align: .left, alpha: a)
    canvas.drawText(hdr.1, x: px + 46, yTop: py + 72, size: 17, color: accent, fontName: "PingFangSC-Regular", align: .left, alpha: a)

    // Shared Split Layout: Top Normal Mode bar + Big Animated AI Mode Stage!
    let innerX = px + 26
    let innerW = pw - 52

    switch activeCallout {
    case 1:
        // ① 6×6 Pixel Display: Live animated cycle of 5 AI states!
        let normY = py + 106
        canvas.fillRoundedRect(innerX, normY, innerW, 74, radius: 14,
                               fill: RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.85 * a),
                               stroke: RGBA(r: 0.36, g: 0.44, b: 0.56, a: 0.40 * a), lineWidth: 1.2)
        canvas.drawGlassPill("日常 / 待机", cx: innerX + 74, cyTop: normY + 37, padX: 16, height: 32, fontSize: 15, accent: cMuted, alpha: a)
        canvas.drawText("恢复键盘板载原图 · 原厂 Fn+M 查电 & 轴下 RGB 零覆盖", x: innerX + 150, yTop: normY + 37, size: 18, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

        let aiY = py + 198
        let aiH: CGFloat = 348
        canvas.fillRoundedRect(innerX, aiY, innerW, aiH, radius: 18,
                               fill: RGBA(r: 0.036, g: 0.062, b: 0.105, a: 0.92 * a),
                               stroke: cTeal.withAlpha(0.55 * a), lineWidth: 1.6)
        canvas.drawGlassPill("AI 模式自动接管 · 实时状态同步演示", cx: innerX + 190, cyTop: aiY + 34, padX: 18, height: 32, fontSize: 15, accent: cTeal, alpha: a)

        let stList: [(MatrixPattern, MatrixMotion, String, String, RGBA)] = [
            (.gemini, .sweepV, "AI 思考 / 运行中", "Antigravity / Codex / 网页 AI 生成中", cBlue),
            (.confirmQ, .breathe, "等待用户确认", "需要审批命令或回答问题时琥珀脉冲", cAmber),
            (.errorX, .glitch, "异常 / 报错中断", "最高优先级红色警示，一眼察觉", cRed),
            (.successSmile, .bounce, "任务圆满完成", "绿色弹跳笑脸，随后平滑回空闲原图", cGreen),
            (.idleDiamond, .breathe, "空闲待机", "恢复自定义或板载预设，2.4G 静帧零闪烁", cPurple),
        ]
        let stIdx = min(4, max(0, Int(floor((localT / max(0.1, segDur)) * 5.0))))
        let st = stList[stIdx]
        let matPx = applyMotion(to: basePatternGrid(st.0, t: t), motion: st.1, t: t, speed: 1.8)
        canvas.drawDotMatrixEnclosure(cx: innerX + 140, cyTop: aiY + 196, size: 210, pixels: matPx, alpha: a, frameAccent: st.4)

        // Right 5-state vertical live indicator list
        for (i, item) in stList.enumerated() {
            let ry = aiY + 60 + CGFloat(i) * 47
            let sel = (i == stIdx)
            canvas.fillRoundedRect(
                innerX + 270, ry, innerW - 292, 40, radius: 10,
                fill: sel ? item.4.withAlpha(0.22 * a) : RGBA(r: 0.07, g: 0.10, b: 0.15, a: 0.65 * a),
                stroke: item.4.withAlpha((sel ? 0.95 : 0.22) * a), lineWidth: sel ? 2.0 : 1.0
            )
            canvas.drawText(item.2, x: innerX + 288, yTop: ry + 20, size: 16.5, color: sel ? cWhite : cMuted, align: .left, alpha: a)
            if sel {
                canvas.drawText("● LIVE", x: innerX + innerW - 36, yTop: ry + 20, size: 13, color: item.4, fontName: "Menlo-Bold", align: .right, alpha: a)
            }
        }
        canvas.drawText(st.3, x: innerX + innerW * 0.5, yTop: aiY + 322, size: 16.5, color: st.4, fontName: "PingFangSC-Regular", align: .center, alpha: a)

    case 2:
        // ② Knob: Split Animated Demo -> Normal Volume vs AI Reasoning Level + Press New Chat!
        let normY = py + 106
        canvas.fillRoundedRect(innerX, normY, innerW, 92, radius: 14,
                               fill: RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.85 * a),
                               stroke: RGBA(r: 0.36, g: 0.44, b: 0.56, a: 0.42 * a), lineWidth: 1.2)
        canvas.drawGlassPill("普通 / 网页前台", cx: innerX + 86, cyTop: normY + 30, padX: 16, height: 30, fontSize: 14, accent: cMuted, alpha: a)
        canvas.drawText("完全保留原生系统音量加减 & 按下静音（网页 AI 不抢旋钮）", x: innerX + 178, yTop: normY + 30, size: 17, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        let volFrac = 0.42 + 0.36 * (0.5 + 0.5 * sin(localT * 2.2))
        canvas.drawText("VOL 系统音量", x: innerX + 24, yTop: normY + 68, size: 15.5, color: cWhite, align: .left, alpha: a)
        canvas.fillRoundedRect(innerX + 145, normY + 62, innerW - 230, 11, radius: 5.5, fill: RGBA(r: 0.15, g: 0.19, b: 0.27, a: a))
        canvas.drawGradientBar(innerX + 145, normY + 62, (innerW - 230) * CGFloat(volFrac), 11, colors: [cMuted, cWhite], radius: 5.5, alpha: a * 0.85)
        canvas.drawText("\(Int(volFrac * 100))%", x: innerX + innerW - 22, yTop: normY + 68, size: 16, color: cWhite, fontName: "Menlo-Bold", align: .right, alpha: a)

        // AI Mode Animated Reasoning Dial + Press Action!
        let aiY = py + 216
        let aiH: CGFloat = 330
        canvas.fillRoundedRect(innerX, aiY, innerW, aiH, radius: 18,
                               fill: RGBA(r: 0.036, g: 0.068, b: 0.118, a: 0.94 * a),
                               stroke: cCyan.withAlpha(0.65 * a), lineWidth: 1.8)
        canvas.drawGlassPill("AI 模式 · Antigravity 前台接管演示", cx: innerX + 176, cyTop: aiY + 34, padX: 18, height: 32, fontSize: 15, accent: cCyan, alpha: a)

        // Step through 4 reasoning levels strictly every 2 beats (beats 0, 2, 4, 6), then press knob on beat 8!
        let localBeat2 = localT / BEAT_SEC
        let lvlIdx = min(3, max(0, Int(floor(localBeat2 / 2.0))))
        let pressingNewChat = (localBeat2 >= 8.0)
        let levels: [(String, String, RGBA)] = [
            ("Low", "轻量快答", cTeal),
            ("Medium", "均衡推理", cCyan),
            ("High", "深度思考", cBlue),
            ("Extra", "极限推理", cPurple),
        ]

        canvas.drawText("↻ 顺 / 逆时针旋转 · 盲调推理深度", x: innerX + 24, yTop: aiY + 86, size: 20, color: cWhite, align: .left, alpha: a)
        let boxW = (innerW - 48 - 36) / 4.0
        for (i, lv) in levels.enumerated() {
            let bx = innerX + 24 + CGFloat(i) * (boxW + 12)
            let by = aiY + 114
            let sel = (i == lvlIdx)
            let passed = (i <= lvlIdx)
            let lift: CGFloat = sel ? -6 : 0
            canvas.fillRoundedRect(
                bx, by + lift, boxW, 92, radius: 14,
                fill: sel ? lv.2.withAlpha(0.28 * a) : RGBA(r: 0.08, g: 0.11, b: 0.18, a: 0.78 * a),
                stroke: lv.2.withAlpha((sel ? 1.0 : (passed ? 0.50 : 0.22)) * a), lineWidth: sel ? 2.6 : 1.2
            )
            canvas.drawText(lv.0, x: bx + boxW * 0.5, yTop: by + 34 + lift, size: 22, color: sel ? cWhite : lv.2, fontName: "Menlo-Bold", align: .center, alpha: a)
            canvas.drawText(lv.1, x: bx + boxW * 0.5, yTop: by + 68 + lift, size: 15, color: sel ? cWhite : cMuted, fontName: "PingFangSC-Regular", align: .center, alpha: a)
        }

        // Press Knob -> New Chat animated banner
        let pressY = aiY + 232
        canvas.fillRoundedRect(
            innerX + 24, pressY, innerW - 48, 72, radius: 14,
            fill: pressingNewChat ? cTeal.withAlpha(0.28 * a) : RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.80 * a),
            stroke: (pressingNewChat ? cTeal : cCyan).withAlpha((pressingNewChat ? 1.0 : 0.42) * a), lineWidth: pressingNewChat ? 2.4 : 1.2
        )
        canvas.drawText("⬇ 按下旋钮", x: innerX + 48, yTop: pressY + 36, size: 20, color: pressingNewChat ? cTeal : cCyan, align: .left, alpha: a)
        canvas.drawText(pressingNewChat ? "✦ 已触发：快速新建 AI 对话（New Chat）" : "桌面 AI 前台短按：一键新建对话 / 切换模型会话", x: innerX + 178, yTop: pressY + 36, size: 18, color: cWhite, fontName: "PingFangSC-Regular", align: .left, alpha: a)

    case 3:
        // ③ Return Desktop Key: Normal vs AI Live Animated Voice Waveform!
        let normY = py + 106
        canvas.fillRoundedRect(innerX, normY, innerW, 76, radius: 14,
                               fill: RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.85 * a),
                               stroke: RGBA(r: 0.36, g: 0.44, b: 0.56, a: 0.42 * a), lineWidth: 1.2)
        canvas.drawGlassPill("普通前台", cx: innerX + 68, cyTop: normY + 38, padX: 16, height: 32, fontSize: 15, accent: cMuted, alpha: a)
        canvas.drawText("单按即原生「返回桌面 / 显示桌面」，日常办公零影响", x: innerX + 144, yTop: normY + 38, size: 18, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

        let aiY = py + 200
        let aiH: CGFloat = 346
        canvas.fillRoundedRect(innerX, aiY, innerW, aiH, radius: 18,
                               fill: RGBA(r: 0.068, g: 0.056, b: 0.036, a: 0.90 * a),
                               stroke: cAmber.withAlpha(0.68 * a), lineWidth: 1.8)
        canvas.drawGlassPill("AI 模式 · 桌面 & 网页 AI 通用语音键", cx: innerX + 186, cyTop: aiY + 34, padX: 18, height: 32, fontSize: 15, accent: cAmber, alpha: a)

        let localBeat3 = localT / BEAT_SEC
        let recording = (localBeat3 >= 2.0 && localBeat3 < 9.0)
        let finished = (localBeat3 >= 9.0)

        // Live animated 20-bar audio waveform!
        let waveX = innerX + 36
        let waveY = aiY + 146
        let waveW = innerW - 72
        let bars = 24
        let barW = (waveW - CGFloat(bars - 1) * 8) / CGFloat(bars)
        for i in 0..<bars {
            let centerDist = abs(Double(i) - Double(bars - 1) * 0.5) / (Double(bars) * 0.5)
            let amp = recording
                ? (0.22 + 0.78 * (1.0 - centerDist * 0.65) * abs(sin(t * 11.5 + Double(i) * 0.58)))
                : (finished ? 0.16 : 0.10)
            let bh = max(10, CGFloat(amp) * 96.0)
            let bx = waveX + CGFloat(i) * (barW + 8)
            let col = recording ? RGBA.mix(cAmber, cOrange, Double(i) / Double(bars)) : (finished ? cGreen : cMuted)
            canvas.fillRoundedRect(bx, waveY - bh * 0.5, barW, bh, radius: barW * 0.5, fill: col.withAlpha(a))
        }

        // Animated live transcription bubble!
        let bubY = aiY + 224
        canvas.fillRoundedRect(innerX + 28, bubY, innerW - 56, 94, radius: 14,
                               fill: RGBA(r: 0.05, g: 0.07, b: 0.12, a: 0.92 * a),
                               stroke: (finished ? cGreen : cAmber).withAlpha(0.65 * a), lineWidth: 1.5)
        let statusTxt = finished ? "✓ 再按一次：语音转文字已就绪，松手不碰鼠标" : (recording ? "● REC 正在语音收音... 「帮我优化灯效工作室并生成更新日志」" : "⬇ 单按上侧键：秒启系统 / 网页语音麦克风")
        canvas.drawText(statusTxt, x: innerX + 46, yTop: bubY + 32, size: 18, color: finished ? cGreen : cWhite, align: .left, alpha: a)
        canvas.drawText("支持 Antigravity · Codex · Claude Code · Gemini / ChatGPT 等 11+ 网页 AI", x: innerX + 46, yTop: bubY + 68, size: 14.5, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

    default:
        // ④ Lock Screen Key: Normal vs AI Smart Send / Instant Stop Animated Toggle!
        let normY = py + 106
        canvas.fillRoundedRect(innerX, normY, innerW, 76, radius: 14,
                               fill: RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.85 * a),
                               stroke: RGBA(r: 0.36, g: 0.44, b: 0.56, a: 0.42 * a), lineWidth: 1.2)
        canvas.drawGlassPill("普通前台", cx: innerX + 68, cyTop: normY + 38, padX: 16, height: 32, fontSize: 15, accent: cMuted, alpha: a)
        canvas.drawText("单按即原生「锁屏」（Control+⌘+Q），离座一键安全锁机", x: innerX + 144, yTop: normY + 38, size: 18, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

        let aiY = py + 200
        let aiH: CGFloat = 346
        let localBeat4 = localT / BEAT_SEC
        let pFrac = clamp01(localBeat4 / 12.0)
        let isStopPhase = (localBeat4 >= 6.0)
        let phaseAccent = isStopPhase ? cRed : cPurple
        canvas.fillRoundedRect(innerX, aiY, innerW, aiH, radius: 18,
                               fill: RGBA(r: 0.056, g: 0.044, b: 0.095, a: 0.92 * a),
                               stroke: phaseAccent.withAlpha(0.72 * a), lineWidth: 1.8)
        canvas.drawGlassPill("AI 模式 · 智能上下文判断（发送 ⇄ 秒停）", cx: innerX + 204, cyTop: aiY + 34, padX: 18, height: 32, fontSize: 15, accent: phaseAccent, alpha: a)

        // Two animated interactive cards side by side inside AI panel: SEND vs STOP
        let halfW = (innerW - 68) * 0.5
        let cardY = aiY + 78
        let cardH: CGFloat = 178

        // Card A: Send Prompt
        let sendAct = !isStopPhase
        canvas.fillRoundedRect(
            innerX + 24, cardY, halfW, cardH, radius: 16,
            fill: sendAct ? cPurple.withAlpha(0.24 * a) : RGBA(r: 0.07, g: 0.09, b: 0.15, a: 0.72 * a),
            stroke: cPurple.withAlpha((sendAct ? 1.0 : 0.28) * a), lineWidth: sendAct ? 2.5 : 1.2
        )
        canvas.drawText("➤ 一键发送 Prompt", x: innerX + 46, yTop: cardY + 38, size: 22, color: sendAct ? cWhite : cMuted, align: .left, alpha: a)
        canvas.drawText("输入框有内容 / 非生成态时：", x: innerX + 46, yTop: cardY + 76, size: 16, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        canvas.drawText("按下即发送指令，无需切回车", x: innerX + 46, yTop: cardY + 104, size: 17, color: sendAct ? cCyan : cMuted, align: .left, alpha: a)
        // Animated flying progress bar when sending
        let sendProg = sendAct ? easeOutCubic((pFrac - 0.12) / 0.30) : 1.0
        canvas.fillRoundedRect(innerX + 46, cardY + 138, halfW - 44, 10, radius: 5, fill: RGBA(r: 0.14, g: 0.17, b: 0.25, a: a))
        canvas.drawGradientBar(innerX + 46, cardY + 138, max(10, (halfW - 44) * CGFloat(sendProg)), 10, colors: [cCyan, cPurple], radius: 5, alpha: a)

        // Card B: Instant Stop Generation
        let stopAct = isStopPhase
        let cardBX = innerX + 44 + halfW
        canvas.fillRoundedRect(
            cardBX, cardY, halfW, cardH, radius: 16,
            fill: stopAct ? cRed.withAlpha(0.24 * a) : RGBA(r: 0.07, g: 0.09, b: 0.15, a: 0.72 * a),
            stroke: cRed.withAlpha((stopAct ? 1.0 : 0.28) * a), lineWidth: stopAct ? 2.5 : 1.2
        )
        canvas.drawText("■ 立即打断生成", x: cardBX + 22, yTop: cardY + 38, size: 22, color: stopAct ? cWhite : cMuted, align: .left, alpha: a)
        canvas.drawText("AI 跑偏 / 长输出进行中时：", x: cardBX + 22, yTop: cardY + 76, size: 16, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        canvas.drawText("按下即刻中止，省 Token 防误改", x: cardBX + 22, yTop: cardY + 104, size: 17, color: stopAct ? cRed : cMuted, align: .left, alpha: a)
        let stopTxt = (pFrac > 0.74) ? "■ 已秒停生成" : (stopAct ? "● 检测到输出中 → 按键触发中止" : "待命：自动感知生成态")
        canvas.drawText(stopTxt, x: cardBX + 22, yTop: cardY + 142, size: 15, color: (pFrac > 0.74) ? cRed : cAmber, fontName: "Menlo-Bold", align: .left, alpha: a)

        canvas.drawText("同一颗物理键：桌面 Agent + 网页 AI 全自动识别状态，无需手动切换模式", x: innerX + innerW * 0.5, yTop: aiY + 306, size: 17, color: cWhite, fontName: "PingFangSC-Regular", align: .center, alpha: a)
    }
}

// MARK: - 5-Act Kinetic Visual Renderer

private func renderFrame(ctx: CGContext, t: Double, shots: Screenshots) {
    let canvas = Canvas(ctx: ctx, w: CGFloat(W), h: CGFloat(H))
    let beatPos = t / BEAT_SEC
    let beatIdx = Int(floor(beatPos))
    let beatFrac = beatPos - Double(beatIdx)
    let pulse = exp(-beatFrac * 5.0)

    let sceneAccent: RGBA
    let sceneLabel: String
    if t < ACT1_END {
        sceneAccent = cTeal; sceneLabel = "01 · 硬件双模式动态演示（日常 vs AI）"
    } else if t < ACT2_END {
        sceneAccent = cCyan; sceneLabel = "02 · 全场景 AI 智能联动"
    } else if t < ACT3_END {
        sceneAccent = cPurple; sceneLabel = "03 · 双栏灯效工作室 · 60 款多色引擎"
    } else if t < ACT4_END {
        sceneAccent = cAmber; sceneLabel = "04 · 20 种高亮动效 · 实时控灯 · 零闪烁"
    } else {
        sceneAccent = cTeal; sceneLabel = "05 · 中/EN 双语 · v2.0.0 开源发布"
    }

    drawBackdrop(canvas: canvas, t: t, accent: sceneAccent, pulse: pulse)

    // =========================================================================
    // ACT 1A (0.0s .. 2.59s, Beats 0..5): Crisp Title & AI Logo Morph Intro
    // =========================================================================
    if t < INTRO_END + 0.30 {
        let aIntro = actEnv(t, start: 0.0, end: INTRO_END + 0.22, fadeIn: 0.18, fadeOut: 0.28)
        let logos: [MatrixPattern] = [.gemini, .chatgpt, .claude, .deepseek, .luckyStar]
        let px = applyMotion(to: basePatternGrid(logos[min(4, max(0, beatIdx))], t: t), motion: .sweepV, t: t, speed: 1.6)
        canvas.drawDotMatrixEnclosure(cx: 960, cyTop: 345, size: 270 + CGFloat(pulse) * 18, pixels: px, alpha: aIntro, frameAccent: cTeal)
        let dy = CGFloat((1.0 - easeOutCubic(t / 0.50)) * 30.0)
        canvas.drawGlassPill("v2.0.0 MAJOR RELEASE · macOS NATIVE", cx: 960, cyTop: 560 + dy, padX: 28, height: 42, fontSize: 18, accent: cTeal, alpha: aIntro, fontName: "Menlo-Bold")
        canvas.drawText("YOGO 75 PRO × AI 控制台 2.0", x: 960, yTop: 650 + dy, size: 78, color: cWhite, align: .center, alpha: aIntro)
        canvas.drawText("日常原生手感零干扰 · AI 前台四大硬件全自动接管", x: 960, yTop: 740 + dy, size: 30, color: cCyan, fontName: "PingFangSC-Regular", align: .center, alpha: aIntro)
    }

    // =========================================================================
    // ACT 1B (2.59s .. 17.59s, Beats 5..34): Detailed Animated Hardware Demos!
    // =========================================================================
    if t >= INTRO_END - 0.12 && t < ACT1_END + 0.30 {
        let a1 = actEnv(t, start: INTRO_END, end: ACT1_END + 0.25, fadeIn: 0.32, fadeOut: 0.28)

        let activeCallout: Int
        let segStart: Double
        let segEnd: Double
        if t < DEMO1_END {
            activeCallout = 1; segStart = INTRO_END; segEnd = DEMO1_END
        } else if t < DEMO2_END {
            activeCallout = 2; segStart = DEMO1_END; segEnd = DEMO2_END
        } else if t < DEMO3_END {
            activeCallout = 3; segStart = DEMO2_END; segEnd = DEMO3_END
        } else {
            activeCallout = 4; segStart = DEMO3_END; segEnd = ACT1_END
        }
        let localT = max(0.0, t - segStart)
        let segDur = max(0.1, segEnd - segStart)
        let segFrac = clamp01(localT / segDur)

        // Interactive keyboard hardware animation parameters!
        let kbPat: MatrixPattern
        let kbMotion: MatrixMotion
        if activeCallout == 1 {
            let list: [(MatrixPattern, MatrixMotion)] = [
                (.gemini, .sweepV), (.confirmQ, .breathe), (.errorX, .glitch), (.successSmile, .bounce), (.idleDiamond, .breathe)
            ]
            let idx = min(4, Int(floor(segFrac * 5.0)))
            kbPat = list[idx].0; kbMotion = list[idx].1
        } else if activeCallout == 2 {
            kbPat = .gemini; kbMotion = .sweepV
        } else if activeCallout == 3 {
            kbPat = .voiceEQ; kbMotion = .breathe
        } else {
            kbPat = (segFrac >= 0.50) ? .errorX : .claude; kbMotion = .breathe
        }
        let kbPixels = applyMotion(to: basePatternGrid(kbPat, t: t), motion: kbMotion, t: t, speed: 1.5)

        // Knob stepping angle strictly locked to beats 0, 2, 4, 6 + press on beat 8!
        let localBeat = localT / BEAT_SEC
        var knobAngle = -0.7
        var knobPress = 0.0
        if activeCallout == 2 {
            let step = min(3.0, floor(localBeat / 2.0))
            let within = (localBeat / 2.0) - step
            let smoothStep = step + easeOutCubic(within / 0.25) * 0.12
            knobAngle = -1.1 + smoothStep * 0.72
            if localBeat >= 8.0 && localBeat < 9.2 {
                knobPress = sin(((localBeat - 8.0) / 1.2) * .pi)
            }
        }
        // Key 3 & Key 4 physical press strictly locked to beats!
        var key3Press = 0.0
        if activeCallout == 3 {
            if localBeat >= 2.0 && localBeat < 3.0 { key3Press = sin((localBeat - 2.0) * .pi) }
            if localBeat >= 9.0 && localBeat < 10.0 { key3Press = sin((localBeat - 9.0) * .pi) }
        }
        var key4Press = 0.0
        if activeCallout == 4 {
            if localBeat >= 1.0 && localBeat < 2.0 { key4Press = sin((localBeat - 1.0) * .pi) }
            if localBeat >= 6.0 && localBeat < 7.0 { key4Press = sin((localBeat - 6.0) * .pi) }
        }

        // Top Title
        canvas.drawGlassPill("ATK YOGO 75 PRO 原厂说明书布局 · 四大硬件实时联动演示", cx: 960, cyTop: 74, padX: 28, height: 38, fontSize: 17, accent: cTeal, alpha: a1)
        canvas.drawText("日常保持原厂手感 · 切入 AI 自动激活物理控制台", x: 960, yTop: 134, size: 44, color: cWhite, align: .center, alpha: a1)

        // Left: Authentic YOGO 75 PRO Vector Keyboard
        let ripple = (localT * 1.15).truncatingRemainder(dividingBy: 1.0)
        let kbAnchor = canvas.drawAuthenticYogo75Keyboard(
            cx: 565, cyTop: 486, width: 960,
            knobAngle: knobAngle, knobPress: knobPress, key3Press: key3Press, key4Press: key4Press,
            ripplePhase: ripple, activeCallout: activeCallout, pixels: kbPixels, accent: cTeal, alpha: a1
        )

        // Animated dashed connector from active keyboard hardware -> Right Live Demo Panel!
        let calloutColor = [cTeal, cCyan, cAmber, cPurple][activeCallout - 1]
        canvas.drawConnectorLine(x1: kbAnchor.x, y1: kbAnchor.y, x2: 1135, y2: 486, color: calloutColor, alpha: a1)

        // Right: Detailed Live Animated Demo Panel (Normal vs AI Mode)
        drawHardwareDemoPanel(canvas: canvas, activeCallout: activeCallout, t: t, localT: localT, segDur: segDur, alpha: a1)

        // Bottom 4-step interactive switcher bar showing progress across ①②③④
        let tabSpecs: [(String, String, RGBA)] = [
            ("① 6×6 点阵屏", "6 状态自动切灯", cTeal),
            ("② 金属旋钮", "音量 ⇄ 推理档位", cCyan),
            ("③ 返回桌面键", "回桌面 ⇄ 语音输入", cAmber),
            ("④ 锁屏键", "锁屏 ⇄ 发送/秒停", cPurple),
        ]
        let tw: CGFloat = 416
        let tGap: CGFloat = 22
        let tStartX: CGFloat = (CGFloat(W) - (tw * 4 + tGap * 3)) * 0.5
        for (i, tab) in tabSpecs.enumerated() {
            let isAct = (activeCallout == i + 1)
            let tx = tStartX + CGFloat(i) * (tw + tGap)
            let ty: CGFloat = 824 + (isAct ? -8 : 0)
            canvas.fillRoundedRect(
                tx, ty, tw, 114, radius: 16,
                fill: isAct ? tab.2.withAlpha(0.18 * a1) : RGBA(r: 0.06, g: 0.09, b: 0.14, a: 0.78 * a1),
                stroke: tab.2.withAlpha((isAct ? 0.98 : 0.28) * a1), lineWidth: isAct ? 2.4 : 1.2
            )
            canvas.drawText(tab.0, x: tx + 22, yTop: ty + 38, size: 22, color: isAct ? tab.2 : cWhite, align: .left, alpha: a1)
            canvas.drawText(tab.1, x: tx + 22, yTop: ty + 74, size: 17, color: isAct ? cWhite : cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a1)
            if isAct {
                canvas.fillRoundedRect(tx + 22, ty + 98, tw - 44, 5, radius: 2.5, fill: RGBA(r: 1, g: 1, b: 1, a: 0.14 * a1))
                canvas.drawGradientBar(tx + 22, ty + 98, max(8, (tw - 44) * CGFloat(segFrac)), 5, colors: [tab.2, cWhite], radius: 2.5, alpha: a1)
            }
        }
    }

    // =========================================================================
    // ACT 2 (17.59s .. 23.79s, Beats 34..46): Unified Multi-AI Ecosystem Hub
    // =========================================================================
    if t >= ACT1_END - 0.10 && t < ACT2_END + 0.30 {
        let a2 = actEnv(t, start: ACT1_END, end: ACT2_END + 0.25, fadeIn: 0.28, fadeOut: 0.28)
        let localT = max(0.0, t - ACT1_END)
        let slideIn = easeOutCubic(localT / 0.45)

        let swapFrac = easeInOutCubic((t - 58.0 * BEAT_SEC) / 0.36)
        let winX: CGFloat = 86 - CGFloat((1.0 - slideIn) * 55.0)
        let winY: CGFloat = 152 + CGFloat(sin(t * 2.1) * 5.0)
        let winW: CGFloat = 1040
        let winH: CGFloat = 724

        if swapFrac < 0.99 {
            canvas.drawWindowShot(shots.overview, x: winX, yTop: winY, w: winW, h: winH, accent: cCyan, alpha: a2 * (1.0 - swapFrac))
        }
        if swapFrac > 0.01 {
            canvas.drawWindowShot(shots.sources, x: winX, yTop: winY, w: winW, h: winH, accent: cTeal, alpha: a2 * swapFrac)
        }
        let winCap = (swapFrac < 0.5) ? "实时状态总览 · 当前 AI 来源与硬件连接一目了然" : "AI 来源与联动规则 · 11+ 网页站点 + 自定义域名"
        canvas.drawGlassPill(winCap, cx: winX + winW * 0.5, cyTop: 924, padX: 28, height: 44, fontSize: 19, accent: swapFrac < 0.5 ? cCyan : cTeal, alpha: a2)

        let rx: CGFloat = 1178
        canvas.drawGlassPill("NEW IN v2.0 · 统一本地状态总线", cx: rx + 185, cyTop: 158, padX: 22, height: 38, fontSize: 16, accent: cCyan, alpha: a2)
        canvas.drawText("全场景 AI 智能联动", x: rx, yTop: 226, size: 52, color: cWhite, align: .left, alpha: a2)
        canvas.drawText("桌面 Agent × 浏览器插件 × 5 档联动仲裁", x: rx, yTop: 282, size: 22, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a2)

        let feats: [(String, String, RGBA, Double)] = [
            ("桌面 AI 实时捕获", "Antigravity · Claude Code · Codex · Glic 侧栏", cTeal, 0.20),
            ("11+ 网页 AI 站点", "Chrome / Ego Lite 插件 · 支持添加自定义域名", cCyan, 0.55),
            ("5 档联动智能仲裁", "智能 / 仅桌面 / 仅网页 / 最近活动 / 暂停", cAmber, 0.90),
            ("优先级防误覆盖", "异常 > 思考 > 等确认 > 完成，后台空页不抢灯", cPurple, 1.25),
        ]
        for (i, f) in feats.enumerated() {
            let pop = easeOutBack((localT - f.3) / 0.40)
            let cy = 338 + CGFloat(i) * 102
            let offsetX = CGFloat((1.0 - min(1.0, pop)) * 48.0)
            let ca = a2 * clamp01((localT - f.3) / 0.20)
            canvas.fillRoundedRect(
                rx + offsetX, cy, 650, 86, radius: 14,
                fill: RGBA(r: 0.065, g: 0.095, b: 0.155, a: 0.88 * ca),
                stroke: f.2.withAlpha(0.55 * ca), lineWidth: 1.5
            )
            canvas.fillRoundedRect(rx + offsetX + 16, cy + 20, 6, 46, radius: 3, fill: f.2.withAlpha(ca))
            canvas.drawText(f.0, x: rx + offsetX + 38, yTop: cy + 31, size: 22, color: cWhite, align: .left, alpha: ca)
            canvas.drawText(f.1, x: rx + offsetX + 38, yTop: cy + 62, size: 16, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: ca)
        }

        let stIdx = (beatIdx / 3) % 4
        let stSpecs: [(MatrixPattern, String, RGBA)] = [
            (.gemini, "AI 思考中 · 运行态接管点阵屏", cBlue),
            (.confirmQ, "等待确认 · 琥珀高亮提醒", cAmber),
            (.successSmile, "任务完成 · 绿色笑脸反馈", cGreen),
            (.errorX, "异常告警 · 最高优先级红色", cRed),
        ]
        let curSt = stSpecs[stIdx]
        let miniPx = applyMotion(to: basePatternGrid(curSt.0, t: t), motion: .breathe, t: t, speed: 1.4)
        canvas.fillRoundedRect(rx, 766, 650, 146, radius: 18,
                               fill: RGBA(r: 0.055, g: 0.082, b: 0.135, a: 0.92 * a2),
                               stroke: curSt.2.withAlpha(0.70 * a2), lineWidth: 1.8)
        canvas.drawDotMatrixEnclosure(cx: rx + 82, cyTop: 839, size: 112, pixels: miniPx, alpha: a2, frameAccent: curSt.2, showScrews: false)
        canvas.drawText("LIVE ARBITRATION", x: rx + 162, yTop: 812, size: 15, color: curSt.2, fontName: "Menlo-Bold", align: .left, alpha: a2)
        canvas.drawText(curSt.1, x: rx + 162, yTop: 854, size: 24, color: cWhite, align: .left, alpha: a2)
    }

    // =========================================================================
    // ACT 3 (30.00s .. 37.50s, Beats 64..80): 60-Pattern Studio + 4 Palettes
    // =========================================================================
    if t >= ACT2_END - 0.10 && t < ACT3_END + 0.30 {
        let a3 = actEnv(t, start: ACT2_END, end: ACT3_END + 0.25, fadeIn: 0.24, fadeOut: 0.26)
        let localBeat = max(0.0, beatPos - 64.0) // 0..16 beats exact!

        canvas.drawText("全新双栏灯效工作室 · 60 款多色引擎", x: 86, yTop: 84, size: 50, color: cWhite, align: .left, alpha: a3)
        let metrics: [(String, RGBA)] = [("20 动态", cTeal), ("40 静态", cCyan), ("4 套配色", cPurple), ("4 随机池", cAmber)]
        for (i, m) in metrics.enumerated() {
            let popScale = (Int(floor(localBeat)) % 4 == i) ? (1.0 + 0.06 * pulse) : 1.0
            canvas.drawGlassPill(m.0, cx: 1210 + CGFloat(i) * 165, cyTop: 84, padX: 22 * CGFloat(popScale), height: 44, fontSize: 19, accent: m.1, alpha: a3)
        }

        let shotIdx = min(3, max(0, Int(floor(localBeat / 4.0))))
        let nextIdx = min(3, shotIdx + 1)
        let segFrac = (localBeat / 4.0) - floor(localBeat / 4.0)
        let cross = (shotIdx < 3 && segFrac > 0.85) ? easeInOutCubic((segFrac - 0.85) / 0.15) : 0.0
        let shotList: [(CGImage?, String, RGBA)] = [
            (shots.dynamic20, "20 款动态灯效 · 前 10 为招牌 AI Logo", cTeal),
            (shots.static40, "40 款静态 6×6 图案 · AI / 科技 / 像素 / 心情 4 类筛选", cCyan),
            (shots.rainbow, "彩虹流光引擎 · 动态全彩光谱漫游", cPink),
            (shots.neon, "赛博霓虹引擎 · 高饱和撞色脉冲", cPurple),
        ]
        let winX: CGFloat = 86, winY: CGFloat = 152, winW: CGFloat = 1130, winH: CGFloat = 786
        let curShot = shotList[shotIdx]
        canvas.drawWindowShot(curShot.0, x: winX, yTop: winY, w: winW, h: winH, accent: curShot.2, alpha: a3 * (1.0 - cross))
        if cross > 0.01 {
            canvas.drawWindowShot(shotList[nextIdx].0, x: winX, yTop: winY, w: winW, h: winH, accent: shotList[nextIdx].2, alpha: a3 * cross)
        }
        let capShot = (cross > 0.5) ? shotList[nextIdx] : curShot
        canvas.drawGlassPill(capShot.1, cx: winX + winW * 0.5, cyTop: 980, padX: 30, height: 44, fontSize: 20, accent: capShot.2, alpha: a3)

        let stageIdx = min(6, max(0, Int(floor(localBeat / 2.0))))
        let stageSpecs: [(MatrixPattern, String, String, [RGBA], Int)] = [
            (.gemini, "Gemini 招牌多色", "SIGNATURE · 4色渐变", [cCyan, cBlue, cPurple, cPink], 0),
            (.claude, "Claude 暖橙光芒", "SIGNATURE · 暖橙琥珀", [cOrange, cAmber, cWhite], 0),
            (.deepseek, "DeepSeek 蓝鲸", "SIGNATURE · 深海青蓝", [cCyan, cBlue, cTeal], 0),
            (.pixelCat, "像素小猫", "STATIC · 像素趣玩 40款", [cAmber, cCyan, cPink], 3),
            (.voiceEQ, "律动声浪 EQ", "DYNAMIC · 音频频谱", [cTeal, cCyan, cPink], 1),
            (.rainbowHeart, "彩虹爱心", "RAINBOW · 全彩流光", [cRed, cAmber, cGreen, cCyan, cPurple], 1),
            (.neonBolt, "赛博闪电", "NEON · 霓虹撞色", [cCyan, cPink, cPurple], 2),
        ]
        let st = stageSpecs[stageIdx]
        let panelX: CGFloat = 1264, panelW: CGFloat = 570
        canvas.fillRoundedRect(
            panelX, 152, panelW, 786, radius: 24,
            fill: RGBA(r: 0.055, g: 0.080, b: 0.132, a: 0.90 * a3),
            stroke: st.3[0].withAlpha(0.62 * a3), lineWidth: 2.0
        )
        let stageMotion: MatrixMotion = (stageIdx == 4) ? .breathe : ((stageIdx == 5) ? .aurora : .sweepV)
        let stagePx = applyMotion(to: basePatternGrid(st.0, t: t), motion: stageMotion, t: t, speed: 1.55)
        canvas.drawDotMatrixEnclosure(cx: panelX + panelW * 0.5, cyTop: 378, size: 330 + CGFloat(pulse) * 14, pixels: stagePx, alpha: a3, frameAccent: st.3[0])

        canvas.drawText(st.1, x: panelX + panelW * 0.5, yTop: 610, size: 36, color: cWhite, align: .center, alpha: a3)
        canvas.drawText(st.2, x: panelX + panelW * 0.5, yTop: 656, size: 18, color: st.3[0], fontName: "Menlo-Bold", align: .center, alpha: a3)
        canvas.drawGradientBar(panelX + 85, 696, panelW - 170, 14, colors: st.3, radius: 7, alpha: a3)

        let pNames = [("招牌色", cTeal), ("彩虹流光", cPink), ("赛博霓虹", cPurple), ("自选双色", cAmber)]
        for (i, pn) in pNames.enumerated() {
            let pxCard = panelX + 34 + CGFloat(i % 2) * 258
            let pyCard = 754 + CGFloat(i / 2) * 76
            let sel = (i == st.4)
            canvas.fillRoundedRect(
                pxCard, pyCard, 244, 58, radius: 12,
                fill: sel ? pn.1.withAlpha(0.24 * a3) : RGBA(r: 0.08, g: 0.11, b: 0.17, a: 0.80 * a3),
                stroke: pn.1.withAlpha((sel ? 0.95 : 0.30) * a3), lineWidth: sel ? 2.2 : 1.2
            )
            canvas.drawText(pn.0, x: pxCard + 122, yTop: pyCard + 29, size: 20, color: sel ? cWhite : cMuted, align: .center, alpha: a3)
        }
    }

    // =========================================================================
    // ACT 4 (37.50s .. 43.13s, Beats 80..92): 20 Motions · Speed · Live Sync
    // =========================================================================
    if t >= ACT3_END - 0.10 && t < ACT4_END + 0.30 {
        let a4 = actEnv(t, start: ACT3_END, end: ACT4_END + 0.25, fadeIn: 0.24, fadeOut: 0.26)
        let localBeat = max(0.0, beatPos - 80.0) // 0..12 beats exact!
        let mIdx = min(3, max(0, Int(floor(localBeat / 3.0))))
        let motions: [(MatrixMotion, String, String, MatrixPattern, RGBA)] = [
            (.sweepV, "纵向瀑布 · sweep_v", "高斯高亮扫光 · 相邻灯珠保持可见", .gemini, cTeal),
            (.bounce, "弹性跳动 · bounce", "0.25× – 3.0× 真实倍速 · 直观慢中快", .pixelCat, cAmber),
            (.aurora, "极光变幻 · aurora", "方向正向/反向/往返 · 0°/90°/180°/270°", .claude, cCyan),
            (.glitch, "赛博故障 · glitch", "原速常亮静帧去重 · 2.4G 彻底零闪烁", .neonBolt, cPink),
        ]
        let cm = motions[mIdx]

        canvas.drawText("20 种高亮动效 · 真实倍速 · 实时控灯", x: 86, yTop: 84, size: 50, color: cWhite, align: .left, alpha: a4)
        canvas.drawGlassPill("● 150ms 实时控灯 · 2.4G 静帧零闪烁", cx: 1555, cyTop: 84, padX: 26, height: 46, fontSize: 19, accent: cGreen, alpha: a4)

        let leftX: CGFloat = 86, leftW: CGFloat = 710
        canvas.fillRoundedRect(
            leftX, 152, leftW, 790, radius: 24,
            fill: RGBA(r: 0.055, g: 0.080, b: 0.132, a: 0.92 * a4),
            stroke: cm.4.withAlpha(0.65 * a4), lineWidth: 2.0
        )

        let speedWave = 0.5 - 0.5 * cos((t - ACT3_END) * 1.2)
        let curSpeed = lerp(0.35, 2.85, speedWave)
        let curPeriod = 2.0 / curSpeed
        let livePx = applyMotion(to: basePatternGrid(cm.3, t: t), motion: cm.0, t: t, speed: curSpeed)
        canvas.drawDotMatrixEnclosure(cx: leftX + leftW * 0.5, cyTop: 355, size: 320 + CGFloat(pulse) * 12, pixels: livePx, alpha: a4, frameAccent: cm.4)

        canvas.drawText(cm.1, x: leftX + leftW * 0.5, yTop: 572, size: 34, color: cWhite, align: .center, alpha: a4)
        canvas.drawText(cm.2, x: leftX + leftW * 0.5, yTop: 616, size: 20, color: cm.4, fontName: "PingFangSC-Regular", align: .center, alpha: a4)

        let sX = leftX + 54, sW = leftW - 108, sY: CGFloat = 686
        canvas.drawText("速度倍率", x: sX, yTop: sY - 18, size: 19, color: cMuted, align: .left, alpha: a4)
        let spTag = curSpeed < 0.8 ? "慢" : (curSpeed > 1.5 ? "快" : "中")
        canvas.drawText(String(format: "%@ %.2f× · 实际周期 %.1fs", spTag, curSpeed, curPeriod), x: sX + sW, yTop: sY - 18, size: 19, color: cTeal, fontName: "Menlo-Bold", align: .right, alpha: a4)
        canvas.fillRoundedRect(sX, sY + 6, sW, 12, radius: 6, fill: RGBA(r: 0.12, g: 0.16, b: 0.24, a: a4))
        let fillW = max(16, sW * CGFloat(speedWave))
        canvas.drawGradientBar(sX, sY + 6, fillW, 12, colors: [cTeal, cCyan, cm.4], radius: 6, alpha: a4)
        canvas.ctx.saveGState()
        canvas.ctx.setFillColor(cWhite.withAlpha(a4).cgColor)
        canvas.ctx.fillEllipse(in: canvas.rectTop(sX + fillW - 13, sY - 1, 26, 26))
        canvas.ctx.restoreGState()

        let rotDeg = (Int(floor(localBeat / 2.0)) % 4) * 90
        let dirName = ["正向 →", "← 反向", "⇄ 往返"][Int(floor(localBeat / 3.0)) % 3]
        canvas.drawGlassPill("↻ 旋转 \(rotDeg)°", cx: leftX + 135, cyTop: 796, padX: 22, height: 46, fontSize: 18, accent: cCyan, alpha: a4)
        canvas.drawGlassPill("方向 \(dirName)", cx: leftX + 355, cyTop: 796, padX: 22, height: 46, fontSize: 18, accent: cAmber, alpha: a4)
        canvas.drawGlassPill("↺ 恢复默认", cx: leftX + 575, cyTop: 796, padX: 22, height: 46, fontSize: 18, accent: cPurple, alpha: a4)

        canvas.fillRoundedRect(sX, 854, sW, 56, radius: 14,
                               fill: RGBA(r: 0.04, g: 0.14, b: 0.12, a: 0.72 * a4),
                               stroke: cGreen.withAlpha(0.65 * a4), lineWidth: 1.5)
        canvas.drawText("● 实机 2.4G / 有线双模直连 · 静帧只发一次不闪烁", x: leftX + leftW * 0.5, yTop: 882, size: 20, color: cGreen, align: .center, alpha: a4)

        let rWinX: CGFloat = 836, rWinY: CGFloat = 152, rWinW: CGFloat = 1000, rWinH: CGFloat = 696
        canvas.drawWindowShot(shots.custom, x: rWinX, yTop: rWinY, w: rWinW, h: rWinH, accent: cAmber, alpha: a4)
        canvas.fillRoundedRect(rWinX, 874, rWinW, 68, radius: 16,
                               fill: RGBA(r: 0.06, g: 0.09, b: 0.15, a: 0.88 * a4),
                               stroke: cAmber.withAlpha(0.55 * a4), lineWidth: 1.5)
        canvas.drawText("内置 1–4 帧 6×6 像素画板 · 40 款多色模板一键导入继续涂鸦", x: rWinX + rWinW * 0.5, yTop: 908, size: 23, color: cWhite, align: .center, alpha: a4)
    }

    // =========================================================================
    // ACT 5 (37.24s .. 42.0s, Beats 72..81): ZH <-> EN Wipe + Grand Finale
    // =========================================================================
    if t >= ACT4_END - 0.10 {
        if t < WIPE_END + 0.25 {
            let aWipe = actEnv(t, start: ACT4_END, end: WIPE_END + 0.22, fadeIn: 0.24, fadeOut: 0.26)
            let wFrac = easeInOutCubic((t - (ACT4_END + 0.28)) / 1.55)
            let winX: CGFloat = 290, winY: CGFloat = 165, winW: CGFloat = 1340, winH: CGFloat = 820
            let splitX = winX + winW * CGFloat(wFrac)

            canvas.drawText("中 / EN 瞬时切换 · 原生 macOS 双语控制台", x: 960, yTop: 94, size: 48, color: cWhite, align: .center, alpha: aWipe)
            canvas.drawWindowShot(shots.dynamic20, x: winX, yTop: winY, w: winW, h: winH, accent: cTeal, alpha: aWipe,
                                  clipRectTop: CGRect(x: splitX, y: winY - 20, width: winX + winW - splitX + 20, height: winH + 40))
            canvas.drawWindowShot(shots.lightingEN, x: winX, yTop: winY, w: winW, h: winH, accent: cCyan, alpha: aWipe,
                                  clipRectTop: CGRect(x: winX - 20, y: winY - 20, width: splitX - winX + 20, height: winH + 40))

            canvas.fillRoundedRect(splitX - 3, winY - 8, 6, winH + 16, radius: 3, fill: cTeal.withAlpha(0.95 * aWipe))
            canvas.drawGlowCircle(cx: splitX, cyTop: winY + winH * 0.5, radius: 86, color: cCyan.withAlpha(0.30 * aWipe))
            canvas.drawGlassPill("EN", cx: max(winX + 54, splitX - 46), cyTop: winY + 34, padX: 16, height: 34, fontSize: 16, accent: cCyan, alpha: aWipe * clamp01(wFrac * 3.0), fontName: "Menlo-Bold")
            canvas.drawGlassPill("中文", cx: min(winX + winW - 54, splitX + 46), cyTop: winY + 34, padX: 16, height: 34, fontSize: 16, accent: cTeal, alpha: aWipe * clamp01((1.0 - wFrac) * 3.0))
        }

        if t >= WIPE_END - 0.14 {
            let aEnd = actEnv(t, start: WIPE_END - 0.12, end: DURATION_SEC + 1.0, fadeIn: 0.28, fadeOut: 0.01)
            let pop = easeOutCubic((t - (WIPE_END - 0.12)) / 0.42)
            let finPx = applyMotion(to: basePatternGrid(.gemini, t: t), motion: .aurora, t: t, speed: 1.6)
            canvas.drawDotMatrixEnclosure(cx: 960, cyTop: 292, size: 225 + CGFloat(pulse) * 14, pixels: finPx, alpha: aEnd, frameAccent: cTeal)

            let dy = CGFloat((1.0 - pop) * 24.0)
            canvas.drawText("YOGO 75 PRO × AI 控制台", x: 960, yTop: 486 + dy, size: 74, color: cWhite, align: .center, alpha: aEnd)
            canvas.drawGlassPill("v2.0.0 正式发布", cx: 960, cyTop: 572 + dy, padX: 34, height: 48, fontSize: 24, accent: cTeal, alpha: aEnd)

            let endPills = [("纯原生 Swift · 零第三方依赖", cTeal), ("有线 + 2.4G 双模 · 零闪烁", cCyan), ("MIT 开源 · 一键安装升级", cPurple)]
            for (i, ep) in endPills.enumerated() {
                canvas.drawGlassPill(ep.0, cx: 430 + CGFloat(i) * 530, cyTop: 678 + dy, padX: 28, height: 48, fontSize: 20, accent: ep.1, alpha: aEnd)
            }
            canvas.drawGlassPill("github.com/zhouguangyu123/yogo75-ai-bridge", cx: 960, cyTop: 794 + dy, padX: 46, height: 64, fontSize: 28, accent: cBlue, textColor: cWhite, alpha: aEnd, fontName: "Menlo-Bold")
            canvas.drawText("让你的 75% 点阵键盘成为桌面 AI 物理中枢", x: 960, yTop: 882 + dy, size: 24, color: cMuted, fontName: "PingFangSC-Regular", align: .center, alpha: aEnd)
        }
    }

    drawBottomBeatProgress(canvas: canvas, t: t, accent: sceneAccent, label: sceneLabel)
}

// MARK: - Brand-New 48kHz Stereo Soundtrack: Modern Tech Future-Garage / Rhodes & Marimba Groove (116 BPM, F#m/D, 42.0s)

private func hashNoise(_ idx: Int) -> Double {
    var x = UInt64(bitPattern: Int64(idx &* 747796405 &+ 2891336453))
    x ^= x >> 28
    x &*= 277803737
    x ^= x >> 22
    return (Double(x & 0xFFFF) / 32767.5) - 1.0
}

private func midiToFreq(_ midi: Double) -> Double {
    440.0 * pow(2.0, (midi - 69.0) / 12.0)
}

// MARK: - Clean 128 BPM Minimal Tech-House Beat-Locked Soundtrack (49.5s, C Minor, Zero Clutter)

private func synthFreshAudio(sampleRate: Double = 48000.0) -> ([Int16], [Int16]) {
    let totalSamples = Int(DURATION_SEC * sampleRate)
    var left = [Double](repeating: 0.0, count: totalSamples)
    var right = [Double](repeating: 0.0, count: totalSamples)

    // 1) Razor-sharp mechanical switch click / knob tick
    func addClick(atSec sec: Double, amp: Double, f0: Double, f1: Double, lenSec: Double = 0.028, pan: Double = 0.0) {
        let start = Int(sec * sampleRate)
        let count = Int(lenSec * sampleRate)
        var ph = 0.0
        let gL = amp * cos((pan + 1.0) * .pi * 0.25)
        let gR = amp * sin((pan + 1.0) * .pi * 0.25)
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let u = Double(i) / sampleRate
            let freq = f1 + (f0 - f1) * exp(-u * 160.0)
            ph += 2.0 * .pi * freq / sampleRate
            let env = exp(-u * 88.0)
            let snap = (i < 54 ? hashNoise(idx &+ 313) * exp(-Double(i) / 14.0) * 0.50 : 0.0)
            let sig = (sin(ph) * 0.70 + snap) * env
            left[idx] += sig * gL
            right[idx] += sig * gR
        }
    }

    // 2) Clean crystalline futuristic tech-pluck (short, airy, zero mud)
    func addTechPluck(atSec sec: Double, midi: Double, amp: Double, lenSec: Double = 0.28, pan: Double = 0.0) {
        let start = Int(sec * sampleRate)
        let count = Int(lenSec * sampleRate)
        let f = midiToFreq(midi)
        let gL = amp * cos((pan + 1.0) * .pi * 0.25)
        let gR = amp * sin((pan + 1.0) * .pi * 0.25)
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let u = Double(i) / sampleRate
            let atk = min(1.0, u / 0.0025)
            let env = atk * exp(-u * 9.5)
            let fm = sin(2.0 * .pi * f * 2.0 * u) * 0.95 * exp(-u * 26.0)
            let sig = (sin(2.0 * .pi * f * u + fm) * 0.80 + sin(2.0 * .pi * f * 3.0 * u) * 0.14 * exp(-u * 32.0)) * env
            left[idx] += sig * gL
            right[idx] += sig * gR
        }
    }

    // 3) Punchy sub-drop impact hit right on major visual cuts!
    func addDropImpact(atSec sec: Double, amp: Double = 0.44) {
        let start = Int(sec * sampleRate)
        let count = Int(0.55 * sampleRate)
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let u = Double(i) / sampleRate
            let subPh = 2.0 * .pi * (38.0 * u + (58.0 / 9.0) * (1.0 - exp(-u * 9.0)))
            let sub = sin(subPh) * exp(-u * 5.2) * amp
            let crash = (hashNoise(idx &+ 409) - 0.85 * hashNoise(idx &+ 408)) * exp(-u * 10.5) * 0.14
            left[idx] += sub + crash * 0.9
            right[idx] += sub + crash * 1.1
        }
    }

    // 4) Tight clean half-beat reverse sweep right into a drop!
    func addShortSweep(endSec: Double, lenSec: Double = 0.23, amp: Double = 0.22) {
        let start = Int((endSec - lenSec) * sampleRate)
        let count = Int(lenSec * sampleRate)
        var lp = 0.0
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let p = Double(i) / Double(max(1, count))
            let n0 = hashNoise(idx &+ 7717)
            lp += (0.04 + 0.38 * p * p) * (n0 - lp)
            let env = pow(p, 2.4) * (1.0 - max(0.0, (p - 0.94) / 0.06))
            let sig = (n0 - lp) * env * amp
            left[idx] += sig
            right[idx] += sig
        }
    }

    // Driving dark-tech C Minor progression: Cm -> Ab -> Fm -> G (4 beats per bar, super clean!)
    let bassMidi: [Double] = [36, 32, 29, 31] // C2, Ab1, F1, G1
    // Sparse, iconic 3-note-per-bar glass-tech hook (plenty of breathing space!)
    let hookMotif: [[(Double, Double)]] = [
        [(0.0, 72), (1.5, 75), (3.0, 79)], // Cm: C5, Eb5, G5
        [(0.0, 75), (1.5, 72), (3.0, 68)], // Ab: Eb5, C5, Ab4
        [(0.0, 72), (1.5, 77), (3.0, 75)], // Fm: C5, F5, Eb5
        [(0.0, 74), (1.5, 79), (3.0, 74)], // G:  D5, G5, D5
    ]

    // Pre-schedule clean sparse tech hook + 4-beat intro countdown ticks
    for b in 0..<3 {
        addClick(atSec: Double(b) * BEAT_SEC, amp: 0.36, f0: 2200, f1: 880, lenSec: 0.025)
        addTechPluck(atSec: Double(b) * BEAT_SEC, midi: 72 + Double(b) * 3, amp: 0.16, lenSec: 0.22)
    }

    let totalBars = Int(ceil(DURATION_SEC / (BEAT_SEC * 4.0)))
    for bar in 1..<totalBars {
        let barBeat = bar * 4
        if barBeat >= 98 { break } // Finale breathes cleanly
        let isClimax = (barBeat >= 64 && barBeat < 92)
        let motif = hookMotif[(bar - 1) % 4]
        for (idx, (off, midi)) in motif.enumerated() {
            let bPos = Double(barBeat) + off
            // Skip notes sitting inside a half-beat dropout brake!
            if (bPos >= 51.4 && bPos < 52.0) || (bPos >= 63.4 && bPos < 64.0) || (bPos >= 79.4 && bPos < 80.0) { continue }
            let pan = (idx % 2 == 0) ? -0.25 : 0.25
            addTechPluck(atSec: bPos * BEAT_SEC, midi: midi + (isClimax ? 12.0 : 0.0), amp: isClimax ? 0.165 : 0.13, lenSec: 0.26, pan: pan)
            // Subtle crisp octave echo on climax bars only
            if isClimax && idx == 0 {
                addTechPluck(atSec: (bPos + 0.5) * BEAT_SEC, midi: midi + 12.0, amp: 0.095, lenSec: 0.20, pan: -pan)
            }
        }
    }

    // Core 128 BPM Minimal Tech-House Groove (Kick + Pumping Tight Bass + Offbeat Hat + Dry Clap)
    var lpBass = 0.0
    for n in 0..<totalSamples {
        let t = Double(n) / sampleRate
        let beatPos = t / BEAT_SEC
        let beatIdx = Int(floor(beatPos))
        let beatFrac = beatPos - Double(beatIdx)
        let barBeat = beatIdx % 4
        let chordIdx = ((max(0, beatIdx - 4)) / 4) % 4

        // Exact half-beat silence dropouts right before major drops -> MAXIMUM BEAT-SYNC PUNCH!
        let inDropout = (beatPos >= 3.5 && beatPos < 4.0)
            || (beatPos >= 51.5 && beatPos < 52.0)
            || (beatPos >= 63.5 && beatPos < 64.0)
            || (beatPos >= 79.5 && beatPos < 80.0)
            || (beatPos >= 91.5 && beatPos < 92.0)

        let grooveActive = (beatIdx >= 4 && beatIdx < 98) && !inDropout
        let isClimax = (beatIdx >= 64 && beatIdx < 92)

        var drumL = 0.0, drumR = 0.0
        var bassSig = 0.0

        if grooveActive {
            // 1. Tight Punchy Four-on-the-Floor Tech Kick
            let u = beatFrac * BEAT_SEC
            if u < 0.18 {
                let kPh = 2.0 * .pi * (46.0 * u + (110.0 / 48.0) * (1.0 - exp(-u * 48.0)))
                let kEnv = exp(-u * 17.0)
                let kClick = (u < 0.003) ? (1.0 - u / 0.003) * 0.42 : 0.0
                let kSig = (sin(kPh) + kClick) * kEnv * 0.56
                drumL += kSig; drumR += kSig
            }

            // 2. Dry Crisp Tech Clap on Beats 2 & 4 (barBeat == 1 or 3)
            if barBeat == 1 || barBeat == 3 {
                if u < 0.12 {
                    let cEnv = exp(-u * 36.0) + (u > 0.009 ? exp(-(u - 0.009) * 42.0) * 0.55 : 0.0)
                    let snap = (hashNoise(n) - 0.80 * hashNoise(n - 1)) * cEnv * 0.27
                    let body = sin(2.0 * .pi * 240.0 * u) * exp(-u * 48.0) * 0.14
                    drumL += (snap + body) * 0.96
                    drumR += (snap + body) * 1.04
                }
            }

            // 3. Razor-Clean Offbeat Open Hi-Hat strictly on the "&" (beatFrac >= 0.5)
            if beatIdx >= 8 && beatFrac >= 0.5 {
                let hu = (beatFrac - 0.5) * BEAT_SEC
                if hu < 0.095 {
                    let hp = hashNoise(n) - 0.92 * hashNoise(n - 1)
                    let hat = hp * exp(-hu * (isClimax ? 38.0 : 52.0)) * (isClimax ? 0.16 : 0.12)
                    drumL += hat * 0.90; drumR += hat * 1.10
                }
            }

            // 4. Tight Pumping 8th-Note Tech-Pluck Bass (ducked cleanly around kick!)
            let bSub = beatFrac * 2.0
            let bStep = Int(floor(bSub))
            let bu = (bSub - Double(bStep)) * (BEAT_SEC * 0.5)
            // Only pump on offbeat "&" during verses, full driving 8ths during climax!
            let playBass = isClimax || (bStep == 1)
            if playBass {
                let octUp = (isClimax && bStep == 1) ? 12.0 : 0.0
                let bf = midiToFreq(bassMidi[chordIdx] + octUp)
                let bEnv = min(1.0, bu / 0.004) * exp(-bu * 9.0)
                let rawB = (sin(2.0 * .pi * bf * t) * 0.72 + sin(4.0 * .pi * bf * t) * 0.30 + sin(6.0 * .pi * bf * t) * 0.10) * bEnv
                lpBass += 0.22 * (rawB - lpBass)
                let duck = (bStep == 0) ? 0.52 : 1.0
                bassSig = lpBass * (isClimax ? 0.34 : 0.30) * duck
            } else {
                lpBass *= 0.96
            }
        } else {
            lpBass *= 0.94
        }

        left[n]  += bassSig + drumL
        right[n] += bassSig + drumR
    }

    // Exact Beat-Locked Sweeps & Hard Sub-Drop Impacts on EVERY Major Visual Cut!
    for dropSec in [INTRO_END, ACT1_END, ACT2_END, ACT3_END, ACT4_END] {
        addShortSweep(endSec: dropSec, lenSec: BEAT_SEC * 0.5, amp: 0.24)
        addDropImpact(atSec: dropSec, amp: 0.45)
    }
    // Crisp micro-impacts on hardware tab switches ①->②->③->④
    for switchSec in [DEMO1_END, DEMO2_END, DEMO3_END] {
        addDropImpact(atSec: switchSec, amp: 0.28)
    }

    // Surgical Mechanical Switch Clicks synced 1:1 with on-screen hardware animations!
    // ② Knob 4 steps (Beats 16, 18, 20, 22) + Press (Beat 24)
    for i in 0..<4 {
        addClick(atSec: Double(16 + i * 2) * BEAT_SEC, amp: 0.44, f0: 2700 + Double(i) * 180, f1: 820, pan: -0.25)
    }
    addClick(atSec: 24.0 * BEAT_SEC, amp: 0.52, f0: 1500, f1: 420, lenSec: 0.042, pan: -0.15)
    addTechPluck(atSec: 24.0 * BEAT_SEC, midi: 84, amp: 0.18, lenSec: 0.36, pan: 0.20)

    // ③ Return Desktop Key Press Start (Beat 30) & Stop (Beat 37)
    addClick(atSec: 30.0 * BEAT_SEC, amp: 0.50, f0: 1950, f1: 560, lenSec: 0.036, pan: -0.20)
    addTechPluck(atSec: 30.0 * BEAT_SEC, midi: 79, amp: 0.17, lenSec: 0.30, pan: 0.20)
    addClick(atSec: 37.0 * BEAT_SEC, amp: 0.50, f0: 1700, f1: 480, lenSec: 0.036, pan: -0.20)
    addTechPluck(atSec: 37.0 * BEAT_SEC, midi: 84, amp: 0.18, lenSec: 0.35, pan: 0.25)

    // ④ Lock Key Send (Beat 41) & Stop (Beat 46)
    addClick(atSec: 41.0 * BEAT_SEC, amp: 0.50, f0: 2100, f1: 600, lenSec: 0.036, pan: -0.20)
    addTechPluck(atSec: 41.0 * BEAT_SEC, midi: 84, amp: 0.18, lenSec: 0.32, pan: 0.25)
    addClick(atSec: 46.0 * BEAT_SEC, amp: 0.54, f0: 1350, f1: 360, lenSec: 0.044, pan: -0.15)
    addTechPluck(atSec: 46.0 * BEAT_SEC, midi: 72, amp: 0.20, lenSec: 0.34, pan: 0.20)

    // Grand Finale Resolve Chord on Beat 98 (clean futuristic Cm9 shimmer + final sub punch)
    addDropImpact(atSec: WIPE_END, amp: 0.36)
    for (i, m) in [60.0, 67.0, 70.0, 74.0, 79.0].enumerated() {
        addTechPluck(atSec: WIPE_END + Double(i) * 0.03, midi: m, amp: 0.15, lenSec: 1.6, pan: Double(i - 2) * 0.22)
    }

    // Master clean limiter + tight fade out
    var pcmL = [Int16](repeating: 0, count: totalSamples)
    var pcmR = [Int16](repeating: 0, count: totalSamples)
    for n in 0..<totalSamples {
        let t = Double(n) / sampleRate
        let fadeIn = min(1.0, t / 0.06)
        let fadeOut = (t > DURATION_SEC - 1.2) ? max(0.0, (DURATION_SEC - t) / 1.2) : 1.0
        let gain = fadeIn * fadeOut
        pcmL[n] = Int16(max(-32767.0, min(32767.0, tanh(left[n] * 0.98) * gain * 32000.0)))
        pcmR[n] = Int16(max(-32767.0, min(32767.0, tanh(right[n] * 0.98) * gain * 32000.0)))
    }
    return (pcmL, pcmR)
}

// MARK: - AVAssetWriter H.264 + AAC Muxing

private func writePromoMP4(to outputPath: String, shots: Screenshots) throws {
    setbuf(stdout, nil)
    print("Synthesizing clean 48kHz stereo 128 BPM minimal tech-house soundtrack (49.5s)...")
    let (pcmL, pcmR) = synthFreshAudio(sampleRate: 48000.0)

    let url = URL(fileURLWithPath: outputPath)
    try? FileManager.default.removeItem(at: url)

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: W,
        AVVideoHeightKey: H,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 12_000_000,
            AVVideoMaxKeyFrameIntervalKey: Int(FPS),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false

    let pbAttrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: W,
        kCVPixelBufferHeightKey as String: H,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: pbAttrs)
    guard writer.canAdd(videoInput) else { throw NSError(domain: "Writer", code: 1) }
    writer.add(videoInput)

    let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 192000,
    ]
    let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(audioInput) else { throw NSError(domain: "Writer", code: 2) }
    writer.add(audioInput)

    guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Writer", code: 3) }
    writer.startSession(atSourceTime: .zero)

    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let pool = adaptor.pixelBufferPool else { throw NSError(domain: "Writer", code: 4) }
    _ = dotGridImage(w: W, h: H)

    var asbd = AudioStreamBasicDescription(
        mSampleRate: 48000.0,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
        mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
    )
    var formatDescOpt: CMAudioFormatDescription?
    let fmtStatus = CMAudioFormatDescriptionCreate(
        allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDescOpt
    )
    guard fmtStatus == noErr, let audioFormatDesc = formatDescOpt else {
        throw NSError(domain: "AudioFmt", code: Int(fmtStatus))
    }

    print("Rendering \(TOTAL_FRAMES) frames (1920x1080 @ 60fps)...")
    let group = DispatchGroup()
    let videoQueue = DispatchQueue(label: "promo.v2.video")
    let audioQueue = DispatchQueue(label: "promo.v2.audio")

    var frameIdx = 0
    var videoDone = false
    var writeErr: Error?

    group.enter()
    videoInput.requestMediaDataWhenReady(on: videoQueue) {
        while !videoDone && videoInput.isReadyForMoreMediaData {
            if frameIdx >= TOTAL_FRAMES {
                videoDone = true
                videoInput.markAsFinished()
                group.leave()
                return
            }
            autoreleasepool {
                var pbOpt: CVPixelBuffer?
                let st = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOpt)
                if st != kCVReturnSuccess || pbOpt == nil {
                    writeErr = NSError(domain: "PixelBuffer", code: Int(st))
                    videoDone = true; videoInput.markAsFinished(); group.leave(); return
                }
                let pb = pbOpt!
                CVPixelBufferLockBaseAddress(pb, [])
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    let bpr = CVPixelBufferGetBytesPerRow(pb)
                    if let ctx = CGContext(data: base, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: deviceRGB, bitmapInfo: bitmapInfo) {
                        renderFrame(ctx: ctx, t: Double(frameIdx) / Double(FPS), shots: shots)
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                let pts = CMTime(value: CMTimeValue(frameIdx), timescale: FPS)
                if !adaptor.append(pb, withPresentationTime: pts) {
                    writeErr = writer.error ?? NSError(domain: "AppendVideo", code: frameIdx)
                    videoDone = true; videoInput.markAsFinished(); group.leave(); return
                }
                if frameIdx % 420 == 0 {
                    print("  progress: \(frameIdx)/\(TOTAL_FRAMES)")
                }
                frameIdx += 1
            }
        }
    }

    let chunkFrames = 4096
    let totalSamples = pcmL.count
    var offset = 0
    var audioDone = false

    group.enter()
    audioInput.requestMediaDataWhenReady(on: audioQueue) {
        while !audioDone && audioInput.isReadyForMoreMediaData {
            if offset >= totalSamples {
                audioDone = true; audioInput.markAsFinished(); group.leave(); return
            }
            let nFrames = min(chunkFrames, totalSamples - offset)
            let byteSize = nFrames * 4
            var blockOpt: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: byteSize, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: byteSize, flags: 0, blockBufferOut: &blockOpt
            )
            guard let block = blockOpt else {
                writeErr = NSError(domain: "BlockBuf", code: 1)
                audioDone = true; audioInput.markAsFinished(); group.leave(); return
            }
            var interleaved = [Int16](repeating: 0, count: nFrames * 2)
            for i in 0..<nFrames {
                interleaved[i * 2] = pcmL[offset + i]
                interleaved[i * 2 + 1] = pcmR[offset + i]
            }
            interleaved.withUnsafeBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteSize)
            }
            let pts = CMTime(value: CMTimeValue(offset), timescale: 48000)
            var sbOpt: CMSampleBuffer?
            let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: audioFormatDesc,
                sampleCount: nFrames, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sbOpt
            )
            guard sbStatus == noErr, let sb = sbOpt else {
                writeErr = NSError(domain: "SampleBuf", code: Int(sbStatus))
                audioDone = true; audioInput.markAsFinished(); group.leave(); return
            }
            if !audioInput.append(sb) {
                writeErr = writer.error ?? NSError(domain: "AppendAudio", code: offset)
                audioDone = true; audioInput.markAsFinished(); group.leave(); return
            }
            offset += nFrames
        }
    }

    group.wait()
    if let err = writeErr { throw err }

    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
    if writer.status != .completed {
        throw writer.error ?? NSError(domain: "Finish", code: Int(writer.status.rawValue))
    }
    print("Wrote MP4: \(outputPath)")
}

private func exportQAFrames(mp4Path: String, outDir: String) throws {
    try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: URL(fileURLWithPath: mp4Path))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero

    let picks: [(String, Double)] = [
        ("video_kf_1.png", 4.7),   // ① 6x6 Display AI States live demo (12 beats = 5.625s)
        ("video_kf_2.png", 10.6),  // ② Knob Normal vs AI Reasoning live demo
        ("video_kf_3.png", 15.8),  // ③ Return Desktop Key AI Voice live waveform demo
        ("video_kf_4.png", 22.4),  // ④ Lock Key AI Smart Send/Stop live demo
        ("video_kf_5.png", 31.4),  // Act 3: 60-Pattern Studio
        ("video_kf_6.png", 40.0),  // Act 4: 20 Motions + Speed HUD + Pixel Editor
    ]
    for (name, sec) in picks {
        let t = CMTime(seconds: sec, preferredTimescale: 600)
        let cg = try gen.copyCGImage(at: t, actualTime: nil)
        let rep = NSBitmapImageRep(cgImage: cg)
        if let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent(name)))
        }
    }
    print("Exported \(picks.count) QA keyframes to \(outDir)")
}

// MARK: - Main

let cwd = FileManager.default.currentDirectoryPath
let args = Array(CommandLine.arguments.dropFirst())
let repoRoot = args.first ?? cwd
let outMP4 = args.count >= 2 ? args[1] : (repoRoot as NSString).appendingPathComponent("promo/yogo75-ai-bridge-v2.0-intro.mp4")
let qaDir = args.count >= 3 ? args[2] : (repoRoot as NSString).appendingPathComponent("promo/frames_v2")

do {
    let shots = Screenshots.load(repoRoot: repoRoot)
    try writePromoMP4(to: outMP4, shots: shots)
    try exportQAFrames(mp4Path: outMP4, outDir: qaDir)
} catch {
    fputs("ERR: \(error)\n", stderr)
    exit(1)
}
