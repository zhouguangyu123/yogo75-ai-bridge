import AppKit
import ApplicationServices
import Carbon
import Darwin
import Foundation

// MARK: - Paths & Logging

private let bridgeRootURL: URL = {
    if let env = ProcessInfo.processInfo.environment["YOGO_BRIDGE_HOME"], !env.isEmpty {
        return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/YogoAIBridge", isDirectory: true)
}()
private let rulesURL = bridgeRootURL.appendingPathComponent("rules.json")
private let cmdURL = bridgeRootURL.appendingPathComponent("cmd.json")

private let logsDirURL: URL = {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}()
private let logURL = logsDirURL.appendingPathComponent("YogoAIBridge.log")
private let dumpURL = logsDirURL.appendingPathComponent("YogoAIBridge-ax-dump.txt")
private let popoverDumpURL = logsDirURL.appendingPathComponent("YogoAIBridge-popover-dump.txt")
private let cmdResultURL = logsDirURL.appendingPathComponent("YogoAIBridge-cmd-result.txt")

// Custom event source tag so synthesized shortcuts/clicks pass through our own tap
private let kSyntheticTag: Int64 = 0x593735 // "Y75"

// NX_SYSDEFINED media key codes
private let kNXKeySoundUp: Int = 0
private let kNXKeySoundDown: Int = 1
private let kNXKeyMute: Int = 7
private let kNXKeyStateDown: Int = 0x0A

private enum TargetAppKind: String {
    case antigravity = "Antigravity"
    case codex = "Codex"
}

private let logQueue = DispatchQueue(label: "io.github.zhouguangyu123.yogo75.log")
private let axQueue = DispatchQueue(label: "io.github.zhouguangyu123.yogo75.ax")

private func logMsg(_ message: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    let line = "[\(ts)] \(message)\n"
    logQueue.async {
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path),
               let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logURL)
            }
        }
    }
}

// MARK: - Hot-Reloadable Rules

private struct TierPatternRule: Codable {
    let tier: Int
    let tokens: [String]
    let substrings: [String]
}

private struct CloseMenuConfig: Codable {
    var antigravity: Bool
    var codex: Bool
}

private struct BridgeRules: Codable {
    var antigravityBundleIDs: [String]
    var codexBundleIDs: [String]
    var topKeyCode: Int64
    var bottomKeyCode: Int64
    var topAction: String
    var bottomAction: String
    var nonTargetSideKeyRestore: Bool
    var rotaryDebounceMs: Int
    var menuOpenDelayMs: Int
    var menuOpenGuardMs: Int
    var autoClosePopoverMs: Int
    var maxDepth: Int
    var maxNodes: Int
    var approveExact: [String]
    var approveContains: [String]
    var approveExclude: [String]
    var rejectExact: [String]
    var rejectContains: [String]
    var tierPatterns: [TierPatternRule]
    var allowModelPrefixInTierItems: Bool
    var useMouseClickFallback: Bool
    var closeMenuAfterSelect: CloseMenuConfig
    var webBrowserBundleIDs: [String]?
    var webHubURL: String?
    var webFocusFile: String?

    var effectiveWebBrowserBundleIDs: [String] {
        webBrowserBundleIDs ?? ["com.google.Chrome", "com.citrolabs.ego.lite"]
    }
    var effectiveWebHubURL: String {
        webHubURL ?? "http://127.0.0.1:17575"
    }
    var effectiveWebFocusFile: String {
        webFocusFile ?? "/tmp/yogo-web-active.json"
    }

    static let `default` = BridgeRules(
        antigravityBundleIDs: ["com.google.antigravity", "com.electron.antigravity-manager"],
        codexBundleIDs: ["com.openai.codex"],
        topKeyCode: Int64(kVK_ANSI_KeypadClear),
        bottomKeyCode: Int64(kVK_F13),
        topAction: "voice",
        bottomAction: "smart_send_or_stop",
        nonTargetSideKeyRestore: true,
        rotaryDebounceMs: 95,
        menuOpenDelayMs: 130,
        menuOpenGuardMs: 280,
        autoClosePopoverMs: 1500,
        maxDepth: 65,
        maxNodes: 12000,
        approveExact: [
            "批准", "允许", "允许一次", "继续", "同意", "运行", "执行", "确定", "确认",
            "proceed", "allow", "allow once", "approve", "accept", "accept all", "run", "confirm", "yes"
        ],
        approveContains: ["allow", "approve", "proceed", "accept", "允许", "批准", "继续"],
        approveExclude: [
            "始终允许", "总是允许", "always allow", "always approve",
            "拒绝", "不允许", "取消", "停止", "reject", "reject all", "deny", "decline", "cancel", "stop", "dismiss",
            "continue as a new conversation", "show in main conversation", "undo", "copy", "review", "running"
        ],
        rejectExact: ["拒绝", "不允许", "取消", "停止", "reject", "reject all", "deny", "decline", "cancel", "stop", "dismiss"],
        rejectContains: ["reject", "deny", "decline", "拒绝", "不允许"],
        tierPatterns: [
            TierPatternRule(tier: 0, tokens: ["low"], substrings: ["低", "(低)", "（低）"]),
            TierPatternRule(tier: 1, tokens: ["medium", "med"], substrings: ["中", "(中)", "（中）"]),
            TierPatternRule(tier: 2, tokens: ["high"], substrings: ["高", "(高)", "（高）"]),
            TierPatternRule(tier: 3, tokens: ["extra", "xhigh"], substrings: ["extra high", "xhigh", "超高", "极高"])
        ],
        allowModelPrefixInTierItems: true,
        useMouseClickFallback: true,
        closeMenuAfterSelect: CloseMenuConfig(antigravity: false, codex: false),
        webBrowserBundleIDs: ["com.google.Chrome", "com.citrolabs.ego.lite"],
        webHubURL: "http://127.0.0.1:17575",
        webFocusFile: "/tmp/yogo-web-active.json"
    )
}

private final class RulesManager {
    static let shared = RulesManager()
    private let lock = NSLock()
    private var cached: BridgeRules = .default
    private var lastMTime: Date?
    private var lastLoadedFromFile = false

    func current() -> BridgeRules {
        lock.lock()
        defer { lock.unlock() }
        reloadIfNeededLocked()
        return cached
    }

    func statusInfo() -> (loadedFromFile: Bool, mtime: String) {
        lock.lock()
        defer { lock.unlock() }
        reloadIfNeededLocked()
        let fmt = ISO8601DateFormatter()
        return (lastLoadedFromFile, lastMTime.map { fmt.string(from: $0) } ?? "none")
    }

    private func reloadIfNeededLocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: rulesURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return
        }
        if let prev = lastMTime, prev == mtime {
            return
        }
        do {
            let data = try Data(contentsOf: rulesURL)
            let decoded = try JSONDecoder().decode(BridgeRules.self, from: data)
            cached = decoded
            lastMTime = mtime
            lastLoadedFromFile = true
            logMsg("Reloaded rules.json (mtime=\(mtime))")
        } catch {
            logMsg("Failed to decode rules.json: \(error)")
        }
    }
}

// MARK: - AX Helpers

private struct AXNodeInfo {
    let element: AXUIElement
    let role: String
    let subrole: String
    let roleDesc: String
    let title: String
    let desc: String
    let value: String
    let combinedLabel: String
    let enabled: Bool
    let selected: Bool
    let markChar: String
    let frame: CGRect
    let actions: [String]
}

private struct AXScanResult {
    let nodes: [AXNodeInfo]
    let visited: Int
    let foundWebArea: Bool
}

private func axAttr(_ el: AXUIElement, _ attr: String) -> AnyObject? {
    var val: AnyObject?
    let err = AXUIElementCopyAttributeValue(el, attr as CFString, &val)
    return err == .success ? val : nil
}

private func axString(_ el: AXUIElement, _ attr: String) -> String {
    guard let val = axAttr(el, attr) else { return "" }
    if let s = val as? String { return s }
    if let n = val as? NSNumber { return n.stringValue }
    return ""
}

private func axBool(_ el: AXUIElement, _ attr: String, default def: Bool = false) -> Bool {
    guard let val = axAttr(el, attr) as? NSNumber else { return def }
    return val.boolValue
}

private func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint {
    guard let val = axAttr(el, attr) else { return .zero }
    var pt = CGPoint.zero
    if CFGetTypeID(val) == AXValueGetTypeID() {
        AXValueGetValue(val as! AXValue, .cgPoint, &pt)
    }
    return pt
}

private func axSize(_ el: AXUIElement, _ attr: String) -> CGSize {
    guard let val = axAttr(el, attr) else { return .zero }
    var sz = CGSize.zero
    if CFGetTypeID(val) == AXValueGetTypeID() {
        AXValueGetValue(val as! AXValue, .cgSize, &sz)
    }
    return sz
}

private func axActions(_ el: AXUIElement) -> [String] {
    var names: CFArray?
    let err = AXUIElementCopyActionNames(el, &names)
    guard err == .success, let arr = names as? [String] else { return [] }
    return arr
}

private func gatherStaticText(_ el: AXUIElement, depth: Int = 0) -> String {
    if depth > 4 { return "" }
    let role = axString(el, kAXRoleAttribute)
    var parts: [String] = []
    let t = axString(el, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
    let d = axString(el, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
    let v = axString(el, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty { parts.append(t) }
    if !d.isEmpty && d != t { parts.append(d) }
    if (role == kAXStaticTextRole as String || role == kAXButtonRole as String || role == kAXMenuItemRole as String || role == kAXGroupRole as String),
       !v.isEmpty && v != t && v != d {
        parts.append(v)
    }
    if let children = axAttr(el, kAXChildrenAttribute) as? [AXUIElement], children.count <= 16 {
        for child in children {
            let sub = gatherStaticText(child, depth: depth + 1)
            if !sub.isEmpty { parts.append(sub) }
        }
    }
    var seen = Set<String>()
    let deduped = parts.filter { seen.insert($0).inserted }
    return deduped.joined(separator: " ")
}

private func enableElectronAX(_ appEl: AXUIElement) {
    AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
}

private func warmUpTargetApps(rules: BridgeRules) {
    let antigravitySet = Set(rules.antigravityBundleIDs)
    let codexSet = Set(rules.codexBundleIDs)
    for app in NSWorkspace.shared.runningApplications {
        guard let bid = app.bundleIdentifier else { continue }
        if antigravitySet.contains(bid) || codexSet.contains(bid) {
            enableElectronAX(AXUIElementCreateApplication(app.processIdentifier))
        }
    }
}

private func isInteractiveRoleOrAction(role: String, roleDesc: String, actions: [String]) -> Bool {
    if role == (kAXButtonRole as String) ||
       role == (kAXMenuItemRole as String) ||
       role == (kAXRadioButtonRole as String) ||
       role == (kAXCheckBoxRole as String) ||
       role == (kAXPopUpButtonRole as String) ||
       role == (kAXSliderRole as String) ||
       role == "AXMenuButton" ||
       role == "AXLink" {
        return true
    }
    if actions.contains(kAXPressAction as String) {
        return true
    }
    if role == (kAXGroupRole as String) {
        let rd = roleDesc.lowercased()
        if rd.contains("button") || rd.contains("menu") || rd.contains("radio") || rd.contains("tab") || rd.contains("option") {
            return true
        }
    }
    return false
}

private func collectAXNodes(pid: pid_t, maxDepth: Int, maxNodes: Int) -> AXScanResult {
    let appEl = AXUIElementCreateApplication(pid)
    enableElectronAX(appEl)

    var roots: [AXUIElement] = []
    if let focusedWin = axAttr(appEl, kAXFocusedWindowAttribute) {
        roots.append(focusedWin as! AXUIElement)
    }
    if let wins = axAttr(appEl, kAXWindowsAttribute) as? [AXUIElement] {
        for w in wins where !roots.contains(where: { CFEqual($0, w) }) {
            roots.append(w)
        }
    }
    if roots.isEmpty {
        roots.append(appEl)
    }

    var results: [AXNodeInfo] = []
    // Push children in normal order so popLast() visits last children first (React Portals, bottom composer, popovers).
    var stack: [(AXUIElement, Int)] = roots.reversed().map { ($0, 0) }
    var visited = 0
    var foundWebArea = false

    while let (el, depth) = stack.popLast() {
        if visited >= maxNodes { break }
        visited += 1

        let role = axString(el, kAXRoleAttribute)
        if role == "AXWebArea" { foundWebArea = true }
        let subrole = axString(el, kAXSubroleAttribute)
        let roleDesc = axString(el, kAXRoleDescriptionAttribute)
        let title = axString(el, kAXTitleAttribute)
        let desc = axString(el, kAXDescriptionAttribute)
        let value = axString(el, kAXValueAttribute)
        let enabled = axBool(el, kAXEnabledAttribute, default: true)
        let selected = axBool(el, kAXSelectedAttribute, default: false)
        let markChar = axString(el, kAXMenuItemMarkCharAttribute)
        let pos = axPoint(el, kAXPositionAttribute)
        let sz = axSize(el, kAXSizeAttribute)
        let frame = CGRect(origin: pos, size: sz)
        let actions = axActions(el)

        let isInteractive = isInteractiveRoleOrAction(role: role, roleDesc: roleDesc, actions: actions)
        let isShortStatic = (role == (kAXStaticTextRole as String)) && frame.width > 1 && frame.height > 1 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 60

        if isInteractive || isShortStatic || !title.isEmpty || !desc.isEmpty {
            let combined: String
            if isInteractive {
                combined = gatherStaticText(el)
            } else {
                combined = [title, desc, value].filter { !$0.isEmpty }.joined(separator: " ")
            }
            let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty || isInteractive {
                results.append(AXNodeInfo(
                    element: el,
                    role: role,
                    subrole: subrole,
                    roleDesc: roleDesc,
                    title: title,
                    desc: desc,
                    value: value,
                    combinedLabel: trimmed,
                    enabled: enabled,
                    selected: selected,
                    markChar: markChar,
                    frame: frame,
                    actions: actions
                ))
            }
        }

        if depth < maxDepth, let children = axAttr(el, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children {
                stack.append((child, depth + 1))
            }
        }
    }
    return AXScanResult(nodes: results, visited: visited, foundWebArea: foundWebArea)
}

private func isClickable(_ node: AXNodeInfo) -> Bool {
    guard node.enabled else { return false }
    if node.frame.width < 12 || node.frame.height < 12 { return false }
    return isInteractiveRoleOrAction(role: node.role, roleDesc: node.roleDesc, actions: node.actions)
}

private func isPickableTarget(_ node: AXNodeInfo, allowStaticText: Bool) -> Bool {
    if isClickable(node) { return true }
    if allowStaticText && node.enabled && node.frame.width > 1 && node.frame.height > 1 && node.role == (kAXStaticTextRole as String) {
        return true
    }
    return false
}

private func lockScreenNative() {
    typealias LockFn = @convention(c) () -> Void
    if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
       let sym = dlsym(handle, "SACLockScreenImmediate") {
        let fn = unsafeBitCast(sym, to: LockFn.self)
        logMsg("Non-target bottom key -> SACLockScreenImmediate()")
        fn()
        return
    }
    logMsg("Non-target bottom key -> fallback pmset displaysleepnow")
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    proc.arguments = ["displaysleepnow"]
    try? proc.run()
}

// MARK: - Key & Mouse Synthesis

private func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
    guard let src = CGEventSource(stateID: .hidSystemState) else { return }
    let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true)
    let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
    down?.flags = flags
    up?.flags = flags
    down?.setIntegerValueField(.eventSourceUserData, value: kSyntheticTag)
    up?.setIntegerValueField(.eventSourceUserData, value: kSyntheticTag)
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)
    logMsg("Synthesized keyCode=\(keyCode) flags=\(flags.rawValue)")
}

private func syntheticMouseClick(at point: CGPoint) {
    let savedLoc = CGEvent(source: nil)?.location
    guard let src = CGEventSource(stateID: .hidSystemState) else { return }
    let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
    let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
    let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
    move?.setIntegerValueField(.eventSourceUserData, value: kSyntheticTag)
    down?.setIntegerValueField(.eventSourceUserData, value: kSyntheticTag)
    up?.setIntegerValueField(.eventSourceUserData, value: kSyntheticTag)
    move?.post(tap: .cghidEventTap)
    down?.post(tap: .cghidEventTap)
    up?.post(tap: .cghidEventTap)
    if let savedLoc = savedLoc {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            CGWarpMouseCursorPosition(savedLoc)
        }
    }
}

private func activateElement(_ node: AXNodeInfo, label: String, useMouseFallback: Bool) -> Bool {
    if node.actions.contains(kAXPressAction as String) ||
       node.role == (kAXButtonRole as String) ||
       node.role == (kAXMenuItemRole as String) ||
       node.role == (kAXRadioButtonRole as String) ||
       node.role == (kAXCheckBoxRole as String) ||
       node.role == (kAXPopUpButtonRole as String) {
        let err = AXUIElementPerformAction(node.element, kAXPressAction as CFString)
        if err == .success {
            logMsg("AXPress '\(label)' role=\(node.role) title='\(node.combinedLabel)' frame=\(Int(node.frame.minX)),\(Int(node.frame.minY)) OK")
            return true
        }
        logMsg("AXPress '\(label)' role=\(node.role) title='\(node.combinedLabel)' err=\(err.rawValue)")
    }

    if useMouseFallback && node.frame.width > 2 && node.frame.height > 2 {
        let center = CGPoint(x: node.frame.midX, y: node.frame.midY)
        syntheticMouseClick(at: center)
        logMsg("MouseClick '\(label)' role=\(node.role) title='\(node.combinedLabel)' at=(\(Int(center.x)),\(Int(center.y)))")
        return true
    }
    return false
}

// MARK: - AI Action Controller

private final class AIActionController {
    private var lastKnownTierByPID: [pid_t: Int] = [:]
    private var lastMenuOpenAttempt: CFAbsoluteTime = 0
    private var autoCloseWorkItem: DispatchWorkItem?
    private var cachedSliderByPID: [pid_t: AXNodeInfo] = [:]
    private var axEnabledPIDs: Set<pid_t> = []
    private var menuOpenInFlightByPID: Set<pid_t> = []
    private var pendingDeltaByPID: [pid_t: Int] = [:]

    private static let sliderNonContainerRoles: Set<String> = [
        kAXStaticTextRole as String,
        kAXImageRole as String,
        kAXButtonRole as String,
        kAXCheckBoxRole as String,
        kAXRadioButtonRole as String,
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXScrollBarRole as String,
        kAXMenuItemRole as String,
        "AXHeading",
        "AXLink",
        "AXSplitter"
    ]

    private func liveCachedSlider(pid: pid_t) -> AXNodeInfo? {
        guard let cached = cachedSliderByPID[pid] else { return nil }
        let el = cached.element
        guard axString(el, kAXRoleAttribute) == (kAXSliderRole as String),
              axBool(el, kAXEnabledAttribute, default: false),
              readSliderDouble(el) != nil else {
            cachedSliderByPID.removeValue(forKey: pid)
            return nil
        }
        let sz = axSize(el, kAXSizeAttribute)
        guard sz.width >= 40 && sz.height >= 8 else {
            cachedSliderByPID.removeValue(forKey: pid)
            return nil
        }
        let pos = axPoint(el, kAXPositionAttribute)
        let refreshed = AXNodeInfo(
            element: el,
            role: cached.role,
            subrole: cached.subrole,
            roleDesc: cached.roleDesc,
            title: cached.title,
            desc: cached.desc,
            value: cached.value,
            combinedLabel: cached.combinedLabel,
            enabled: true,
            selected: cached.selected,
            markChar: cached.markChar,
            frame: CGRect(origin: pos, size: sz),
            actions: cached.actions
        )
        cachedSliderByPID[pid] = refreshed
        return refreshed
    }

    private func findReasoningSliderFast(pid: pid_t, maxDepth: Int, maxNodes: Int = 12000) -> (slider: AXNodeInfo?, visited: Int) {
        let appEl = AXUIElementCreateApplication(pid)
        if !axEnabledPIDs.contains(pid) {
            enableElectronAX(appEl)
            axEnabledPIDs.insert(pid)
        }

        var roots: [AXUIElement] = []
        if let focusedWin = axAttr(appEl, kAXFocusedWindowAttribute) {
            roots.append(focusedWin as! AXUIElement)
        }
        if let wins = axAttr(appEl, kAXWindowsAttribute) as? [AXUIElement] {
            for w in wins where !roots.contains(where: { CFEqual($0, w) }) {
                roots.append(w)
            }
        }
        if roots.isEmpty {
            roots.append(appEl)
        }

        var stack: [(AXUIElement, Int)] = roots.reversed().map { ($0, 0) }
        var visited = 0
        let sliderRole = kAXSliderRole as String

        while let (el, depth) = stack.popLast() {
            if visited >= maxNodes { break }
            visited += 1

            let role = axString(el, kAXRoleAttribute)
            if role == sliderRole {
                let enabled = axBool(el, kAXEnabledAttribute, default: false)
                let pos = axPoint(el, kAXPositionAttribute)
                let sz = axSize(el, kAXSizeAttribute)
                let frame = CGRect(origin: pos, size: sz)
                if enabled && frame.width >= 40 && frame.height >= 8 {
                    let title = axString(el, kAXTitleAttribute)
                    let desc = axString(el, kAXDescriptionAttribute)
                    let value = axString(el, kAXValueAttribute)
                    let combined = [title, desc, value].filter { !$0.isEmpty }.joined(separator: " ")
                    let info = AXNodeInfo(
                        element: el,
                        role: role,
                        subrole: "",
                        roleDesc: "",
                        title: title,
                        desc: desc,
                        value: value,
                        combinedLabel: combined,
                        enabled: true,
                        selected: false,
                        markChar: "",
                        frame: frame,
                        actions: []
                    )
                    return (info, visited)
                }
            }

            if depth < maxDepth && !Self.sliderNonContainerRoles.contains(role),
               let children = axAttr(el, kAXChildrenAttribute) as? [AXUIElement] {
                for child in children {
                    stack.append((child, depth + 1))
                }
            }
        }
        return (nil, visited)
    }

    private func cancelAutoClose() {
        autoCloseWorkItem?.cancel()
        autoCloseWorkItem = nil
    }

    private func scheduleAutoClose(pid: pid_t, rules: BridgeRules) {
        cancelAutoClose()
        guard rules.autoClosePopoverMs > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let stillOpen = self.liveCachedSlider(pid: pid) != nil ||
                self.findReasoningSliderFast(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes).slider != nil
            if stillOpen {
                self.cachedSliderByPID.removeValue(forKey: pid)
                postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
                logMsg("Auto-closed reasoning popover via Esc")
            }
        }
        autoCloseWorkItem = work
        axQueue.asyncAfter(deadline: .now() + Double(rules.autoClosePopoverMs) / 1000.0, execute: work)
    }

    func triggerApprove(pid: pid_t, kind: TargetAppKind) -> String {
        let rules = RulesManager.shared.current()
        let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
        let clickable = scan.nodes.filter { isClickable($0) && !$0.combinedLabel.isEmpty }
        let excludes = rules.approveExclude.map { $0.lowercased() }
        let exacts = Set(rules.approveExact.map { $0.lowercased() })
        let contains = rules.approveContains.map { $0.lowercased() }

        let tier1Matches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            if excludes.contains(where: { lower.contains($0) }) { return false }
            if exacts.contains(lower) { return true }
            return exacts.contains(where: { kw in
                lower == kw || lower.hasPrefix(kw + " ") || lower.hasPrefix(kw + "(") || lower.hasPrefix(kw + "（")
            })
        }

        if let best = tier1Matches.max(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
            _ = activateElement(best, label: "Approve(\(kind.rawValue))", useMouseFallback: rules.useMouseClickFallback)
            return "Approve(\(kind.rawValue)): clicked '\(best.combinedLabel)'"
        }

        let tier2Matches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            if excludes.contains(where: { lower.contains($0) }) { return false }
            return contains.contains(where: { lower.contains($0) })
        }
        if let best = tier2Matches.max(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
            _ = activateElement(best, label: "ApproveTier2(\(kind.rawValue))", useMouseFallback: rules.useMouseClickFallback)
            return "ApproveTier2(\(kind.rawValue)): clicked '\(best.combinedLabel)'"
        }

        let sample = clickable.map { $0.combinedLabel }.filter { $0.count <= 40 }.prefix(20)
        let msg = "Approve(\(kind.rawValue)): no match (visited=\(scan.visited) webArea=\(scan.foundWebArea) clickable=\(clickable.count)) sample=\(Array(sample))"
        logMsg(msg)
        return msg
    }

    func triggerRejectOrCancel(pid: pid_t, kind: TargetAppKind) -> String {
        let rules = RulesManager.shared.current()
        let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
        let clickable = scan.nodes.filter { isClickable($0) && !$0.combinedLabel.isEmpty }
        let exacts = Set(rules.rejectExact.map { $0.lowercased() })
        let contains = rules.rejectContains.map { $0.lowercased() }

        let matches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            if exacts.contains(lower) { return true }
            if exacts.contains(where: { kw in lower.hasPrefix(kw + " ") || lower.hasPrefix(kw + "(") || lower.hasPrefix(kw + "（") }) {
                return true
            }
            return contains.contains(where: { lower.contains($0) })
        }

        if let best = matches.max(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
            _ = activateElement(best, label: "Reject(\(kind.rawValue))", useMouseFallback: rules.useMouseClickFallback)
            return "Reject(\(kind.rawValue)): clicked '\(best.combinedLabel)'"
        }

        switch kind {
        case .antigravity:
            let msg = "Reject(Antigravity): no button found (visited=\(scan.visited) webArea=\(scan.foundWebArea) clickable=\(clickable.count)), sending Ctrl+C"
            logMsg(msg)
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_C), flags: .maskControl)
            return msg
        case .codex:
            let msg = "Reject(Codex): no button found (visited=\(scan.visited) webArea=\(scan.foundWebArea) clickable=\(clickable.count)), sending Esc"
            logMsg(msg)
            postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
            return msg
        }
    }

    func triggerVoice(pid: pid_t, kind: TargetAppKind) -> String {
        let rules = RulesManager.shared.current()
        switch kind {
        case .antigravity:
            logMsg("Voice(Antigravity): sending Ctrl+M")
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_M), flags: .maskControl)
            return "Voice(Antigravity): sent Ctrl+M"
        case .codex:
            let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            let voiceHints = ["voice", "dictat", "microphone", "语音", "听写", "麦克风"]
            let matches = scan.nodes.filter { node in
                guard isClickable(node) && !node.combinedLabel.isEmpty else { return false }
                let lower = node.combinedLabel.lowercased()
                return voiceHints.contains(where: { lower.contains($0) })
            }
            if let btn = matches.max(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
                _ = activateElement(btn, label: "Voice(Codex)", useMouseFallback: true)
                return "Voice(Codex): clicked '\(btn.combinedLabel)'"
            }
            logMsg("Voice(Codex): voice button not found, sending Ctrl+M")
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_M), flags: .maskControl)
            return "Voice(Codex): sent Ctrl+M"
        }
    }

    func triggerSmartSendOrStop(pid: pid_t, kind: TargetAppKind) -> String {
        let rules = RulesManager.shared.current()
        let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
        let stopKeywords = ["cancel (⌃c)", "cancel", "stop", "停止", "取消生成", "reject", "deny", "拒绝", "不允许"]
        let stopExcludes = ["find", "关闭", "close", "no results", "search", "匹配"]
        let clickable = scan.nodes.filter {
            $0.role == (kAXButtonRole as String) && isClickable($0) && !$0.combinedLabel.isEmpty
        }
        let matches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            if stopExcludes.contains(where: { lower.contains($0) }) { return false }
            return stopKeywords.contains(where: { kw in
                lower == kw || lower.hasPrefix(kw + " ") || lower.hasPrefix(kw + "(") || lower.hasPrefix(kw + "（")
            })
        }

        if let best = matches.max(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
            let ok = activateElement(best, label: "SmartStop(\(kind.rawValue))", useMouseFallback: rules.useMouseClickFallback)
            if !ok {
                if kind == .antigravity {
                    postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_C), flags: .maskControl)
                } else {
                    postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
                }
            }
            return "SmartStop(\(kind.rawValue)): triggered '\(best.combinedLabel)'"
        }

        logMsg("SmartSend(\(kind.rawValue)): idle -> sending Return")
        postKeyCombo(keyCode: CGKeyCode(kVK_Return), flags: [])
        return "SmartSend(\(kind.rawValue)): sent Return"
    }

    func runNamedAction(_ name: String, pid: pid_t, kind: TargetAppKind) -> String {
        switch name.lowercased() {
        case "voice":
            return triggerVoice(pid: pid, kind: kind)
        case "smart_send_or_stop":
            return triggerSmartSendOrStop(pid: pid, kind: kind)
        case "approve":
            return triggerApprove(pid: pid, kind: kind)
        case "reject":
            return triggerRejectOrCancel(pid: pid, kind: kind)
        case "cancel":
            if kind == .antigravity {
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_C), flags: .maskControl)
                return "Cancel(Antigravity): sent Ctrl+C"
            } else {
                postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
                return "Cancel(Codex): sent Esc"
            }
        case "new_chat":
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_N), flags: .maskCommand)
            return "NewChat(\(kind.rawValue)): sent Cmd+N"
        case "switch_chat":
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_K), flags: .maskCommand)
            return "SwitchChat(\(kind.rawValue)): sent Cmd+K"
        case "toggle_sidebar":
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_B), flags: .maskCommand)
            return "ToggleSidebar(\(kind.rawValue)): sent Cmd+B"
        case "side_question":
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_E), flags: .maskCommand)
            return "SideQuestion(\(kind.rawValue)): sent Cmd+E"
        case "toggle_model":
            return toggleModelSelector(pid: pid, kind: kind)
        default:
            logMsg("Unknown named action '\(name)'")
            return "Unknown action '\(name)'"
        }
    }

    func toggleModelSelector(pid: pid_t, kind: TargetAppKind) -> String {
        cancelAutoClose()
        cachedSliderByPID.removeValue(forKey: pid)
        menuOpenInFlightByPID.remove(pid)
        pendingDeltaByPID.removeValue(forKey: pid)
        let rules = RulesManager.shared.current()
        switch kind {
        case .antigravity:
            logMsg("ToggleModelSelector(Antigravity): sending Cmd+/")
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Slash), flags: .maskCommand)
            return "ToggleModelSelector(Antigravity): sent Cmd+/"
        case .codex:
            let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            if let btn = findComposerSelectorButton(in: scan.nodes) {
                _ = activateElement(btn, label: "ToggleModelSelector(Codex)", useMouseFallback: rules.useMouseClickFallback)
                return "ToggleModelSelector(Codex): clicked '\(btn.combinedLabel)'"
            } else {
                logMsg("ToggleModelSelector(Codex): selector button not found (visited=\(scan.visited) webArea=\(scan.foundWebArea)), fallback Cmd+/")
                postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Slash), flags: .maskCommand)
                return "ToggleModelSelector(Codex): fallback Cmd+/"
            }
        }
    }

    func findReasoningSlider(in nodes: [AXNodeInfo]) -> AXNodeInfo? {
        let sliders = nodes.filter {
            $0.role == (kAXSliderRole as String) && $0.enabled && $0.frame.width >= 40 && $0.frame.height >= 8
        }
        if let preferred = sliders.first(where: {
            let l = $0.combinedLabel.lowercased()
            return l.contains("推理") || l.contains("thinking") || l.contains("reasoning") || l.contains("effort")
        }) {
            return preferred
        }
        return sliders.first
    }

    private func readSliderDouble(_ el: AXUIElement) -> Double? {
        if let n = axAttr(el, kAXValueAttribute) as? NSNumber {
            return n.doubleValue
        }
        let s = axString(el, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(s)
    }

    private func stepAXSlider(
        _ slider: AXNodeInfo,
        delta: Int,
        composerBtn: AXNodeInfo?,
        pid: pid_t,
        kind: TargetAppKind,
        rules: BridgeRules,
        startTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent(),
        source: String = "scan"
    ) -> String {
        let el = slider.element
        var cur = readSliderDouble(el)
        if cur == nil {
            let parts = slider.combinedLabel.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
            if let lastNum = parts.last, let d = Double(lastNum) {
                cur = d
            } else if let cb = composerBtn, let t = classifyTier(cb.combinedLabel, rules: rules) {
                cur = Double(t)
            }
        }
        let curVal = cur ?? Double(lastKnownTierByPID[pid] ?? 1)
        let minVal = (axAttr(el, kAXMinValueAttribute) as? NSNumber)?.doubleValue ?? 0.0
        var maxVal = (axAttr(el, kAXMaxValueAttribute) as? NSNumber)?.doubleValue ?? 3.0
        if maxVal <= minVal { maxVal = 3.0 }

        let roundedCur = round(curVal)
        let targetVal = max(minVal, min(maxVal, roundedCur + Double(delta)))

        if targetVal == roundedCur {
            lastKnownTierByPID[pid] = Int(roundedCur)
            scheduleAutoClose(pid: pid, rules: rules)
            let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000)
            let msg = "Slider(\(kind.rawValue)): at boundary \(Int(roundedCur)) src=\(source) \(elapsedMs)ms (min=\(Int(minVal)), max=\(Int(maxVal)))"
            logMsg(msg)
            return msg
        }

        var methodUsed = "none"
        var axActionDispatched = false
        var afterVal = readSliderDouble(el)
        let stepsNeeded = Int(abs(targetVal - roundedCur))
        let actionName = (targetVal > roundedCur ? kAXIncrementAction : kAXDecrementAction) as CFString
        let stepLabel = targetVal > roundedCur ? "AXIncrement" : "AXDecrement"

        func pollUntilTarget(maxMs: Int = 120, stepMs: Int = 10) -> Double? {
            var latest = readSliderDouble(el)
            if let v = latest, round(v) == targetVal { return v }
            let iters = max(1, maxMs / stepMs)
            for _ in 0..<iters {
                Thread.sleep(forTimeInterval: Double(stepMs) / 1000.0)
                latest = readSliderDouble(el)
                if let v = latest, round(v) == targetVal { return v }
            }
            return latest
        }

        // 1. Primary (idempotent): set absolute AXValue directly so there is zero double-jump risk
        if AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, NSNumber(value: targetVal)) == .success {
            afterVal = pollUntilTarget(maxMs: 120, stepMs: 10)
            if let av = afterVal, round(av) == targetVal {
                methodUsed = "AXValue"
            }
        }

        // 2. Secondary: AXIncrement / AXDecrement (never fall through to relative ArrowKey once dispatched)
        if methodUsed == "none" {
            var okCount = 0
            for idx in 0..<stepsNeeded {
                if AXUIElementPerformAction(el, actionName) == .success {
                    okCount += 1
                    axActionDispatched = true
                    if idx + 1 < stepsNeeded {
                        Thread.sleep(forTimeInterval: 0.015)
                    }
                }
            }
            if axActionDispatched {
                afterVal = pollUntilTarget(maxMs: 120, stepMs: 10)
                methodUsed = stepsNeeded > 1 ? "\(stepLabel)x\(okCount)" : stepLabel
            }
        }

        // 3. Focus slider + Left/Right arrow key (only if both AXValue and AXIncrement/AXDecrement failed)
        if methodUsed == "none" && !axActionDispatched {
            _ = AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.02)
            postKeyCombo(keyCode: delta > 0 ? CGKeyCode(kVK_RightArrow) : CGKeyCode(kVK_LeftArrow), flags: [])
            Thread.sleep(forTimeInterval: 0.03)
            afterVal = readSliderDouble(el)
            if let av = afterVal, round(av) == targetVal {
                methodUsed = "ArrowKey"
            }
        }

        // 4. Proportional track mouse click fallback
        if methodUsed == "none" && !axActionDispatched && rules.useMouseClickFallback {
            let ratio = (targetVal - minVal) / max(1.0, maxVal - minVal)
            let usableW = max(10.0, slider.frame.width - 20.0)
            let clickX = slider.frame.minX + 10.0 + usableW * ratio
            let clickY = slider.frame.midY
            syntheticMouseClick(at: CGPoint(x: clickX, y: clickY))
            Thread.sleep(forTimeInterval: 0.03)
            afterVal = readSliderDouble(el)
            methodUsed = "TrackClick(\(Int(clickX)),\(Int(clickY)))"
        }

        if methodUsed == "none" {
            cachedSliderByPID.removeValue(forKey: pid)
        }

        let finalInt = Int(round(afterVal ?? targetVal))
        lastKnownTierByPID[pid] = finalInt
        scheduleAutoClose(pid: pid, rules: rules)
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000)
        let msg = "Slider(\(kind.rawValue)): \(Int(roundedCur))->\(Int(targetVal)) after=\(afterVal.map { String(Int(round($0))) } ?? "nil") method=\(methodUsed) src=\(source) \(elapsedMs)ms min=\(Int(minVal)) max=\(Int(maxVal))"
        logMsg(msg)
        return msg
    }

    private func completeAntigravityMenuOpen(
        pid: pid_t,
        kind: TargetAppKind,
        rules: BridgeRules,
        t0: CFAbsoluteTime,
        attempt: Int,
        completion: ((String) -> Void)?
    ) {
        let delaySec = Double(rules.menuOpenDelayMs) / 1000.0
        axQueue.asyncAfter(deadline: .now() + delaySec) { [weak self] in
            guard let self = self else { return }
            let hit = self.findReasoningSliderFast(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            if let slider = hit.slider {
                self.menuOpenInFlightByPID.remove(pid)
                let totalDelta = self.pendingDeltaByPID.removeValue(forKey: pid) ?? 0
                let effectiveDelta = totalDelta == 0 ? 1 : totalDelta
                self.cachedSliderByPID[pid] = slider
                let res = self.stepAXSlider(slider, delta: effectiveDelta, composerBtn: nil, pid: pid, kind: kind, rules: rules, startTime: t0, source: "open\(attempt)(\(hit.visited))")
                completion?(res)
                return
            }

            if attempt == 1 {
                self.completeAntigravityMenuOpen(pid: pid, kind: kind, rules: rules, t0: t0, attempt: 2, completion: completion)
                return
            }

            self.menuOpenInFlightByPID.remove(pid)
            let totalDelta = self.pendingDeltaByPID.removeValue(forKey: pid) ?? 0
            let effectiveDelta = totalDelta == 0 ? 1 : totalDelta
            let afterScan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            let afterComposer = self.findComposerSelectorButton(in: afterScan.nodes)

            if let slider = self.findReasoningSlider(in: afterScan.nodes) {
                self.cachedSliderByPID[pid] = slider
                let res = self.stepAXSlider(slider, delta: effectiveDelta, composerBtn: afterComposer, pid: pid, kind: kind, rules: rules, startTime: t0, source: "fallbackScan")
                completion?(res)
                return
            }

            let afterCandidates = self.findVisibleTierItems(in: afterScan.nodes, rules: rules, composerBtn: afterComposer)
            let afterTiers = Set(afterCandidates.map { $0.tier })
            if afterTiers.count >= 2 {
                let res = self.applyTierStep(candidates: afterCandidates, composerBtn: afterComposer, pid: pid, kind: kind, delta: effectiveDelta, rules: rules)
                completion?(res)
            } else {
                let shortLabels = afterScan.nodes
                    .filter { isPickableTarget($0, allowStaticText: true) && !$0.combinedLabel.isEmpty && $0.combinedLabel.count <= 45 }
                    .map { "\($0.role):'\($0.combinedLabel)'" }
                    .prefix(25)
                let msg = "StepReasoning(\(kind.rawValue)): menu opened but no slider/<2 tiers found (visited=\(afterScan.visited) webArea=\(afterScan.foundWebArea) found=\(afterTiers.sorted())) sample=\(Array(shortLabels))"
                logMsg(msg)
                completion?(msg)
            }
        }
    }

    func stepReasoningLevel(pid: pid_t, kind: TargetAppKind, delta: Int, completion: ((String) -> Void)? = nil) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let rules = RulesManager.shared.current()

        // Fast path 1: active cached slider handle (0 tree scans)
        if let cached = liveCachedSlider(pid: pid) {
            menuOpenInFlightByPID.remove(pid)
            let combinedDelta = delta + (pendingDeltaByPID.removeValue(forKey: pid) ?? 0)
            let res = stepAXSlider(cached, delta: combinedDelta, composerBtn: nil, pid: pid, kind: kind, rules: rules, startTime: t0, source: "cache")
            completion?(res)
            return
        }

        // Fast path 2: menu open already in-flight -> coalesce rapid knob ticks
        if menuOpenInFlightByPID.contains(pid) {
            pendingDeltaByPID[pid, default: 0] += delta
            let msg = "StepReasoning(\(kind.rawValue)): menu open in-flight, queued delta=\(delta) pending=\(pendingDeltaByPID[pid] ?? 0)"
            logMsg(msg)
            completion?("queued")
            return
        }

        // Fast path 3: popover open but not cached yet (lightweight reverse-DFS)
        let fast = findReasoningSliderFast(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
        if let slider = fast.slider {
            cachedSliderByPID[pid] = slider
            let res = stepAXSlider(slider, delta: delta, composerBtn: nil, pid: pid, kind: kind, rules: rules, startTime: t0, source: "fast(\(fast.visited))")
            completion?(res)
            return
        }

        // Popover closed path
        if kind == .antigravity {
            let now = CFAbsoluteTimeGetCurrent()
            let guardSec = Double(rules.menuOpenGuardMs) / 1000.0
            if now - lastMenuOpenAttempt < guardSec {
                pendingDeltaByPID[pid, default: 0] += delta
                let msg = "StepReasoning(\(kind.rawValue)): menu open guard active, queued delta=\(delta) pending=\(pendingDeltaByPID[pid] ?? 0)"
                logMsg(msg)
                completion?("queued")
                return
            }
            lastMenuOpenAttempt = now
            menuOpenInFlightByPID.insert(pid)
            pendingDeltaByPID[pid] = delta
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Slash), flags: .maskCommand)
            completeAntigravityMenuOpen(pid: pid, kind: kind, rules: rules, t0: t0, attempt: 1, completion: completion)
            return
        }

        // Codex fallback path: full scan for tier pills/button
        let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
        let composerBtn = findComposerSelectorButton(in: scan.nodes)

        if let slider = findReasoningSlider(in: scan.nodes) {
            cachedSliderByPID[pid] = slider
            let res = stepAXSlider(slider, delta: delta, composerBtn: composerBtn, pid: pid, kind: kind, rules: rules, startTime: t0, source: "scan")
            completion?(res)
            return
        }

        let openCandidates = findVisibleTierItems(in: scan.nodes, rules: rules, composerBtn: composerBtn)
        let distinctTiers = Set(openCandidates.map { $0.tier })

        if distinctTiers.count >= 2 {
            let res = applyTierStep(candidates: openCandidates, composerBtn: composerBtn, pid: pid, kind: kind, delta: delta, rules: rules)
            completion?(res)
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        let guardSec = Double(rules.menuOpenGuardMs) / 1000.0
        if now - lastMenuOpenAttempt < guardSec {
            let msg = "StepReasoning(\(kind.rawValue)): menu open in-flight, ignoring duplicate tick"
            logMsg(msg)
            completion?(msg)
            return
        }
        lastMenuOpenAttempt = now

        if let currentBtn = composerBtn, let tier = classifyTier(currentBtn.combinedLabel, rules: rules) {
            lastKnownTierByPID[pid] = tier
            logMsg("Detected current tier=\(tier) from composer button '\(currentBtn.combinedLabel)'")
        }

        if let btn = findReasoningOrModelButton(in: scan.nodes) {
            _ = activateElement(btn, label: "OpenReasoningMenu(Codex)", useMouseFallback: rules.useMouseClickFallback)
        } else {
            postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_Slash), flags: .maskCommand)
        }

        let delaySec = Double(rules.menuOpenDelayMs) / 1000.0
        axQueue.asyncAfter(deadline: .now() + delaySec) { [weak self] in
            guard let self = self else { return }
            let afterScan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            let afterComposer = self.findComposerSelectorButton(in: afterScan.nodes)

            if let slider = self.findReasoningSlider(in: afterScan.nodes) {
                self.cachedSliderByPID[pid] = slider
                let res = self.stepAXSlider(slider, delta: delta, composerBtn: afterComposer, pid: pid, kind: kind, rules: rules, startTime: t0, source: "codexScan")
                completion?(res)
                return
            }

            let afterCandidates = self.findVisibleTierItems(in: afterScan.nodes, rules: rules, composerBtn: afterComposer)
            let afterTiers = Set(afterCandidates.map { $0.tier })
            if afterTiers.count >= 2 {
                let res = self.applyTierStep(candidates: afterCandidates, composerBtn: afterComposer, pid: pid, kind: kind, delta: delta, rules: rules)
                completion?(res)
            } else {
                let shortLabels = afterScan.nodes
                    .filter { isPickableTarget($0, allowStaticText: true) && !$0.combinedLabel.isEmpty && $0.combinedLabel.count <= 45 }
                    .map { "\($0.role):'\($0.combinedLabel)'" }
                    .prefix(25)
                let msg = "StepReasoning(\(kind.rawValue)): menu opened but no slider/<2 tiers found (visited=\(afterScan.visited) webArea=\(afterScan.foundWebArea) found=\(afterTiers.sorted())) sample=\(Array(shortLabels))"
                logMsg(msg)
                completion?(msg)
            }
        }
    }

    private func applyTierStep(
        candidates: [(tier: Int, node: AXNodeInfo)],
        composerBtn: AXNodeInfo?,
        pid: pid_t,
        kind: TargetAppKind,
        delta: Int,
        rules: BridgeRules
    ) -> String {
        // Filter candidates to the best matching group if multiple groups exist (e.g. standalone pills vs model rows)
        let grouped = pickBestCandidateGroup(candidates: candidates, composerBtn: composerBtn)
        let availableTiers = Array(Set(grouped.map { $0.tier })).sorted()
        guard let minTier = availableTiers.first, let maxTier = availableTiers.last else {
            return "ApplyTierStep: no available tiers"
        }

        var currentTier: Int? = grouped.first(where: { $0.node.selected || !$0.node.markChar.isEmpty || $0.node.value == "1" })?.tier
        if currentTier == nil {
            if let btn = composerBtn, let t = classifyTier(btn.combinedLabel, rules: rules) {
                currentTier = t
            } else {
                currentTier = lastKnownTierByPID[pid]
            }
        }
        let baseTier = currentTier ?? 1
        let desired = max(minTier, min(maxTier, baseTier + delta))

        let chosen: (tier: Int, node: AXNodeInfo)?
        if let exact = grouped.first(where: { $0.tier == desired }) {
            chosen = exact
        } else if delta > 0 {
            chosen = grouped.filter { $0.tier > baseTier }.min(by: { $0.tier < $1.tier }) ?? grouped.max(by: { $0.tier < $1.tier })
        } else {
            chosen = grouped.filter { $0.tier < baseTier }.max(by: { $0.tier < $1.tier }) ?? grouped.min(by: { $0.tier < $1.tier })
        }

        guard let target = chosen else {
            return "ApplyTierStep: no target chosen"
        }

        lastKnownTierByPID[pid] = target.tier
        let ok = activateElement(target.node, label: "SetTier(\(baseTier)->\(target.tier), \(kind.rawValue))", useMouseFallback: rules.useMouseClickFallback)
        let shouldClose = (kind == .antigravity && rules.closeMenuAfterSelect.antigravity) ||
                          (kind == .codex && rules.closeMenuAfterSelect.codex)
        if shouldClose {
            axQueue.asyncAfter(deadline: .now() + 0.08) {
                postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
            }
        }
        let summary = "SetTier(\(kind.rawValue)): \(baseTier)->\(target.tier) label='\(target.node.combinedLabel)' ok=\(ok) avail=\(availableTiers)"
        logMsg(summary)
        return summary
    }

    private func pickBestCandidateGroup(candidates: [(tier: Int, node: AXNodeInfo)], composerBtn: AXNodeInfo?) -> [(tier: Int, node: AXNodeInfo)] {
        let modelWords = ["gemini", "orchestrator", "claude", "gpt", "codex", "o3", "o4", "neon", "carbon", "hydrogen", "argon", "sonnet", "opus"]
        let standalone = candidates.filter { cand in
            let lower = cand.node.combinedLabel.lowercased()
            return !modelWords.contains(where: { lower.contains($0) })
        }
        if Set(standalone.map { $0.tier }).count >= 2 {
            return standalone
        }
        // Otherwise filter to items matching current model family from composer button if available
        if let btnLabel = composerBtn?.combinedLabel.lowercased() {
            let activeHints = modelWords.filter { btnLabel.contains($0) }
            if !activeHints.isEmpty {
                let matchingModel = candidates.filter { cand in
                    let lower = cand.node.combinedLabel.lowercased()
                    return activeHints.contains(where: { lower.contains($0) })
                }
                if Set(matchingModel.map { $0.tier }).count >= 2 {
                    return matchingModel
                }
            }
        }
        return candidates
    }

    private func classifyTier(_ raw: String, rules: BridgeRules) -> Int? {
        let s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        let tokens = s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        // Evaluate higher tiers first so "extra high" / "xhigh" wins over "high"
        let sorted = rules.tierPatterns.sorted { $0.tier > $1.tier }
        for pattern in sorted {
            if pattern.substrings.contains(where: { s == $0 || s.contains($0) }) {
                return pattern.tier
            }
            if pattern.tokens.contains(where: { tokens.contains($0) }) {
                return pattern.tier
            }
        }
        return nil
    }

    private func findVisibleTierItems(in nodes: [AXNodeInfo], rules: BridgeRules, composerBtn: AXNodeInfo?) -> [(tier: Int, node: AXNodeInfo)] {
        var rawItems: [(tier: Int, node: AXNodeInfo)] = []
        let modelWords = ["orchestrator", "gemini", "gpt-", "claude"]
        for node in nodes {
            guard isPickableTarget(node, allowStaticText: rules.useMouseClickFallback) else { continue }
            guard !node.combinedLabel.isEmpty && node.combinedLabel.count <= 60 else { continue }
            // Skip the bottom composer trigger button itself
            if let cb = composerBtn,
               abs(node.frame.minX - cb.frame.minX) < 6 && abs(node.frame.minY - cb.frame.minY) < 6 &&
               node.combinedLabel == cb.combinedLabel {
                continue
            }
            if let tier = classifyTier(node.combinedLabel, rules: rules) {
                let lower = node.combinedLabel.lowercased()
                if !rules.allowModelPrefixInTierItems && modelWords.contains(where: { lower.contains($0) }) {
                    continue
                }
                rawItems.append((tier, node))
            }
        }
        // Prefer interactive role nodes over raw static text if both match same tier & overlapping frame
        var deduped: [(tier: Int, node: AXNodeInfo)] = []
        for item in rawItems {
            let duplicate = deduped.contains { existing in
                existing.tier == item.tier &&
                abs(existing.node.frame.midX - item.node.frame.midX) < 20 &&
                abs(existing.node.frame.midY - item.node.frame.midY) < 15
            }
            if !duplicate {
                deduped.append(item)
            }
        }
        return deduped
    }

    func findComposerSelectorButton(in nodes: [AXNodeInfo]) -> AXNodeInfo? {
        let modelHints = ["gemini", "orchestrator", "claude", "gpt", "codex", "o3", "o4", "model", "low", "medium", "high", "extra", "xhigh"]
        let clickable = nodes.filter { isClickable($0) && !$0.combinedLabel.isEmpty && $0.combinedLabel.count <= 90 }
        let matches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            return modelHints.contains(where: { lower.contains($0) })
        }
        return matches.max(by: { $0.frame.minY < $1.frame.minY })
    }

    func findReasoningOrModelButton(in nodes: [AXNodeInfo]) -> AXNodeInfo? {
        let hints = ["low", "medium", "high", "extra", "xhigh", "effort", "reasoning", "think", "推理", "gpt", "codex", "o3", "o4"]
        let clickable = nodes.filter { isClickable($0) && !$0.combinedLabel.isEmpty && $0.combinedLabel.count <= 70 }
        let effortMatches = clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            return ["low", "medium", "high", "extra", "xhigh", "effort", "reasoning", "推理"].contains(where: { lower.contains($0) })
        }
        if let bestEffort = effortMatches.max(by: { $0.frame.minY < $1.frame.minY }) {
            return bestEffort
        }
        return clickable.filter { node in
            let lower = node.combinedLabel.lowercased()
            return hints.contains(where: { lower.contains($0) })
        }.max(by: { $0.frame.minY < $1.frame.minY })
    }
}

// MARK: - Command Channel Models

private struct BridgeCommand: Codable {
    let cmd: String
    let target: String?
    let pid: Int32?
    let action: String?
    let delayMs: Int?
    let closeEsc: Bool?
    let activate: Bool?
}

// MARK: - App Delegate & Event Tap

final class BridgeAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private let statusLineItem = NSMenuItem(title: "Status: Initializing...", action: nil, keyEquivalent: "")

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cmdTimer: Timer?
    private var didStartupDump = false

    private let controller = AIActionController()
    private var lastRotaryActionTime: [Int: CFAbsoluteTime] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        logMsg("YogoAIBridge started (pid=\(ProcessInfo.processInfo.processIdentifier))")
        setupMenuBar()
        let rules = RulesManager.shared.current()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleAppActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        let trusted = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        if trusted {
            warmUpTargetApps(rules: rules)
            scheduleStartupDumpIfNeeded()
        }
        if trusted && listen {
            tryInstallEventTap()
        } else {
            logMsg("Startup permission check: AX=\(trusted) Input=\(listen) (eventTap deferred)")
        }

        cmdTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollCommandFile()
        }
    }

    @objc private func handleAppActivated(_ notification: Notification) {
        guard AXIsProcessTrusted(),
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = app.bundleIdentifier else { return }
        let rules = RulesManager.shared.current()
        if rules.antigravityBundleIDs.contains(bid) || rules.codexBundleIDs.contains(bid) {
            enableElectronAX(AXUIElementCreateApplication(app.processIdentifier))
        }
    }

    private func scheduleStartupDumpIfNeeded() {
        guard !didStartupDump, AXIsProcessTrusted() else { return }
        didStartupDump = true
        let rules = RulesManager.shared.current()
        warmUpTargetApps(rules: rules)
        axQueue.asyncAfter(deadline: .now() + 0.8) {
            self.writeDump(targetFilter: "all", to: dumpURL)
        }
    }

    private func resolveTargets(filter: String, explicitPID: Int32? = nil) -> [(app: NSRunningApplication, kind: TargetAppKind)] {
        let rules = RulesManager.shared.current()
        if filter == "frontmost" {
            if let front = NSWorkspace.shared.frontmostApplication, let bid = front.bundleIdentifier {
                if rules.antigravityBundleIDs.contains(bid) { return [(front, .antigravity)] }
                if rules.codexBundleIDs.contains(bid) { return [(front, .codex)] }
                return [(front, .antigravity)]
            }
            return []
        }
        var out: [(app: NSRunningApplication, kind: TargetAppKind)] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier else { continue }
            if (filter == "all" || filter == "antigravity") && rules.antigravityBundleIDs.contains(bid) {
                out.append((app, .antigravity))
            } else if (filter == "all" || filter == "codex") && rules.codexBundleIDs.contains(bid) {
                out.append((app, .codex))
            }
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        out.sort { a, b in
            if let ep = explicitPID {
                if a.app.processIdentifier == ep && b.app.processIdentifier != ep { return true }
                if b.app.processIdentifier == ep && a.app.processIdentifier != ep { return false }
            }
            let aFront = (a.app.processIdentifier == frontPID)
            let bFront = (b.app.processIdentifier == frontPID)
            if aFront != bFront { return aFront }
            let aMain = (a.app.bundleIdentifier == "com.google.antigravity")
            let bMain = (b.app.bundleIdentifier == "com.google.antigravity")
            if aMain != bMain { return aMain }
            return false
        }
        return out
    }

    @discardableResult
    private func writeDump(targetFilter: String, to fileURL: URL) -> String {
        let rules = RulesManager.shared.current()
        let targets = resolveTargets(filter: targetFilter)
        var chunks: [String] = []
        for (app, kind) in targets {
            let pid = app.processIdentifier
            let name = app.localizedName ?? kind.rawValue
            let bid = app.bundleIdentifier ?? ""
            let scan = collectAXNodes(pid: pid, maxDepth: rules.maxDepth, maxNodes: rules.maxNodes)
            let compact = scan.nodes.filter { isClickable($0) || !$0.combinedLabel.isEmpty }
            let header = "=== \(name) (\(bid), pid=\(pid)) visited=\(scan.visited) webArea=\(scan.foundWebArea) total=\(scan.nodes.count) compact=\(compact.count) ==="
            logMsg("AX dump: \(header)")
            chunks.append(header)
            for (idx, n) in compact.prefix(600).enumerated() {
                let lbl = String(n.combinedLabel.prefix(80)).replacingOccurrences(of: "\n", with: " ")
                chunks.append("[\(idx)] role=\(n.role) sub=\(n.subrole) rd='\(n.roleDesc)' en=\(n.enabled) sel=\(n.selected) mark='\(n.markChar)' frame=(\(Int(n.frame.minX)),\(Int(n.frame.minY)),\(Int(n.frame.width)),\(Int(n.frame.height))) label='\(lbl)'")
            }
        }
        let body = chunks.isEmpty ? "No matching targets for filter '\(targetFilter)'" : chunks.joined(separator: "\n")
        try? body.write(to: fileURL, atomically: true, encoding: .utf8)
        return "Wrote \(chunks.count) sections to \(fileURL.path)"
    }

    private func pollCommandFile() {
        guard FileManager.default.fileExists(atPath: cmdURL.path) else { return }
        guard let data = try? Data(contentsOf: cmdURL) else { return }
        try? FileManager.default.removeItem(at: cmdURL)

        guard let cmd = try? JSONDecoder().decode(BridgeCommand.self, from: data) else {
            try? "ERROR: Invalid JSON in cmd.json".write(to: cmdResultURL, atomically: true, encoding: .utf8)
            return
        }

        switch cmd.cmd {
        case "status":
            let trusted = AXIsProcessTrusted()
            let listenAccess = CGPreflightListenEventAccess()
            let tapActive = (eventTap != nil)
            let front = NSWorkspace.shared.frontmostApplication
            let rulesInfo = RulesManager.shared.statusInfo()
            let targets = resolveTargets(filter: "all").map { "\($0.kind.rawValue)(\($0.app.processIdentifier))" }
            let report = """
            trusted=\(trusted)
            listenAccess=\(listenAccess)
            eventTapActive=\(tapActive)
            frontmost=\(front?.localizedName ?? "none") (\(front?.bundleIdentifier ?? "none"))
            runningTargets=\(targets)
            rulesLoadedFromFile=\(rulesInfo.loadedFromFile)
            rulesMTime=\(rulesInfo.mtime)
            """
            try? report.write(to: cmdResultURL, atomically: true, encoding: .utf8)

        case "dump":
            let filter = cmd.target ?? "all"
            axQueue.async {
                let msg = self.writeDump(targetFilter: filter, to: dumpURL)
                try? msg.write(to: cmdResultURL, atomically: true, encoding: .utf8)
            }

        case "dump_popover":
            let filter = cmd.target ?? "antigravity"
            let delayMs = cmd.delayMs ?? 350
            let closeEsc = cmd.closeEsc ?? true
            let shouldActivate = cmd.activate ?? false
            guard let first = resolveTargets(filter: filter, explicitPID: cmd.pid).first else {
                try? "No running target for '\(filter)'".write(to: cmdResultURL, atomically: true, encoding: .utf8)
                return
            }
            let pid = first.app.processIdentifier
            let kind = first.kind
            if shouldActivate {
                first.app.activate()
            }
            axQueue.asyncAfter(deadline: .now() + (shouldActivate ? 0.25 : 0.05)) {
                _ = self.controller.toggleModelSelector(pid: pid, kind: kind)
                axQueue.asyncAfter(deadline: .now() + Double(delayMs) / 1000.0) {
                    let msg = self.writeDump(targetFilter: filter, to: popoverDumpURL)
                    if closeEsc {
                        postKeyCombo(keyCode: CGKeyCode(kVK_Escape), flags: [])
                    }
                    try? msg.write(to: cmdResultURL, atomically: true, encoding: .utf8)
                }
            }

        case "test_action":
            let filter = cmd.target ?? "antigravity"
            let action = cmd.action ?? "step_up"
            let shouldActivate = cmd.activate ?? false
            guard let first = resolveTargets(filter: filter, explicitPID: cmd.pid).first else {
                try? "No running target for '\(filter)'".write(to: cmdResultURL, atomically: true, encoding: .utf8)
                return
            }
            let pid = first.app.processIdentifier
            let kind = first.kind
            if shouldActivate {
                first.app.activate()
            }
            axQueue.asyncAfter(deadline: .now() + (shouldActivate ? 0.25 : 0.05)) {
                switch action {
                case "step_up":
                    self.controller.stepReasoningLevel(pid: pid, kind: kind, delta: +1) { out in
                        try? out.write(to: cmdResultURL, atomically: true, encoding: .utf8)
                    }
                case "step_down":
                    self.controller.stepReasoningLevel(pid: pid, kind: kind, delta: -1) { out in
                        try? out.write(to: cmdResultURL, atomically: true, encoding: .utf8)
                    }
                default:
                    let out = self.controller.runNamedAction(action, pid: pid, kind: kind)
                    try? out.write(to: cmdResultURL, atomically: true, encoding: .utf8)
                }
            }

        default:
            try? "Unknown cmd '\(cmd.cmd)'".write(to: cmdResultURL, atomically: true, encoding: .utf8)
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "Y75!"
        statusMenu.delegate = self

        statusLineItem.isEnabled = false
        statusMenu.addItem(statusLineItem)
        statusMenu.addItem(NSMenuItem.separator())

        let axItem = NSMenuItem(title: "Open Accessibility Settings", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        axItem.target = self
        statusMenu.addItem(axItem)

        let inputItem = NSMenuItem(title: "Open Input Monitoring Settings", action: #selector(openInputMonitoringSettings), keyEquivalent: "")
        inputItem.target = self
        statusMenu.addItem(inputItem)

        let retryItem = NSMenuItem(title: "Retry Enable Event Tap", action: #selector(retryEnableTap), keyEquivalent: "")
        retryItem.target = self
        statusMenu.addItem(retryItem)

        statusMenu.addItem(NSMenuItem.separator())

        let dumpItem = NSMenuItem(title: "Dump Frontmost UI (Debug)", action: #selector(dumpFrontmostUI), keyEquivalent: "")
        dumpItem.target = self
        statusMenu.addItem(dumpItem)

        let logItem = NSMenuItem(title: "Open Log", action: #selector(openLogFile), keyEquivalent: "")
        logItem.target = self
        statusMenu.addItem(logItem)

        statusMenu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(quitItem)

        statusItem.menu = statusMenu
        updateStatusIcon()
    }

    private func currentTargetApp() -> (pid: pid_t, kind: TargetAppKind)? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bid = front.bundleIdentifier else { return nil }
        let rules = RulesManager.shared.current()
        if rules.antigravityBundleIDs.contains(bid) {
            return (front.processIdentifier, .antigravity)
        }
        if rules.codexBundleIDs.contains(bid) {
            return (front.processIdentifier, .codex)
        }
        return nil
    }

    private func isActiveWebAITab(rules: BridgeRules) -> (active: Bool, site: String) {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bid = front.bundleIdentifier,
              rules.effectiveWebBrowserBundleIDs.contains(bid) else {
            return (false, "")
        }
        let url = URL(fileURLWithPath: rules.effectiveWebFocusFile)
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = obj["active"] as? Bool, active else {
            return (false, "")
        }
        let ts = (obj["ts"] as? NSNumber)?.doubleValue ?? 0
        guard Date().timeIntervalSince1970 - ts < 30.0 else {
            return (false, "")
        }
        let site = (obj["site"] as? String) ?? ""
        return (true, site)
    }

    private func postWebAction(_ action: String, hubURL: String) {
        guard let url = URL(string: "\(hubURL)/web-action"),
              let body = try? JSONSerialization.data(withJSONObject: ["action": action]) else {
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 0.5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        URLSession.shared.dataTask(with: req) { _, _, err in
            if let err = err {
                logMsg("[WebAI] postWebAction(\(action)) err=\(err.localizedDescription)")
            }
        }.resume()
    }

    private func updateStatusIcon() {
        let trusted = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        let active = (eventTap != nil) && trusted && listen
        DispatchQueue.main.async {
            self.statusItem?.button?.title = active ? "Y75" : "Y75!"
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        let trusted = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        let targetName = currentTargetApp()?.kind.rawValue ?? "Idle (Not Antigravity/Codex)"
        let tapState = eventTap != nil ? "Active" : "Waiting Permission"
        statusLineItem.title = "Target: \(targetName) | AX: \(trusted ? "OK" : "Need") | Input: \(listen ? "OK" : "Need") | Tap: \(tapState)"
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func retryEnableTap() {
        let trusted = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        logMsg("Manual Retry Enable Event Tap: AX=\(trusted) Input=\(listen)")
        if trusted && listen {
            tryInstallEventTap()
        }
        updateStatusIcon()
    }

    @objc private func dumpFrontmostUI() {
        logMsg("Dump Frontmost UI scheduled in 2.0s...")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            axQueue.async {
                _ = self.writeDump(targetFilter: "frontmost", to: dumpURL)
            }
        }
    }

    @objc private func openLogFile() {
        if !FileManager.default.fileExists(atPath: logURL.path) {
            try? "".write(to: logURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(logURL)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func tryInstallEventTap() {
        guard eventTap == nil else { return }
        guard AXIsProcessTrusted(), CGPreflightListenEventAccess() else { return }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << 14) // NX_SYSDEFINED

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                let delegate = Unmanaged<BridgeAppDelegate>.fromOpaque(userInfo).takeUnretainedValue()
                return delegate.handleCGEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            logMsg("CGEvent.tapCreate returned nil (waiting for Accessibility/Input Monitoring)")
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        updateStatusIcon()
        scheduleStartupDumpIfNeeded()
        logMsg("CGEventTap installed and enabled")
    }

    private func handleCGEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == kSyntheticTag {
            return Unmanaged.passUnretained(event)
        }

        let rules = RulesManager.shared.current()

        guard let target = currentTargetApp() else {
            // Outside Antigravity/Codex: media knob always passes through to macOS volume.
            // If Chrome / Ego Lite has an active Gemini or ChatGPT tab, route Top/Bottom side keys to web-action.
            // Otherwise Top key passes through (Show Desktop) and Bottom key triggers native macOS Lock Screen.
            if type == .keyDown || type == .keyUp {
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                if keyCode == rules.topKeyCode || keyCode == rules.bottomKeyCode {
                    let web = isActiveWebAITab(rules: rules)
                    if web.active {
                        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                            let actionName = (keyCode == rules.topKeyCode) ? rules.topAction : rules.bottomAction
                            let hubURL = rules.effectiveWebHubURL
                            logMsg("[WebAI:\(web.site)] keyCode=\(keyCode) -> action=\(actionName)")
                            axQueue.async {
                                self.postWebAction(actionName, hubURL: hubURL)
                            }
                        }
                        return nil
                    }
                    if keyCode == rules.bottomKeyCode && rules.nonTargetSideKeyRestore {
                        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                            axQueue.async {
                                lockScreenNative()
                            }
                        }
                        return nil
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // 1. Handle rotary knob media keys (NX_SYSDEFINED == 14)
        if type.rawValue == 14 {
            if let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 {
                let data1 = nsEvent.data1
                let nxKey = (data1 & 0xFFFF0000) >> 16
                let nxState = (data1 & 0x0000FF00) >> 8

                if nxKey == kNXKeySoundUp || nxKey == kNXKeySoundDown || nxKey == kNXKeyMute {
                    if nxState == kNXKeyStateDown {
                        let now = CFAbsoluteTimeGetCurrent()
                        let last = lastRotaryActionTime[nxKey] ?? 0
                        let debounceSec = Double(rules.rotaryDebounceMs) / 1000.0
                        if now - last >= debounceSec {
                            lastRotaryActionTime[nxKey] = now
                            let pid = target.pid
                            let kind = target.kind
                            axQueue.async { [weak self] in
                                guard let self = self else { return }
                                if nxKey == kNXKeySoundUp {
                                    self.controller.stepReasoningLevel(pid: pid, kind: kind, delta: +1)
                                } else if nxKey == kNXKeySoundDown {
                                    self.controller.stepReasoningLevel(pid: pid, kind: kind, delta: -1)
                                } else if nxKey == kNXKeyMute {
                                    _ = self.controller.toggleModelSelector(pid: pid, kind: kind)
                                }
                            }
                        }
                    }
                    // Swallow both down (0x0A) and up (0x0B) so macOS volume stays untouched
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // 2. Handle the 2 right-side physical buttons (default NumLock=71, PrintScreen/F13=105)
        if type == .keyDown || type == .keyUp {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if type == .keyDown && keyCode >= 64 && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                logMsg("[KeyDiag] app=\(target.kind.rawValue) keyCode=\(keyCode) flags=\(event.flags.rawValue)")
            }
            if keyCode == rules.topKeyCode || keyCode == rules.bottomKeyCode {
                if type == .keyDown {
                    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    if !isRepeat {
                        let pid = target.pid
                        let kind = target.kind
                        axQueue.async { [weak self] in
                            guard let self = self else { return }
                            let actionName = (keyCode == rules.topKeyCode) ? rules.topAction : rules.bottomAction
                            _ = self.controller.runNamedAction(actionName, pid: pid, kind: kind)
                        }
                    }
                }
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }
}

// MARK: - Entry Point

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = BridgeAppDelegate()
app.delegate = delegate
app.run()
