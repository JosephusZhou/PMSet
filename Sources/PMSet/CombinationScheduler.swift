import AppKit

final class CombinationScheduler {
    typealias Apply = (Preset, @escaping (ApplyReport) -> Void) -> Void
    typealias Preparation = (@escaping (String?) -> Void) -> Void

    static let didChange = Notification.Name("PMSet.combinationSchedulerDidChange")
    /// 退出时最多等正在进行的写入这么久，超时直接放行，避免退不出去。
    static let quitTimeout: TimeInterval = 2.5
    static let shared = CombinationScheduler(
        store: .shared,
        presets: { PresetStore.shared.presets },
        apply: { PMSetManager().applyPreset($0, silently: true, completion: $1) },
        checkHelper: { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let ready = PrivilegedHelperManager.shared.isHelperVersionCompatible()
                DispatchQueue.main.async { done(ready ? nil : "辅助工具未安装、版本不兼容或无法连接。") }
            }
        }
    )

    private let store: CombinationStore
    private let presets: () -> [Preset]
    private let apply: Apply
    private let checkHelper: Preparation
    private let now: () -> Date
    private let calendar: () -> Calendar
    private let timersEnabled: Bool
    private var timer: Timer?
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var pending: [(@escaping () -> Void) -> Void] = []
    private var busy = false
    private var stopping = false
    private var refreshPending = false
    private var forceRefresh = false
    private var quitWhenIdle: (() -> Void)?

    private(set) var appliedPreset: Preset?
    private(set) var nextSwitch: Date?
    private(set) var issue: String?
    var active: PresetCombination? { store.active }

    init(
        store: CombinationStore,
        presets: @escaping () -> [Preset],
        apply: @escaping Apply,
        checkHelper: @escaping Preparation,
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .autoupdatingCurrent },
        timersEnabled: Bool = true
    ) {
        self.store = store
        self.presets = presets
        self.apply = apply
        self.checkHelper = checkHelper
        self.now = now
        self.calendar = calendar
        self.timersEnabled = timersEnabled
    }

    func start() {
        guard observations.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let notifications: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
            (.default, .presetStoreDidChange)
        ]
        for (center, name) in notifications {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh(force: name != .presetStoreDidChange)
            }
            observations.append((center, observer))
        }
        refresh(force: true)
    }

    deinit {
        timer?.invalidate()
        for (center, observer) in observations { center.removeObserver(observer) }
    }

    func activate(_ combination: PresetCombination, prepare: @escaping Preparation, completion: @escaping (String?) -> Void) {
        enqueue(onStop: { completion("正在退出，已取消操作。") }) { done in
            prepare { error in
                if let error {
                    completion(error)
                    done()
                    return
                }
                self.applyCurrent(combination, force: true) { applied, error in
                    if let error {
                        completion(error)
                        self.refresh(force: true)
                    } else {
                        do {
                            try self.store.setActive(combination)
                            self.appliedPreset = applied
                            self.issue = nil
                            self.scheduleNext()
                            self.refresh()
                            completion(nil)
                        } catch {
                            completion("已写入电源设置，但无法保存启用状态：\(error.localizedDescription)")
                            self.refresh(force: true)
                        }
                    }
                    done()
                }
            }
        }
    }

    func deactivate(ifMatching id: UUID? = nil, completion: @escaping (String?) -> Void) {
        enqueue(onStop: { completion("正在退出，已取消操作。") }) { done in
            do {
                if id == nil || self.active?.id == id {
                    try self.clearActive()
                }
                completion(nil)
            } catch {
                completion(error.localizedDescription)
            }
            done()
        }
    }

    func applyManually(completion: @escaping (ApplyReport) -> Void, operation: @escaping (@escaping (ApplyReport) -> Void) -> Void) {
        enqueue(onStop: {
            var report = ApplyReport()
            report.failedKeys["状态"] = "正在退出"
            report.message = "正在退出，未写入电源设置。"
            completion(report)
        }) { done in
            operation { report in
                var result = report
                if report.failedKeys.isEmpty {
                    do {
                        try self.clearActive()
                    } catch {
                        result.failedKeys["停用组合"] = error.localizedDescription
                        result.message += "\n电源设置已应用，但未能停用组合。"
                        self.refresh(force: true)
                    }
                }
                completion(result)
                done()
            }
        }
    }

    func refresh(force: Bool = false) {
        guard !stopping else { return }
        refreshPending = true
        forceRefresh = forceRefresh || force
        drain()
    }

    func stopForQuit(completion: @escaping () -> Void) {
        stopping = true
        timer?.invalidate()
        pending.removeAll()
        quitWhenIdle = completion
        drain()
        // 正在写系统时也不能把退出卡死：等不到空闲就超时放行。
        // 底层的 XPC / AppleScript 一旦没有回调，busy 会一直为 true，没有这条兜底就永远退不出去。
        guard quitWhenIdle != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quitTimeout) { [weak self] in
            guard let self, let pending = self.quitWhenIdle else { return }
            self.quitWhenIdle = nil
            pending()
        }
    }

    private func enqueue(onStop: () -> Void, _ operation: @escaping (@escaping () -> Void) -> Void) {
        guard !stopping else {
            onStop()
            return
        }
        pending.append(operation)
        drain()
    }

    private func drain() {
        guard !busy else { return }
        if stopping {
            let completion = quitWhenIdle
            quitWhenIdle = nil
            completion?()
            return
        }
        if !pending.isEmpty {
            busy = true
            pending.removeFirst()(finished)
            return
        }
        guard refreshPending else { return }
        refreshPending = false
        let force = forceRefresh
        forceRefresh = false
        guard let active else { return }
        busy = true
        applyCurrent(active, force: force) { applied, error in
            self.appliedPreset = applied
            self.issue = error
            self.scheduleNext()
            if let applied, active.presetID(at: self.now(), calendar: self.calendar()) != applied.id {
                self.refresh()
            }
            self.finished()
        }
    }

    private func finished() {
        busy = false
        drain()
    }

    private func applyCurrent(_ combination: PresetCombination, force: Bool, completion: @escaping (Preset?, String?) -> Void) {
        let available = presets()
        if let error = combination.validationIssue(availableIDs: Set(available.map(\.id))) {
            completion(nil, error)
            return
        }
        let id = combination.presetID(at: now(), calendar: calendar())
        guard let preset = available.first(where: { $0.id == id }) else {
            completion(nil, "当前时段的方案已缺失。")
            return
        }
        let alreadyApplied = appliedPreset?.id == id && (preset.isBuiltin || appliedPreset?.values == preset.values)
        if !force && alreadyApplied {
            completion(preset, nil)
            return
        }
        checkHelper { error in
            if let error {
                completion(nil, error)
                return
            }
            if combination.presetID(at: self.now(), calendar: self.calendar()) != id
                || self.presets().first(where: { $0.id == id }) != preset {
                self.applyCurrent(combination, force: force, completion: completion)
                return
            }
            self.apply(preset) { report in
                let succeeded = report.failedKeys.isEmpty
                completion(succeeded ? preset : nil, succeeded ? nil : report.message)
            }
        }
    }

    private func clearActive() throws {
        guard active != nil else { return }
        try store.setActive(nil)
        appliedPreset = nil
        issue = nil
        scheduleNext()
    }

    private func scheduleNext() {
        timer?.invalidate()
        let date = now()
        nextSwitch = active.flatMap { combination in
            combination.timeIssue == nil ? combination.nextSwitch(after: date, calendar: calendar()) : nil
        }
        if timersEnabled, active != nil, !stopping {
            let retry = issue == nil ? nil : date.addingTimeInterval(60)
            if let fireDate = [nextSwitch, retry].compactMap({ $0 }).min() {
                let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in self?.refresh() }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
