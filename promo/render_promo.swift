import AppKit
import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import VideoToolbox

// MARK: - Math & Easing Helpers

private let W: Int = 1920
private let H: Int = 1080
private let FPS: Int32 = 60
private let DURATION_SEC: Double = 30.0
private let TOTAL_FRAMES: Int = Int(DURATION_SEC * Double(FPS)) // 1800 frames

private let BPM: Double = 124.0
private let BEAT_SEC: Double = 60.0 / BPM // 0.4838709677419355s

private func clamp01(_ x: Double) -> Double { max(0.0, min(1.0, x)) }
private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func easeOutCubic(_ t: Double) -> Double { let u = 1.0 - clamp01(t); return 1.0 - u * u * u }
private func easeInOutCubic(_ t: Double) -> Double {
    let x = clamp01(t)
    return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
}
private func smoothWindow(_ t: Double, start: Double, end: Double, fade: Double = 0.35) -> Double {
    if t < start || t > end { return 0.0 }
    let inEnv = clamp01((t - start) / fade)
    let outEnv = clamp01((end - t) / fade)
    return easeInOutCubic(min(inEnv, outEnv))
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
}

private let cBlue   = RGBA(r: 0.00, g: 0.47, b: 1.00)
private let cCyan   = RGBA(r: 0.24, g: 0.86, b: 1.00)
private let cYellow = RGBA(r: 1.00, g: 0.78, b: 0.00)
private let cRed    = RGBA(r: 1.00, g: 0.12, b: 0.15)
private let cGreen  = RGBA(r: 0.00, g: 0.90, b: 0.38)
private let cPurple = RGBA(r: 0.68, g: 0.36, b: 1.00)
private let cPink   = RGBA(r: 1.00, g: 0.28, b: 0.68)
private let cWhite  = RGBA(r: 0.96, g: 0.98, b: 1.00)
private let cMuted  = RGBA(r: 0.60, g: 0.67, b: 0.78)

// MARK: - 6x6 Dot-Matrix Pixel Renderers

private func dotPixels(state: String, t: Double) -> [[RGBA]] {
    var grid = Array(repeating: Array(repeating: RGBA(r: 0.04, g: 0.05, b: 0.08, a: 1), count: 6), count: 6)
    switch state {
    case "running":
        let pattern = [
            "..tt..",
            ".dBBd.",
            "tBWWBt",
            "tBWWBt",
            ".dBBd.",
            "..tt..",
        ]
        let phase = (t / 1.8) * 2.0 * .pi
        let breath = 0.32 + 0.68 * (0.5 - 0.5 * cos(phase))
        let twinkle = 0.40 + 0.60 * (0.5 + 0.5 * sin(phase * 2.0))
        for (r, row) in pattern.enumerated() {
            for (c, ch) in row.enumerated() {
                switch ch {
                case "W": grid[r][c] = RGBA(r: 0.42, g: 0.85, b: 1.0).scaled(0.60 + 0.40 * breath)
                case "B": grid[r][c] = RGBA(r: 0.00, g: 0.48, b: 1.0).scaled(breath)
                case "t": grid[r][c] = RGBA(r: 0.24, g: 0.86, b: 1.0).scaled(breath * twinkle)
                case "d": grid[r][c] = RGBA(r: 0.00, g: 0.30, b: 0.90).scaled(breath * 0.62)
                default: break
                }
            }
        }
    case "confirm":
        let pattern = [
            ".YYYY.",
            "Y....Y",
            "...YY.",
            "..Y...",
            "......",
            "..Y...",
        ]
        let pulse = 0.48 + 0.52 * (0.5 - 0.5 * cos((t / 1.5) * 2.0 * .pi))
        for (r, row) in pattern.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "Y" { grid[r][c] = cYellow.scaled(pulse) }
            }
        }
    case "error":
        let pattern = [
            "R....R",
            ".R..R.",
            "..RR..",
            "..RR..",
            ".R..R.",
            "R....R",
        ]
        let pulse = 0.35 + 0.65 * (0.5 - 0.5 * cos((t / 1.05) * 2.0 * .pi))
        for (r, row) in pattern.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "R" { grid[r][c] = cRed.scaled(pulse) }
            }
        }
    case "success":
        let pattern = [
            ".GGGG.",
            "GGGGGG",
            "G.GG.G",
            "GGGGGG",
            "G....G",
            ".GGGG.",
        ]
        let pulse = 0.72 + 0.28 * (0.5 + 0.5 * sin(t * 3.0))
        for (r, row) in pattern.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "G" { grid[r][c] = cGreen.scaled(pulse) }
            }
        }
    case "idle":
        let pattern = [
            "..VV..",
            ".VPPV.",
            "VP..PV",
            "VP..PV",
            ".VPPV.",
            "..VV..",
        ]
        let shimmer = 0.75 + 0.25 * sin(t * 2.4)
        for (r, row) in pattern.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "V" { grid[r][c] = cPurple.scaled(shimmer) }
                else if ch == "P" { grid[r][c] = cPink.scaled(shimmer) }
            }
        }
    default:
        break
    }
    return grid
}

// MARK: - Top-Down CoreGraphics & CoreText Drawing Helpers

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

    func fillRoundedRect(_ x: CGFloat, _ yTop: CGFloat, _ rw: CGFloat, _ rh: CGFloat, radius: CGFloat, fill: RGBA? = nil, stroke: RGBA? = nil, lineWidth: CGFloat = 1.5) {
        let r = rectTop(x, yTop, rw, rh)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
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

    func drawGlowCircle(cx: CGFloat, cyTop: CGFloat, radius: CGFloat, color: RGBA) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let colors = [color.cgColor, color.withAlpha(color.a * 0.32).cgColor, color.withAlpha(0).cgColor] as CFArray
        let locs: [CGFloat] = [0.0, 0.42, 1.0]
        guard let grad = CGGradient(colorsSpace: cs, colors: colors, locations: locs) else { return }
        let center = pointTop(cx, cyTop)
        ctx.saveGState()
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    func drawText(
        _ text: String,
        x: CGFloat,
        yTop: CGFloat,
        size: CGFloat,
        color: RGBA,
        fontName: String = "PingFangSC-Semibold",
        align: NSTextAlignment = .left,
        alpha: Double = 1.0
    ) {
        if alpha <= 0.005 { return }
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let finalColor = color.withAlpha(color.a * alpha)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): finalColor.cgColor,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let drawX: CGFloat
        switch align {
        case .center: drawX = x - width * 0.5
        case .right:  drawX = x - width
        default:      drawX = x
        }
        let baselineCG = (h - yTop) - (ascent - descent) * 0.5
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: baselineCG)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    func drawGlassPill(
        _ text: String,
        cx: CGFloat,
        cyTop: CGFloat,
        padX: CGFloat = 24,
        height: CGFloat = 46,
        fontSize: CGFloat = 21,
        accent: RGBA,
        textColor: RGBA = cWhite,
        alpha: Double = 1.0
    ) {
        if alpha <= 0.005 { return }
        let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, fontSize, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ]))
        let tw = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let bw = tw + padX * 2
        fillRoundedRect(
            cx - bw * 0.5, cyTop - height * 0.5, bw, height,
            radius: height * 0.5,
            fill: RGBA(r: 0.07, g: 0.10, b: 0.16, a: 0.85 * alpha),
            stroke: accent.withAlpha(0.65 * alpha),
            lineWidth: 1.5
        )
        drawText(text, x: cx, yTop: cyTop, size: fontSize, color: textColor, fontName: "PingFangSC-Semibold", align: .center, alpha: alpha)
    }

    func drawDotMatrixEnclosure(
        cx: CGFloat,
        cyTop: CGFloat,
        size: CGFloat,
        pixels: [[RGBA]],
        alpha: Double = 1.0,
        frameAccent: RGBA = cBlue,
        showScrews: Bool = false
    ) {
        if alpha <= 0.005 { return }
        let pad = size * 0.095
        let x0 = cx - size * 0.5
        let y0 = cyTop - size * 0.5
        let fastSmall = (size < 160)

        // Outer glow
        drawGlowCircle(cx: cx, cyTop: cyTop, radius: size * (fastSmall ? 0.78 : 0.95), color: frameAccent.withAlpha(0.24 * alpha))

        // Smoked acrylic / CNC bezel enclosure
        fillRoundedRect(
            x0, y0, size, size,
            radius: size * 0.085,
            fill: RGBA(r: 0.07, g: 0.085, b: 0.12, a: 0.96 * alpha),
            stroke: RGBA.mix(RGBA(r: 0.35, g: 0.42, b: 0.54), frameAccent, 0.45).withAlpha(0.65 * alpha),
            lineWidth: max(1.2, size * 0.009)
        )

        if showScrews {
            let sOff = size * 0.075
            let sR = max(1.3, size * 0.022)
            let corners = [
                (x0 + sOff, y0 + sOff),
                (x0 + size - sOff, y0 + sOff),
                (x0 + sOff, y0 + size - sOff),
                (x0 + size - sOff, y0 + size - sOff),
            ]
            ctx.saveGState()
            ctx.setFillColor(RGBA(r: 0.58, g: 0.64, b: 0.74, a: 0.75 * alpha).cgColor)
            for (sx, sy) in corners {
                ctx.fillEllipse(in: rectTop(sx - sR, sy - sR, sR * 2, sR * 2))
            }
            ctx.restoreGState()
        }

        // Inner dark diffuser recess
        fillRoundedRect(
            x0 + pad * 0.60, y0 + pad * 0.60, size - pad * 1.20, size - pad * 1.20,
            radius: size * 0.055,
            fill: RGBA(r: 0.02, g: 0.025, b: 0.04, a: alpha),
            stroke: RGBA(r: 1, g: 1, b: 1, a: 0.09 * alpha),
            lineWidth: 1.0
        )

        let innerSize = size - pad * 2.0
        let cell = innerSize / 6.0
        let ledRadius = cell * 0.36
        for row in 0..<6 {
            for col in 0..<6 {
                let px = x0 + pad + (CGFloat(col) + 0.5) * cell
                let py = y0 + pad + (CGFloat(row) + 0.5) * cell
                let p = pixels[row][col]
                let lum = max(p.r, max(p.g, p.b))
                if lum > 0.07 {
                    if fastSmall {
                        let hr = cell * 0.72
                        ctx.saveGState()
                        ctx.setFillColor(p.withAlpha(0.24 * alpha * min(1.0, lum)).cgColor)
                        ctx.fillEllipse(in: rectTop(px - hr, py - hr, hr * 2, hr * 2))
                        ctx.restoreGState()
                    } else {
                        drawGlowCircle(cx: px, cyTop: py, radius: cell * 1.15, color: p.withAlpha(0.42 * alpha * min(1.0, lum * 1.1)))
                    }
                }
                // LED body
                let rRect = rectTop(px - ledRadius, py - ledRadius, ledRadius * 2, ledRadius * 2)
                ctx.saveGState()
                ctx.setFillColor(p.withAlpha(alpha).cgColor)
                ctx.fillEllipse(in: rRect)
                if lum > 0.15 {
                    let coreR = ledRadius * 0.55
                    let cRect = rectTop(px - coreR, py - coreR, coreR * 2, coreR * 2)
                    let brightCore = RGBA.mix(p, cWhite, 0.38).withAlpha(alpha)
                    ctx.setFillColor(brightCore.cgColor)
                    ctx.fillEllipse(in: cRect)
                }
                ctx.restoreGState()
            }
        }
    }

    func drawYogoKeyboard(
        cx: CGFloat,
        cyTop: CGFloat,
        width kbW: CGFloat,
        knobAngle: Double,
        knobHighlight: Double = 0,
        topSideGlow: Double = 0,
        botSideGlow: Double = 0,
        pixels: [[RGBA]],
        accent: RGBA = cBlue,
        alpha: Double = 1.0
    ) {
        if alpha <= 0.005 { return }
        let kbH = kbW * 0.375
        let x0 = cx - kbW * 0.5
        let y0 = cyTop - kbH * 0.5

        // Underglow
        drawGlowCircle(cx: cx, cyTop: cyTop + kbH * 0.08, radius: kbW * 0.58, color: accent.withAlpha(0.16 * alpha))

        // Anodized dark aluminum chassis
        fillRoundedRect(
            x0, y0, kbW, kbH,
            radius: kbW * 0.024,
            fill: RGBA(r: 0.125, g: 0.132, b: 0.155, a: 0.99 * alpha),
            stroke: RGBA(r: 0.40, g: 0.45, b: 0.55, a: 0.45 * alpha),
            lineWidth: 2.0
        )

        // Recessed keyboard tray
        let pad = kbW * 0.024
        let trayW = kbW - pad * 2
        let trayH = kbH - pad * 2
        fillRoundedRect(
            x0 + pad, y0 + pad, trayW, trayH,
            radius: kbW * 0.014,
            fill: RGBA(r: 0.045, g: 0.055, b: 0.082, a: alpha),
            stroke: RGBA(r: 1, g: 1, b: 1, a: 0.06 * alpha),
            lineWidth: 1.0
        )

        // Left 75% keycaps zone (85.5% of tray width, 6 rows x 16.0 units)
        let rightGap = kbW * 0.016
        let rightZoneW = trayW * 0.122
        let mainW = trayW - rightZoneW - rightGap
        let rows = 6
        let gap = kbW * 0.0042
        let keyH = (trayH - gap * CGFloat(rows - 1)) / CGFloat(rows)

        // Blue backlight spill under the main keycap matrix (like real YOGO 75 PRO photo)
        fillRoundedRect(
            x0 + pad + kbW * 0.006, y0 + pad + kbW * 0.006,
            mainW - kbW * 0.012, trayH - kbW * 0.012,
            radius: kbW * 0.010,
            fill: RGBA(r: 0.00, g: 0.48, b: 1.00, a: 0.20 * alpha)
        )

        // Real ATK YOGO 75 PRO 6-row keycap layout (16.0u each row, flush right on del/home/end/pgup/pgdn/right)
        let rowUnits: [[Double]] = [
            [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],                       // esc, f1..f12, prt, ins, del
            [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.0, 1],                        // ` 1..0 - = backspace home
            [1.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.5, 1],                      // tab Q..P [ ] \ end
            [1.75, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.25, 1],                       // caps A..L ; ' enter pgup
            [2.25, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.75, 1, 1],                       // lshift Z../ rshift up pgdn
            [1.25, 1.25, 1.25, 6.25, 1, 1, 1, 1, 1, 1],                             // ctrl opt cmd space cmd fn opt left down right
        ]

        let unitW = (mainW - gap * 15.0) / 16.0
        for (rIdx, row) in rowUnits.enumerated() {
            var curX = x0 + pad
            let curY = y0 + pad + CGFloat(rIdx) * (keyH + gap)
            for u in row {
                let kw = CGFloat(u) * unitW + CGFloat(max(0.0, u - 1.0)) * gap
                // Subtle blue underglow shadow strip at bottom of keycap
                fillRoundedRect(
                    curX + 1, curY + 2, kw - 2, keyH,
                    radius: kbW * 0.0045,
                    fill: RGBA(r: 0.0, g: 0.48, b: 1.0, a: 0.18 * alpha)
                )
                // Dark matte keycap
                fillRoundedRect(
                    curX, curY, kw, keyH,
                    radius: kbW * 0.0045,
                    fill: RGBA(r: 0.155, g: 0.165, b: 0.195, a: alpha),
                    stroke: RGBA(r: 0.45, g: 0.52, b: 0.65, a: 0.18 * alpha),
                    lineWidth: 1.0
                )
                curX += kw + gap
            }
        }

        // Right Control Column (1:1 real photo top-to-bottom):
        // [TOP] 6x6 Dot-Matrix Display -> [MIDDLE] Rotary Knob -> [LOWER] Light-Gray + Dark-Dot Side Buttons -> YOGO 75
        let rx0 = x0 + pad + mainW + rightGap
        let rcx = rx0 + rightZoneW * 0.5

        // 1. TOP-RIGHT: 6x6 Dot-Matrix Display (Rows 0-1)
        let dmSize = min(rightZoneW * 0.96, keyH * 2.08 + gap)
        let dmCy = y0 + pad + dmSize * 0.50
        drawDotMatrixEnclosure(
            cx: rcx,
            cyTop: dmCy,
            size: dmSize,
            pixels: pixels,
            alpha: alpha,
            frameAccent: accent,
            showScrews: true
        )

        // 2. MIDDLE-RIGHT: Recessed Circular Well + Metallic Rotary Knob (Rows 2-3)
        let knobCy = dmCy + dmSize * 0.5 + gap * 2.2 + keyH * 0.86
        let wellR = min(rightZoneW * 0.38, keyH * 0.84)
        let knobR = wellR * 0.70
        if knobHighlight > 0.05 {
            drawGlowCircle(cx: rcx, cyTop: knobCy, radius: wellR * 2.4, color: accent.withAlpha(0.55 * knobHighlight * alpha))
        }
        ctx.saveGState()
        // Outer recessed well
        let wellRect = rectTop(rcx - wellR, knobCy - wellR, wellR * 2, wellR * 2)
        ctx.setFillColor(RGBA(r: 0.05, g: 0.055, b: 0.075, a: alpha).cgColor)
        ctx.fillEllipse(in: wellRect)
        ctx.setStrokeColor(RGBA.mix(RGBA(r: 0.35, g: 0.40, b: 0.48), accent, knobHighlight).withAlpha((0.45 + 0.50 * knobHighlight) * alpha).cgColor)
        ctx.setLineWidth(knobHighlight > 0.2 ? 2.6 : 1.3)
        ctx.strokeEllipse(in: wellRect)
        // Inner dark anodized knob cylinder
        let knobRect = rectTop(rcx - knobR, knobCy - knobR, knobR * 2, knobR * 2)
        ctx.setFillColor(RGBA(r: 0.16, g: 0.17, b: 0.21, a: alpha).cgColor)
        ctx.fillEllipse(in: knobRect)
        ctx.setStrokeColor(RGBA.mix(RGBA(r: 0.45, g: 0.50, b: 0.60), accent, knobHighlight).withAlpha(alpha).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: knobRect)
        // Indicator dot
        let notchX = rcx + CGFloat(cos(knobAngle)) * knobR * 0.58
        let notchY = knobCy + CGFloat(sin(knobAngle)) * knobR * 0.58
        let nR = max(1.8, knobR * 0.14)
        ctx.setFillColor(RGBA.mix(cWhite, accent, knobHighlight).withAlpha(alpha).cgColor)
        ctx.fillEllipse(in: rectTop(notchX - nR, notchY - nR, nR * 2, nR * 2))
        ctx.restoreGState()

        // 3. LOWER-RIGHT: Stacked Square Side Buttons (Light-gray top, Black w/ center dot bottom)
        let skW = min(rightZoneW * 0.56, keyH * 0.94)
        let skH = skW * 0.92
        let skX = rcx - skW * 0.5
        let sk1Y = knobCy + wellR + gap * 2.0
        let sk2Y = sk1Y + skH + gap * 1.6

        // Top side button (Light silver-gray cap)
        if topSideGlow > 0.05 {
            drawGlowCircle(cx: rcx, cyTop: sk1Y + skH * 0.5, radius: skW * 1.45, color: cCyan.withAlpha(0.55 * topSideGlow * alpha))
        }
        fillRoundedRect(
            skX, sk1Y, skW, skH,
            radius: kbW * 0.005,
            fill: RGBA.mix(RGBA(r: 0.72, g: 0.75, b: 0.80), cCyan, 0.35 * topSideGlow).withAlpha(alpha),
            stroke: RGBA.mix(RGBA(r: 1, g: 1, b: 1, a: 0.45), cCyan, topSideGlow).withAlpha(alpha),
            lineWidth: topSideGlow > 0.2 ? 2.2 : 1.0
        )
        // Center dimple on light-gray keycap
        let dimR = skW * 0.18
        ctx.saveGState()
        ctx.setFillColor(RGBA(r: 0.55, g: 0.59, b: 0.65, a: 0.7 * alpha).cgColor)
        ctx.fillEllipse(in: rectTop(rcx - dimR, sk1Y + skH * 0.5 - dimR, dimR * 2, dimR * 2))
        ctx.restoreGState()

        // Bottom side button (Dark charcoal cap + crisp center dot)
        if botSideGlow > 0.05 {
            drawGlowCircle(cx: rcx, cyTop: sk2Y + skH * 0.5, radius: skW * 1.45, color: cYellow.withAlpha(0.55 * botSideGlow * alpha))
        }
        fillRoundedRect(
            skX, sk2Y, skW, skH,
            radius: kbW * 0.005,
            fill: RGBA.mix(RGBA(r: 0.10, g: 0.11, b: 0.14), cYellow, 0.32 * botSideGlow).withAlpha(alpha),
            stroke: RGBA.mix(RGBA(r: 0.45, g: 0.50, b: 0.60, a: 0.35), cYellow, botSideGlow).withAlpha(alpha),
            lineWidth: botSideGlow > 0.2 ? 2.2 : 1.0
        )
        let dotR = max(1.8, skW * 0.085)
        ctx.saveGState()
        ctx.setFillColor(RGBA.mix(RGBA(r: 0.75, g: 0.80, b: 0.88), cYellow, botSideGlow).withAlpha(alpha).cgColor)
        ctx.fillEllipse(in: rectTop(rcx - dotR, sk2Y + skH * 0.5 - dotR, dotR * 2, dotR * 2))
        ctx.restoreGState()

        // 4. Subtle bottom-right "YOGO 75" micro-label
        let labelY = min(y0 + kbH - pad * 0.45, sk2Y + skH + gap * 2.8)
        drawText("YOGO 75", x: rcx, yTop: labelY, size: max(9, kbW * 0.0115), color: RGBA(r: 0.46, g: 0.52, b: 0.62), fontName: "Menlo-Bold", align: .center, alpha: 0.68 * alpha)
    }
}

// MARK: - Ambient Backdrop

private var cachedGridCache: [String: CGImage] = [:]

private func dotGridImage(w: Int, h: Int) -> CGImage? {
    let key = "\(w)x\(h)"
    if let img = cachedGridCache[key] { return img }
    let cs = CGColorSpaceCreateDeviceRGB()
    let bi = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi) else {
        return nil
    }
    ctx.setFillColor(RGBA(r: 0.025, g: 0.035, b: 0.062).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(RGBA(r: 0.45, g: 0.58, b: 0.80, a: 0.065).cgColor)
    var x: CGFloat = 24
    while x < CGFloat(w) {
        var y: CGFloat = 24
        while y < CGFloat(h) {
            ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
            y += 48
        }
        x += 48
    }
    let img = ctx.makeImage()
    if let img = img { cachedGridCache[key] = img }
    return img
}

private func drawBackdrop(canvas: Canvas, t: Double, accent: RGBA, pulseEnv: Double) {
    let ctx = canvas.ctx
    let full = CGRect(x: 0, y: 0, width: canvas.w, height: canvas.h)
    if let grid = dotGridImage(w: Int(canvas.w), h: Int(canvas.h)) {
        ctx.draw(grid, in: full)
    } else {
        ctx.setFillColor(RGBA(r: 0.025, g: 0.035, b: 0.062).cgColor)
        ctx.fill(full)
    }

    // Beat-pulsed ambient glow
    let r1 = canvas.w * (0.46 + 0.06 * pulseEnv)
    canvas.drawGlowCircle(cx: canvas.w * 0.28, cyTop: canvas.h * 0.30, radius: r1, color: accent.withAlpha(0.14 + 0.08 * pulseEnv))
    canvas.drawGlowCircle(cx: canvas.w * 0.78, cyTop: canvas.h * 0.72, radius: canvas.w * 0.42, color: cPurple.withAlpha(0.08 + 0.04 * pulseEnv))
}

// MARK: - Frame Renderer

private func renderPromoFrame(ctx: CGContext, t: Double) {
    let canvas = Canvas(ctx: ctx, w: CGFloat(W), h: CGFloat(H))
    let beatPos = t / BEAT_SEC
    let beatFrac = beatPos - floor(beatPos)
    let beatPulse = pow(max(0.0, 1.0 - beatFrac * 2.2), 2.0)

    // Choose theme accent by time
    let accent: RGBA
    if t < 9.68 { accent = cBlue }
    else if t < 14.52 { accent = cCyan }
    else if t < 17.42 { accent = cBlue }
    else if t < 19.84 { accent = cYellow }
    else if t < 22.26 { accent = cRed }
    else if t < 24.19 { accent = cGreen }
    else if t < 25.65 { accent = cPurple }
    else { accent = cBlue }

    drawBackdrop(canvas: canvas, t: t, accent: accent, pulseEnv: beatPulse)

    // ACT 1: 0.00s - 3.87s (Hook)
    if t < 4.25 {
        let a = smoothWindow(t, start: 0.0, end: 4.15, fade: 0.42)
        let entry = easeOutCubic(min(1.0, t / 0.8))
        let px = dotPixels(state: "running", t: t)
        canvas.drawDotMatrixEnclosure(
            cx: 960,
            cyTop: lerp(340, 310, entry),
            size: 250 + 10 * beatPulse,
            pixels: px,
            alpha: a,
            frameAccent: cBlue
        )
        canvas.drawText("YOGO 75 PRO × AI", x: 960, yTop: 550 - 20 * (1 - entry), size: 86, color: cWhite, fontName: "PingFangSC-Semibold", align: .center, alpha: a)
        canvas.drawText("把机械键盘变成你的 AI 物理控制台", x: 960, yTop: 646, size: 38, color: cCyan, fontName: "PingFangSC-Regular", align: .center, alpha: a * clamp01((t - 0.35) / 0.4))
        canvas.drawGlassPill("macOS 原生开源 · Antigravity & Codex 深度联动", cx: 960, cyTop: 745, padX: 34, height: 52, fontSize: 22, accent: cBlue, alpha: a * clamp01((t - 0.65) / 0.4))
    }

    // ACT 2: 3.87s - 9.68s (Rotary Knob -> Reasoning Slider)
    if t >= 3.65 && t < 10.0 {
        let a = smoothWindow(t, start: 3.65, end: 9.95, fade: 0.38)
        let enter = easeOutCubic(clamp01((t - 3.85) / 0.75))

        // Step timing at beats 11, 13, 15, 17 (5.32s, 6.29s, 7.26s, 8.23s)
        let tierIndex: Int
        if t < 5.32 { tierIndex = 0 }
        else if t < 6.29 { tierIndex = 1 }
        else if t < 7.26 { tierIndex = 2 }
        else { tierIndex = 3 }
        let tiers = ["Low", "Medium", "High", "Extra"]
        let tierTargets = [0.0, 1.0/3.0, 2.0/3.0, 1.0]
        let knobAngles = [-1.9, -0.8, 0.3, 1.4]
        let prevIdx = max(0, tierIndex - 1)
        let stepTime = [3.87, 5.32, 6.29, 7.26][tierIndex]
        let stepProg = easeOutCubic(clamp01((t - stepTime) / 0.24))
        let sliderVal = lerp(tierTargets[prevIdx], tierTargets[tierIndex], stepProg)
        let angle = lerp(knobAngles[prevIdx], knobAngles[tierIndex], stepProg)

        // Header
        canvas.drawGlassPill("01 · 旋钮控制", cx: 210, cyTop: 105, padX: 22, height: 42, fontSize: 20, accent: cBlue, alpha: a)
        canvas.drawText("旋钮盲调推理等级", x: 120, yTop: 185, size: 58, color: cWhite, align: .left, alpha: a)
        canvas.drawText("按下旋钮随时呼出模型选择器 (⌘ + /)", x: 120, yTop: 252, size: 28, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

        // Keyboard left-center
        let px = dotPixels(state: "running", t: t)
        canvas.drawYogoKeyboard(
            cx: lerp(540, 650, enter),
            cyTop: 620,
            width: 960,
            knobAngle: angle,
            knobHighlight: 1.0,
            pixels: px,
            accent: cBlue,
            alpha: a
        )

        // Floating HUD Card on right (mimicking Antigravity reasoning slider)
        let hudX: CGFloat = 1230
        let hudY: CGFloat = 330
        let hudW: CGFloat = 570
        let hudH: CGFloat = 390
        canvas.fillRoundedRect(hudX, hudY, hudW, hudH, radius: 24, fill: RGBA(r: 0.06, g: 0.085, b: 0.14, a: 0.92 * a), stroke: cBlue.withAlpha(0.55 * a), lineWidth: 2.0)
        canvas.drawText("Antigravity · 推理等级", x: hudX + 38, yTop: hudY + 56, size: 26, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        canvas.drawText(tiers[tierIndex], x: hudX + hudW - 38, yTop: hudY + 56, size: 32, color: cCyan, fontName: "Menlo-Bold", align: .right, alpha: a)

        // Track
        let trX = hudX + 42
        let trY = hudY + 150
        let trW = hudW - 84
        canvas.fillRoundedRect(trX, trY, trW, 14, radius: 7, fill: RGBA(r: 0.16, g: 0.20, b: 0.29, a: a))
        let fillW = max(14.0, trW * CGFloat(sliderVal))
        canvas.fillRoundedRect(trX, trY, fillW, 14, radius: 7, fill: cBlue.withAlpha(a))
        let knobX = trX + trW * CGFloat(sliderVal)
        canvas.drawGlowCircle(cx: knobX, cyTop: trY + 7, radius: 34, color: cCyan.withAlpha(0.45 * a))
        canvas.ctx.saveGState()
        canvas.ctx.setFillColor(cWhite.withAlpha(a).cgColor)
        canvas.ctx.fillEllipse(in: canvas.rectTop(knobX - 16, trY + 7 - 16, 32, 32))
        canvas.ctx.restoreGState()

        // Tier labels
        for (i, label) in tiers.enumerated() {
            let lx = trX + trW * CGFloat(Double(i) / 3.0)
            let al: NSTextAlignment = i == 0 ? .left : (i == 3 ? .right : .center)
            let active = (i == tierIndex)
            canvas.drawText(label, x: lx, yTop: trY + 58, size: active ? 24 : 20, color: active ? cWhite : cMuted, fontName: "Menlo-Bold", align: al, alpha: a)
        }

        // Bottom info inside HUD
        canvas.fillRoundedRect(hudX + 36, hudY + 266, hudW - 72, 86, radius: 14, fill: RGBA(r: 0.10, g: 0.14, b: 0.22, a: 0.85 * a), stroke: RGBA(r: 1, g: 1, b: 1, a: 0.08 * a))
        canvas.drawText("1.5 秒无操作自动 Esc 收起弹窗", x: hudX + hudW * 0.5, yTop: hudY + 296, size: 22, color: cWhite, align: .center, alpha: a)
        canvas.drawText("切出 AI 窗口 → 瞬时还原 macOS 音量调节", x: hudX + hudW * 0.5, yTop: hudY + 328, size: 20, color: cGreen, fontName: "PingFangSC-Regular", align: .center, alpha: a)
    }

    // ACT 3: 9.68s - 14.52s (Side Keys & Auto-Restore)
    if t >= 9.48 && t < 14.80 {
        let a = smoothWindow(t, start: 9.48, end: 14.75, fade: 0.35)
        let tRel = t - 9.68
        let topActive = tRel < 2.4 ? 1.0 : 0.25
        let botActive = tRel >= 2.2 ? 1.0 : 0.25

        canvas.drawGlassPill("02 · 右侧双侧键 & 上下文感知", cx: 295, cyTop: 105, padX: 22, height: 42, fontSize: 20, accent: cCyan, alpha: a)
        canvas.drawText("按场景自动切换 · 切出即还原", x: 120, yTop: 185, size: 56, color: cWhite, align: .left, alpha: a)

        let px = dotPixels(state: "running", t: t)
        canvas.drawYogoKeyboard(
            cx: 580,
            cyTop: 585,
            width: 900,
            knobAngle: 0.4,
            topSideGlow: topActive,
            botSideGlow: botActive,
            pixels: px,
            accent: cCyan,
            alpha: a
        )

        // Card 1: Top side key
        let c1X: CGFloat = 1110, c1Y: CGFloat = 250, cW: CGFloat = 690, cH: CGFloat = 215
        canvas.fillRoundedRect(c1X, c1Y, cW, cH, radius: 22, fill: RGBA(r: 0.06, g: 0.09, b: 0.14, a: 0.92 * a), stroke: cCyan.withAlpha((0.35 + 0.55 * topActive) * a), lineWidth: 2)
        canvas.drawText("上侧键 · 一键语音输入 (⌃ + M)", x: c1X + 34, yTop: c1Y + 52, size: 30, color: cWhite, align: .left, alpha: a)
        canvas.drawText("切出 AI：保留 macOS 显示桌面原功能", x: c1X + 34, yTop: c1Y + 94, size: 22, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        // Animated voice waveform
        for i in 0..<18 {
            let bx = c1X + 36 + CGFloat(i) * 34
            let bh = CGFloat(14 + 36 * abs(sin(t * 9.0 + Double(i) * 0.55)))
            canvas.fillRoundedRect(bx, c1Y + 160 - bh * 0.5, 16, bh, radius: 8, fill: cCyan.withAlpha((0.45 + 0.55 * topActive) * a))
        }

        // Card 2: Bottom side key
        let c2Y: CGFloat = 500
        canvas.fillRoundedRect(c1X, c2Y, cW, cH, radius: 22, fill: RGBA(r: 0.06, g: 0.09, b: 0.14, a: 0.92 * a), stroke: cYellow.withAlpha((0.35 + 0.55 * botActive) * a), lineWidth: 2)
        canvas.drawText("下侧键 · 智能发送 / 运行中打断", x: c1X + 34, yTop: c2Y + 54, size: 30, color: cWhite, align: .left, alpha: a)
        canvas.drawText("空闲自动回车提交 · 运行中一键 Stop / ⌃ + C", x: c1X + 34, yTop: c2Y + 104, size: 23, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)
        canvas.drawText("切出 AI：物理快捷键直达 macOS 一键锁屏", x: c1X + 34, yTop: c2Y + 156, size: 24, color: cYellow, align: .left, alpha: a)

        canvas.drawGlassPill("不影响日常打字 · 零学习成本无缝切换", cx: 960, cyTop: 945, padX: 34, height: 50, fontSize: 22, accent: cCyan, alpha: a)
    }

    // ACT 4: 14.52s - 25.65s (THE DROP - 6x6 Dot-Matrix 5-State Showcase)
    if t >= 14.35 && t < 25.95 {
        let a = smoothWindow(t, start: 14.35, end: 25.90, fade: 0.30)
        struct StateInfo {
            let key: String; let start: Double; let badge: String; let title: String; let sub: String; let color: RGBA; let proto: String
        }
        let states: [StateInfo] = [
            StateInfo(key: "running", start: 14.52, badge: "状态 1 / 5 · RUNNING", title: "运行中 · Gemini 蓝光呼吸", sub: "会话启动 / 模型思考 / 工具执行自动点亮 ✦", color: cBlue, proto: "0x3C 实时显存帧 · 8 FPS 平滑呼吸"),
            StateInfo(key: "confirm", start: 17.42, badge: "状态 2 / 5 · CONFIRM", title: "等待确认 · 黄色大问号 ?", sub: "ask_question 或待审核 Artifact 立刻提醒", color: cYellow, proto: "0x3C 实时显存帧 · 零闪存损耗"),
            StateInfo(key: "error",   start: 19.84, badge: "状态 3 / 5 · ERROR",   title: "失败告警 · 红色巨大叉 ×", sub: "工具报错或异常中断，无需切窗一眼感知", color: cRed, proto: "0x3C 实时显存帧 · 高对比脉冲"),
            StateInfo(key: "success", start: 22.26, badge: "状态 4 / 5 · SUCCESS", title: "任务完成 · 绿色今日心情", sub: "Agent Stop Hook 自动切绿通知本轮完成", color: cGreen, proto: "0x15 预设模式 · 自动开启空闲倒计时"),
            StateInfo(key: "idle",    start: 24.19, badge: "状态 5 / 5 · AUTO IDLE", title: "空闲 3 分钟 · 回归自定义原图", sub: "长时间无新任务，自动无损还原你的点阵作品", color: cPurple, proto: "0x3D + mode=0x06 · 绝不覆盖板载自定义"),
        ]
        var cur = states[0]
        var curIdx = 0
        for (i, s) in states.enumerated() where t >= s.start {
            cur = s; curIdx = i
        }
        let localT = max(0.0, t - cur.start)
        let pop = easeOutCubic(min(1.0, localT / 0.25))

        // Top section badge
        canvas.drawGlassPill("03 · 6×6 点阵屏随 Antigravity 状态自动变灯", cx: 960, cyTop: 95, padX: 30, height: 46, fontSize: 22, accent: cur.color, alpha: a)

        // Left: Giant glowing 6x6 dot-matrix display
        let px = dotPixels(state: cur.key, t: t)
        canvas.drawDotMatrixEnclosure(
            cx: 540,
            cyTop: 550,
            size: 510 + 14 * beatPulse,
            pixels: px,
            alpha: a,
            frameAccent: cur.color
        )

        // Right: Details card
        let rx: CGFloat = 940
        canvas.drawGlassPill(cur.badge, cx: rx + 150, cyTop: 310, padX: 22, height: 42, fontSize: 20, accent: cur.color, alpha: a)
        canvas.drawText(cur.title, x: rx, yTop: 420 - 14 * (1 - pop), size: 60, color: cWhite, align: .left, alpha: a)
        canvas.drawText(cur.sub, x: rx, yTop: 506, size: 30, color: cMuted, fontName: "PingFangSC-Regular", align: .left, alpha: a)

        canvas.fillRoundedRect(rx, 585, 820, 96, radius: 18, fill: RGBA(r: 0.06, g: 0.085, b: 0.14, a: 0.90 * a), stroke: cur.color.withAlpha(0.50 * a), lineWidth: 1.8)
        canvas.drawText(cur.proto, x: rx + 32, yTop: 633, size: 25, color: cur.color, fontName: "Menlo-Bold", align: .left, alpha: a)

        // 5-state timeline bar at bottom
        let labels = ["运行中", "待确认", "报错", "完成", "空闲还原"]
        let colors = [cBlue, cYellow, cRed, cGreen, cPurple]
        for i in 0..<5 {
            let bx = rx + CGFloat(i) * 168
            let isCur = (i == curIdx)
            canvas.fillRoundedRect(
                bx, 745, 152, 54,
                radius: 14,
                fill: isCur ? colors[i].withAlpha(0.24 * a) : RGBA(r: 0.07, g: 0.09, b: 0.14, a: 0.7 * a),
                stroke: colors[i].withAlpha((isCur ? 0.95 : 0.28) * a),
                lineWidth: isCur ? 2.2 : 1.0
            )
            canvas.drawText(labels[i], x: bx + 76, yTop: 772, size: 22, color: isCur ? cWhite : cMuted, align: .center, alpha: a)
        }
    }

    // ACT 5: 25.65s - 30.0s (Architecture + GitHub Outro)
    if t >= 25.45 {
        let aIn = clamp01((t - 25.45) / 0.45)
        let aOut = t > 28.6 ? clamp01((30.0 - t) / 1.4) : 1.0
        let a = aIn * aOut

        let px = dotPixels(state: "running", t: t)
        canvas.drawDotMatrixEnclosure(cx: 960, cyTop: 265, size: 190 + 6 * beatPulse, pixels: px, alpha: a, frameAccent: cBlue)

        canvas.drawText("yogo75-ai-bridge", x: 960, yTop: 450, size: 80, color: cWhite, fontName: "Menlo-Bold", align: .center, alpha: a)
        canvas.drawText("让硬件灯效与旋钮真正融入 AI 编码工作流", x: 960, yTop: 534, size: 34, color: cCyan, fontName: "PingFangSC-Regular", align: .center, alpha: a)

        let pills = [
            ("纯原生 Swift · 零第三方依赖", cBlue),
            ("0xFF60 HID 协议完整文档", cCyan),
            ("MIT 开源 · 开箱一键安装", cGreen),
        ]
        for (i, item) in pills.enumerated() {
            let pxCenter: CGFloat = 390 + CGFloat(i) * 570
            canvas.drawGlassPill(item.0, cx: pxCenter, cyTop: 645, padX: 28, height: 50, fontSize: 21, accent: item.1, alpha: a)
        }

        canvas.drawGlassPill("github.com/zhouguangyu123/yogo75-ai-bridge", cx: 960, cyTop: 785, padX: 46, height: 64, fontSize: 28, accent: cBlue, textColor: cWhite, alpha: a)
        canvas.drawText("欢迎 Star ★ · Issue · PR 共建更多品牌外设", x: 960, yTop: 880, size: 24, color: cMuted, fontName: "PingFangSC-Regular", align: .center, alpha: a)
    }
}

// MARK: - Hero Banner PNG Generator (1600x900)

private func writeHeroBanner(to outputPath: String) throws {
    let bw = 1600, bh = 900
    let cs = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw * 4, space: cs, bitmapInfo: bitmapInfo) else {
        throw NSError(domain: "Banner", code: 1)
    }
    let canvas = Canvas(ctx: ctx, w: CGFloat(bw), h: CGFloat(bh))
    drawBackdrop(canvas: canvas, t: 0.9, accent: cBlue, pulseEnv: 0.55)

    // Left hero copy
    canvas.drawGlassPill("MIT OPEN SOURCE · macOS NATIVE", cx: 290, cyTop: 155, padX: 24, height: 42, fontSize: 18, accent: cBlue)
    canvas.drawText("YOGO 75 PRO × AI", x: 100, yTop: 265, size: 76, color: cWhite, align: .left)
    canvas.drawText("macOS AI 物理控制台 & 6×6 点阵状态灯", x: 100, yTop: 348, size: 34, color: cCyan, fontName: "PingFangSC-Regular", align: .left)

    let bullets = [
        ("✦ 旋钮盲调推理等级 (Low → Extra)", cBlue),
        ("✦ 侧键一键语音 / 智能发停 / 锁屏", cCyan),
        ("✦ 6×6 点阵屏随 Antigravity 自动变灯", cGreen),
    ]
    for (i, item) in bullets.enumerated() {
        let y = 445 + CGFloat(i) * 74
        canvas.fillRoundedRect(100, y - 24, 650, 56, radius: 14, fill: RGBA(r: 0.06, g: 0.09, b: 0.14, a: 0.85), stroke: item.1.withAlpha(0.45), lineWidth: 1.5)
        canvas.drawText(item.0, x: 126, yTop: y + 4, size: 24, color: cWhite, align: .left)
    }

    canvas.drawText("github.com/zhouguangyu123/yogo75-ai-bridge", x: 100, yTop: 745, size: 24, color: cMuted, fontName: "Menlo-Bold", align: .left)

    // Right hardware showcase: large 6x6 Gemini LED + YOGO 75 keyboard below
    let px = dotPixels(state: "running", t: 0.9)
    canvas.drawDotMatrixEnclosure(cx: 1210, cyTop: 280, size: 280, pixels: px, alpha: 1.0, frameAccent: cBlue)
    canvas.drawYogoKeyboard(cx: 1180, cyTop: 645, width: 690, knobAngle: 0.35, knobHighlight: 0.85, topSideGlow: 0.8, botSideGlow: 0.5, pixels: px, accent: cBlue, alpha: 1.0)

    guard let cgImg = ctx.makeImage() else { throw NSError(domain: "Banner", code: 2) }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    guard let pngData = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "Banner", code: 3) }
    try pngData.write(to: URL(fileURLWithPath: outputPath))
}

// MARK: - 48kHz Stereo Soundtrack Synthesizer (124 BPM, 30.0s)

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

private func synthAudioSamples(sampleRate: Double = 48000.0) -> ([Int16], [Int16]) {
    let totalSamples = Int(DURATION_SEC * sampleRate)
    var left = [Double](repeating: 0.0, count: totalSamples)
    var right = [Double](repeating: 0.0, count: totalSamples)

    // Helper to add mono/stereo events
    func addClick(atSec sec: Double, amp: Double, f0: Double, f1: Double, lenSec: Double, pan: Double = 0.0) {
        let start = Int(sec * sampleRate)
        let count = Int(lenSec * sampleRate)
        var ph = 0.0
        let gL = amp * cos((pan + 1.0) * .pi * 0.25)
        let gR = amp * sin((pan + 1.0) * .pi * 0.25)
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let u = Double(i) / sampleRate
            let freq = f1 + (f0 - f1) * exp(-u * 110.0)
            ph += 2.0 * .pi * freq / sampleRate
            let env = exp(-u * 65.0)
            let snap = (i < 96 ? hashNoise(idx) * exp(-Double(i) / 24.0) * 0.45 : 0.0)
            let sig = (sin(ph) * 0.75 + snap) * env
            left[idx] += sig * gL
            right[idx] += sig * gR
        }
    }

    func addChime(atSec sec: Double, freq: Double, amp: Double, lenSec: Double) {
        let start = Int(sec * sampleRate)
        let count = Int(lenSec * sampleRate)
        for i in 0..<count {
            let idx = start + i
            if idx < 0 || idx >= totalSamples { continue }
            let u = Double(i) / sampleRate
            let attack = min(1.0, u / 0.008)
            let env = attack * exp(-u * 4.5)
            let s1 = sin(2.0 * .pi * freq * u)
            let s2 = sin(2.0 * .pi * freq * 1.5 * u) * 0.35 * exp(-u * 8.0)
            let s3 = sin(2.0 * .pi * freq * 2.0 * u) * 0.22 * exp(-u * 10.0)
            let sig = (s1 + s2 + s3) * env * amp
            left[idx] += sig * 0.85
            right[idx] += sig * 1.0
        }
    }

    // Chords (Am9 -> Fmaj7 -> Cmaj7 -> G6), 4 beats per chord
    let chords: [[Double]] = [
        [57, 64, 67, 71, 72], // Am9
        [53, 60, 64, 69, 72], // Fmaj7
        [60, 64, 67, 71, 74], // Cmaj7
        [55, 62, 67, 71, 76], // G6
    ]
    let bassNotes: [Double] = [33, 29, 36, 31] // A1, F1, C2, G1

    // 1. Continuous Pad + Bass + Beat-Driven Drums & Drop Arpeggio
    var lpPadL = 0.0, lpPadR = 0.0, lpBass = 0.0
    for n in 0..<totalSamples {
        let t = Double(n) / sampleRate
        let beatPos = t / BEAT_SEC
        let beatIdx = Int(floor(beatPos))
        let beatFrac = beatPos - Double(beatIdx)
        let chordIdx = (beatIdx / 4) % 4
        let chord = chords[chordIdx]

        // Sidechain envelope when kick runs (beats 4..55)
        let kickActive = (beatIdx >= 4 && beatIdx <= 55)
        let sidechain = kickActive ? (0.34 + 0.66 * min(1.0, beatFrac * 2.2)) : 1.0

        // Warm Pad (two detuned sines/triangles per voice)
        var pL = 0.0, pR = 0.0
        for (vi, midi) in chord.enumerated() {
            let f = midiToFreq(midi)
            let detune = 1.0 + Double(vi - 2) * 0.0012
            let w1 = sin(2.0 * .pi * f * t)
            let w2 = sin(2.0 * .pi * (f * detune) * t + 0.7)
            let w3 = sin(2.0 * .pi * (f * 2.0) * t) * 0.16
            let pan = Double(vi - 2) * 0.18
            pL += (w1 + w2 * 0.8 + w3) * (0.5 - pan * 0.25)
            pR += (w2 + w1 * 0.8 + w3) * (0.5 + pan * 0.25)
        }
        let cutoff = (t >= 14.52 && t < 25.65) ? 0.14 : 0.065
        lpPadL += cutoff * (pL * 0.065 - lpPadL)
        lpPadR += cutoff * (pR * 0.065 - lpPadR)

        // Sub / Synth Bass (enters beat 4)
        var bassSig = 0.0
        if beatIdx >= 4 && beatIdx <= 57 {
            let bf = midiToFreq(bassNotes[chordIdx])
            let rawBass = sin(2.0 * .pi * bf * t) * 0.75 + sin(4.0 * .pi * bf * t) * 0.28 + sin(6.0 * .pi * bf * t) * 0.10
            lpBass += 0.12 * (rawBass - lpBass)
            let bassDuck = kickActive ? (0.28 + 0.72 * min(1.0, beatFrac * 2.8)) : 1.0
            bassSig = lpBass * 0.24 * bassDuck
        }

        // Kick drum on beats 4..55
        var drumL = 0.0, drumR = 0.0
        if kickActive {
            let u = beatFrac * BEAT_SEC
            if u < 0.22 {
                let kf = 44.0 + 96.0 * exp(-u * 38.0)
                let kPhase = 2.0 * .pi * (44.0 * u + (96.0 / 38.0) * (1.0 - exp(-u * 38.0)))
                let kEnv = exp(-u * 14.5)
                let kClick = (u < 0.004) ? (1.0 - u / 0.004) * 0.35 : 0.0
                let kick = (sin(kPhase) + kClick) * kEnv * 0.50
                drumL += kick; drumR += kick
            }
        }

        // Snare on backbeats (beats 9, 11, 13 ... 55)
        if beatIdx >= 8 && beatIdx <= 55 && (beatIdx % 2 == 1) {
            let u = beatFrac * BEAT_SEC
            if u < 0.18 {
                let sn = (hashNoise(n) * exp(-u * 24.0) * 0.55 + sin(2.0 * .pi * 185.0 * u) * exp(-u * 32.0) * 0.45) * 0.30
                drumL += sn * 0.96; drumR += sn * 1.04
            }
        }

        // Crisp Hi-hat on 8th / 16th subdivisions
        if beatIdx >= 8 && beatIdx <= 55 {
            let subdiv = (t >= 14.52 && t < 25.65) ? 4.0 : 2.0
            let subPos = beatFrac * subdiv
            let subFrac = subPos - floor(subPos)
            let u = subFrac * (BEAT_SEC / subdiv)
            if u < 0.045 {
                let hp = hashNoise(n) - 0.85 * hashNoise(n - 1)
                let accentH = (Int(floor(subPos)) % 2 == 1) ? 0.14 : 0.07
                let hat = hp * exp(-u * 95.0) * accentH
                drumL += hat * 0.9; drumR += hat * 1.1
            }
        }

        // Lead Arpeggio during Act 4 Drop (beats 30..53)
        var arpL = 0.0, arpR = 0.0
        if beatIdx >= 30 && beatIdx < 53 {
            let stepPos = beatPos * 2.0 // 8th-note arp
            let stepIdx = Int(floor(stepPos))
            let u = (stepPos - floor(stepPos)) * (BEAT_SEC * 0.5)
            let noteMidi = chord[stepIdx % chord.count] + ((stepIdx / chord.count) % 2 == 1 ? 12.0 : 0.0)
            let af = midiToFreq(noteMidi)
            let aEnv = min(1.0, u / 0.005) * exp(-u * 10.5)
            let fm = sin(2.0 * .pi * af * 2.0 * u) * 0.8 * exp(-u * 18.0)
            let aSig = sin(2.0 * .pi * af * u + fm) * aEnv * 0.16
            let pan = (stepIdx % 2 == 0) ? 0.82 : 1.0
            arpL = aSig * pan
            arpR = aSig * (1.82 - pan)
        }

        left[n]  += lpPadL * sidechain + bassSig + drumL + arpL
        right[n] += lpPadR * sidechain + bassSig + drumR + arpR
    }

    // 2. Synced Tactile Knob Clicks (Beats 11, 13, 15, 17 + press at 18)
    for b in [11, 13, 15, 17] {
        addClick(atSec: Double(b) * BEAT_SEC, amp: 0.42, f0: 2400, f1: 720, lenSec: 0.032, pan: 0.2)
    }
    addClick(atSec: 18.0 * BEAT_SEC, amp: 0.48, f0: 1500, f1: 420, lenSec: 0.045, pan: 0.0)

    // 3. LED State Transition Chimes (Beats 30, 36, 41, 46, 50)
    let chimes: [(Double, Double)] = [
        (14.52, midiToFreq(76)), // E5 Blue drop
        (17.42, midiToFreq(79)), // G5 Yellow confirm
        (19.84, midiToFreq(69)), // A4 Red error
        (22.26, midiToFreq(83)), // B5 Green success
        (24.19, midiToFreq(84)), // C6 Idle custom
    ]
    for (sec, f) in chimes {
        addChime(atSec: sec, freq: f, amp: 0.22, lenSec: 0.55)
    }

    // 4. Master limiter + Fade In/Out -> Int16
    var pcmL = [Int16](repeating: 0, count: totalSamples)
    var pcmR = [Int16](repeating: 0, count: totalSamples)
    for n in 0..<totalSamples {
        let t = Double(n) / sampleRate
        let fadeIn = min(1.0, t / 0.25)
        let fadeOut = (t > 28.0) ? max(0.0, (30.0 - t) / 2.0) : 1.0
        let gain = fadeIn * fadeOut
        let sL = tanh(left[n] * 0.92) * gain
        let sR = tanh(right[n] * 0.92) * gain
        pcmL[n] = Int16(max(-32767.0, min(32767.0, sL * 32000.0)))
        pcmR[n] = Int16(max(-32767.0, min(32767.0, sR * 32000.0)))
    }
    return (pcmL, pcmR)
}

// MARK: - AVAssetWriter Video + Audio Muxing

private func writePromoMP4(to outputPath: String) throws {
    setbuf(stdout, nil)
    print("Synthesizing 48kHz stereo audio...")
    let (pcmL, pcmR) = synthAudioSamples(sampleRate: 48000.0)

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

    guard writer.startWriting() else {
        throw writer.error ?? NSError(domain: "Writer", code: 3)
    }
    writer.startSession(atSourceTime: .zero)

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let pool = adaptor.pixelBufferPool else { throw NSError(domain: "Writer", code: 4) }

    // Ensure dot-grid cache is warmed up before multithreaded use
    _ = dotGridImage(w: W, h: H)

    var asbd = AudioStreamBasicDescription(
        mSampleRate: 48000.0,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4,
        mFramesPerPacket: 1,
        mBytesPerFrame: 4,
        mChannelsPerFrame: 2,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    var formatDescOpt: CMAudioFormatDescription?
    let fmtStatus = CMAudioFormatDescriptionCreate(
        allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
        magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDescOpt
    )
    guard fmtStatus == noErr, let audioFormatDesc = formatDescOpt else {
        throw NSError(domain: "AudioFmt", code: Int(fmtStatus))
    }

    print("Rendering \(TOTAL_FRAMES) frames (1920x1080 @ 60fps) with interleaved AAC...")
    let group = DispatchGroup()
    let videoQueue = DispatchQueue(label: "promo.video.writer")
    let audioQueue = DispatchQueue(label: "promo.audio.writer")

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
                let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOpt)
                if status != kCVReturnSuccess || pbOpt == nil {
                    writeErr = NSError(domain: "PixelBuffer", code: Int(status))
                    videoDone = true
                    videoInput.markAsFinished()
                    group.leave()
                    return
                }
                let pb = pbOpt!
                CVPixelBufferLockBaseAddress(pb, [])
                if let base = CVPixelBufferGetBaseAddress(pb) {
                    let bpr = CVPixelBufferGetBytesPerRow(pb)
                    if let ctx = CGContext(data: base, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: colorSpace, bitmapInfo: bitmapInfo) {
                        let t = Double(frameIdx) / Double(FPS)
                        renderPromoFrame(ctx: ctx, t: t)
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                let pts = CMTime(value: CMTimeValue(frameIdx), timescale: FPS)
                if !adaptor.append(pb, withPresentationTime: pts) {
                    writeErr = writer.error ?? NSError(domain: "AppendVideo", code: frameIdx)
                    videoDone = true
                    videoInput.markAsFinished()
                    group.leave()
                    return
                }
                if frameIdx % 300 == 0 {
                    print("  video progress: \(frameIdx)/\(TOTAL_FRAMES)")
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
                audioDone = true
                audioInput.markAsFinished()
                group.leave()
                return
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
                audioDone = true
                audioInput.markAsFinished()
                group.leave()
                return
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
                audioDone = true
                audioInput.markAsFinished()
                group.leave()
                return
            }
            if !audioInput.append(sb) {
                writeErr = writer.error ?? NSError(domain: "AppendAudio", code: offset)
                audioDone = true
                audioInput.markAsFinished()
                group.leave()
                return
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

// MARK: - Keyframe QA Export

private func exportQAFrames(mp4Path: String, outDir: String) throws {
    try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: URL(fileURLWithPath: mp4Path))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero

    let picks: [(String, Double)] = [
        ("f1_hook.png", 2.2),
        ("f2_knob.png", 7.5),
        ("f3_keys.png", 12.4),
        ("f4_matrix.png", 16.2),
        ("f5_outro.png", 27.6),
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
let positionalArgs = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
let bannerOnly = CommandLine.arguments.contains("--banner-only")
let repoRoot = positionalArgs.first ?? cwd
let bannerOut = (repoRoot as NSString).appendingPathComponent("docs/hero-banner.png")
let promoOut = (repoRoot as NSString).appendingPathComponent("promo/yogo75-ai-bridge-promo.mp4")
let framesDir = (repoRoot as NSString).appendingPathComponent("promo/frames")

do {
    try writeHeroBanner(to: bannerOut)
    print("Wrote hero banner: \(bannerOut)")
    if !bannerOnly {
        try writePromoMP4(to: promoOut)
        try exportQAFrames(mp4Path: promoOut, outDir: framesDir)
    }
} catch {
    fputs("ERR: \(error)\n", stderr)
    exit(1)
}
