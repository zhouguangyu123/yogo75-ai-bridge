import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var hub: HubStore
    @ViewState private var bundleText = ""
    private let actions = [Choice("voice","语音","Voice"),Choice("smart_send_or_stop","智能发送或停止","Smart send or stop"),Choice("approve","批准","Approve")]
    private func rule<T>(_ key: String, _ fallback: T) -> Binding<T> {
        Binding(get: { hub.rules[key] as? T ?? fallback }, set: { hub.rules[key] = $0 })
    }
    private func number(_ key: String, _ zh: String, _ en: String) -> some View {
        VStack(alignment: .leading) {
            Text(hub.L(zh,en)).foregroundStyle(.secondary).font(.caption)
            TextField(hub.L(zh,en), value: rule(key, 0), format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
        }
    }
    private func action(_ key: String, _ zh: String, _ en: String) -> some View {
        Picker(hub.L(zh,en), selection: rule(key, key == "topAction" ? "voice" : "smart_send_or_stop")) {
            ForEach(actions) { Text(hub.L($0.zh,$0.en)).tag($0.id) }
        }
    }
    private func syncText() {
        bundleText = (hub.rules["webBrowserBundleIDs"] as? [String] ?? []).joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel(heading: hub.L("旋钮时序","Knob timing")) {
                HStack(spacing: 16) {
                    number("rotaryDebounceMs","旋钮防抖 (毫秒)","Debounce (ms)")
                    number("menuOpenDelayMs","菜单打开延迟 (毫秒)","Menu delay (ms)")
                    number("autoClosePopoverMs","自动关闭弹窗 (毫秒)","Auto-close popover (ms)")
                }
            }.disabled(!hub.rulesReady || hub.rulesSaving)
            Panel(heading: hub.L("侧键动作","Side key actions")) {
                HStack(spacing: 22) {
                    action("topAction","上侧键","Top key")
                    action("bottomAction","下侧键","Bottom key")
                }
                Toggle(hub.L("切换至非目标应用时恢复侧键","Restore side keys outside target apps"), isOn: rule("nonTargetSideKeyRestore", true))
                    .toggleStyle(.switch).controlSize(.small)
                Divider()
                Text(hub.L("浏览器 Bundle ID（以逗号分隔）","Browser bundle IDs (comma-separated)")).font(.caption).foregroundStyle(.secondary)
                TextField("com.google.Chrome, …", text: $bundleText).textFieldStyle(.roundedBorder)
                    .onChange(of: bundleText) { value in
                        guard hub.rulesReady else { return }
                        let ids = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        if ids != hub.rules["webBrowserBundleIDs"] as? [String] { hub.rules["webBrowserBundleIDs"] = ids }
                    }
            }.disabled(!hub.rulesReady || hub.rulesSaving)
            HStack {
                Spacer()
                Button(hub.L("保存快捷键规则","Save key rules")) {
                    if ["rotaryDebounceMs","menuOpenDelayMs","autoClosePopoverMs"].contains(where: { (hub.rules[$0] as? Int ?? 0) < 0 }) {
                        hub.notify("时序值必须为非负数","Timing values must be nonnegative", error: true)
                    } else { hub.saveRules() }
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!hub.rulesReady || hub.rulesSaving)
            }
            Panel(heading: hub.L("运行日志","Logs")) {
                ForEach(["YogoAIBridge.log","YogoAIHub.log","YogoLED.log"], id: \.self) { name in
                    Button { hub.openLog(name) } label: {
                        HStack {
                            Label(hub.L("打开 ","Open ") + name, systemImage: "doc.plaintext")
                            Spacer()
                            Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.onAppear(perform: syncText).onChange(of: hub.rulesReady) { _ in syncText() }
    }
}
