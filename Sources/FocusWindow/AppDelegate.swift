import AppKit
import QuartzCore
import SwiftUI

final class RailPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Click-through, shadowless frosted-glass veil that softly masks the 1-frame
/// cross-process window handoff when switching between WeChat and QQ.
final class TransitionVeilPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let effectView = NSVisualEffectView()
    private var animationToken: Int = 0

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .normal
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 11
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        contentView = effectView
    }

    func playCrossfade(in frame: CGRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        animationToken += 1
        let token = animationToken

        setFrame(frame, display: false)
        alphaValue = 0.26
        orderFrontRegardless()

        // Hold briefly across the 25ms cross-app handoff, then dissolve smoothly
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.animationToken == token else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.animationToken == token else { return }
                    self.orderOut(nil)
                }
            })
        }
    }

    func cancel() {
        animationToken += 1
        orderOut(nil)
    }
}

@main
@MainActor
final class FocusWindowApp: NSObject, NSApplicationDelegate {
    private var coordinator: FocusCoordinator!
    private var railPanel: RailPanel!
    private var transitionVeil: TransitionVeilPanel!
    private var hotKeyManager: GlobalHotKeyManager!
    private var statusItem: NSStatusItem!
    private var workspaceObserver: NSObjectProtocol?

    static func main() {
        let app = NSApplication.shared
        let delegate = FocusWindowApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = FocusCoordinator()

        setupRailPanel()
        transitionVeil = TransitionVeilPanel()
        setupStatusBarItem()
        setupHotKeys()
        setupWorkspaceObserver()

        coordinator.onRailFrameNeeded = { [weak self] frame in
            guard let panel = self?.railPanel else { return }
            let cur = panel.frame
            if abs(cur.minX - frame.minX) > 0.5
                || abs(cur.minY - frame.minY) > 0.5
                || abs(cur.width - frame.width) > 0.5
                || abs(cur.height - frame.height) > 0.5 {
                panel.setFrame(frame, display: true)
            }
        }
        coordinator.onOrderRailFront = { [weak self] in
            self?.railPanel.orderFrontRegardless()
        }
        coordinator.onOrderRailOut = { [weak self] in
            self?.transitionVeil.cancel()
            self?.railPanel.orderOut(nil)
        }
        coordinator.onSwitchTransition = { [weak self] chatFrame in
            self?.transitionVeil.playCrossfade(in: chatFrame)
        }

        coordinator.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator.select(coordinator.activeApp, triggeredByKeyboard: false)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
    }

    private func setupRailPanel() {
        let frame = coordinator.railFrameAppKit
        let panel = RailPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .normal
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false

        let hosting = NSHostingView(rootView: RailView(coordinator: coordinator))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.orderFront(nil)
        railPanel = panel
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "rectangle.split.2x1",
                accessibilityDescription: "FocusWindow"
            )
        }

        let menu = NSMenu()
        let wechatItem = menu.addItem(withTitle: "切换到微信", action: #selector(menuSwitchWeChat), keyEquivalent: "1")
        wechatItem.keyEquivalentModifierMask = [.option]
        let qqItem = menu.addItem(withTitle: "切换到 QQ", action: #selector(menuSwitchQQ), keyEquivalent: "2")
        qqItem.keyEquivalentModifierMask = [.option]
        menu.addItem(.separator())
        let toggleItem = menu.addItem(withTitle: "显示 / 隐藏聚合窗口", action: #selector(menuToggle), keyEquivalent: "w")
        toggleItem.keyEquivalentModifierMask = [.option]
        let realignItem = menu.addItem(withTitle: "重新对齐窗口", action: #selector(menuRealign), keyEquivalent: "r")
        realignItem.keyEquivalentModifierMask = [.option]
        menu.addItem(.separator())
        menu.addItem(withTitle: "打开辅助功能设置…", action: #selector(menuOpenAccessibility), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 FocusWindow", action: #selector(menuQuit), keyEquivalent: "q")
        for item in menu.items {
            item.target = self
        }
        statusItem.menu = menu
    }

    private func setupHotKeys() {
        hotKeyManager = GlobalHotKeyManager { [weak self] action in
            guard let self else { return }
            switch action {
            case .switchWeChat:
                self.coordinator.select(.wechat, triggeredByKeyboard: true)
            case .switchQQ:
                self.coordinator.select(.qq, triggeredByKeyboard: true)
            case .toggleVisibility:
                self.coordinator.toggleVisibility()
            }
        }
    }

    private func setupWorkspaceObserver() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            MainActor.assumeIsolated {
                self?.coordinator.handleExternalAppActivated(app)
            }
        }
    }

    @objc private func menuSwitchWeChat() {
        coordinator.select(.wechat, triggeredByKeyboard: true)
    }

    @objc private func menuSwitchQQ() {
        coordinator.select(.qq, triggeredByKeyboard: true)
    }

    @objc private func menuToggle() {
        coordinator.toggleVisibility()
    }

    @objc private func menuRealign() {
        coordinator.realignActiveWindow()
    }

    @objc private func menuOpenAccessibility() {
        coordinator.openAccessibilitySettings()
    }

    @objc private func menuQuit() {
        NSApplication.shared.terminate(nil)
    }
}
