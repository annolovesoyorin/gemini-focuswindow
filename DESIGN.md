# Design System: FocusWindow (macOS)

Synthesized from Claude (`apple-design`, `emil-design-eng`, `write-swift`) and Antigravity (`taste-design`, `design-md`).

## 1. Visual Theme & Atmosphere
A restrained, native macOS utility rail designed to disappear into the OS chrome. Daily-app balanced density, translucent depth with vibrancy, zero decorative clutter, and instant zero-latency switching between WeChat and QQ.

## 2. Color Palette & Roles
- **Dark Surface Base** (`#18181B`, Zinc-900 translucent tint) — Primary dark-mode rail material over `NSVisualEffectView.Material.sidebar` (never pure `#000000`)
- **Light Surface Base** (`#F9FAFB`, Canvas White translucent tint) — Primary light-mode rail material over native vibrancy
- **Whisper Border Dark / Light** (`rgba(255,255,255,0.09)` / `rgba(24,24,27,0.09)`) — 1px structural hairline separating the rail from the docked chat window
- **Active Pill Surface** (`rgba(255,255,255,0.12)` dark / `rgba(24,24,27,0.07)` light) — Selected app container fill
- **Calibrated Accent** (`#0D9488` Teal-600 dark / `#0F766E` Teal-700 light) — Single accent for the active vertical indicator bar and focus ring (saturation < 80%, no purple/neon glow)
- **Unread Crimson** (`#DC2626`) — Semantic unread badge with white tabular numerals (`font-variant-numeric: tabular-nums`)

## 3. Typography Rules
- **System Optical UI Font** (SF Pro / macOS system font) — Weight-driven hierarchy, negative tracking on compact labels, `monospacedDigit()` on all unread counts and shortcut hints so badges never jitter.
- **No emojis** in UI chrome; crisp SF Symbols and native app icons only.

## 4. Interaction & Motion Philosophy
- **Zero-animation high-frequency switching**: Switching between WeChat and QQ (via click or `⌥1` / `⌥2`) snaps immediately with zero transition delay (Raycast principle from `emil-design-eng`).
- **Instant press feedback**: Pointer-down immediately scales buttons to `0.96` (`110ms ease-out`).
- **Critically damped indicator spring**: Active pill bar uses `spring(response: 0.28, dampingFraction: 1.0)` — no bounce, interruptible, disabled under Reduce Motion.
- **1:1 Direct Manipulation**: Dragging the rail's top grip moves the docked chat window in real time; moving or resizing WeChat/QQ magnetically pulls the rail along so both read as one unified window.

## 5. Anti-Patterns (Banned)
- No pure `#000000` backgrounds
- No neon/purple outer glows or heavy drop shadows
- No emojis in chrome
- No artificial animation delay on keyboard-triggered app switches
