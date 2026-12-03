import SwiftUI

let accent = Color(hex: "#67DEC9")
let panelColor = Color(hex: "#141923")
private let surface = Color(hex: "#0B0E14")

enum ControlTab: String, CaseIterable, Identifiable {
    case overview, lighting, sources, settings
    var id: Self { self }
    var label: (String, String) {
        switch self {
        case .overview: return ("总览与智能联动", "Overview")
        case .lighting: return ("灯效工作室", "Lighting Studio")
        case .sources: return ("AI 来源管理", "AI Sources")
        case .settings: return ("旋钮侧键与日志", "Keys & Logs")
        }
    }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .lighting: return "circle.grid.3x3.fill"
        case .sources: return "antenna.radiowaves.left.and.right"
        case .settings: return "dial.medium"
        }
    }
}

struct Panel<Content: View>: View {
    var heading: String?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let heading { Text(heading).font(.headline) }
            content
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .background(panelColor, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.08)))
    }
}

struct ControlCenterView: View {
    @EnvironmentObject private var hub: HubStore
    @ViewState var tab: ControlTab
    @ViewState var lightingState: String? = nil
    @ViewState var lightingKind: String? = nil
    @ViewState var launchColorMode: String? = nil
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "circle.grid.3x3.fill").font(.title).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("YOGO 75 PRO").font(.system(size: 16, weight: .bold))
                        Text(hub.L("AI 控制台", "AI Control Center")).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 8).padding(.vertical, 24)
                ForEach(ControlTab.allCases) { item in
                    Button { tab = item } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).frame(width: 19)
                            Text(hub.L(item.label.0,item.label.1)).font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 0)
                        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(tab == item ? accent : .secondary)
                            .background(tab == item ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer()
                HStack {
                    Circle().fill(hub.health == nil ? .gray : accent).frame(width: 7, height: 7)
                    Text(hub.L(hub.health == nil ? "本地总线离线" : "本地总线在线", hub.health == nil ? "Local hub offline" : "Local hub online"))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(10)
            }.padding(10).navigationSplitViewColumnWidth(196)
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    Text(hub.L(tab.label.0, tab.label.1)).font(.system(size: 23, weight: .semibold))
                    Spacer()
                    Picker("", selection: Binding(get: { hub.lang }, set: hub.setLanguage)) {
                        Text("中").tag(AppLang.zh)
                        Text("EN").tag(AppLang.en)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 84)
                    .accessibilityLabel(hub.L("界面语言","Interface language"))
                }.padding(.horizontal, 22).padding(.vertical, 14)
                Divider()
                if let toast = hub.toast {
                    Label(hub.L(toast.zh,toast.en), systemImage: toast.error ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(toast.error ? Color.orange : accent).font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.vertical, 7)
                }
                ScrollView(.vertical) {
                    Group {
                        switch tab {
                        case .overview: OverviewView()
                        case .lighting: LightingView(lightingState: lightingState, lightingKind: lightingKind,
                                                    colorMode: launchColorMode)
                        case .sources: SourcesView()
                        case .settings: SettingsView()
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }.id(tab)
            }.background(surface)
        }.navigationSplitViewStyle(.balanced)
        .onChange(of: tab) { _ in lightingState = nil; lightingKind = nil; launchColorMode = nil }
        .toolbar(.hidden, for: .windowToolbar)
        .frame(minWidth: 1080, minHeight: 740)
        .tint(accent).preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: hub.lang == .zh ? "zh-Hans" : "en"))
    }
}

private let modes = [
    ("smart", "智能联动", "Smart", "桌面任务忙碌时优先，否则按状态优先级联动。", "Prioritize busy desktop tasks, then rank by state.", "sparkles"),
    ("desktop_only", "仅联动桌面", "Desktop only", "只跟随已启用的桌面 AI。", "Follow enabled desktop AI sources.", "macwindow"),
    ("web_only", "仅联动网页", "Web only", "只跟随已启用的网页 AI。", "Follow enabled web AI sources.", "globe"),
    ("all_recent", "全联动最近优先", "Most recent", "跟随最近更新的来源。", "Follow the most recent source update.", "clock"),
    ("paused", "暂挂恢复原图", "Paused", "暂停联动并退出 0x3C，归还键盘（Fn+右Shift 可查电量）。", "Pause linkage & release 0x3C so Fn+Right Shift battery check works.", "pause.circle")
]

private struct OverviewView: View {
    @EnvironmentObject private var hub: HubStore
    private func metric(_ name: String, _ value: String, _ icon: String, _ online: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(name)
                Spacer()
                Circle().fill(online ? accent : Color.gray).frame(width: 6, height: 6)
            }.font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(panelColor, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.08)))
    }

    private var resolvedStyle: StateLedStyle? {
        guard let health = hub.health else { return nil }
        if health.output == "onboard" { return .defaultStyle(for: "idle") }  // Firmware mode 0x06.
        if health.output == "preview" { return nil }
        return hub.appliedLED.states[health.resolved]
    }
    private var outputLabel: String {
        switch hub.health?.output {
        case "onboard": return hub.L("板载原图", "Onboard artwork")
        case "preview": return hub.L("试灯中", "Previewing")
        case "": return hub.L("输出待确认", "Output unconfirmed")
        default:
            let choice = stateChoices.first { $0.id == hub.health?.resolved }
            return choice.map { hub.L($0.zh, $0.en) } ?? hub.L("等待总线", "Waiting for hub")
        }
    }

    private func badge(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 5).background(color.opacity(0.12), in: Capsule())
    }

    private func hero(_ style: StateLedStyle?) -> some View {
        let tint = style?.ambientColor ?? accent
        return HStack(spacing: 26) {
            if let style {
                LiveMatrix(style: style).frame(width: 144, height: 144)
            } else {
                MatrixFace(pixels: Array(repeating: (0,0,0), count: 36)).padding(10)
                    .frame(width: 144, height: 144).background(.black, in: RoundedRectangle(cornerRadius: 14))
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(hub.L("实时灯阵", "Live matrix")).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(outputLabel)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                HStack {
                    let winner = hub.health?.winner ?? ""
                    badge(winner.isEmpty ? hub.L("暂无活动来源", "No active source") : winner,
                          icon: "antenna.radiowaves.left.and.right", color: accent)
                    if hub.health?.output != "onboard", let mode = colorModeChoices.first(where: { $0.id == style?.colorMode }) {
                        badge(hub.L(mode.zh, mode.en), icon: "paintpalette", color: .white)
                    }
                    if let style, style.kind != "preset", style.motionStyle != "normal",
                       let motion = motionStyleChoices.first(where: { $0.id == style.motionStyle }) {
                        badge(hub.L(motion.zh, motion.en), icon: "waveform", color: accent)
                    }
                }
                if hub.health?.output == "onboard" {
                    Text(hub.L("固件控制 · 可按 Fn+右Shift 查电量", "Firmware control · Fn+Right Shift shows battery"))
                        .font(.caption).foregroundStyle(.secondary)
                } else if style?.kind == "preset" {
                    Text(hub.L("板载预设示意 · 实际图案由固件生成", "Preset illustration · artwork runs in firmware"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Button { hub.releaseToFirmware() } label: {
                        Label(hub.L("归还原图/查电量", "Release / Battery"), systemImage: "battery.100.bolt")
                    }.buttonStyle(.borderedProminent).controlSize(.small)
                    ForEach([("thinking","思考","Think"),("running","运行","Run"),
                             ("confirm","确认","Confirm"),("error","报错","Error"),("success","完成","Success")], id: \.0) { item in
                        Button(hub.L(item.1,item.2)) { hub.forceState(item.0) }.controlSize(.small)
                            .disabled(["web_only", "paused"].contains(hub.hubConfig.linkageMode))
                            .help(hub.L("「仅联动网页 / 暂挂」模式下手动状态不会生效", "Manual states are ignored in Web-only / Paused mode"))
                    }
                }.disabled(hub.health == nil).padding(.top, 4)
            }
            Spacer(minLength: 0)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(RadialGradient(colors: [tint.opacity(0.24), panelColor],
                                       center: .leading, startRadius: 10, endRadius: 460),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.08)))
    }
    private var keyboard: String {
        guard let hw = hub.health?.hardware, let connected = hw.connected else { return hub.L("未知","Unknown") }
        guard connected else { return hub.L("未连接","Disconnected") }
        let transport = hw.transport == "wired" ? hub.L("有线","Wired") : (hw.transport == "2.4g" ? "2.4G" : "USB")
        return transport + (hw.pid.map { String(format: " · PID %04X", $0) } ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                metric(hub.L("键盘连接","Keyboard"), keyboard, "keyboard", hub.health?.hardware.connected == true)
                metric(hub.L("本地总线","Local hub"), (hub.health == nil ? hub.L("离线","Offline") : hub.L("在线","Online")) + " · :" + String(hub.client.base.port ?? (hub.client.base.scheme == "https" ? 443 : 80)), "network", hub.health != nil)
                metric(hub.L("按键桥接 · YogoAIBridge","YogoAIBridge"), hub.bridgeRunning ? hub.L("运行中","Running") : hub.L("已停止","Stopped"), "command", hub.bridgeRunning)
                metric(hub.L("AX 侧边栏探针","AX sidebar probe"), !hub.trusted ? hub.L("需要授权","Need access") : (hub.hubConfig.axProbeEnabled ? hub.L("就绪","Ready") : hub.L("已关闭","Disabled")), "scope", hub.trusted && hub.hubConfig.axProbeEnabled)
            }
            if let style = resolvedStyle {
                MatrixPreview(style: style) { hero($0) }
            } else { hero(nil) }
            Text(hub.L("联动模式","Linkage mode")).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(modes.indices, id: \.self) { i in
                    let mode = modes[i]
                    let selected = hub.hubConfig.linkageMode == mode.0
                    Button { hub.setLinkageMode(mode.0) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(hub.L(mode.1,mode.2), systemImage: mode.5).font(.headline)
                                Spacer()
                                if selected { Image(systemName: "checkmark.circle.fill") }
                            }.foregroundStyle(selected ? accent : .primary)
                            Text(hub.L(mode.3,mode.4)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }.padding(11).frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                            .background(selected ? accent.opacity(0.1) : panelColor, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? accent.opacity(0.6) : .white.opacity(0.08)))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.disabled(!hub.hubReady)
        }
    }
}
