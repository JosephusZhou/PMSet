import AppKit

/// 外观应用层：只对**显式注册**的窗口（主窗口、菜单栏面板）写 `window.appearance`。
///
/// 刻意不遍历 `NSApp.windows`：TMSkip 那种「跳过 borderless + statusBar 窗口」的启发式
/// 会把 PMSet 自己的菜单栏面板一起跳掉（面板同样是 borderless + `.statusBar`）。
/// 也**不设置 `NSApp.appearance`**：一设，状态栏模板图标就按应用外观着色，
/// 与菜单栏实际明暗对不上。
@MainActor
final class AppearanceController {
    private final class WeakWindow {
        weak var window: NSWindow?
        init(_ window: NSWindow) { self.window = window }
    }

    private var windows: [WeakWindow] = []

    /// 把窗口加入外观白名单；重复注册同一窗口不会重复记录。
    func register(_ window: NSWindow) {
        prune()
        guard !windows.contains(where: { $0.window === window }) else { return }
        windows.append(WeakWindow(window))
    }

    /// 按给定模式重新解析并写所有已注册窗口；系统外观变化或面板展示前也调用它。
    func apply(_ mode: AppearanceMode) {
        prune()
        let appearance = mode.resolvedAppearance
        for entry in windows {
            guard let window = entry.window, window.appearance?.name != appearance.name else { continue }
            window.appearance = appearance
        }
    }

    private func prune() {
        windows.removeAll { $0.window == nil }
    }
}
