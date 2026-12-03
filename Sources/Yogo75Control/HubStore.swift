import AppKit
import ApplicationServices
import SwiftUI

struct HubClient {
    let base: URL
    func request(_ path: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: path == "preview" ? 20 : 5)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw NSError(domain: "YogoHub", code: (response as? HTTPURLResponse)?.statusCode ?? 0,
                          userInfo: [NSLocalizedDescriptionKey: json?["error"] as? String ?? "HTTP error"])
        }
        return data
    }
}

@MainActor final class HubStore: ObservableObject {
    @Published private(set) var lang: AppLang
    @Published var hubConfig = HubConfig()
    @Published var ledConfig = LedConfig()
    @Published private(set) var appliedLED = LedConfig()
    @Published var rules: [String: Any] = [:]
    @Published private(set) var health: Health?
    @Published private(set) var hubReady = false
    @Published private(set) var ledReady = false
    @Published private(set) var rulesReady = false
    @Published private(set) var bridgeRunning = false
    @Published private(set) var trusted = false
    @Published private(set) var ledSaving = false
    @Published private(set) var rulesSaving = false
    @Published private(set) var previewing = false
    @Published private(set) var toast: (zh: String, en: String, error: Bool)?
    @Published var liveSync = true
    @Published var liveSyncing = false
    var suppressLiveSync = false
    private var debounceTask: Task<Void, Never>?
    private var liveRequest: Task<Void, Never>?
    private var pendingStyle: StateLedStyle?

    let client: HubClient
    private var localLanguage: AppLang?
    private var lastHub: HubConfig?
    private var hubSaving = false
    private var revision = 0
    private var timer: Timer?
    private var polling = false
    private var loading = false
    private var ruleOriginal: [String: Any] = [:]
    private var toastTask: Task<Void, Never>?
    private lazy var probe = AIPresenceProbe(client: client)

    init(language: AppLang? = nil) {
        lang = language ?? .zh
        localLanguage = language
        let address = ProcessInfo.processInfo.environment["YOGO_HUB_URL"] ?? ""
        client = HubClient(base: URL(string: address).flatMap { $0.host != nil ? $0 : nil }
                           ?? URL(string: "http://127.0.0.1:17575")!)
    }
    func start() {
        guard timer == nil else { return }
        tick()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func tick() {
        bridgeRunning = NSWorkspace.shared.runningApplications.contains {
            $0.localizedName == "YogoAIBridge" || ["io.github.yogo75-ai-bridge",
                "io.github.zhouguangyu123.yogo75-ai-bridge"].contains($0.bundleIdentifier ?? "")
        }
        trusted = AXIsProcessTrusted()
        updateProbe()
        if !loading && (!hubReady || !ledReady || !rulesReady) {
            loading = true
            Task { await loadMissing() }
        }
        guard !polling else { return }
        polling = true
        let atRevision = revision
        Task {
            defer { polling = false }
            do {
                let snapshot = try JSONDecoder().decode(Health.self, from: await client.request("health"))
                health = snapshot
                if hubReady && !hubSaving && revision == atRevision { acceptHub(snapshot.hubConfig) }
            } catch { health = nil }
            updateProbe()
        }
    }
    private func updateProbe() {
        probe.configure(enabled: hubReady && health != nil && hubConfig.axProbeEnabled && trusted,
                        glic: hubConfig.enabledWebSites["glic"] == true,
                        desktop: hubConfig.enabledDesktopSources["desktop-ai"] == true)
    }
    private func acceptHub(_ config: HubConfig) {
        lastHub = config
        hubConfig = config
        lang = localLanguage ?? config.uiLanguage
    }
    private func loadMissing() async {
        defer { loading = false }
        if !hubReady {
            do {
                acceptHub(try JSONDecoder().decode(HubConfig.self, from: await client.request("hub-config")))
                hubReady = true
            } catch { loadError("hub-config", error) }
        }
        if !ledReady {
            do {
                ledConfig = try JSONDecoder().decode(LedConfig.self, from: await client.request("led-config"))
                appliedLED = ledConfig
                ledReady = true
            } catch { loadError("led-config", error) }
        }
        if !rulesReady {
            do {
                rules = try dictionary(await client.request("rules"))
                ruleOriginal = rules
                rulesReady = true
            } catch { loadError("rules", error) }
        }
        updateProbe()
    }
    private func loadError(_ path: String, _ error: Error) {
        if health != nil { notify("无法读取 /" + path, "Couldn't load /" + path, error: true) }
    }
    func notify(_ zh: String, _ en: String, error: Bool = false) {
        toastTask?.cancel()
        toast = (zh, en, error)
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }
    private func failed(_ error: Error) {
        notify("操作失败 · " + error.localizedDescription, "Request failed · " + error.localizedDescription, error: true)
    }
    func setLanguage(_ value: AppLang) {
        lang = value
        // An explicit launch override stays local, including subsequent switches.
        if localLanguage != nil || !hubReady { localLanguage = value; return }
        hubConfig.uiLanguage = value
        saveHubConfig()
    }
    func setLinkageMode(_ mode: String) { hubConfig.linkageMode = mode; saveHubConfig() }
    func saveHubConfig() {
        guard hubReady else { return }
        revision += 1
        updateProbe()
        guard !hubSaving else { return }
        hubSaving = true
        Task {
            defer { hubSaving = false; updateProbe() }
            while true {
                let targetRevision = revision
                let target = hubConfig
                do {
                    let data = try await client.request("hub-config", body: JSONEncoder().encode(target))
                    let saved = try JSONDecoder().decode(HubConfig.self, from: data)
                    lastHub = saved
                    if targetRevision == revision {
                        acceptHub(saved)
                        notify("联动设置已保存", "Linkage settings saved")
                        break
                    }
                } catch {
                    if targetRevision != revision { continue }
                    if let lastHub { acceptHub(lastHub) }
                    failed(error)
                    break
                }
            }
            revision += 1 // Ignore health reads which began during this write.
        }
    }
    func saveLedConfig() {
        guard ledReady, !ledSaving else { return }
        guard (1...20).contains(ledConfig.fps), ledConfig.successIdleSec >= 0,
              ledConfig.alertIdleSec >= 1, ledConfig.runningMaxSec >= 1 else {
            notify("请检查帧率和超时时间", "Check FPS and timeout values", error: true); return
        }
        let config = ledConfig
        cancelLiveSync()
        ledSaving = true
        Task {
            await liveRequest?.value
            defer { ledSaving = false; sendPendingStyle() }
            do {
                let data = try await client.request("led-config", body: JSONEncoder().encode(config))
                appliedLED = try JSONDecoder().decode(LedConfig.self, from: data)
                notify("灯效已保存并生效", "Lighting settings applied")
            } catch { failed(error) }
        }
    }
    private func dictionary(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return object
    }
    func saveRules() {
        guard rulesReady, !rulesSaving else { return }
        let changes = rules.filter { key, value in
            (ruleOriginal[key] as? NSObject)?.isEqual(value) != true
        }
        rulesSaving = true
        Task {
            defer { rulesSaving = false }
            do {
                var current = try dictionary(await client.request("rules"))
                current.merge(changes) { _, new in new }
                let data = try JSONSerialization.data(withJSONObject: current)
                rules = try dictionary(await client.request("rules", body: data))
                ruleOriginal = rules
                notify("快捷键规则已保存", "Key rules saved")
            } catch { failed(error) }
        }
    }
    private var forcing: Task<Void, Never>?
    func forceState(_ state: String) {
        let previous = forcing
        forcing = Task {
            await previous?.value
            do {
                let data = try await client.request("force-state", body: JSONEncoder().encode(["state":state]))
                let result = try dictionary(data)
                if let led = result["led"] as? [String: Any], let rc = led["rc"] as? Int, rc != 0 {
                    notify("键盘未响应", "Keyboard did not respond", error: true)
                } else if let resolved = result["resolved"] as? String, let label = stateChoices.first(where: { $0.id == resolved }) {
                    notify("当前状态 · " + label.zh, "Resolved state · " + label.en)
                }
                tick()
            } catch { failed(error) }
        }
    }
    private func postPreview(_ style: StateLedStyle, duration: Double) async throws {
        struct Preview: Encodable {
            let style: StateLedStyle
            let durationSec: Double
        }
        let body = try JSONEncoder().encode(Preview(style: style, durationSec: duration))
        _ = try await client.request("preview", body: body)
    }

    func scheduleLiveSync(_ style: StateLedStyle) {
        guard liveSync, !suppressLiveSync else { return }
        pendingStyle = style
        debounceTask?.cancel()
        debounceTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled else { return }
            debounceTask = nil
            sendPendingStyle()
        }
    }

    private func sendPendingStyle() {
        guard liveSync, !suppressLiveSync, debounceTask == nil, liveRequest == nil,
              !ledSaving, !previewing, let style = pendingStyle else { return }
        pendingStyle = nil
        liveSyncing = true
        liveRequest = Task {
            do { try await postPreview(style, duration: 12) }
            catch let error as URLError where [.cannotConnectToHost, .notConnectedToInternet, .cannotFindHost].contains(error.code) {
                if liveSync { notify("实时控灯 · 总线离线", "Live sync · hub offline", error: true) }
            } catch { /* Transient keyboard errors should not interrupt editing. */ }
            liveRequest = nil
            liveSyncing = false
            sendPendingStyle()
        }
    }

    func cancelLiveSync() {
        debounceTask?.cancel()
        debounceTask = nil
        pendingStyle = nil
        // Keep the flight occupied until the hub acknowledges the submitted preview.
    }

    func previewStyle(_ style: StateLedStyle, durationSec: Double = 6) {
        guard !previewing else { return }
        cancelLiveSync()
        previewing = true
        Task {
            await liveRequest?.value
            defer { previewing = false; sendPendingStyle() }
            do {
                try await postPreview(style, duration: durationSec)
                notify("已开始实机试灯", "Keyboard preview started")
            } catch { failed(error) }
        }
    }

    private func resource(_ name: String, marker: String? = nil) -> URL? {
        let fm = FileManager.default
        let override = ProcessInfo.processInfo.environment["YOGO_BRIDGE_HOME"] ?? ""
        let roots: [URL?] = [
            override.isEmpty ? nil : URL(fileURLWithPath: (override as NSString).expandingTildeInPath),
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("YogoAIBridge"),
            Bundle.main.resourceURL
        ]
        return roots.compactMap { $0?.appendingPathComponent(name) }.first { url in
            fm.isReadableFile(atPath: (marker.map { url.appendingPathComponent($0) } ?? url).path)
        }
    }
    private func copy(_ value: String) {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(value, forType: .string) { notify("已复制到剪贴板", "Copied to clipboard") }
    }
    func copyExtensionPath() {
        guard let url = resource("browser-extension", marker: "manifest.json") else { missing(); return }
        copy(url.path)
    }
    func openExtensionFolder() {
        guard let url = resource("browser-extension", marker: "manifest.json") else { missing(); return }
        open(url)
    }
    func copyClaudeHookJSON() {
        guard let url = resource("claude-led-hook.py") else { missing(); return }
        let command = "/usr/bin/env python3 '" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let entry = [["hooks": [["type": "command", "command": command]]]]
        let events = ["UserPromptSubmit","PreToolUse","PostToolUse","PostToolUseFailure","Notification","Stop","SubagentStop"]
        let hooks = Dictionary(uniqueKeysWithValues: events.map { ($0, entry) })
        if let data = try? JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            copy(String(decoding: data, as: UTF8.self))
        }
    }
    private func missing() { notify("找不到所需文件", "File could not be found", error: true) }
    private func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) { notify("无法打开此项目", "Could not open item", error: true) }
    }
    func openLog(_ filename: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs").appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { missing(); return }
        open(url)
    }
    func openAccessibilitySettings() {
        open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
