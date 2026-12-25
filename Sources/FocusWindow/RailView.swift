import AppKit
import SwiftUI

struct RailView: View {
    @Bindable var coordinator: FocusCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var activeIndicatorNamespace

    @State private var hoveredApp: ChatApp? = nil

    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.051, green: 0.580, blue: 0.533) // #0D9488 Calibrated Teal
            : Color(red: 0.059, green: 0.463, blue: 0.431) // #0F766E
    }

    private var surfaceOverlay: Color {
        if reduceTransparency {
            return colorScheme == .dark
                ? Color(red: 0.094, green: 0.094, blue: 0.106)
                : Color(red: 0.976, green: 0.980, blue: 0.984)
        }
        return colorScheme == .dark
            ? Color(red: 0.094, green: 0.094, blue: 0.106).opacity(0.64)
            : Color(red: 0.976, green: 0.980, blue: 0.984).opacity(0.72)
    }

    private var whisperBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.12)
            : Color(red: 0.094, green: 0.094, blue: 0.106).opacity(0.11)
    }

    var body: some View {
        ZStack {
            VisualEffectBackdrop(material: .sidebar, blendingMode: .behindWindow)
                .overlay(surfaceOverlay)

            VStack(spacing: 0) {
                // macOS native-style traffic lights (Close/Hide, Minimize, Zoom)
                TrafficLightHeader(
                    onClose: { coordinator.hideUnifiedWorkspace() },
                    onMinimize: { coordinator.minimizeUnifiedWorkspace() },
                    onZoom: { coordinator.toggleZoomUnifiedWorkspace() }
                )
                .padding(.top, 11)
                .padding(.bottom, 4)

                // Direct 1:1 drag grip area
                DragGripHeader(coordinator: coordinator)
                    .frame(height: 18)

                // App switcher buttons
                VStack(spacing: 10) {
                    ForEach(ChatApp.allCases) { app in
                        AppRailButton(
                            app: app,
                            icon: coordinator.icon(for: app),
                            state: coordinator.states[app] ?? AppSlotState(),
                            isActive: coordinator.activeApp == app,
                            isHovered: hoveredApp == app,
                            accentColor: accentColor,
                            indicatorNamespace: activeIndicatorNamespace,
                            reduceMotion: reduceMotion
                        ) {
                            coordinator.select(app, triggeredByKeyboard: false)
                        }
                        .onHover { hovering in
                            hoveredApp = hovering ? app : (hoveredApp == app ? nil : hoveredApp)
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, 8)

                // Middle empty region is also draggable for effortless repositioning
                DragHandleNSView(coordinator: coordinator)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom subtle utility bar
                VStack(spacing: 6) {
                    if !coordinator.hasAccessibilityPermission {
                        UtilityIconButton(
                            systemName: "lock.shield",
                            helpText: "授权辅助功能以启用窗口对齐与未读角标",
                            tint: Color(red: 0.851, green: 0.467, blue: 0.024)
                        ) {
                            coordinator.openAccessibilitySettings()
                        }
                    }

                    UtilityIconButton(
                        systemName: "macwindow.on.rectangle",
                        helpText: "重新对齐当前窗口",
                        tint: .secondary
                    ) {
                        coordinator.realignActiveWindow()
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .frame(width: DockLayoutMetrics.railWidth)
        .clipShape(
            RoundedRectangle(
                cornerRadius: DockLayoutMetrics.railCornerRadius,
                style: .continuous
            )
        )
        .overlay(
            RoundedRectangle(
                cornerRadius: DockLayoutMetrics.railCornerRadius,
                style: .continuous
            )
            .stroke(whisperBorder, lineWidth: 1)
        )
    }
}

private struct TrafficLightHeader: View {
    let onClose: () -> Void
    let onMinimize: () -> Void
    let onZoom: () -> Void

    @State private var isGroupHovered = false

    var body: some View {
        HStack(spacing: 6) {
            TrafficLightDot(
                fill: Color(red: 1.0, green: 0.373, blue: 0.341),      // #FF5F57
                stroke: Color(red: 0.878, green: 0.267, blue: 0.243),
                symbol: "xmark",
                symbolColor: Color(red: 0.30, green: 0.04, blue: 0.03),
                showSymbol: isGroupHovered,
                helpText: "隐藏聚合窗口 (⌥W)",
                action: onClose
            )
            TrafficLightDot(
                fill: Color(red: 0.996, green: 0.737, blue: 0.180),    // #FEBC2E
                stroke: Color(red: 0.875, green: 0.620, blue: 0.094),
                symbol: "minus",
                symbolColor: Color(red: 0.36, green: 0.23, blue: 0.02),
                showSymbol: isGroupHovered,
                helpText: "最小化聚合窗口",
                action: onMinimize
            )
            TrafficLightDot(
                fill: Color(red: 0.157, green: 0.784, blue: 0.251),    // #28C840
                stroke: Color(red: 0.106, green: 0.659, blue: 0.188),
                symbol: "plus",
                symbolColor: Color(red: 0.03, green: 0.28, blue: 0.06),
                showSymbol: isGroupHovered,
                helpText: "切换放大 / 标准尺寸",
                action: onZoom
            )
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { isGroupHovered = $0 }
    }
}

private struct TrafficLightDot: View {
    let fill: Color
    let stroke: Color
    let symbol: String
    let symbolColor: Color
    let showSymbol: Bool
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(fill)
                    .overlay(
                        Circle()
                            .stroke(stroke.opacity(0.65), lineWidth: 0.6)
                    )
                if showSymbol {
                    Image(systemName: symbol)
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(symbolColor.opacity(0.85))
                }
            }
            .frame(width: 11.5, height: 11.5)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help(helpText)
    }
}

private struct AppRailButton: View {
    let app: ChatApp
    let icon: NSImage?
    let state: AppSlotState
    let isActive: Bool
    let isHovered: Bool
    let accentColor: Color
    let indicatorNamespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var activeFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
    }

    private var hoverFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                if isActive {
                    Capsule()
                        .fill(accentColor)
                        .frame(width: 3, height: 22)
                        .offset(x: -5)
                        .matchedGeometryEffect(id: "activeBar", in: indicatorNamespace)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 1.0),
                            value: isActive
                        )
                }

                VStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 32, height: 32)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .opacity(isActive ? 1.0 : (state.isRunning ? 0.86 : 0.52))
                            } else {
                                Image(systemName: app.fallbackSymbol)
                                    .font(.system(size: 18, weight: .medium))
                                    .frame(width: 32, height: 32)
                                    .foregroundStyle(isActive ? accentColor : .secondary)
                            }
                        }

                        if let badge = state.unreadBadge, state.hasUnread {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, badge.count > 1 ? 4.5 : 0)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(
                                    Capsule()
                                        .fill(Color(red: 0.863, green: 0.149, blue: 0.149))
                                )
                                .offset(x: 6, y: -5)
                        }
                    }

                    Text(app.displayName)
                        .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                        .tracking(-0.01)
                        .foregroundStyle(isActive ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isActive ? activeFill : (isHovered ? hoverFill : .clear))
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help("\(app.displayName) (\(app.shortcutHint))")
    }
}

private struct TactileScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

private struct UtilityIconButton: View {
    let systemName: String
    let helpText: String
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : .clear)
                )
        }
        .buttonStyle(TactileScaleButtonStyle())
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct DragGripHeader: View {
    let coordinator: FocusCoordinator

    var body: some View {
        ZStack {
            DragHandleNSView(coordinator: coordinator)
            Capsule()
                .fill(Color.secondary.opacity(0.28))
                .frame(width: 24, height: 3)
                .allowsHitTesting(false)
        }
    }
}

private struct DragHandleNSView: NSViewRepresentable {
    let coordinator: FocusCoordinator

    func makeNSView(context: Context) -> DragCatcherView {
        let view = DragCatcherView()
        view.coordinator = coordinator
        return view
    }

    func updateNSView(_ nsView: DragCatcherView, context: Context) {
        nsView.coordinator = coordinator
    }

    final class DragCatcherView: NSView {
        weak var coordinator: FocusCoordinator?
        private var initialMouseScreen: CGPoint = .zero
        private var initialWindowOrigin: CGPoint = .zero

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let win = window else { return }
            initialMouseScreen = NSEvent.mouseLocation
            initialWindowOrigin = win.frame.origin
            coordinator?.beginRailDrag()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let win = window else { return }
            let current = NSEvent.mouseLocation
            let dx = current.x - initialMouseScreen.x
            let dy = current.y - initialMouseScreen.y
            let newOrigin = CGPoint(
                x: round(initialWindowOrigin.x + dx),
                y: round(initialWindowOrigin.y + dy)
            )
            win.setFrameOrigin(newOrigin)
            coordinator?.updateRailOrigin(newOrigin)
        }

        override func mouseUp(with event: NSEvent) {
            coordinator?.endRailDrag()
        }
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
