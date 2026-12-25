import AppKit
import ApplicationServices
import Foundation
import Observation
import os

private func focusWindowAXCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let coordinator = Unmanaged<FocusCoordinator>.fromOpaque(refcon).takeUnretainedValue()
    let notifName = notification as String
    Task { @MainActor in
        coordinator.handleAXNotification(notifName)
    }
}

@MainActor
@Observable
final class FocusCoordinator {
    var activeApp: ChatApp = .wechat
    var states: [ChatApp: AppSlotState] = [
        .wechat: AppSlotState(),
        .qq: AppSlotState()
    ]
    var hasAccessibilityPermission: Bool = false
    var isHiddenWorkspace: Bool = false
    var statusMessage: String? = nil

    /// Current unified chat window frame in AppKit global coordinates (origin bottom-left).
    var chatFrameAppKit: CGRect

    /// Callback invoked whenever the rail window should reposition to stay glued to `chatFrameAppKit`.
    var onRailFrameNeeded: ((CGRect) -> Void)?
    var onOrderRailFront: (() -> Void)?
    var onOrderRailOut: (() -> Void)?
    var onSwitchTransition: ((CGRect) -> Void)?

    private let logger = Logger(subsystem: "com.focuswindow.macos", category: "coordinator")
    private let defaultsWidthKey = "FocusWindow.unifiedChatWidth"
    private let defaultsHeightKey = "FocusWindow.unifiedChatHeight"

    private var syncTimer: Timer?
    private var badgeTimer: Timer?
    private var isRailDragging = false
    private var draggedTargetWindow: AXUIElement?
    private var lastSwitchDate: Date = .distantPast
    private var switchGeneration: Int = 0
    private var cachedIcons: [ChatApp: NSImage] = [:]
    private var preZoomChatFrame: CGRect?

    // Event-driven AXObserver for zero-lag window tracking during user drags/resizes
    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0

    init() {
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 120, y: 120, width: 1280, height: 800)
        let railSpan = DockLayoutMetrics.railWidth + DockLayoutMetrics.railGap

        let savedW = UserDefaults.standard.double(forKey: defaultsWidthKey)
        let savedH = UserDefaults.standard.double(forKey: defaultsHeightKey)
        let preferredW = savedW >= Double(DockLayoutMetrics.minChatWidth) ? CGFloat(savedW) : DockLayoutMetrics.defaultChatWidth
        let preferredH = savedH >= Double(DockLayoutMetrics.minHeight) ? CGFloat(savedH) : DockLayoutMetrics.defaultHeight

        let width = round(min(preferredW, visible.width - railSpan - 40))
        let height = round(min(preferredH, visible.height - 60))
        let totalWidth = railSpan + width
        let originX = visible.midX - totalWidth / 2 + railSpan
        let originY = visible.midY - height / 2

        self.chatFrameAppKit = CGRect(
            x: round(originX),
            y: round(originY),
            width: max(DockLayoutMetrics.minChatWidth, width),
            height: max(DockLayoutMetrics.minHeight, height)
        )
        refreshInstalledAndIcons()
        checkAccessibility(prompt: false)
    }

    var railFrameAppKit: CGRect {
        CGRect(
            x: chatFrameAppKit.minX - DockLayoutMetrics.railWidth - DockLayoutMetrics.railGap,
            y: chatFrameAppKit.minY,
            width: DockLayoutMetrics.railWidth,
            height: chatFrameAppKit.height
        )
    }

    func icon(for app: ChatApp) -> NSImage? {
        if let cached = cachedIcons[app] { return cached }
        if let loaded = app.resolveIcon() {
            cachedIcons[app] = loaded
            return loaded
        }
        return nil
    }

    func start() {
        checkAccessibility(prompt: true)
        refreshInstalledAndIcons()
        refreshRunningStates()
        refreshUnreadBadges()

        // 60Hz lightweight magnetic sync fallback (paired with event-driven AXObserver)
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncFromActiveWindowIfNeeded()
            }
        }
        if let syncTimer {
            RunLoop.main.add(syncTimer, forMode: .common)
        }

        // 1.0s lightweight permission, Dock badge & process check
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollHealthAndBadges()
            }
        }

        select(activeApp, triggeredByKeyboard: false)
    }

    func stop() {
        detachAXObserver()
        syncTimer?.invalidate()
        badgeTimer?.invalidate()
        syncTimer = nil
        badgeTimer = nil
    }

    @discardableResult
    func checkAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        let becameTrusted = trusted && !hasAccessibilityPermission
        hasAccessibilityPermission = trusted
        if becameTrusted {
            logger.info("Accessibility permission newly granted; re-attaching observer and aligning active window.")
            realignActiveWindow()
        }
        return trusted
    }

    private func pollHealthAndBadges() {
        checkAccessibility(prompt: false)
        refreshRunningStates()
        refreshUnreadBadges()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshInstalledAndIcons() {
        for app in ChatApp.allCases {
            var slot = states[app] ?? AppSlotState()
            let url = app.resolveAppURL()
            slot.isInstalled = (url != nil)
            states[app] = slot
            if let url {
                cachedIcons[app] = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }

    func refreshRunningStates() {
        for app in ChatApp.allCases {
            var slot = states[app] ?? AppSlotState()
            slot.isRunning = (runningApplication(for: app) != nil)
            states[app] = slot
        }
    }

    private func persistUnifiedSize(_ rect: CGRect) {
        guard rect.width >= DockLayoutMetrics.minChatWidth,
              rect.height >= DockLayoutMetrics.minHeight else { return }
        UserDefaults.standard.set(Double(round(rect.width)), forKey: defaultsWidthKey)
        UserDefaults.standard.set(Double(round(rect.height)), forKey: defaultsHeightKey)
    }

    /// Instant switch between WeChat and QQ, enforcing FocusWindow's unified position & size
    /// without letting any overlapping third-party app jump above the chat window.
    func select(_ target: ChatApp, triggeredByKeyboard: Bool) {
        let previous = activeApp

        // Capture current active app's latest frame only if switching away from a live visible window
        if previous != target,
           hasAccessibilityPermission,
           let prevRunning = runningApplication(for: previous),
           !prevRunning.isHidden,
           let prevWin = primaryWindow(for: prevRunning),
           let liveFrame = readAppKitFrame(of: prevWin),
           liveFrame.width >= DockLayoutMetrics.minChatWidth,
           liveFrame.height >= DockLayoutMetrics.minHeight {
            chatFrameAppKit = liveFrame
            persistUnifiedSize(liveFrame)
        }

        let isCrossAppSwitch = (previous != target) && !isHiddenWorkspace
        activeApp = target
        isHiddenWorkspace = false
        lastSwitchDate = Date()
        switchGeneration += 1
        let gen = switchGeneration
        onRailFrameNeeded?(railFrameAppKit)

        if isCrossAppSwitch {
            onSwitchTransition?(chatFrameAppKit)
        }

        // CRITICAL: Activate & raise the target chat app FIRST before hiding the previous chat app.
        // Hiding the frontmost chat app first causes macOS WindowServer to promote whatever
        // overlapping background app sits next in z-order above the chat workspace.
        if let running = runningApplication(for: target) {
            activateAndAlign(running, app: target, generation: gen)
            attachAXObserver(to: running)
            hideOtherChatApps(except: target, generation: gen, delay: 0.025)
        } else {
            detachAXObserver()
            launchAndAlign(target, generation: gen)
            hideOtherChatApps(except: target, generation: gen, delay: 0.22)
        }

        onOrderRailFront?()
    }

    private func hideOtherChatApps(except target: ChatApp, generation: Int, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self,
                  self.switchGeneration == generation,
                  self.activeApp == target,
                  !self.isHiddenWorkspace else { return }

            for other in ChatApp.allCases where other != target {
                if let otherApp = self.runningApplication(for: other), !otherApp.isHidden {
                    otherApp.hide()
                }
            }

            // Re-assert target frontmost immediately after hiding the other chat app
            // so WindowServer never elevates an overlapping third-party window.
            if let running = self.runningApplication(for: target) {
                self.promoteToFront(running, app: target)
            }
            self.onOrderRailFront?()
        }
    }

    func realignActiveWindow() {
        isHiddenWorkspace = false
        lastSwitchDate = Date()
        switchGeneration += 1
        let gen = switchGeneration
        if let running = runningApplication(for: activeApp) {
            activateAndAlign(running, app: activeApp, generation: gen)
            attachAXObserver(to: running)
        } else {
            launchAndAlign(activeApp, generation: gen)
        }
        onRailFrameNeeded?(railFrameAppKit)
        onOrderRailFront?()
    }

    func hideUnifiedWorkspace() {
        isHiddenWorkspace = true
        for app in ChatApp.allCases {
            runningApplication(for: app)?.hide()
        }
        onOrderRailOut?()
    }

    func minimizeUnifiedWorkspace() {
        isHiddenWorkspace = true
        if hasAccessibilityPermission,
           let running = runningApplication(for: activeApp),
           let win = primaryWindow(for: running) {
            AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        } else {
            runningApplication(for: activeApp)?.hide()
        }
        onOrderRailOut?()
    }

    func toggleZoomUnifiedWorkspace() {
        let screen = screenContaining(chatFrameAppKit) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 40, y: 40, width: 1280, height: 800)
        let railSpan = DockLayoutMetrics.railWidth + DockLayoutMetrics.railGap
        let pad: CGFloat = 12

        if let saved = preZoomChatFrame {
            chatFrameAppKit = saved
            preZoomChatFrame = nil
        } else {
            preZoomChatFrame = chatFrameAppKit
            chatFrameAppKit = CGRect(
                x: round(visible.minX + pad + railSpan),
                y: round(visible.minY + pad),
                width: round(max(DockLayoutMetrics.minChatWidth, visible.width - railSpan - pad * 2)),
                height: round(max(DockLayoutMetrics.minHeight, visible.height - pad * 2))
            )
        }
        persistUnifiedSize(chatFrameAppKit)

        lastSwitchDate = Date()
        switchGeneration += 1
        let gen = switchGeneration
        onRailFrameNeeded?(railFrameAppKit)
        if hasAccessibilityPermission,
           let running = runningApplication(for: activeApp) {
            promoteToFront(running, app: activeApp)
            enforceUnifiedFrame(chatFrameAppKit, on: running, app: activeApp, generation: gen)
        }
        onOrderRailFront?()
    }

    func toggleVisibility() {
        if isHiddenWorkspace {
            select(activeApp, triggeredByKeyboard: true)
        } else {
            hideUnifiedWorkspace()
        }
    }

    func handleExternalAppActivated(_ app: NSRunningApplication) {
        if let matched = matchChatApp(app) {
            // Ignore echo activation caused by our own select() so pending hide/realign timers stay intact
            if matched == activeApp,
               !isHiddenWorkspace,
               Date().timeIntervalSince(lastSwitchDate) < 0.35 {
                onOrderRailFront?()
                return
            }

            isHiddenWorkspace = false
            lastSwitchDate = Date()
            switchGeneration += 1
            let gen = switchGeneration
            if matched != activeApp {
                activeApp = matched
                hideOtherChatApps(except: matched, generation: gen, delay: 0.04)
            }
            if hasAccessibilityPermission {
                if let win = primaryWindow(for: app) {
                    var minimizedRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
                       let isMin = minimizedRef as? Bool, isMin {
                        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                    }
                }
                enforceUnifiedFrame(chatFrameAppKit, on: app, app: matched, generation: gen)
            }
            attachAXObserver(to: app)
            onRailFrameNeeded?(railFrameAppKit)
            onOrderRailFront?()
            return
        }

        // If WindowServer involuntarily bounced focus to an overlapping third-party app
        // during our brief switch window, immediately pull the active chat app back on top.
        if !isHiddenWorkspace,
           Date().timeIntervalSince(lastSwitchDate) < 0.25,
           app.bundleIdentifier != Bundle.main.bundleIdentifier,
           let running = runningApplication(for: activeApp) {
            promoteToFront(running, app: activeApp)
            onOrderRailFront?()
        }
    }

    // MARK: - Rail Direct Manipulation (1:1 Drag, Zero Separation)

    func beginRailDrag() {
        isRailDragging = true
        isHiddenWorkspace = false
        lastSwitchDate = Date()
        if let running = runningApplication(for: activeApp) {
            let win = hasAccessibilityPermission ? primaryWindow(for: running) : nil
            draggedTargetWindow = win
            // Immediately bring the active chat window + rail together to the front on drag start
            promoteToFront(running, app: activeApp, window: win)
        } else {
            draggedTargetWindow = nil
        }
        onOrderRailFront?()
    }

    func updateRailOrigin(_ newRailOrigin: CGPoint) {
        let updatedChat = CGRect(
            x: round(newRailOrigin.x + DockLayoutMetrics.railWidth + DockLayoutMetrics.railGap),
            y: round(newRailOrigin.y),
            width: chatFrameAppKit.width,
            height: chatFrameAppKit.height
        )
        chatFrameAppKit = updatedChat
        if hasAccessibilityPermission {
            let targetWin = draggedTargetWindow ?? runningApplication(for: activeApp).flatMap { primaryWindow(for: $0) }
            if let win = targetWin {
                applyAppKitPosition(updatedChat, to: win)
            }
        }
    }

    func endRailDrag() {
        isRailDragging = false
        let running = runningApplication(for: activeApp)
        let targetWin = draggedTargetWindow ?? running.flatMap { primaryWindow(for: $0) }
        draggedTargetWindow = nil
        if hasAccessibilityPermission, let win = targetWin {
            applyAppKitFrame(chatFrameAppKit, to: win)
            // Read back clamped position only (keep FocusWindow's unified width/height)
            if let actual = readAppKitFrame(of: win), actual.width >= 300, actual.height >= 300 {
                chatFrameAppKit.origin = actual.origin
                onRailFrameNeeded?(railFrameAppKit)
            }
            if let running, !running.isActive {
                promoteToFront(running, app: activeApp, window: win)
            }
        }
        onOrderRailFront?()
    }

    // MARK: - Event-Driven AXObserver

    fileprivate func handleAXNotification(_ notification: String) {
        if notification == (kAXWindowMiniaturizedNotification as String) {
            isHiddenWorkspace = true
            onOrderRailOut?()
            return
        }
        if notification == (kAXWindowDeminiaturizedNotification as String) {
            isHiddenWorkspace = false
            syncFromActiveWindowIfNeeded()
            onOrderRailFront?()
            return
        }
        syncFromActiveWindowIfNeeded()
    }

    private func attachAXObserver(to running: NSRunningApplication) {
        guard hasAccessibilityPermission else { return }
        let pid = running.processIdentifier
        if observedPID == pid, axObserver != nil { return }
        detachAXObserver()

        var observerRef: AXObserver?
        let err = AXObserverCreate(pid, focusWindowAXCallback, &observerRef)
        guard err == .success, let observer = observerRef else { return }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [CFString] = [
            kAXMovedNotification as CFString,
            kAXResizedNotification as CFString,
            kAXWindowMiniaturizedNotification as CFString,
            kAXWindowDeminiaturizedNotification as CFString
        ]
        for notif in notifications {
            AXObserverAddNotification(observer, appElement, notif, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObserver = observer
        observedPID = pid
    }

    private func detachAXObserver() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        observedPID = 0
    }

    // MARK: - Private Window Coordination

    /// Authoritatively bring the target chat app and its main window above any overlapping apps
    /// (works reliably on macOS 14/15 even when triggered from a non-activating panel).
    private func promoteToFront(_ running: NSRunningApplication, app: ChatApp, window: AXUIElement? = nil) {
        running.unhide()

        if hasAccessibilityPermission {
            let appElement = AXUIElementCreateApplication(running.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)

            if let win = window ?? primaryWindow(for: running) {
                var minimizedRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
                   let isMinimized = minimizedRef as? Bool, isMinimized {
                    AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                AXUIElementSetAttributeValue(win, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(win, kAXRaiseAction as CFString)
            }
        }

        // Belt-and-suspenders AppKit activation alongside AXFrontmost
        _ = running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }

    private func launchAndAlign(_ app: ChatApp, generation: Int) {
        guard let url = app.resolveAppURL() else {
            statusMessage = "未检测到 \(app.displayName)，请确认已安装"
            return
        }
        statusMessage = "正在启动 \(app.displayName)..."
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] running, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.statusMessage = "启动 \(app.displayName) 失败: \(error.localizedDescription)"
                    return
                }
                self.statusMessage = nil
                if let running {
                    self.schedulePostLaunchAlignment(running, app: app, generation: generation)
                }
            }
        }
    }

    private func schedulePostLaunchAlignment(_ running: NSRunningApplication, app: ChatApp, generation: Int) {
        for delay in [0.2, 0.55, 1.1, 1.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.switchGeneration == generation,
                      self.activeApp == app,
                      !self.isHiddenWorkspace else { return }
                self.activateAndAlign(running, app: app, generation: generation)
                self.attachAXObserver(to: running)
            }
        }
    }

    private func enforceUnifiedFrame(_ rect: CGRect, on running: NSRunningApplication, app: ChatApp, generation: Int) {
        if let win = primaryWindow(for: running) {
            applyAppKitFrame(rect, to: win)
        }
        // Re-assert unified size, position & frontmost z-order after unhide/switch settles
        for delay in [0.08, 0.24] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.switchGeneration == generation,
                      self.activeApp == app,
                      !self.isHiddenWorkspace,
                      !self.isRailDragging,
                      self.hasAccessibilityPermission,
                      let win = self.primaryWindow(for: running) else { return }
                self.applyAppKitFrame(self.chatFrameAppKit, to: win)
                if !running.isActive {
                    self.promoteToFront(running, app: app, window: win)
                }
                self.onRailFrameNeeded?(self.railFrameAppKit)
                self.onOrderRailFront?()
            }
        }
    }

    private func activateAndAlign(_ running: NSRunningApplication, app: ChatApp, generation: Int) {
        running.unhide()

        guard hasAccessibilityPermission else {
            _ = running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            return
        }

        if let win = primaryWindow(for: running) {
            var minimizedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
               let isMinimized = minimizedRef as? Bool, isMinimized {
                AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            applyAppKitFrame(chatFrameAppKit, to: win)
            promoteToFront(running, app: app, window: win)
            enforceUnifiedFrame(chatFrameAppKit, on: running, app: app, generation: generation)
        } else {
            if let url = app.resolveAppURL() {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: config)
                schedulePostLaunchAlignment(running, app: app, generation: generation)
            }
        }
    }

    private func syncFromActiveWindowIfNeeded() {
        guard !isRailDragging, !isHiddenWorkspace, hasAccessibilityPermission else { return }
        // Grace window while FocusWindow is enforcing unified size/position on switch
        if Date().timeIntervalSince(lastSwitchDate) < 0.45 { return }

        guard let running = runningApplication(for: activeApp),
              !running.isHidden else {
            return
        }

        if observedPID != running.processIdentifier {
            attachAXObserver(to: running)
        }

        guard let win = primaryWindow(for: running),
              let liveFrame = readAppKitFrame(of: win) else {
            return
        }

        var minimizedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
           let isMin = minimizedRef as? Bool, isMin {
            isHiddenWorkspace = true
            onOrderRailOut?()
            return
        }

        guard liveFrame.width >= 350, liveFrame.height >= 350 else { return }

        let dx = abs(liveFrame.minX - chatFrameAppKit.minX)
        let dy = abs(liveFrame.minY - chatFrameAppKit.minY)
        let dw = abs(liveFrame.width - chatFrameAppKit.width)
        let dh = abs(liveFrame.height - chatFrameAppKit.height)

        if dx > 0.5 || dy > 0.5 || dw > 0.5 || dh > 0.5 {
            chatFrameAppKit = liveFrame
            if dw > 1 || dh > 1 {
                persistUnifiedSize(liveFrame)
            }
            onRailFrameNeeded?(railFrameAppKit)
        }
    }

    private func screenContaining(_ rect: CGRect) -> NSScreen? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    // MARK: - Accessibility Helpers

    private func runningApplication(for app: ChatApp) -> NSRunningApplication? {
        for bid in app.bundleIdentifiers {
            if let found = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                return found
            }
        }
        return NSWorkspace.shared.runningApplications.first { running in
            guard let name = running.localizedName else { return false }
            return app.fallbackAppNames.contains(name)
        }
    }

    private func matchChatApp(_ running: NSRunningApplication) -> ChatApp? {
        if let bid = running.bundleIdentifier {
            for app in ChatApp.allCases where app.bundleIdentifiers.contains(bid) {
                return app
            }
        }
        if let name = running.localizedName {
            for app in ChatApp.allCases where app.fallbackAppNames.contains(name) {
                return app
            }
        }
        return nil
    }

    private func primaryWindow(for running: NSRunningApplication) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            return nil
        }

        var bestWindow: AXUIElement?
        var bestArea: CGFloat = 0

        for win in windows {
            AXUIElementSetMessagingTimeout(win, 0.25)
            var subroleRef: CFTypeRef?
            let subrole: String
            if AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let sr = subroleRef as? String {
                subrole = sr
            } else {
                subrole = ""
            }
            if !subrole.isEmpty && subrole != (kAXStandardWindowSubrole as String) {
                continue
            }
            if let frame = readAppKitFrame(of: win) {
                let area = frame.width * frame.height
                if area > bestArea && frame.width >= 300 && frame.height >= 300 {
                    bestArea = area
                    bestWindow = win
                }
            }
        }
        return bestWindow ?? windows.first
    }

    private var primaryScreenMaxY: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 1080
    }

    private func readAppKitFrame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return nil
        }
        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize) else {
            return nil
        }
        let appKitY = primaryScreenMaxY - axPos.y - axSize.height
        return CGRect(x: axPos.x, y: appKitY, width: axSize.width, height: axSize.height)
    }

    private func applyAppKitPosition(_ rect: CGRect, to window: AXUIElement) {
        var axPoint = CGPoint(x: rect.minX, y: primaryScreenMaxY - rect.maxY)
        if let posValue = AXValueCreate(.cgPoint, &axPoint) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        }
    }

    /// Diff-aware frame application: skips redundant AX writes when already aligned (eliminating
    /// Electron/Qt edge repaints), and only re-asserts size if the window resisted the first resize.
    private func applyAppKitFrame(_ rect: CGRect, to window: AXUIElement) {
        let current = readAppKitFrame(of: window)
        let needsPos = current.map { abs($0.minX - rect.minX) > 1.0 || abs($0.minY - rect.minY) > 1.0 } ?? true
        let needsSize = current.map { abs($0.width - rect.width) > 1.0 || abs($0.height - rect.height) > 1.0 } ?? true
        guard needsPos || needsSize else { return }

        var axSize = CGSize(width: rect.width, height: rect.height)
        var axPoint = CGPoint(x: rect.minX, y: primaryScreenMaxY - rect.maxY)
        if needsSize, let sizeValue = AXValueCreate(.cgSize, &axSize) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        if needsPos, let posValue = AXValueCreate(.cgPoint, &axPoint) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        }
        if needsSize {
            let after = readAppKitFrame(of: window)
            let stillNeedsSize = after.map { abs($0.width - rect.width) > 1.0 || abs($0.height - rect.height) > 1.0 } ?? false
            if stillNeedsSize, let sizeValue = AXValueCreate(.cgSize, &axSize) {
                AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            }
        }
    }

    // MARK: - Dock Unread Badge Sync (AXStatusLabel)

    private func refreshUnreadBadges() {
        guard hasAccessibilityPermission else { return }
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return
        }
        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        AXUIElementSetMessagingTimeout(dockElement, 0.25)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return
        }

        var foundBadges: [ChatApp: String?] = [.wechat: nil, .qq: nil]

        for list in children {
            var itemsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(list, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                  let items = itemsRef as? [AXUIElement] else {
                continue
            }
            for item in items {
                var titleRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success,
                      let title = titleRef as? String else {
                    continue
                }
                let matchedApp: ChatApp?
                if title == "WeChat" || title == "微信" {
                    matchedApp = .wechat
                } else if title == "QQ" {
                    matchedApp = .qq
                } else {
                    matchedApp = nil
                }
                guard let matchedApp else { continue }

                var badgeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &badgeRef) == .success,
                   let badge = badgeRef as? String, !badge.isEmpty {
                    foundBadges[matchedApp] = badge
                }
            }
        }

        for app in ChatApp.allCases {
            var slot = states[app] ?? AppSlotState()
            slot.unreadBadge = foundBadges[app] ?? nil
            states[app] = slot
        }
    }
}
