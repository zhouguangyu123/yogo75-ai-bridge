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

    init(lightingState: String? = nil, lightingKind: String? = nil, colorMode: String? = nil) {
        _launchColorMode = ViewState(initialValue: colorMode)
        _state = ViewState(initialValue: lightingState ?? "thinking")
        _launchKind = ViewState(initialValue: lightingKind)
    }

    private var style: Binding<StateLedStyle> {
        Binding(get: {
            var value = hub.ledConfig.states[state] ?? .defaultStyle(for: state)
            if let launchKind { value.kind = launchKind }
            if let launchColorMode { value.colorMode = launchColorMode }
            return value
        }, set: { value in
            launchKind = nil
            launchColorMode = nil
            hub.ledConfig.states[state] = value
            hub.scheduleLiveSync(value)
        })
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
                        launchKind = nil
                        launchColorMode = nil
                        revealSelection()
                        hub.scheduleLiveSync(hub.ledConfig.states[selected] ?? .defaultStyle(for: selected))
                    }
                Spacer(minLength: 0)
                Menu {
                    Button(hub.resetStateLabel) {
                        style.wrappedValue.resetToDefault(for: state)
                        category = "all"
                        hub.notify("当前状态已重置，保存后生效", "Current state reset. Save to apply.")
                    }
                    Button(hub.resetAllLabel) {
                        launchKind = nil
                        launchColorMode = nil
                        hub.ledConfig.resetAllToDefaults()
                        hub.scheduleLiveSync(style.wrappedValue)
                        category = "all"
                        hub.notify("六个状态与全局播放设置已重置，保存后生效", "All six states and playback settings reset. Save to apply.")
                    }
                } label: {
                    Label(hub.resetLabel, systemImage: "arrow.counterclockwise")
                }.fixedSize()
            }
            MatrixPreview(style: style.wrappedValue, rerollSeed: rerollSeed, paused: paused) { resolved in
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 12) {
                        stage(resolved)
                        parameters
                        actions
                    }.frame(width: 278)
                    VStack(alignment: .leading, spacing: 14) {
                        segments(hub.L("类型", "Mode"), kindChoices, style.kind)
                        tuning(resolved)
                        browser
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }.id(state)
            DisclosureGroup(hub.advancedLabel, isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 14) {
                    slider(hub.L("基础周期", "Base period"), String(format: "%.1fs", style.wrappedValue.periodSec),
                           style.periodSec, range: 0.5...12, step: 0.1)
                        .frame(width: 246).disabled(style.wrappedValue.kind == "preset")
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
        .onDisappear { hub.cancelLiveSync() }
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
                    tag(name(resolved.colorMode, in: colorModeChoices), icon: "paintpalette")
                    tag(name(resolved.motionStyle, in: motionStyleChoices), icon: "waveform")
                }
            }
            Divider().padding(.top, 2)
            HStack(spacing: 8) {
                Button { paused.toggle() } label: {
                    Label(paused ? hub.L("播放", "Play") : hub.L("暂停", "Pause"),
                          systemImage: paused ? "play.fill" : "pause.fill")
                }
                Button {
                    style.rotation.wrappedValue = (style.rotation.wrappedValue + 90) % 360
                } label: {
                    Label("\(resolved.rotation)°", systemImage: "rotate.right")
                }.fixedSize().disabled(resolved.kind == "preset")
                    .accessibilityLabel(hub.L("旋转", "Rotate") + " \(resolved.rotation)°").help(hub.L("旋转 90°", "Rotate 90°"))
                Spacer(minLength: 0)
                Toggle(isOn: Binding(get: { hub.liveSync }, set: { enabled in
                    hub.liveSync = enabled
                    if enabled { hub.scheduleLiveSync(style.wrappedValue) } else { hub.cancelLiveSync() }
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
        let brightness = Binding(get: { Double(style.wrappedValue.brightness) },
                                 set: { style.wrappedValue.brightness = Int($0.rounded()) })
        return VStack(spacing: 8) {
            slider(hub.L("亮度", "Brightness"), "\(current.brightness)%", brightness, range: 0...100, step: 1)
            if current.kind == "preset" {
                Stepper(hub.L("板载速度", "Onboard speed") + "   \(current.speed) / 5", value: style.speed, in: 1...5)
            } else {
                slider(hub.L("速度", "Speed"), hub.speedLabel(current), style.speedScale, range: 0.25...3, step: 0.05)
            }
        }.controlSize(.small).padding(.horizontal, 16).padding(.vertical, 12).studioCard()
    }

    private var actions: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Button { hub.previewStyle(style.wrappedValue) } label: {
                    actionLabel(hub.L("实机试灯", "Test"), "keyboard")
                }.disabled(hub.previewing)
                Button {
                    if launchKind != nil || launchColorMode != nil {
                        hub.ledConfig.states[state] = style.wrappedValue
                        launchKind = nil
                        launchColorMode = nil
                    }
                    hub.saveLedConfig()
                } label: {
                    actionLabel(hub.L("保存并生效", "Save & apply"), "checkmark")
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
                    launchKind = nil
                    launchColorMode = nil
                    revealSelection()
                    hub.scheduleLiveSync(style.wrappedValue)
                    let count = stateChoices.count
                    hub.notify("已随机搭配 \(count) 个状态，保存后生效", "Shuffled \(count) states. Save to apply.")
                } label: { actionLabel(hub.L("全状态随机", "Shuffle All"), "shuffle") }
            }
        }.padding(12).studioCard()
    }

    private func actionLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 12, weight: .medium))
            .frame(maxWidth: .infinity).padding(.vertical, 2)
    }

    private func tuning(_ resolved: StateLedStyle) -> some View {
        let preset = resolved.kind == "preset"
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(hub.L("配色", "Palette"))
                segments(hub.L("配色", "Palette"), colorModeChoices, style.colorMode)
                    .disabled(preset)
                Spacer(minLength: 0)
                if resolved.colorMode == "custom" || preset {
                    colorWell(hub.L("主色", "Primary"), key: \.primaryHex)
                    if !preset { colorWell(hub.L("辅色", "Secondary"), key: \.secondaryHex) }
                } else {
                    PaletteStrip(style: resolved, paused: paused).frame(width: 76)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Picker(hub.L("动效", "Motion"), selection: style.motionStyle) {
                    ForEach(motionStyleChoices) { Text(hub.L($0.zh, $0.en)).tag($0.id) }
                }.pickerStyle(.menu)
                Spacer(minLength: 4)
                Text(hub.L("方向", "Direction"))
                segments(hub.L("方向", "Direction"), directionChoices, style.direction).fixedSize()
            }.disabled(preset)
        }.font(.callout).controlSize(.small).padding(12).studioCard()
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
            }.frame(height: 386).id(category)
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
                Button { rerollSeed += 1; hub.scheduleLiveSync(style.wrappedValue) } label: {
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
                    if next.colorMode == "custom" { next.colorMode = "signature" }
                    style.wrappedValue = next
                } label: {
                    VStack(spacing: 8) {
                        MatrixFace(pixels: thumbnail(choice.id, key: key))
                            .frame(width: 44, height: 44)
                        Text(verbatim: label).font(.system(size: 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.85).padding(.horizontal, 4)
                    }
                    .frame(maxWidth: .infinity).frame(height: 90)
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
        if sample.colorMode == "custom" { sample.colorMode = "signature" }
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
