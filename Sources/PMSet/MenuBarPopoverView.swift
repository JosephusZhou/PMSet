import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    static let width: CGFloat = 210

    /// 优先与状态栏图标左对齐，右侧放不下时切为与图标右对齐，并保底留在屏幕可见区内。
    static func panelOrigin(itemRect: NSRect, panelSize: NSSize, visibleFrame: NSRect) -> NSPoint {
        let margin: CGFloat = 4
        let y = itemRect.minY - panelSize.height - 2
        guard visibleFrame.width > 0 else {
            return NSPoint(x: itemRect.minX, y: y)
        }
        let leftAligned = itemRect.minX
        let preferredX = (leftAligned + panelSize.width <= visibleFrame.maxX - margin)
            ? leftAligned
            : itemRect.maxX - panelSize.width
        let x = max(visibleFrame.minX + margin, min(preferredX, visibleFrame.maxX - panelSize.width - margin))
        return NSPoint(x: x, y: y)
    }

    @ObservedObject var model: PMSetAppModel
    let openMainWindow: () -> Void
    let showPresetMenu: (NSView) -> Void
    let showCombinationMenu: (NSView) -> Void
    let showAppearanceMenu: (NSView) -> Void
    let changeHelper: () -> Void
    let quit: () -> Void

    @State private var presetAnchor: NSView?
    @State private var combinationAnchor: NSView?
    @State private var appearanceAnchor: NSView?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(spacing: 4) {
                actionRow("打开主窗口") { openMainWindow() }
                actionRow("方案", hasSubmenu: true) {
                    if let presetAnchor { showPresetMenu(presetAnchor) }
                }
                .background(AnchorView { presetAnchor = $0 })
                actionRow("组合", hasSubmenu: true) {
                    if let combinationAnchor { showCombinationMenu(combinationAnchor) }
                }
                .background(AnchorView { combinationAnchor = $0 })
                actionRow("外观", hasSubmenu: true) {
                    if let appearanceAnchor { showAppearanceMenu(appearanceAnchor) }
                }
                .background(AnchorView { appearanceAnchor = $0 })
                actionRow("辅助工具：\(helperState)", disabled: model.isManagingHelper, action: changeHelper)
            }
            Button(action: quit) {
                Text("退出 PMSet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .preferredColorScheme(model.appearanceMode.resolvedColorScheme)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("PMSet")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("当前方案：\(model.currentPresetDisplayName)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let active = model.activeCombination {
                Text("当前组合：\(active.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionRow(_ title: String, hasSubmenu: Bool = false, disabled: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(disabled ? .secondary : .primary)
                Spacer()
                if hasSubmenu {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var helperState: String {
        if model.isManagingHelper { return "处理中…" }
        return model.helperInstalled ? "已安装" : "未安装"
    }

    /// 二级菜单要贴着这一行的右缘弹出，需要拿到这行对应的 AppKit 视图当锚点。
    private struct AnchorView: NSViewRepresentable {
        let onResolve: (NSView) -> Void

        func makeNSView(context: Context) -> NSView {
            let view = NSView(frame: .zero)
            DispatchQueue.main.async { onResolve(view) }
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}
