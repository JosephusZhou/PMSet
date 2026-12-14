import AppKit
import Combine

enum MainWindowSection: Hashable {
    case presets, combinations, settings
}

@MainActor
final class PMSetAppModel: ObservableObject {
    struct Prompt {
        let title: String
        let message: String
        var confirmTitle = "好"
        var destructive = false
        var cancel: (() -> Void)?
        var confirm: () -> Void = {}
    }

    @Published private(set) var snapshot = PowerSnapshot(values: [:], sectionValues: [:], availableKeys: [], sleepDisabled: false)
    @Published private(set) var presets: [Preset] = []
    @Published private(set) var helperInstalled = false
    @Published private(set) var isManagingHelper = false
    @Published private(set) var prompt: Prompt?
    @Published private(set) var combinations: [PresetCombination] = []
    @Published private(set) var activeCombination: PresetCombination?
    @Published private(set) var appearanceMode: AppearanceMode
    @Published var selectedSection: MainWindowSection = .presets
    var openMainWindow: () -> Void = {}

    /// 外观模式在 `UserDefaults` 里的键。
    nonisolated static let appearanceDefaultsKey = "appearanceMode"

    private let manager: PMSetManager
    private let combinationStore: CombinationStore
    private let scheduler: CombinationScheduler
    private let presetsProvider: () -> [Preset]
    private let appearanceDefaults: UserDefaults
    private let appearanceKey: String
    private let appearance = AppearanceController()
    private var appearanceObserver: NSObjectProtocol?
    private var pendingPrompts: [Prompt] = []
    // SwiftUI 必须先完成上一张 sheet 的关闭，才能展示下一张。
    private(set) var isDismissingPrompt = false
    private var startupChecked = false
    private var isQuitting = false
    private var snapshotGeneration = 0
    /// 测试注入点：为空时启用组合前走真实的 Helper 预检。
    var prepareCombination: CombinationScheduler.Preparation?

    init(manager: PMSetManager = PMSetManager(),
         combinationStore: CombinationStore = .shared,
         scheduler: CombinationScheduler = .shared,
         appearanceDefaults: UserDefaults = .standard,
         appearanceKey: String = PMSetAppModel.appearanceDefaultsKey,
         presets: @escaping () -> [Preset] = { [PresetStore.shared.builtinPreset] + PresetStore.shared.customPresets }) {
        self.manager = manager
        self.combinationStore = combinationStore
        self.scheduler = scheduler
        self.appearanceDefaults = appearanceDefaults
        self.appearanceKey = appearanceKey
        self.presetsProvider = presets
        // 缺键或存了认不出的值都回退跟随系统，保证老用户升级后行为不变。
        self.appearanceMode = appearanceDefaults.string(forKey: appearanceKey)
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }

    /// 切换外观模式并落盘，已注册的窗口立即按新模式渲染。
    func setAppearanceMode(_ mode: AppearanceMode) {
        guard mode != appearanceMode else { return }
        appearanceMode = mode
        appearanceDefaults.set(mode.rawValue, forKey: appearanceKey)
        applyAppearance()
    }

    /// 白名单入口：只有主窗口与菜单栏面板会跟随应用外观。
    func followAppearance(of window: NSWindow) {
        appearance.register(window)
        applyAppearance()
    }

    /// 按当前模式刷新所有已注册窗口；面板每次展示前也调用它。
    func applyAppearance() {
        appearance.apply(appearanceMode)
    }

    /// 跟随系统模式下，系统主题变化后要立刻重刷已注册窗口。
    func systemThemeDidChange() {
        applyAppearance()
    }

    var isObservingSystemTheme: Bool { appearanceObserver != nil }

    /// 开始监听系统主题变化通知（App 启动时调用一次）。
    func startObservingSystemTheme() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 通知已指定主队列，回调在主线程，但闭包本身不带 MainActor 标注。
            MainActor.assumeIsolated { self?.systemThemeDidChange() }
        }
    }

    func stopObservingSystemTheme() {
        guard let appearanceObserver else { return }
        DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        self.appearanceObserver = nil
    }

    var checkedPresetID: String? {
        let activeID = PresetStore.shared.activePresetID
        let matching = presets.filter { preset in
            let comparable = preset.values.filter { snapshot.isAvailable($0.key) }
            if comparable.isEmpty { return preset.id == activeID }
            if preset.isBuiltin { return snapshot.matchesBuiltinDefault(comparable: comparable) }
            return comparable.allSatisfy { snapshot.matchesAllPowerModes($0.key, target: $0.value) }
        }
        return matching.first { $0.id == activeID }?.id ?? matching.first?.id
    }

    static func presetDisplayName(checkedID: String?, presets: [Preset]) -> String {
        guard let checkedID, let preset = presets.first(where: { $0.id == checkedID }) else {
            return "未匹配，外部修改"
        }
        return preset.name
    }

    var currentPresetDisplayName: String {
        Self.presetDisplayName(checkedID: checkedPresetID, presets: presets)
    }

    func showMainWindow() {
        openMainWindow()
    }

    func refreshPresets() {
        presets = presetsProvider()
        helperInstalled = PrivilegedHelperManager.shared.isHelperInstalled
        refreshCombinations()
    }

    func refreshCombinations() {
        combinations = combinationStore.combinations
        activeCombination = scheduler.active
    }

    /// 菜单栏二级菜单与主窗口共用：已启用则停用，未启用则校验后启用。
    func toggleCombination(_ combination: PresetCombination) {
        let isActive = activeCombination?.id == combination.id
        if !isActive, let issue = combination.validationIssue(availableIDs: Set(presets.map(\.id))) {
            present(Prompt(title: "无法启用「\(combination.name)」", message: issue))
            return
        }
        let finish: (String?) -> Void = { [weak self] error in
            guard let self else { return }
            self.refreshCombinations()
            if let error {
                self.present(Prompt(title: isActive ? "停用「\(combination.name)」失败" : "启用「\(combination.name)」失败",
                                   message: error))
            }
        }
        if isActive {
            scheduler.deactivate(ifMatching: combination.id, completion: finish)
        } else {
            let prepare: CombinationScheduler.Preparation = prepareCombination ?? { [weak self] completion in
                guard let self else { return completion("已取消。") }
                self.prepareHelperForSchedule(completion: completion)
            }
            scheduler.activate(combination, prepare: prepare, completion: finish)
        }
    }

    func refresh() {
        snapshotGeneration += 1
        snapshot = SystemPowerReader().snapshot()
        refreshPresets()
    }

    func refreshAsync() {
        refreshPresets()
        snapshotGeneration += 1
        let generation = snapshotGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let latest = SystemPowerReader().snapshot()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.snapshotGeneration == generation else { return }
                self.snapshot = latest
            }
        }
    }

    func checkStartup() {
        guard !startupChecked else { return }
        startupChecked = true
        if CombinationScheduler.shared.active == nil, snapshot.sleepDisabled {
            present(Prompt(title: "当前处于「禁止睡眠」状态", message: "合盖也不会睡眠。可以切换到「默认睡眠方案」恢复。"))
        }
    }

    func apply(_ preset: Preset) {
        manager.applyPreset(preset) { report in
            self.refreshAsync()
            if !report.success {
                let failures = report.failedKeys.sorted { $0.key < $1.key }.map { "\($0.key)：\($0.value)" }
                let details = ([report.message] + failures).filter { !$0.isEmpty }.joined(separator: "\n")
                self.present(Prompt(title: "「\(preset.name)」应用未完成", message: details))
            } else if !report.appliedKeys.isEmpty, !report.needsSleepPrompt {
                self.present(Prompt(title: "「\(preset.name)」已应用", message: report.message))
            }
            self.offerSleepIfNeeded(report)
        }
    }

    func offerSleepIfNeeded(_ report: ApplyReport) {
        guard report.needsSleepPrompt else { return }
        present(Prompt(title: "已恢复允许睡眠",
                       message: "当前处于合盖状态。Mac 不会立即入睡，你可以选择现在就让它睡眠。",
                       confirmTitle: "立即睡眠", cancel: {}) {
            self.manager.sleepNow { success, canceled, message in
                if !success, !canceled { self.present(Prompt(title: "立即睡眠失败", message: message)) }
            }
        })
    }

    func confirmHelperChange() {
        guard !isManagingHelper else { return }
        let uninstall = helperInstalled
        let action = uninstall ? "卸载" : "安装"
        present(Prompt(title: "\(action)辅助工具？",
                       message: uninstall ? "卸载后，组合无法自动切换，手动修改将使用管理员密码授权。" : "安装后，PMSet 可以在后台修改电源设置。此操作需要管理员授权。",
                       confirmTitle: action, destructive: uninstall, cancel: {}) {
            self.changeHelper(uninstall: uninstall)
        })
    }

    private func changeHelper(uninstall: Bool) {
        guard !isManagingHelper else { return }
        isManagingHelper = true
        DispatchQueue.global(qos: .userInitiated).async {
            let helper = PrivilegedHelperManager.shared
            let result = uninstall ? helper.uninstallHelper() : helper.installHelper()
            DispatchQueue.main.async {
                self.isManagingHelper = false
                self.refreshAsync()
                if result.success { CombinationScheduler.shared.refresh(force: true) }
                guard !result.canceled else { return }
                let action = uninstall ? "卸载" : "安装"
                self.present(Prompt(title: "辅助工具\(action)\(result.success ? "完成" : "失败")",
                                    message: result.success ? "" : result.errorMessage))
            }
        }
    }

    /// 启用组合前确保 Helper 已安装且版本匹配；与菜单栏的安装/卸载操作共享 `isManagingHelper` 互斥锁。
    func prepareHelperForSchedule(completion: @escaping (String?) -> Void) {
        guard !isManagingHelper else {
            completion("正在处理辅助工具，请稍后再试。")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let ready = PrivilegedHelperManager.shared.isHelperVersionCompatible()
            DispatchQueue.main.async { [weak self] in
                guard let self else { completion("已取消。"); return }
                if ready { completion(nil); return }
                guard !self.isManagingHelper else {
                    completion("正在处理辅助工具，请稍后再试。")
                    return
                }
                self.present(.init(title: "自动切换需要辅助工具",
                                   message: "安装或更新辅助工具后，PMSet 才能按时间表自动切换方案。此操作需要管理员授权。",
                                   confirmTitle: "安装或更新", cancel: {
                    completion("已取消授权。组合已保存，尚未启用此次更改。")
                }, confirm: {
                    guard !self.isManagingHelper else {
                        completion("正在处理辅助工具，请稍后再试。")
                        return
                    }
                    self.isManagingHelper = true
                    DispatchQueue.global(qos: .userInitiated).async {
                        let result = PrivilegedHelperManager.shared.installHelper()
                        DispatchQueue.main.async {
                            self.isManagingHelper = false
                            self.refreshAsync()
                            completion(result.success ? nil : (result.canceled ? "已取消授权。" : result.errorMessage))
                        }
                    }
                }))
            }
        }
    }

    func confirmQuit() {
        // 真正停调度器放到 applicationShouldTerminate 里执行，避免退出被模态弹窗吞掉后调度器提前锁死。
        confirmQuit(scheduler: .shared, stopBeforeTerminate: false) { [weak self] in self?.terminate() }
    }

    /// 退出要能从 sheet 的按钮回调里走通：模态窗口还没收起时同步调 `terminate` 会被吞掉，
    /// 所以先挪到下一轮 runloop；万一第一次仍被吞，半秒后再补一次并放开重试。
    private func terminate() {
        DispatchQueue.main.async {
            NSApp.terminate(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.isQuitting = false
                NSApp.terminate(nil)
            }
        }
    }

    func confirmQuit(scheduler: CombinationScheduler, stopBeforeTerminate: Bool = true, terminate: @escaping () -> Void) {
        guard !isQuitting else { return }
        guard let active = scheduler.active else {
            return quit(scheduler: scheduler, stopBeforeTerminate: stopBeforeTerminate, terminate: terminate)
        }
        if prompt?.title == "退出 PMSet？" || pendingPrompts.contains(where: { $0.title == "退出 PMSet？" }) {
            showMainWindow()
            return
        }
        present(Prompt(title: "退出 PMSet？",
                       message: "「\(active.name)」已启用。退出后会停止自动切换并保留当前电源设置，下次启动会按当时的时间恢复组合。",
                       confirmTitle: "退出", destructive: true, cancel: {}) {
            self.quit(scheduler: scheduler, stopBeforeTerminate: stopBeforeTerminate, terminate: terminate)
        })
    }

    private func quit(scheduler: CombinationScheduler, stopBeforeTerminate: Bool, terminate: @escaping () -> Void) {
        guard !isQuitting else { return }
        isQuitting = true
        if stopBeforeTerminate {
            scheduler.stopForQuit(completion: terminate)
        } else {
            terminate()
        }
    }

    func present(_ request: Prompt) {
        if prompt == nil, !isDismissingPrompt { prompt = request } else { pendingPrompts.append(request) }
        showMainWindow()
    }

    func resolvePrompt(confirmed: Bool) {
        guard let request = prompt else { return }
        isDismissingPrompt = true
        prompt = nil
        if confirmed { request.confirm() } else { request.cancel?() }
    }

    func presentNextPrompt() {
        isDismissingPrompt = false
        guard prompt == nil, !pendingPrompts.isEmpty else { return }
        prompt = pendingPrompts.removeFirst()
        showMainWindow()
    }

    func handleWindowClosed() {
        isDismissingPrompt = false
        if prompt == nil, !pendingPrompts.isEmpty {
            prompt = pendingPrompts.removeFirst()
        }
    }
}
