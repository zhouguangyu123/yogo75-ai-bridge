import AppKit
import ApplicationServices

// All mutable probe and transport state belongs to this serial utility queue.
final class AIPresenceProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "yogo.control.presence", qos: .utility)
    private let client: HubClient
    private var timer: DispatchSourceTimer?
    private var glic = false
    private var desktop = false
    private var active: [String: (state: String, observedAt: TimeInterval)] = [:]
    private var sent: [String: (state: String, at: TimeInterval)] = [:]
    private var sending = false
    private let desktopIDs: Set<String> = [
        "com.openai.chat", "com.openai.chatgpt", "com.anthropic.claudefordesktop",
        "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "com.exafunction.windsurf-next",
        "com.trae.app", "com.bytedance.trae", "com.trae.app.cn"
    ]
    init(client: HubClient) { self.client = client }

    func configure(enabled: Bool, glic: Bool, desktop: Bool) {
        queue.async { [self] in
            self.glic = glic
            self.desktop = desktop
            guard enabled, glic || desktop else { stop(); return }
            if !glic { active.removeValue(forKey: "web-glic") }
            if !desktop { active.removeValue(forKey: "desktop-ai") }
            guard timer == nil else { return }
            let clock = DispatchSource.makeTimerSource(queue: queue)
            clock.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(120))
            clock.setEventHandler { [weak self] in self?.scan() }
            timer = clock
            clock.resume()
        }
    }
    private func stop() {
        timer?.cancel()
        timer = nil
        active.removeAll()
        flush()
    }
    private func scan() {
        guard AXIsProcessTrusted() else { stop(); return }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier?.lowercased() else {
            flush(); return
        }
        let chrome = bundle == "com.google.chrome" && glic
        let source = chrome ? "web-glic" : "desktop-ai"
        guard chrome || (desktop && desktopIDs.contains(bundle)) else { active.removeAll(); flush(); return }
        active = active.filter { $0.key == source }
        let process = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(process, 0.08)
        if let object = attribute(process, kAXFocusedWindowAttribute), CFGetTypeID(object) == AXUIElementGetTypeID() {
            let window = object as! AXUIElement
            if let state = inspect(window, chrome: chrome) {
                active[source] = state == "idle" ? nil : (state, ProcessInfo.processInfo.systemUptime)
            }
        }  // A missing or timed-out AX response is an unknown observation.
        flush()
    }

    private func flush() {
        let now = ProcessInfo.processInfo.systemUptime
        active = active.filter { now - $0.value.observedAt < 20 }
        guard !sending else { return }
        let keys = Set(active.keys).union(sent.keys).sorted()
        guard let key = keys.first(where: { key in
            let state = active[key]?.state ?? "idle"
            guard let last = sent[key] else { return state != "idle" }
            return last.state != state || (state != "idle" && now - last.at >= 30)
        }) else { return }
        let state = active[key]?.state ?? "idle"
        // A busy POST can reach the hub even when its reply is lost. Keep idle owed until acknowledged.
        if sent[key] == nil { sent[key] = ("", now) }
        sending = true
        Task { [self] in
            let payload = ["source": key, "state": state, "detail": "AX presence"]
            let success = (try? await client.request("state", body: JSONEncoder().encode(payload))) != nil
            queue.async { [self] in
                sending = false
                if success {
                    sent[key] = state == "idle" ? nil : (state, ProcessInfo.processInfo.systemUptime)
                    flush()
                }
            }
        }
    }
    private func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }
    private func box(_ item: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let p = attribute(item, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(item, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: point, size: size)
    }
    private func inspect(_ window: AXUIElement, chrome: Bool) -> String? {
        let maxNodes = 300
        let end = ProcessInfo.processInfo.systemUptime + 0.65
        guard let windowBounds = box(window) else { return nil }
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
                     "AXDOMIdentifier", kAXURLAttribute, "AXHidden", kAXHelpAttribute]
        var nodes: [(AXUIElement, Bool)] = [(window, false)]
        var index = 0
        var thinking = false
        var incomplete = false
        while index < nodes.count, index < maxNodes {
            guard ProcessInfo.processInfo.systemUptime < end else { return nil }
            let (item, inherited) = nodes[index]
            index += 1
            var values: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(item, names as CFArray, [], &values)
            if status == .cannotComplete { incomplete = true }
            guard status == .success,
                  let fields = values as? [Any], fields.count == names.count else { continue }
            if fields[6] as? Bool == true { continue }
            func string(_ n: Int) -> String { (fields[n] as? String ?? "").lowercased() }
            let role = string(0)
            let identifier = string(3) + " " + string(4)
            let title = string(1), desc = string(2)
            let url = (fields[5] as? URL)?.absoluteString.lowercased() ?? string(5)
            let panel = ["axwindow","axgroup","axsplitgroup","axscrollarea","axwebarea","axdrawer"].contains(role)
            let document = URL(string: url)
            let internalGlic = ["chrome","chrome-untrusted"].contains(document?.scheme ?? "") && document?.host == "glic"
            let gemini = document?.host == "gemini.google.com"
            let glicURL = internalGlic || (gemini && document?.path.hasPrefix("/glic") == true)
            let panelName = [title, desc].contains { ["gemini in chrome","chrome 中的 gemini","gemini side panel","gemini 侧边栏"].contains($0) }
            let inGlic = inherited || glicURL || (panel && (identifier.contains("glic") || panelName))
            if chrome && role == "axwebarea", ["http","https"].contains(document?.scheme ?? ""),
               !glicURL && !(inherited && gemini) { continue }
            if !chrome || inGlic {
                var text = [title, desc, string(7)]
                if chrome && ["axstatictext","axstatusbar"].contains(role),
                   let value = attribute(item, kAXValueAttribute) as? String, value.count < 32 {
                    text.append(value.lowercased())
                }
                let labels = text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let stop = role == "axbutton" && labels.contains {
                    ["stop generating","stop response","stop responding","stop streaming","停止生成","停止回答","停止回复"].contains($0)
                    || (chrome && ["stop","停止"].contains($0))
                }
                let busy = chrome && (role == "axprogressindicator" || role == "axstatictext" || role == "axstatusbar") &&
                    labels.contains { ["thinking","thinking…","thinking...","思考中","思考中…","正在思考"].contains($0) }
                if stop || busy, let frame = box(item), !frame.isEmpty, windowBounds.intersects(frame) {
                    if stop { return ProcessInfo.processInfo.systemUptime < end ? "running" : nil }
                    thinking = true
                }
            }
            if ["axstatictext","axbutton","axtextfield","axtextarea","aximage"].contains(role) { continue }
            let remaining = maxNodes - nodes.count
            guard remaining > 0 else { incomplete = true; continue }
            var children: CFArray?
            if AXUIElementCopyAttributeValues(item, kAXVisibleChildrenAttribute as CFString, 0, remaining, &children) != .success {
                if AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, remaining, &children) == .cannotComplete {
                    incomplete = true
                }
            }
            for child in children as? [AXUIElement] ?? [] { nodes.append((child, inGlic)) }
        }
        guard ProcessInfo.processInfo.systemUptime < end else { return nil }
        return thinking ? "thinking" : (incomplete ? nil : "idle")
    }
}
