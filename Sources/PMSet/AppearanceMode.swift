import AppKit
import SwiftUI

/// 外观模式：跟随系统 / 固定深色 / 固定浅色。
/// 声明顺序即菜单与下拉的展示顺序（跟随系统 → 深色 → 浅色）。
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色模式"
        case .light: return "浅色模式"
        }
    }

    /// 解析当前应生效的 SwiftUI 环境色，**永不返回 nil**：
    /// `.system` 时实时读系统外观并返回具体值，避免 macOS 上
    /// 「先设显式外观、再置 nil 恢复不了跟随系统」的已知问题。
    var resolvedColorScheme: ColorScheme {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return Self.systemIsDark() ? .dark : .light
        }
    }

    /// 与 `resolvedColorScheme` 同源的 NSAppearance（永不返回 nil），供窗口与菜单直接赋值。
    var resolvedAppearance: NSAppearance {
        resolvedColorScheme == .dark
            ? NSAppearance(named: .darkAqua)!
            : NSAppearance(named: .aqua)!
    }

    /// 系统当前是否为深色外观。
    /// 直接读系统设置（Apple Global Domain 的 `AppleInterfaceStyle`），
    /// **不依赖 `NSApp.effectiveAppearance`**——把 `NSApp.appearance` 设为显式值后再置 nil
    /// 并不总能还原系统外观，effectiveAppearance 可能停在旧值。
    /// - Parameter domain: 默认读真实全局域，测试可注入假域覆盖解析逻辑。
    static func systemIsDark(domain: [String: Any]? = UserDefaults.standard
        .persistentDomain(forName: "Apple Global Domain")) -> Bool {
        (domain?["AppleInterfaceStyle"] as? String) == "Dark"
    }
}
