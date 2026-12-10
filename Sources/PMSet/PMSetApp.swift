import AppKit
import Combine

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
private final class LaunchDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = PMSetAppModel()
    private var statusItem: NSStatusItem?
    private var iconObservation: AnyCancellable?
    private lazy var mainWindow = MainWindow(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openMainWindow = { [weak self] in self?.mainWindow.show() }
        model.refresh()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "PMSet"
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        iconObservation = model.$snapshot.sink { [weak self] snapshot in
            self?.updateIcon(noSleep: snapshot.sleepDisabled)
        }
        rebuildMenu(menu)
        installKeyboardShortcuts()

        for name in [Notification.Name.presetStoreDidChange, CombinationScheduler.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange(_:)), name: name, object: nil)
        }
        CombinationScheduler.shared.start()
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refresh()
        rebuildMenu(menu)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        if notification.name == .presetStoreDidChange {
            model.refreshPresets()
        } else {
            model.refreshAsync()
        }
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(item("打开主窗口", #selector(openMainWindow)))
        menu.addItem(.separator())

        let checkedID = model.checkedPresetID
        for preset in model.presets.prefix(3) { menu.addItem(presetItem(preset, checkedID: checkedID)) }
        let remaining = model.presets.dropFirst(3)
        if !remaining.isEmpty {
            let more = NSMenuItem(title: "更多", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for preset in remaining { submenu.addItem(presetItem(preset, checkedID: checkedID)) }
            more.submenu = submenu
            menu.addItem(more)
        }

        menu.addItem(.separator())
        let helperState = model.isManagingHelper ? "处理中…" : (model.helperInstalled ? "已安装" : "未安装")
        let helperItem = item("辅助工具：\(helperState)", #selector(changeHelper))
        helperItem.isEnabled = !model.isManagingHelper
        menu.addItem(helperItem)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        menu.addItem(NSMenuItem(title: "当前版本：\(version.map { "v\($0)" } ?? "开发版")", action: nil, keyEquivalent: ""))
        menu.addItem(item("关于", #selector(openAbout)))
        menu.addItem(item("退出", #selector(quit)))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func presetItem(_ preset: Preset, checkedID: String?) -> NSMenuItem {
        let item = item(preset.name, #selector(applyPreset(_:)))
        item.representedObject = preset.id
        item.state = preset.id == checkedID ? .on : .off
        return item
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

    @objc private func openMainWindow() { model.openMainWindow() }
    @objc private func changeHelper() { model.confirmHelperChange() }
    @objc private func quit() { model.confirmQuit() }

    @objc private func applyPreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let preset = PresetStore.shared.preset(id: id) else { return }
        model.apply(preset)
    }

    @objc private func openAbout() {
        guard let url = URL(string: "https://github.com/JosephusZhou/PMSet") else { return }
        NSWorkspace.shared.open(url)
    }
}
