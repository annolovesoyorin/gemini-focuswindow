import AppKit
import Foundation

enum ChatApp: String, CaseIterable, Identifiable, Sendable {
    case wechat
    case qq

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wechat: "微信"
        case .qq: "QQ"
        }
    }

    var shortcutHint: String {
        switch self {
        case .wechat: "⌥1"
        case .qq: "⌥2"
        }
    }

    var bundleIdentifiers: [String] {
        switch self {
        case .wechat:
            ["com.tencent.xinWeChat"]
        case .qq:
            ["com.tencent.qq", "com.tencent.macqq"]
        }
    }

    var fallbackAppNames: [String] {
        switch self {
        case .wechat: ["WeChat", "微信"]
        case .qq: ["QQ"]
        }
    }

    var fallbackSymbol: String {
        switch self {
        case .wechat: "message.fill"
        case .qq: "bubble.left.and.bubble.right.fill"
        }
    }

    /// Resolve installed app URL on macOS if available.
    func resolveAppURL() -> URL? {
        for bid in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                return url
            }
        }
        for name in fallbackAppNames {
            let candidate = URL(fileURLWithPath: "/Applications/\(name).app")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    func resolveIcon() -> NSImage? {
        guard let url = resolveAppURL() else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

struct AppSlotState: Equatable, Sendable {
    var isRunning: Bool = false
    var isInstalled: Bool = true
    var unreadBadge: String? = nil

    var hasUnread: Bool {
        guard let unreadBadge, !unreadBadge.isEmpty, unreadBadge != "0" else {
            return false
        }
        return true
    }
}

struct DockLayoutMetrics: Equatable, Sendable {
    static let railWidth: CGFloat = 70
    static let railGap: CGFloat = 6
    static let railCornerRadius: CGFloat = 14
    static let defaultChatWidth: CGFloat = 940
    static let defaultHeight: CGFloat = 680
    static let minHeight: CGFloat = 520
    static let minChatWidth: CGFloat = 700
}
