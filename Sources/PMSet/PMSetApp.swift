import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum PMSetApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = LaunchDelegate()
        if app.activationPolicy() != .accessory { app.setActivationPolicy(.accessory) }
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class LaunchDelegate: NSObject, NSApplicationDelegate {
    private let model = PMSetAppModel()
    private var statusItem: NSStatusItem?
    private var iconObservation: AnyCancellable?
    private lazy var mainWindow = MainWindow(model: model)
    private lazy var submenuCoordinator = MenuBarSubmenuCoordinator(model: model)
    private var panel: MenuBarPanel?
    private var contentController: NSHostingController<MenuBarPopoverView>?
    private var isClosingPanel = false
    private var panelCloseGeneration = 0
    // 面板展示期间挂外部点击监听：面板自己不激活 App，点其他 App 收不到本地事件。
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openMainWindow = { [weak self] in self?.mainWindow.show() }
        model.refresh()

        submenuCoordinator.applyPreset = { [weak self] preset in
            self?.runAfterClosingPanel { self?.model.apply(preset) }
        }
        submenuCoordinator.toggleCombination = { [weak self] combination in
            self?.runAfterClosingPanel { self?.model.toggleCombination(combination) }
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "PMSet"
        item.button?.target = self
        item.button?.action = #selector(togglePopover(_:))
        statusItem = item
        iconObservation = model.$snapshot.sink { [weak self] snapshot in
            self?.updateIcon(noSleep: snapshot.sleepDisabled)
        }
        installKeyboardShortcuts()

        for name in [Notification.Name.presetStoreDidChange, CombinationScheduler.didChange, CombinationStore.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appDidResignActive),
                                               name: NSApplication.didResignActiveNotification, object: nil)
        CombinationScheduler.shared.start()
        model.startObservingSystemTheme()
        model.checkStartup()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var completedSynchronously = false
        var returnedLater = false
        CombinationScheduler.shared.stopForQuit {
            if returnedLater {
                sender.reply(toApplicationShouldTerminate: true)
            } else {
                completedSynchronously = true
            }
        }
        if completedSynchronously { return .terminateNow }
        returnedLater = true
        return .terminateLater
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        if notification.name == .presetStoreDidChange {
            model.refreshPresets()
        } else if notification.name == CombinationStore.didChange {
            model.refreshCombinations()
        } else {
            model.refreshAsync()
        }
    }

    private func updateIcon(noSleep: Bool) {
        let image = NSImage(named: noSleep ? "MenuBarAwake" : "MenuBarSleep")
            ?? NSImage(systemSymbolName: noSleep ? "bolt.fill" : "moon.zzz.fill", accessibilityDescription: "PMSet")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    private func installKeyboardShortcuts() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(item("退出 PMSet", #selector(quit), key: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"),
                                     ("复制", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"),
                                     ("全选", #selector(NSText.selectAll(_:)), "a"),
                                     ("关闭窗口", #selector(NSWindow.performClose(_:)), "w")] {
            editMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: - 菜单栏卡片面板

    @objc private func togglePopover(_ sender: Any?) {
        if isClosingPanel, let panel {
            // 淡出途中再次点击按重新打开处理，立即中止淡出并恢复可见。
            isClosingPanel = false
            panelCloseGeneration += 1
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().alphaValue = 1
            }
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.makeKey()
            startDismissWatchers()
            return
        }
        if panel?.isVisible == true {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        // 先完成布局再量尺寸，避免取到上一轮 runloop 的旧高度。
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = contentController?.view.fittingSize ?? NSSize(width: MenuBarPopoverView.width, height: 320)
        panel.setContentSize(size)
        let itemRect = buttonWindow.convertToScreen(button.bounds)
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrameOrigin(MenuBarPopoverView.panelOrigin(itemRect: itemRect, panelSize: size, visibleFrame: visible))
        isClosingPanel = false
        panelCloseGeneration += 1
        panel.alphaValue = 1
        // 面板是懒创建的，模式可能在两次展示之间变过，展示前补一次外观。
        model.applyAppearance()
        panel.orderFrontRegardless()
        // 面板成为 key window 后 Esc 才能触发收起（.nonactivatingPanel 不会激活 App）。
        panel.makeKey()
        startDismissWatchers()
        model.refreshAsync()
    }

    private func closePanel() {
        guard let panel, panel.isVisible, !isClosingPanel else { return }
        isClosingPanel = true
        panelCloseGeneration += 1
        let generation = panelCloseGeneration
        stopDismissWatchers()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // 动画完成回调是 Sendable 闭包，操作面板状态需要显式回到 MainActor。
            MainActor.assumeIsolated {
                self?.finishClosingPanel(generation: generation)
            }
        })
        // 动画回调异常丢失时强制收尾，避免 isClosingPanel 卡死导致弹窗永久失效。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.finishClosingPanel(generation: generation)
        }
    }

    private func finishClosingPanel(generation: Int) {
        guard isClosingPanel, panelCloseGeneration == generation else { return }
        isClosingPanel = false
        guard let panel else { return }
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    /// 无气泡箭头的圆角卡片：NSPopover 没有公开 API 去掉箭头，改用无边框 NSPanel 自绘圆角背景。
    private func makePanel() -> MenuBarPanel {
        let panel = MenuBarPanel(contentRect: .zero,
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // 失焦关闭由 didResignActive 观察者处理；hidesOnDeactivate 在 App 未激活时会把面板直接藏掉。
        panel.hidesOnDeactivate = false
        panel.onEscape = { [weak self] in self?.closePanel() }
        model.followAppearance(of: panel)

        let content = MenuBarPopoverView(
            model: model,
            openMainWindow: { [weak self] in
                self?.runAfterClosingPanel { self?.model.showMainWindow() }
            },
            showPresetMenu: { [weak self] anchor in self?.submenuCoordinator.popUpPresets(relativeTo: anchor) },
            showCombinationMenu: { [weak self] anchor in self?.submenuCoordinator.popUpCombinations(relativeTo: anchor) },
            showAppearanceMenu: { [weak self] anchor in self?.submenuCoordinator.popUpAppearance(relativeTo: anchor) },
            changeHelper: { [weak self] in
                self?.runAfterClosingPanel { self?.model.confirmHelperChange() }
            },
            quit: { [weak self] in
                self?.runAfterClosingPanel { self?.model.confirmQuit() }
            }
        )
        let controller = NSHostingController(rootView: content)
        // contentView 的 frame 由窗口直接设置，关掉 autoresizing 翻译会被 autolayout 压成 0 尺寸。
        panel.contentView = makePanelBackground(hosting: controller.view)
        contentController = controller
        return panel
    }

    /// macOS 26 用液态玻璃承接菜单栏卡片，保持纯主色高对比；旧系统与 macOS 15 CI SDK 回退毛玻璃。
    private func makePanelBackground(hosting contentView: NSView) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 16
            // 同步裁剪外层 layer，避免内部 CABackdropLayer 与窗口阴影在四角露成直角矩形。
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 16
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            glass.contentView = contentView
            return glass
        }
        #endif
        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        contentView.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: background.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        return background
    }

    /// 面板里的跳转/操作先收起面板再执行，避免面板盖住主窗口的提示 sheet 或授权框。
    private func runAfterClosingPanel(_ action: @escaping () -> Void) {
        closePanel()
        action()
    }

    // MARK: - 失焦自动关闭

    private func startDismissWatchers() {
        stopDismissWatchers()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // 全局监听回调已在主线程，但闭包本身不带 MainActor 标注。
            MainActor.assumeIsolated {
                self?.closePanelFromExternalEvent()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                // 点面板自身交给 SwiftUI；点状态栏图标交给按钮 action 切开关。
                if event.window === self.panel || event.window === self.statusItem?.button?.window { return }
                self.closePanelFromExternalEvent()
            }
            return event
        }
    }

    @objc private func appDidResignActive() {
        closePanelFromExternalEvent()
    }

    private func closePanelFromExternalEvent() {
        // 二级菜单在自己的事件追踪循环里运行，点外部先把菜单收掉，不能顺带把面板也关了；
        // 刚选完外观子项时面板要留在原地变色，同样不能被菜单带出来的那次失焦收掉。
        guard panel?.isVisible == true, !submenuCoordinator.consumeDismissSuppression() else { return }
        closePanel()
    }

    private func stopDismissWatchers() {
        for monitor in [globalClickMonitor, localClickMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        globalClickMonitor = nil
        localClickMonitor = nil
    }

    // MARK: - 动作

    @objc private func quit() { model.confirmQuit() }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }
}

/// 无边框圆角面板：borderless 面板默认不能成为 key window，重写后 Esc 才能触发收起。
@MainActor
private final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
