import SwiftUI

struct LightingView: View {
    @EnvironmentObject private var hub: HubStore
    @ViewState private var state: String
    @ViewState private var launchKind: String?

    @ViewState private var launchColorMode: String?
    @ViewState private var category = "all"
    @ViewState private var advanced = false
    @ViewState private var paused = false
    @ViewState private var rerollSeed = 0
    @ViewState private var candidateID: String?
    @ViewState private var rotationStart = 0

    init(lightingState: String? = nil, lightingKind: String? = nil, colorMode: String? = nil) {
        _launchColorMode = ViewState(initialValue: colorMode)
        _state = ViewState(initialValue: lightingState ?? "thinking")
        _launchKind = ViewState(initialValue: lightingKind)
    }

    private var style: Binding<StateLedStyle> {
        Binding(get: {
            hub.ledConfig.states[state] ?? .defaultStyle(for: state)
        }, set: { rawValue in
            var value = rawValue
            // Foolproof: auto-seed a bright template if user enters Custom with an all-black canvas.
            if value.kind == "custom" && value.isBlankCustom && (hub.ledConfig.states[state]?.kind != "custom") {
                value.customFrames = [StaticPattern.gemini.templateFrame]
            }
            if !value.isPresetOff && value.brightness < 10 {
                value.brightness = 10
            }
            hub.ledConfig.states[state] = value
            sync(value)
        })
    }
    private func applyLaunchEdits() {
        guard hub.ledReady, launchKind != nil || launchColorMode != nil else { return }
        var value = style.wrappedValue
        if let launchKind { value.kind = launchKind }
        if let launchColorMode { value.colorMode = launchColorMode }
        launchKind = nil
        launchColorMode = nil
        style.wrappedValue = value
    }
    private func sync(_ value: StateLedStyle) {
        if value.kind == "random" && hub.liveSync { rotationStart += 1 }
        hub.scheduleLiveSync(value, candidateID: candidateID)
    }
    private func color(_ key: WritableKeyPath<StateLedStyle, String>) -> Binding<Color> {
        Binding(get: { Color(hex: style.wrappedValue[keyPath: key]) },
                set: { style.wrappedValue[keyPath: key] = $0.hex })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                segments(hub.L("状态", "State"), stateChoices, $state)
                    .onChange(of: state) { selected in
                        revealSelection()
                        sync(hub.ledConfig.states[selected] ?? .defaultStyle(for: selected))
                    }
                Spacer(minLength: 0)
                Menu {
                    Button(hub.L("放弃未保存修改", "Discard unsaved edits")) {
                        hub.discardLedChanges()
                        sync(style.wrappedValue)
                    }.disabled(!hub.hasUnsavedLedChanges)
                    Divider()
                    Button(hub.resetStateLabel) {
                        style.wrappedValue.resetToDefault(for: state)
                        category = "all"
                        hub.notify("当前状态已重置，请点「保存并生效」", "Current state reset. Click Save & apply.")
                    }
                    Button(hub.resetAllLabel) {
                        hub.ledConfig.resetAllToDefaults()
                        sync(style.wrappedValue)
                        category = "all"
                        hub.notify("六个状态与全局播放已重置，请点「保存并生效」", "All six states reset. Click Save & apply.")
                    }
                } label: {
                    Label(hub.resetLabel, systemImage: "arrow.counterclockwise")
                }.fixedSize()
            }
            foolproofBanner
            MatrixPreview(style: style.wrappedValue, rerollSeed: rerollSeed, paused: paused,
                          rotationStart: rotationStart, onCandidateChange: { id in
                candidateID = id
                hub.updateLiveCandidate(id, for: style.wrappedValue)
            }) { resolved in
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 12) {
                        stage(resolved)
                        parameters
                        actions(resolved)
                    }.frame(width: 278)
                    VStack(alignment: .leading, spacing: 14) {
                        segments(hub.L("类型", "Mode"), kindChoices, style.kind)
                        stepHeader(1, hub.L("选择图案", "Pick a pattern"), detail: patternStepDetail(resolved))
                        browser
                        if resolved.usesPalette {
                            stepHeader(2, hub.L("选择配色", "Pick a palette"),
                                       detail: hub.L("下方以当前图案实时预览 4 套配色", "Each tile previews the selected pattern"))
                            paletteCard(resolved)
                        } else if resolved.usesPresetPrimaryColor {
                            presetColorCard
                        }
                        if resolved.kind != "preset" {
                            stepHeader(resolved.usesPalette ? 3 : 2, hub.L("动效与方向", "Motion & direction"), detail: nil)
                            motionCard(resolved)
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }.id(state)
            DisclosureGroup(hub.advancedLabel, isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 14) {
                    slider(hub.L("基础周期", "Base period"), String(format: "%.1fs", style.wrappedValue.periodSec),
                           style.periodSec, range: 0.5...12, step: 0.1)
                        .frame(width: 246).disabled(!style.wrappedValue.isAnimated)
                    HStack(spacing: 18) {
                        number(hub.L("帧率 (1–20 FPS)", "Frame rate (1–20 FPS)"), $hub.ledConfig.fps)
                        number(hub.L("完成后待机 (秒)", "Success idle (s)"), $hub.ledConfig.successIdleSec)
                        number(hub.L("提醒后待机 (秒)", "Alert idle (s)"), $hub.ledConfig.alertIdleSec)
                        number(hub.L("运行上限 (秒)", "Running limit (s)"), $hub.ledConfig.runningMaxSec)
                    }
                }.padding(.top, 10)
            }.padding(12).studioCard()
            if !hub.ledReady {
                Text(hub.L("等待读取灯效配置…", "Waiting for lighting configuration…")).foregroundStyle(.secondary)
            }
        }
        .disabled(!hub.ledReady)
        .onAppear(perform: applyLaunchEdits)
        .onChange(of: hub.ledReady) { _ in applyLaunchEdits() }
        .onDisappear { hub.cancelLiveSync() }
    }

    @ViewBuilder private var foolproofBanner: some View {
        let current = style.wrappedValue
        if current.isBlankCustom {
            guardBanner(
                icon: "exclamationmark.triangle.fill", color: .orange,
                text: hub.L("当前像素画全黑，下发到键盘会显示黑屏", "Canvas is all black; the keyboard display will look blank."),
                actionTitle: hub.L("填入默认图案", "Load default"),
                action: { style.wrappedValue.customFrames = [StaticPattern.gemini.templateFrame] }
            )
        } else if current.isPresetOff {
            guardBanner(
                icon: "moon.zzz.fill", color: .orange,
                text: hub.L("当前已选「熄屏」，此状态下键盘点阵屏将关闭", "Display Off is selected; the pixel screen will turn off in this state."),
                actionTitle: hub.L("恢复板载原图", "Restore original"),
                action: { style.presetMode.wrappedValue = 6; style.brightness.wrappedValue = max(style.brightness.wrappedValue, 90) }
            )
        } else if state == "idle" && current.kind != "preset" {
            guardBanner(
                icon: "battery.100.bolt", color: .orange,
                text: hub.L("空闲使用主机灯效会占用 0x3C 通道，Fn+右Shift 将无法查看电量", "Host lighting on Idle holds 0x3C sync and blocks Fn+Right Shift battery check."),
                actionTitle: hub.L("切回板载原图 (0x06)", "Use onboard (0x06)"),
                action: { style.wrappedValue.resetToDefault(for: "idle") }
            )
        }
    }

    private func guardBanner(icon: String, color: Color, text: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).font(.callout).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            Button(actionTitle, action: action).buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.45), lineWidth: 1))
    }

    private func segments(_ label: String, _ choices: [Choice], _ binding: Binding<String>) -> some View {
        Picker(label, selection: binding) {
            ForEach(choices) { Text(hub.L($0.zh, $0.en)).tag($0.id) }
        }.labelsHidden().pickerStyle(.segmented)
    }

    private func revealSelection() {
        if category != "all", let pattern = StaticPattern(rawValue: style.wrappedValue.staticPattern) {
            category = pattern.category
        }
    }

    private func name(_ id: String, in choices: [Choice]) -> String {
        choices.first { $0.id == id }.map { hub.L($0.zh, $0.en) } ?? id
    }

    private func stage(_ resolved: StateLedStyle) -> some View {
        let title: String
        switch resolved.kind {
        case "static": title = name(resolved.staticPattern, in: staticPatternChoices)
        case "preset": title = name(String(resolved.presetMode), in: presets)
        case "custom": title = hub.L("自定义像素画", "Custom artwork")
        default: title = name(resolved.effect, in: effectChoices)
        }
        let glow = resolved.ambientColor
        return VStack(spacing: 10) {
            LiveMatrix(style: resolved, paused: paused)
                .frame(width: 184, height: 184).padding(.vertical, 10)
            Text(title).font(.system(size: 19, weight: .semibold))
            HStack(spacing: 6) {
                if resolved.kind == "preset" {
                    tag(hub.L("板载预设示意", "Firmware preview"), icon: "cpu")
                } else {
                    tag(resolved.kind == "custom" ? hub.L("画笔配色", "Brush colors") : name(resolved.colorMode, in: colorModeChoices), icon: "paintpalette")
                    tag(name(resolved.motionStyle, in: motionStyleChoices), icon: "waveform")
                }
            }
            Divider().padding(.top, 2)
            HStack(spacing: 8) {
                Button { paused.toggle() } label: {
                    Label(paused ? hub.L("播放", "Play") : hub.L("暂停", "Pause"),
                          systemImage: paused ? "play.fill" : "pause.fill")
                }.disabled(!resolved.isAnimated && style.wrappedValue.kind != "random")
                Button {
                    style.rotation.wrappedValue = (style.rotation.wrappedValue + 90) % 360
                } label: {
                    Label("\(resolved.rotation)°", systemImage: "rotate.right")
                }.fixedSize().disabled(resolved.kind == "preset")
                    .accessibilityLabel(hub.L("旋转", "Rotate") + " \(resolved.rotation)°").help(hub.L("旋转 90°", "Rotate 90°"))
                Spacer(minLength: 0)
                Toggle(isOn: Binding(get: { hub.liveSync }, set: { enabled in
                    hub.liveSync = enabled
                    if enabled { sync(style.wrappedValue) } else { hub.cancelLiveSync() }
                })) {
                    HStack(spacing: 5) {
                        Circle().fill(hub.liveSync ? accent : .gray).frame(width: 6, height: 6)
                            .shadow(color: accent.opacity(hub.liveSyncing ? 1 : 0), radius: 3)
                        Text(hub.L("实时控灯", "Live sync"))
                    }
                }.toggleStyle(.button).clipShape(Capsule())
            }.controlSize(.small).lineLimit(1)
        }
        .padding(14).frame(maxWidth: .infinity)
        .background(RadialGradient(colors: [glow.opacity(0.24), panelColor],
                                   center: UnitPoint(x: 0.5, y: 0.32), startRadius: 24, endRadius: 180),
                    in: RoundedRectangle(cornerRadius: 14))
        .studioCard()
    }

    private func tag(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.06), in: Capsule())
    }

    private var parameters: some View {
        let current = style.wrappedValue
        let brightness = Binding(get: { Double(max(current.isPresetOff ? 0 : 10, style.wrappedValue.brightness)) },
                                 set: { style.wrappedValue.brightness = Int($0.rounded()) })
        return VStack(spacing: 8) {
            slider(hub.L("亮度", "Brightness"),
                   current.isPresetOff ? hub.L("已熄屏", "Off") : "\(max(10, current.brightness))%",
                   brightness, range: 10...100, step: 1)
                .disabled(current.isPresetOff)
            if current.kind == "preset" {
                Stepper(hub.L("板载速度", "Onboard speed") + "   \(current.speed) / 5", value: style.speed, in: 1...5)
                    .disabled(current.isPresetOff || current.presetMode == 6)
            } else {
                slider(hub.L("速度", "Speed"),
                       current.isAnimated ? hub.speedLabel(current) : hub.L("静态常亮", "Steady"),
                       style.speedScale, range: 0.25...3, step: 0.05)
                    .disabled(!current.isAnimated)
            }
        }.controlSize(.small).padding(.horizontal, 16).padding(.vertical, 12).studioCard()
    }

    private func actions(_ resolved: StateLedStyle) -> some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Button {
                    let id = resolved.kind == "static" ? resolved.staticPattern : resolved.effect
                    rotationStart += 1
                    hub.previewStyle(style.wrappedValue, candidateID: id)
                } label: {
                    actionLabel(hub.L("实机试灯", "Test"), "keyboard")
                }.disabled(hub.previewing)
                Button { hub.saveLedConfig() } label: {
                    HStack(spacing: 4) {
                        if hub.hasUnsavedLedChanges {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                        }
                        actionLabel(hub.L("保存并生效", "Save & apply"), "checkmark")
                    }
                }.buttonStyle(.borderedProminent).disabled(hub.ledSaving)
            }
            GridRow {
                Button {
                    style.wrappedValue.roll()
                    revealSelection()
                    rerollSeed += 1
                } label: { actionLabel(hub.L("随机选一个", "Roll"), "die.face.5") }
                Button {
                    hub.ledConfig.shuffleLighting()
                    revealSelection()
                    sync(style.wrappedValue)
                    hub.notify("已随机 5 个 AI 状态（保留空闲板载），保存后生效", "Shuffled 5 AI states (Idle kept). Save to apply.")
                } label: { actionLabel(hub.L("全状态随机", "Shuffle AI"), "shuffle") }
            }
        }.padding(12).studioCard()
    }

    private func actionLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 12, weight: .medium))
            .frame(maxWidth: .infinity).padding(.vertical, 2)
    }

    // MARK: Step-based tuning (pattern → palette → motion)

    private static let dualPresets: [(zh: String, en: String, a: String, b: String)] = [
        ("赛博", "Cyber", "#00F5FF", "#FF1CF7"), ("落日", "Sunset", "#FF7A18", "#FFD200"),
        ("极光", "Aurora", "#00E5A0", "#7B61FF"), ("樱花", "Sakura", "#FF8FB1", "#FFF1F6"),
        ("深海", "Ocean", "#0066FF", "#00E5FF"), ("熔岩", "Lava", "#FF2D2D", "#FF9F1C")
    ]

    private func stepHeader(_ index: Int, _ title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(index)").font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.black).frame(width: 18, height: 18).background(accent, in: Circle())
            Text(title).font(.system(size: 13, weight: .semibold))
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 0)
        }.padding(.top, 2)
    }

    private func patternStepDetail(_ resolved: StateLedStyle) -> String? {
        switch style.wrappedValue.kind {
        case "custom": return hub.L("自由绘制 1–4 帧像素画（使用画笔颜色）", "Draw 1–4 frames with brush colors")
        case "preset": return hub.L("由键盘固件渲染，Fn 组合键可直接调节", "Rendered by firmware; Fn keys still work")
        case "random": return hub.L("从随机池轮换图案", "Rotates through a random pool")
        default: return hub.L("点选即实时预览", "Click to preview instantly")
        }
    }

    private func paletteCard(_ resolved: StateLedStyle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ForEach(colorModeChoices) { mode in paletteTile(mode, resolved) }
                Button(action: randomizePalette) {
                    VStack(spacing: 7) {
                        Image(systemName: "die.face.5.fill").font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(accent).frame(width: 56, height: 56)
                        Text(hub.L("随机配色", "Surprise")).font(.system(size: 12, weight: .medium))
                        Text(hub.L("换一套", "Roll")).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(hub.L("随机切换一套配色", "Randomize the palette"))
            }
            if resolved.colorMode == "custom" {
                Divider().opacity(0.6)
                HStack(spacing: 12) {
                    colorWell(hub.L("主色", "Primary"), key: \.primaryHex)
                    Button {
                        var next = style.wrappedValue
                        swap(&next.primaryHex, &next.secondaryHex)
                        style.wrappedValue = next
                    } label: { Image(systemName: "arrow.left.arrow.right") }
                        .buttonStyle(.borderless).help(hub.L("互换主辅色", "Swap colors"))
                    colorWell(hub.L("辅色", "Secondary"), key: \.secondaryHex)
                    Spacer(minLength: 8)
                    ForEach(Self.dualPresets.indices, id: \.self) { i in
                        let item = Self.dualPresets[i]
                        let active = resolved.primaryHex.uppercased() == item.a && resolved.secondaryHex.uppercased() == item.b
                        Button {
                            var next = style.wrappedValue
                            next.primaryHex = item.a
                            next.secondaryHex = item.b
                            style.wrappedValue = next
                        } label: {
                            Circle().fill(LinearGradient(colors: [Color(hex: item.a), Color(hex: item.b)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().stroke(active ? Color.white : Color.white.opacity(0.15), lineWidth: active ? 2 : 1))
                        }.buttonStyle(.plain).help(hub.L(item.zh, item.en)).accessibilityLabel(hub.L(item.zh, item.en))
                    }
                }.controlSize(.small)
            }
        }.padding(14).studioCard()
    }

    private func paletteTile(_ mode: Choice, _ resolved: StateLedStyle) -> some View {
        var sample = resolved
        sample.colorMode = mode.id
        sample.brightness = 100
        let selected = resolved.colorMode == mode.id
        return Button {
            style.colorMode.wrappedValue = mode.id
        } label: {
            VStack(spacing: 7) {
                AnimatedMatrixFace(style: sample, paused: paused)
                    .frame(width: 56, height: 56)
                Text(hub.L(mode.zh, mode.en)).font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? accent : .primary)
                PaletteStrip(style: sample, paused: paused).frame(width: 52)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .studioCard(selected: selected)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(hub.L(mode.zh, mode.en))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func randomizePalette() {
        var next = style.wrappedValue
        let pick = colorModeChoices.map(\.id).filter { $0 != next.colorMode }.randomElement() ?? "signature"
        next.colorMode = pick
        if pick == "custom" {
            let hue = Double.random(in: 0..<1)
            let offset = Double.random(in: 0.28...0.5)
            next.primaryHex = Color(hue: hue, saturation: 0.85, brightness: 1).hex
            next.secondaryHex = Color(hue: (hue + offset).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 1).hex
        }
        style.wrappedValue = next
    }

    private var presetColorCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "paintpalette").foregroundStyle(accent)
            Text(hub.L("板载主色", "Onboard color")).font(.system(size: 13, weight: .semibold))
            Text(hub.L("固件动画将使用此颜色", "Firmware animation uses this color")).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            colorWell(hub.L("主色", "Primary"), key: \.primaryHex)
        }.controlSize(.small).padding(14).studioCard()
    }

    private func motionCard(_ resolved: StateLedStyle) -> some View {
        let dirActive = resolved.isAnimated || style.wrappedValue.kind == "random"
        return HStack(spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(accent)
            Text(hub.L("动效", "Motion"))
            Picker(hub.L("动效", "Motion"), selection: style.motionStyle) {
                ForEach(motionStyleChoices) { Text(hub.L($0.zh, $0.en)).tag($0.id) }
            }.pickerStyle(.menu).labelsHidden().fixedSize()
            Spacer(minLength: 8)
            Text(hub.L("方向", "Direction")).foregroundStyle(dirActive ? .primary : .secondary)
            segments(hub.L("方向", "Direction"), directionChoices, style.direction).fixedSize().disabled(!dirActive)
        }.font(.callout).controlSize(.small).padding(.horizontal, 14).padding(.vertical, 10).studioCard()
    }

    private func colorWell(_ title: String, key: WritableKeyPath<StateLedStyle, String>) -> some View {
        ColorPicker(title, selection: color(key), supportsOpacity: false).fixedSize()
    }

    @ViewBuilder private var browser: some View {
        switch style.wrappedValue.kind {
        case "static":
            segments(hub.L("图案分类", "Category"), staticCategoryChoices, $category)
            let choices = staticPatternChoices.filter { category == "all" || StaticPattern(rawValue: $0.id)?.category == category }
            ScrollView(.vertical) {
                catalog(choices, key: \.staticPattern).padding(1)
            }.frame(height: 262).id(category)
        case "custom":
            PixelEditorView(frames: Binding(get: { style.wrappedValue.editableFrames },
                                            set: { style.wrappedValue.customFrames = $0 }),
                            period: style.wrappedValue.effectivePeriod)
                .id("\(state)/\(rerollSeed)").padding(16).studioCard()
        case "random": randomControls.padding(16).studioCard()
        case "preset":
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach(presets) { preset in
                    let mode = Int(preset.id)!
                    let pixels = presetThumbnail(mode)
                    Button { style.presetMode.wrappedValue = mode } label: {
                        HStack(spacing: 12) {
                            MatrixFace(pixels: pixels).frame(width: 44, height: 44)
                            Text(hub.L(preset.zh, preset.en)).font(.headline)
                            Spacer(minLength: 0)
                        }.padding(14).studioCard(selected: style.wrappedValue.presetMode == mode)
                    }.buttonStyle(.plain).accessibilityAddTraits(style.wrappedValue.presetMode == mode ? .isSelected : [])
                }
            }
        default: catalog(effectChoices, key: \.effect)
        }
    }

    private func presetThumbnail(_ mode: Int) -> [RGB] {
        var sample = style.wrappedValue
        sample.presetMode = mode
        sample.brightness = 100
        return presetPixels(sample, time: 0)
    }

    private var randomControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(hub.L("随机池与轮换设置", "Random pool & rotation")).font(.headline)
                Spacer()
                Button { rerollSeed += 1; sync(style.wrappedValue) } label: {
                    Label(hub.L("换一个预览", "Reroll preview"), systemImage: "arrow.triangle.2.circlepath")
                }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(randomPoolChoices) { pool in
                    let selected = style.wrappedValue.randomPool == pool.id
                    Button { style.wrappedValue.randomPool = pool.id } label: {
                        HStack {
                            Text(hub.L(pool.zh, pool.en)).fontWeight(.medium)
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? accent : Color.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(selected ? accent.opacity(0.1) : .black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(selected ? accent : .white.opacity(0.08), lineWidth: selected ? 2 : 1))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            let seconds = style.wrappedValue.randomSwitchSec
            let interval = Binding(get: { Double(style.wrappedValue.randomSwitchSec) },
                                   set: { style.wrappedValue.randomSwitchSec = Int($0.rounded()) })
            slider(hub.L("轮换间隔", "Rotation interval"),
                   seconds == 0 ? hub.L("0 秒 = 仅触发时随机一次", "Once on trigger")
                       : hub.L("每 \(seconds) 秒自动切换", "Rotate every \(seconds)s"),
                   interval, range: 0...60, step: 1)
        }
    }

    private func slider(_ label: String, _ value: String, _ binding: Binding<Double>,
                        range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(value).monospacedDigit()
            }.font(.caption)
            Slider(value: Binding(get: { clamp(binding.wrappedValue, to: range) }, set: { value in
                let steps = ((value - range.lowerBound) / step).rounded()
                binding.wrappedValue = clamp(range.lowerBound + steps * step, to: range)
            }), in: range).accessibilityLabel(label).accessibilityValue(value)
        }
    }

    private func catalog(_ choices: [Choice], key: WritableKeyPath<StateLedStyle, String>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 5), spacing: 8) {
            ForEach(choices) { choice in
                let selected = style.wrappedValue[keyPath: key] == choice.id
                let label = hub.L(choice.zh, choice.en)
                Button {
                    var next = style.wrappedValue
                    next[keyPath: key] = choice.id
                    style.wrappedValue = next
                } label: {
                    VStack(spacing: 6) {
                        MatrixFace(pixels: thumbnail(choice.id, key: key))
                            .frame(width: 40, height: 40)
                        Text(verbatim: label).font(.system(size: 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.85).padding(.horizontal, 4)
                    }
                    .frame(maxWidth: .infinity).frame(height: 80)
                    .studioCard(selected: selected)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
    private func thumbnail(_ id: String, key: WritableKeyPath<StateLedStyle, String>) -> [RGB] {
        var sample = style.wrappedValue
        sample[keyPath: key] = id
        sample.brightness = 100
        sample.motionStyle = "normal"
        // Show pulses at their crest and the two orbiting planets on LED centers.
        let phase = id == LEDEffect.orbitDots.rawValue ? 0.125 : 0.0
        return FrameRenderer(sample).frame(at: sample.effectivePeriod * phase)
    }
    private func number(_ title: String, _ value: Binding<Int>) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, value: value, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
        }
    }
}

private extension View {
    func studioCard(selected: Bool = false) -> some View {
        background(selected ? accent.opacity(0.12) : panelColor, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? accent : .white.opacity(0.08), lineWidth: selected ? 1.5 : 1))
    }
}
