import AppKit
import ApplicationServices
import SwiftUI

private struct LEDConflict: Error { let data: Data }

struct HubClient {
    let base: URL
    func request(_ path: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: body != nil && ["preview", "release", "force-state", "led-config"].contains(path) ? 20 : 5)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if path == "led-config", (response as? HTTPURLResponse)?.statusCode == 409 { throw LEDConflict(data: data) }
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
    private var commandChain: Task<Void, Never>?
    private var commandGeneration = 0
    private var pendingStyle: (style: StateLedStyle, candidateID: String?)?
    private var ledRevision: Int?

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
                if ledReady, !ledSaving, !hasUnsavedLedChanges, let remote = snapshot.ledRevision, remote != ledRevision {
                    let previous = ledRevision
                    if let data = try? await client.request("led-config"), previous == ledRevision,
                       !ledSaving, !hasUnsavedLedChanges { try? acceptLED(data) }
                }
            } catch { health = nil }
            updateProbe()
        }
    }
    private func updateProbe() {
        probe.configure(enabled: !suppressLiveSync && hubReady && health != nil && hubConfig.axProbeEnabled && trusted,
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
                try acceptLED(await client.request("led-config"))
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
    var hasUnsavedLedChanges: Bool { ledReady && ledConfig != appliedLED }

    private func acceptLED(_ data: Data, editsSince base: LedConfig? = nil, conflicts: Set<String>? = nil) throws {
        let saved = try JSONDecoder().decode(LedConfig.self, from: data)
        let version = try dictionary(data)["_revision"] as? Int
        var draft = saved
        if let base {
            // A fresh GET after a conflict can include still newer edits from a third client.
            let excluded = conflicts.map { $0.union(LedChanges(saved, since: base).keys) } ?? []
            draft = LedChanges(ledConfig, since: base).applying(to: saved, excluding: excluded)
        }
        appliedLED = saved
        ledConfig = draft
        ledRevision = version
    }

    private func enqueue(manual: Bool = true, _ command: @escaping @MainActor () async -> Void) {
        if manual { cancelLiveSync() }
        let previous = commandChain
        commandChain = Task {
            await previous?.value
            await command()
        }
    }

    func discardLedChanges() {
        guard ledReady else { return }
        ledConfig = appliedLED
        notify("已放弃未保存的灯效修改", "Discarded unsaved lighting changes")
    }

    func saveLedConfig() {
        guard ledReady, !ledSaving else { return }
        guard (1...20).contains(ledConfig.fps), (0...86400).contains(ledConfig.successIdleSec),
              (1...86400).contains(ledConfig.alertIdleSec), (1...86400).contains(ledConfig.runningMaxSec) else {
            notify("请检查帧率和超时时间", "Check FPS and timeout values", error: true); return
        }
        let draft = ledConfig
        let base = appliedLED
        let baseRevision = ledRevision
        var config = ledConfig
        for (key, var st) in config.states where st != base.states[key] && !st.isPresetOff && st.brightness < 10 {
            st.brightness = 10
            config.states[key] = st
        }
        ledSaving = true
        enqueue { [self] in
            defer { ledSaving = false; sendPendingStyle() }
            do {
                let body = try baseRevision.map { try LedChanges(config, since: base).requestBody(baseRevision: $0) }
                    ?? JSONEncoder().encode(config)
                let data = try await client.request("led-config", body: body)
                let ledRc = (try? dictionary(data))?["_ledRc"] as? Int ?? 0
                try acceptLED(data, editsSince: draft)
                if ledRc != 0 {
                    notify("配置已保存，但键盘未响应（检查 2.4G 接收器/有线连接）",
                           "Saved, but the keyboard did not respond", error: true)
                } else {
                    notify("灯效已保存并生效", "Lighting settings applied")
                }
            } catch let conflict as LEDConflict {
                do {
                    let keys = try dictionary(conflict.data)["_conflicts"] as? [String] ?? []
                    let latest = (try? await client.request("led-config")) ?? conflict.data
                    try acceptLED(latest, editsSince: base, conflicts: Set(keys))
                    cancelLiveSync()
                    notify("其他窗口已修改此状态，已载入最新配置，请重新调整后保存",
                           "Another window changed this setting. Latest settings loaded; review your edits and save again.", error: true)
                } catch { failed(error) }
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
    func releaseToFirmware() {
        enqueue { [self] in
            do {
                let data = try await client.request("release", body: Data("{}".utf8))
                let result = try dictionary(data)
                if let led = result["led"] as? [String: Any], let rc = led["rc"] as? Int, rc != 0 {
                    notify("键盘未响应", "Keyboard did not respond", error: true)
                } else {
                    notify("已归还键盘板载原图 · 可按 Fn+右Shift 查电量", "Released to firmware · Fn+Right Shift battery check ready")
                }
                tick()
            } catch { failed(error) }
        }
    }

    func forceState(_ state: String) {
        enqueue { [self] in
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
    private func postPreview(_ style: StateLedStyle, duration: Double, candidateID: String?) async throws {
        struct Preview: Encodable {
            let style: StateLedStyle
            let durationSec: Double
            let candidateId: String?
        }
        let body = try JSONEncoder().encode(Preview(style: style, durationSec: duration,
                                                   candidateId: style.kind == "random" ? candidateID : nil))
        _ = try await client.request("preview", body: body)
    }

    func scheduleLiveSync(_ style: StateLedStyle, candidateID: String? = nil) {
        // Paused linkage means the firmware owns the screen; browsing styles must not re-grab 0x3C.
        guard liveSync, !suppressLiveSync, hubConfig.linkageMode != "paused" else { return }
        pendingStyle = (style, candidateID)
        debounceTask?.cancel()
        debounceTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled else { return }
            debounceTask = nil
            sendPendingStyle()
        }
    }

    func updateLiveCandidate(_ id: String, for style: StateLedStyle) {
        if pendingStyle?.style == style { pendingStyle?.candidateID = id }
    }

    private func sendPendingStyle() {
        guard liveSync, !suppressLiveSync, debounceTask == nil, !liveSyncing,
              !ledSaving, !previewing, pendingStyle != nil else { return }
        liveSyncing = true
        let generation = commandGeneration
        enqueue(manual: false) { [self] in
            defer { liveSyncing = false; sendPendingStyle() }
            guard generation == commandGeneration, debounceTask == nil, let pending = pendingStyle else { return }
            pendingStyle = nil
            guard liveSync, !suppressLiveSync, hubConfig.linkageMode != "paused" else { return }
            do { try await postPreview(pending.style, duration: 12, candidateID: pending.candidateID) }
            catch let error as URLError where [.cannotConnectToHost, .notConnectedToInternet, .cannotFindHost].contains(error.code) {
                if generation == commandGeneration && liveSync { notify("实时控灯 · 总线离线", "Live sync · hub offline", error: true) }
            } catch { /* Transient keyboard errors should not interrupt editing. */ }
        }
    }

    func cancelLiveSync() {
        commandGeneration &+= 1
        debounceTask?.cancel()
        debounceTask = nil
        pendingStyle = nil
        // Keep the flight occupied until the hub acknowledges the submitted preview.
    }

    func previewStyle(_ style: StateLedStyle, durationSec: Double = 6, candidateID: String? = nil) {
        guard !previewing else { return }
        previewing = true
        enqueue { [self] in
            defer { previewing = false; sendPendingStyle() }
            do {
                try await postPreview(style, duration: durationSec, candidateID: candidateID)
                notify("已开始实机试灯", "Keyboard preview started")
            } catch { failed(error) }
        }
    }

    private func resource(_ name: String, marker: String? = nil) -> URL? {
        let fm = FileManager.default
        let roots: [URL?] = [
            ProcessInfo.processInfo.environment["YOGO_BRIDGE_HOME"].map { URL(fileURLWithPath: $0) },
            URL(fileURLWithPath: fm.currentDirectoryPath),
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
