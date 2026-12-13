import AppKit

/// 菜单栏弹窗右侧的二级菜单：菜单构建与点击动作都收在这里，方便单测。
@MainActor
final class MenuBarSubmenuCoordinator: NSObject, NSMenuDelegate {
    private let model: PMSetAppModel
    /// 菜单追踪期间弹窗不能被失焦误关。
    private(set) var isTracking = false
    /// 测试注入点：为空时走模型真正的应用流程。
    var applyPreset: ((Preset) -> Void)?
    /// 测试注入点：为空时走模型真正的启停流程。
    var toggleCombination: ((PresetCombination) -> Void)?

    init(model: PMSetAppModel) {
        self.model = model
    }

    func popUpPresets(relativeTo anchor: NSView) {
        popUp(makePresetMenu(), relativeTo: anchor)
    }

    func popUpCombinations(relativeTo anchor: NSView) {
        popUp(makeCombinationMenu(), relativeTo: anchor)
    }

    func makePresetMenu() -> NSMenu {
        let menu = makeMenu()
        guard !model.presets.isEmpty else {
            menu.addItem(placeholder("暂无方案"))
            return menu
        }
        let checkedID = model.checkedPresetID
        for preset in model.presets {
            menu.addItem(item(preset.name, representedObject: preset.id,
                              state: preset.id == checkedID ? .on : .off,
                              action: #selector(applyPresetItem(_:))))
        }
        return menu
    }

    func makeCombinationMenu() -> NSMenu {
        let menu = makeMenu()
        guard !model.combinations.isEmpty else {
            menu.addItem(placeholder("暂无组合"))
            return menu
        }
        let activeID = model.activeCombination?.id
        for combination in model.combinations {
            menu.addItem(item(combination.name, representedObject: combination.id,
                              state: combination.id == activeID ? .on : .off,
                              action: #selector(toggleCombinationItem(_:))))
        }
        return menu
    }

    @objc func applyPresetItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let preset = model.presets.first(where: { $0.id == id }) else { return }
        if let applyPreset {
            applyPreset(preset)
        } else {
            model.apply(preset)
        }
    }

    @objc func toggleCombinationItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let combination = model.combinations.first(where: { $0.id == id }) else { return }
        if let toggleCombination {
            toggleCombination(combination)
        } else {
            model.toggleCombination(combination)
        }
    }

    func menuWillOpen(_ menu: NSMenu) { isTracking = true }

    func menuDidClose(_ menu: NSMenu) { isTracking = false }

    /// 二级菜单贴在弹窗侧边：优先右侧，右侧放不下翻到左侧，两侧都放不下退回右侧交给系统钳制。
    static func submenuOrigin(panelRect: NSRect, anchorRect: NSRect, menuSize: NSSize, visibleFrame: NSRect) -> NSPoint {
        let gap: CGFloat = 6
        let rightX = panelRect.maxX + gap
        let leftX = panelRect.minX - gap - menuSize.width
        let fitsRight = visibleFrame.width == 0 || rightX + menuSize.width <= visibleFrame.maxX
        let fitsLeft = visibleFrame.width > 0 && leftX >= visibleFrame.minX
        let x = (fitsRight || !fitsLeft) ? rightX : leftX
        return NSPoint(x: x, y: anchorRect.midY)
    }

    private func popUp(_ menu: NSMenu, relativeTo anchor: NSView) {
        menu.delegate = self
        guard let window = anchor.window else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let anchorRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        menu.update()
        // 行在面板里有 14pt 内边距，行的边不等于面板的边：必须按窗口边缘算，否则菜单会压在面板上。
        let origin = Self.submenuOrigin(panelRect: window.frame,
                                        anchorRect: anchorRect,
                                        menuSize: menu.size,
                                        visibleFrame: visible)
        menu.popUp(positioning: nil, at: origin, in: nil)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        return menu
    }

    private func item(_ title: String, representedObject: Any, state: NSControl.StateValue,
                      action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = representedObject
        item.state = state
        return item
    }

    private func placeholder(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
