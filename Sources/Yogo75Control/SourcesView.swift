import SwiftUI

struct SourcesView: View {
    @EnvironmentObject private var hub: HubStore
    @ViewState private var domain = ""
    private let columns = Array(repeating: GridItem(.flexible()), count: 3)
    private func config<T>(_ key: WritableKeyPath<HubConfig, T>) -> Binding<T> {
        Binding(get: { hub.hubConfig[keyPath: key] }, set: { hub.hubConfig[keyPath: key] = $0; hub.saveHubConfig() })
    }
    private func sourceToggle(_ choice: Choice, web: Bool) -> some View {
        let key: WritableKeyPath<HubConfig, [String: Bool]> = web ? \.enabledWebSites : \.enabledDesktopSources
        let id = web ? "web-" + choice.id : choice.id
        let online = hub.health?.sources[id] != nil
        return HStack(spacing: 7) {
            Circle().fill(online ? accent : Color.gray.opacity(0.5)).frame(width: 6, height: 6)
                .help(online ? hub.L("来源有活动","Source active") : hub.L("暂无活动","No recent activity"))
            Toggle(hub.L(choice.zh,choice.en), isOn: Binding(get: { hub.hubConfig[keyPath: key][choice.id] == true }, set: {
                hub.hubConfig[keyPath: key][choice.id] = $0
                hub.saveHubConfig()
            })).toggleStyle(.switch).controlSize(.small).accessibilityLabel(hub.L(choice.zh,choice.en))
        }.padding(.vertical, 4)
    }
    private func addDomain() {
        let value = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = value.hasSuffix(".") ? String(value.dropLast()) : value
        let labels = host.components(separatedBy: ".")
        guard labels.count >= 2, host.utf8.count <= 253, labels.allSatisfy({ label in
            label.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil
        }) else { hub.notify("请输入完整域名，如 ai.example.com","Enter a hostname such as ai.example.com", error: true); return }
        if !hub.hubConfig.customWebDomains.contains(where: { $0.caseInsensitiveCompare(host) == .orderedSame }) {
            hub.hubConfig.customWebDomains.append(host)
            hub.saveHubConfig()
        }
        domain = ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel(heading: hub.L("桌面 AI 与侧边栏","Desktop AI & sidebar")) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(desktopChoices) { sourceToggle($0, web: false) }
                    sourceToggle(Choice("glic","Chrome Glic 侧边栏","Chrome Glic sidebar"), web: true)
                }
                Divider()
                HStack(spacing: 20) {
                    Toggle(hub.L("AX 侧边栏探针","AX sidebar probe"), isOn: config(\.axProbeEnabled))
                    Toggle(hub.L("网页侧键联动","Web side keys"), isOn: config(\.webSideKeysEnabled))
                }.toggleStyle(.switch).controlSize(.small)
            }.disabled(!hub.hubReady)
            Panel(heading: hub.L("网页 AI","Web AI")) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                    ForEach(siteChoices) { sourceToggle($0, web: true) }
                }
            }.disabled(!hub.hubReady)
            Panel(heading: hub.L("自定义网页域名","Custom web domains")) {
                HStack {
                    TextField("ai.example.com", text: $domain).textFieldStyle(.roundedBorder).onSubmit(addDomain)
                    Button(hub.L("添加","Add"), action: addDomain).disabled(domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(Array(hub.hubConfig.customWebDomains.enumerated()), id: \.offset) { item in
                    HStack {
                        Text(item.element).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button { hub.hubConfig.customWebDomains.remove(at: item.offset); hub.saveHubConfig() } label: {
                            Image(systemName: "xmark.circle")
                        }.buttonStyle(.plain).accessibilityLabel(hub.L("删除 ","Remove ") + item.element)
                    }
                }
            }.disabled(!hub.hubReady)
            Panel(heading: hub.L("快速设置","Quick setup")) {
                HStack {
                    Button(hub.L("复制扩展路径","Copy extension path"), action: hub.copyExtensionPath)
                    Button(hub.L("打开扩展目录","Open extension folder"), action: hub.openExtensionFolder)
                    Button(hub.L("复制 Claude Code Hook 配置","Copy Claude Code hook"), action: hub.copyClaudeHookJSON)
                    Button(hub.L("打开辅助功能权限","Accessibility settings"), action: hub.openAccessibilitySettings)
                }
            }
        }
    }
}
