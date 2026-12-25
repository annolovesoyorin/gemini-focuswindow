<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" height="128" alt="FocusWindow Icon" />
</p>

<h1 align="center">FocusWindow for macOS</h1>

<p align="center">
  <strong>把 macOS 上的微信与 QQ 聚合成「单窗口 + 左侧毛玻璃切换栏」的零延迟原生工作区</strong><br/>
  <em>A zero-dependency native Swift utility that docks WeChat &amp; QQ into one unified magnetic macOS workspace with live unread badges and instant hotkeys.</em>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-macOS_14.0%2B-0D9488?style=flat-square" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Language-Swift_5.9%2B-F05138?style=flat-square" alt="Swift" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-2563EB?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/License-MIT-555555?style=flat-square" alt="MIT License" />
</p>

---

## 核心特性 / Features

- **统一坐标与尺寸聚合 + 防后台窗口乱入**：微信 (`com.tencent.xinWeChat`) 与 QQ (`com.tencent.qq` / `com.tencent.macqq`) 共享同一套窗口矩形；切换时先置顶激活目标聊天窗再延迟隐藏原窗口并搭配 `TransitionVeilPanel` 轻柔毛玻璃过渡遮罩，彻底杜绝切换瞬间后台第三方窗口跳到聊天窗上方或画面闪烁。
- **零动画瞬时切换 + 全局快捷键**：通过侧边栏点击或 Carbon 全局热键（`⌥1` 切微信、`⌥2` 切 QQ、`⌥W` 一键隐藏/唤出聚合区）瞬时响应，且无需申请高敏感的“输入监控（Input Monitoring）”权限。
- **双向 1:1 磁吸跟随**：
  - 拖动或缩放微信/QQ 窗口时，通过 `AXObserver` 事件驱动 + `60Hz` 轻量同步，左侧毛玻璃切换栏零延迟实时吸附跟随并记忆新窗口尺寸；
  - 按住侧边栏顶部握把或中部空白处拖拽时，实时联动平移聊天窗口，体感如同一个原生单窗口。
- **实时 Dock 未读红点同步**：通过 macOS Accessibility 读取 `com.apple.dock` 的 `AXStatusLabel`，将微信和 QQ 的真实未读消息角标同步显示在侧边栏图标右上角（等宽数字不跳动）。
- **纯原生毛玻璃与三色交通灯**：基于 `NSPanel (.nonactivatingPanel)` + `NSVisualEffectView (.sidebar)`，不抢占聊天输入框焦点；顶部自带原生红黄绿按钮（隐藏聚合区、最小化、一键全屏工作区缩放/还原）。

---

## 快速构建与安装 / Quick Start

仅需安装 macOS 自带的 Xcode Command Line Tools（`xcode-select --install`），无需庞大的 Xcode 工程或任何第三方依赖：

```bash
git clone https://github.com/annolovesoyorin/gemini-focuswindow.git
cd gemini-focuswindow
chmod +x build_app.sh

# 编译当前芯片架构并安装到 /Applications/FocusWindow.app
./build_app.sh --install

# （可选）打 Apple Silicon + Intel 通用二进制包
./build_app.sh --universal
```

### 首次运行权限说明（重要）

FocusWindow 需要使用 **macOS 辅助功能（Accessibility）** 读写微信/QQ 窗口位置并读取 Dock 未读红点：

1. 打开 `/Applications/FocusWindow.app`，系统会自动提示辅助功能授权（也可点击侧边栏底部的盾牌图标或菜单栏图标 → **打开辅助功能设置…**）。
2. 前往 **系统设置 → 隐私与安全性 → 辅助功能**，打开 **FocusWindow** 开关。
3. > **提示**：如果你在本地重新执行 `./build_app.sh --install` 覆盖过 App，由于 Ad-hoc 签名哈希变化，请在辅助功能列表中先选中旧的 `FocusWindow` 点 `-` 移除，再重新添加勾选一次即可立即生效。

---

## 快捷键一览 / Shortcuts

| 快捷键 | 功能说明 |
| :--- | :--- |
| `⌥ + 1` (Option + 1) | 立即切换到 **微信** 并对齐窗口 |
| `⌥ + 2` (Option + 2) | 立即切换到 **QQ** 并对齐窗口 |
| `⌥ + W` (Option + W) | 一键 **隐藏 / 唤出** 整个聚合聊天工作区（老板键） |
| 菜单栏 `⌥ + R` | 强制重新对齐当前活跃聊天窗口 |

---

## 架构设计解析 / How It Works

```
Sources/FocusWindow/
├── Models.swift               # 目标聊天应用 Bundle ID 解析、图标缓存与侧边栏几何常量
├── GlobalHotKey.swift         # 基于 Carbon RegisterEventHotKey 的免输入监控全局热键
├── AccessibilityEngine.swift  # 核心状态机 FocusCoordinator：
│                              #   - AppKit(左下原点) <-> AXUIElement(左上原点) 跨坐标系精确换算
│                              #   - Size -> Position -> Size 三段注入克服 Qt/Electron 抗缩放特性
│                              #   - AXObserver (Moved/Resized/Miniaturized) + 60Hz 兜底磁吸同步
│                              #   - com.apple.dock AXStatusLabel 跨进程未读角标提取
├── RailView.swift             # SwiftUI + NSVisualEffectView 侧边栏、红黄绿灯与 1:1 拖拽手势捕获
└── AppDelegate.swift          # 非抢焦点 NSPanel 初始化、状态栏菜单与 NSWorkspace 外部激活接管
```

完整视觉规范参见 [DESIGN.md](DESIGN.md)。

---

## License

Released under the [MIT License](LICENSE).
