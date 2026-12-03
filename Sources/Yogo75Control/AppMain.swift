import SwiftUI
import AppKit
import Combine

@main
@MainActor
struct ControlMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = ControlDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ControlDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var menuLanguage: AnyCancellable?
    private var store: HubStore?
    private func argument(_ key: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i+1]
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = HubStore(language: argument("--lang").flatMap(AppLang.init(rawValue:)))
        store.suppressLiveSync = CommandLine.arguments.contains("--snapshot")
        self.store = store
        let tab = argument("--tab").flatMap(ControlTab.init(rawValue:)) ?? .overview
        let state = tab == .lighting ? stateChoices.first { $0.id == argument("--state") }?.id : nil
        let kind = tab == .lighting ? kindChoices.first { $0.id == argument("--kind") }?.id : nil
        let colorMode = tab == .lighting ? colorModeChoices.first { $0.id == argument("--color-mode") }?.id : nil
        let view = ControlCenterView(tab: tab, lightingState: state, lightingKind: kind,
                                     launchColorMode: colorMode).environmentObject(store)
        let host = NSHostingController(rootView: view)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                           styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
        win.contentViewController = host
        win.setContentSize(NSSize(width: 1180, height: 820))
        win.contentMinSize = NSSize(width: 1080, height: 740)
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.center()
        window = win
        menuLanguage = store.$lang.removeDuplicates().sink { [weak self] language in
            win.title = language == .zh ? "YOGO 75 AI 控制台" : "YOGO 75 AI Control Center"
            self?.installMenu(language)
        }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // NavigationSplitView installs its window toolbar during the first layout pass.
        DispatchQueue.main.async {
            win.toolbar = nil
            win.setContentSize(NSSize(width: 1180, height: 820))
            win.center()
        }
        let snapshotPath = argument("--snapshot")
        store.start()
        if let snapshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                win.layoutIfNeeded()
                if let view = win.contentView {
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    let bounds = view.bounds
                    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                        view.cacheDisplay(in: bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: snapshotPath), options: .atomic)
                        }
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }
    private func installMenu(_ language: AppLang) {
        func L(_ zh: String, _ en: String) -> String { language == .zh ? zh : en }
        let bar = NSMenu()
        let app = NSMenu()
        let edit = NSMenu()
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: L("关闭窗口", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: L("退出 YOGO 75", "Quit YOGO 75"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        edit.title = L("编辑", "Edit")
        for (title, selector, key) in [(L("剪切","Cut"), "cut:", "x"), (L("复制","Copy"), "copy:", "c"), (L("粘贴","Paste"), "paste:", "v"), (L("全选","Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }
}
