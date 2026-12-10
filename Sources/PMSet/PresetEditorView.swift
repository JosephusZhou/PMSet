import SwiftUI

struct PresetEditorView: View {
    enum Mode {
        case builtin, existing(Preset), new
    }

    let mode: Mode
    let onExit: () -> Void
    let onCreateFromBuiltin: () -> Void
    /// 是否是详情栏当前真正可见的一页。切到「组合」后本页只是留着保状态，
    /// 不能继续往窗口工具栏里挂返回按钮。
    let isActive: Bool

    @EnvironmentObject private var app: PMSetAppModel
    @State private var preset: Preset?
    @State private var name = ""
    @State private var values: [String: Int] = [:]
    @State private var minutes: [String: String] = [:]
    @State private var availableKeys: Set<String> = []
    /// 默认方案的取值，用来给缺值的设置兜底。
    @State private var defaultValues: [String: Int] = [:]
    /// 打开已有方案时原本未设置的键：用户未改动前保存时保持缺席，避免把临时系统值固化进去。
    @State private var inheritedKeys: Set<String> = []
    @State private var editingName = false
    @State private var nameBeforeEditing = ""
    @FocusState private var nameFocused: Bool
    @State private var loaded = false
    @State private var busy = false
    @State private var confirmingDeletion = false
    @State private var status = ""
    @State private var hasError = false
    private let store = PresetStore.shared
    private let manager = PMSetManager()

    private var isBuiltin: Bool {
        if case .builtin = mode { return true }
        return false
    }

    /// macOS 13 没有工具栏桥接，返回箭头只能退回内容区。
    private static var usesToolbarBackButton: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    let previewValues = withDefaultValues(values)
                    let blocked = PowerDependency.blockedKeys(draft: previewValues)
                    let warnings = PowerDependency.warnings(draft: previewValues)
                    ForEach(PowerGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title).font(.headline)
                            Text(group.summary).foregroundStyle(.secondary)
                            VStack(spacing: 0) {
                                let keys = PowerKey.all.filter { $0.group == group }
                                ForEach(keys) { info in
                                    if info.id != keys.first?.id { Divider().padding(.horizontal, 14) }
                                    option(info, blocked: blocked[info.key], warning: warnings[info.key])
                                        .padding(14)
                                }
                            }
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .frame(maxWidth: 760)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            footer.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .toolbar {
            if Self.usesToolbarBackButton, isActive {
                ToolbarItem(placement: .navigation) { backButton }
            }
        }
        .disabled(busy || !loaded)
        .task {
            guard !loaded else { return }
            let snapshot = await Task.detached(priority: .userInitiated) { SystemPowerReader().snapshot() }.value
            guard !Task.isCancelled else { return }
            load(snapshot)
        }
        .alert("删除方案「\(name)」？", isPresented: $confirmingDeletion) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive, action: delete)
        } message: {
            Text("删除后无法恢复，系统会保留当前电源配置。")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            // macOS 13 没有工具栏桥接，返回箭头只能留在内容区，且用纯图标不用文字胶囊。
            if #unavailable(macOS 14) { inlineBackButton }
            title
            if isBuiltin {
                let note = store.builtinPreset.values.isEmpty ? "内置方案 · 只读（应用一次默认方案后将记录本机出厂值）" : "内置方案 · 只读"
                Label(note, systemImage: "lock").foregroundStyle(.secondary)
            }
        }
    }

    /// 方案名直接点标题改：内置方案只读，自定义方案点一下变输入框，回车收尾。
    @ViewBuilder
    private var title: some View {
        if isBuiltin || !editingName {
            Text(displayName)
                .font(.largeTitle.bold())
                .contentShape(.rect)
                .onTapGesture(perform: beginNameEditing)
                .help(isBuiltin ? "内置方案不可改名" : "点击修改方案名称")
        } else {
            TextField("方案名称", text: $name)
                .font(.largeTitle.bold())
                .textFieldStyle(.plain)
                .focused($nameFocused)
                .onSubmit(endNameEditing)
                .onExitCommand(perform: cancelNameEditing)
                .onChange(of: nameFocused) { focused in
                    if !focused { endNameEditing() }
                }
                .frame(maxWidth: 520)
                .onAppear { DispatchQueue.main.async { nameFocused = true } }
        }
    }

    /// 载入完成前 name 还是空的，用方案本身的名字顶上，避免标题闪一下空白。
    private var displayName: String {
        if !name.isEmpty { return name }
        switch mode {
        case .builtin: return store.builtinPreset.name
        case .existing(let preset): return preset.name
        case .new: return "新建方案"
        }
    }

    private func beginNameEditing() {
        guard !isBuiltin, !editingName else { return }
        nameBeforeEditing = name
        editingName = true
    }

    /// 回车或失焦结束编辑：去首尾空白，空名字回退到改之前的值。
    private func endNameEditing() {
        guard editingName else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmed.isEmpty ? nameBeforeEditing : trimmed
        editingName = false
        nameFocused = false
    }

    private func cancelNameEditing() {
        guard editingName else { return }
        name = nameBeforeEditing
        editingName = false
        nameFocused = false
    }

    private var backButton: some View {
        // 工具栏按钮用 Label + iconOnly，让系统按工具栏规格算尺寸；
        // 加 .borderless 会被工具栏的可伸高区域撑成竖长胶囊。
        Button(action: onExit) {
            Label("返回方案", systemImage: "chevron.left")
                .labelStyle(.iconOnly)
        }
        .help("返回方案")
    }

    /// macOS 13 内容区里的返回箭头，没有工具栏可依，需要自己给样式。
    private var inlineBackButton: some View {
        Button(action: onExit) {
            Label("返回方案", systemImage: "chevron.left")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .imageScale(.large)
        .help("返回方案")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !status.isEmpty {
                Text(status).foregroundStyle(hasError ? Color.red : Color.secondary).textSelection(.enabled)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                if isBuiltin {
                    Button("以此新建方案", action: onCreateFromBuiltin)
                } else {
                    if preset != nil {
                        Button("删除", action: confirmDeletion)
                    }
                    Button("保存") { save(apply: false) }
                        .buttonStyle(.borderedProminent)
                    Button("保存并应用") { save(apply: true) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func option(_ info: PowerKey, blocked: String?, warning: String?) -> some View {
        let reason = availableKeys.contains(info.key) ? blocked : "本机不支持此设置"
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title).font(.headline)
                Text(info.key).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(info.shortDesc).foregroundStyle(.secondary)
                if let reason {
                    Label(reason, systemImage: "info.circle").foregroundStyle(.secondary)
                } else if let warning = warning ?? risk(for: info) {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control(info).disabled(isBuiltin || reason != nil)
        }
    }

    @ViewBuilder
    private func control(_ info: PowerKey) -> some View {
        let key = info.key
        let selection = Binding<Int?>(
            get: { values[key] ?? defaultValues[key] },
            set: { newValue in
                guard newValue != (values[key] ?? defaultValues[key]) else { return }
                inheritedKeys.remove(key)
                values[key] = newValue
            }
        )
        switch info.valueKind {
        case .minutes:
            HStack {
                TextField(info.title, text: Binding(get: { minutes[key] ?? "" }, set: { input in
                    guard input != (minutes[key] ?? "") else { return }
                    inheritedKeys.remove(key)
                    minutes[key] = input
                    if let value = parseMinutes(input) { values[key] = value }
                    else if input.trimmingCharacters(in: .whitespaces).isEmpty { values.removeValue(forKey: key) }
                }), prompt: Text(defaultValues[key].map { "默认 \($0)" } ?? "默认"))
                    .labelsHidden()
                    .multilineTextAlignment(.center)
                    .frame(width: 90)
                Text("分钟").foregroundStyle(.secondary)
            }
        case .toggle:
            Toggle(info.title, isOn: Binding(
                get: { (values[key] ?? defaultValues[key]) == 1 },
                set: { isOn in
                    let target = isOn ? 1 : 0
                    guard target != (values[key] ?? defaultValues[key]) else { return }
                    inheritedKeys.remove(key)
                    values[key] = target
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
        case .hibernateMode:
            Picker(info.title, selection: selection) {
                Text("0 纯内存睡眠").tag(Optional(0))
                Text("3 安全睡眠").tag(Optional(3))
                Text("25 休眠").tag(Optional(25))
                if let value = values[key] ?? defaultValues[key], ![0, 3, 25].contains(value) { Text("\(value)").tag(Optional(value)) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func risk(for info: PowerKey) -> String? {
        let current = values[info.key] ?? defaultValues[info.key]
        switch info.key {
        case "disablesleep": return current == 1 ? info.warning : nil
        case "sleep", "displaysleep", "tcpkeepalive": return current == 0 ? info.warning : nil
        default: return nil
        }
    }

    private func parseMinutes(_ input: String) -> Int? {
        let text = input.trimmingCharacters(in: .whitespaces)
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }

    private func load(_ snapshot: PowerSnapshot) {
        availableKeys = snapshot.availableKeys
        let builtin = store.builtinPreset
        let defaults = PresetEditorDraft.baseline(builtinValues: builtin.values, snapshotValues: snapshot.values)
        defaultValues = defaults
        switch mode {
        case .builtin:
            preset = builtin
            name = builtin.name
            inheritedKeys = []
            values = defaults
        case .existing(let existing):
            preset = existing
            name = existing.name
            inheritedKeys = Set(PowerKey.allKeys.filter { existing.values[$0] == nil })
            values = existing.values
        case .new:
            name = "我的方案"
            var suffix = 2
            while store.presets.contains(where: { $0.name == name }) {
                name = "我的方案 \(suffix)"
                suffix += 1
            }
            inheritedKeys = []
            values = defaults
        }
        minutes = values.mapValues(String.init)
        loaded = true
    }

    private func withDefaultValues(_ input: [String: Int]) -> [String: Int] {
        PresetEditorDraft.mergedForSave(values: input, defaults: defaultValues, inheritedKeys: [])
    }

    private func draftValuesForSave() -> [String: Int] {
        PresetEditorDraft.mergedForSave(values: values, defaults: defaultValues, inheritedKeys: inheritedKeys)
    }

    private func save(apply: Bool) {
        guard !isBuiltin, !busy else { return }
        endNameEditing()
        for info in PowerKey.all where info.valueKind == .minutes && availableKeys.contains(info.key) {
            let text = minutes[info.key, default: ""].trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, parseMinutes(text) == nil {
                setStatus("「\(info.title)」请输入非负整数。留空用默认值，0 表示永不。", error: true)
                return
            }
        }

        do {
            let draft = draftValuesForSave()
            if !apply {
                try persist(name: name, values: draft, activate: false)
                return
            }
            let validatedName = try preset.map { try store.validateName(name, excludingID: $0.id) } ?? store.validateCanAdd(name: name)
            busy = true
            setStatus("正在写入系统…")
            let completion: (ApplyReport) -> Void = { report in
                busy = false
                if !report.success {
                    app.refreshAsync()
                    let failures = report.failedKeys.sorted { $0.key < $1.key }.map { "\($0.key)：\($0.value)" }
                    setStatus((["写入失败，草稿已保留。"] + failures + [report.message]).joined(separator: "\n"), error: true)
                } else {
                    do {
                        try persist(name: validatedName, values: draft, activate: true)
                        app.refreshAsync()
                        setStatus(report.message.isEmpty ? "当前已处于该方案状态，无需修改。" : report.message)
                    } catch {
                        app.refreshAsync()
                        setStatus("已应用，但保存方案失败：\(error.localizedDescription)", error: true)
                    }
                }
                app.offerSleepIfNeeded(report)
            }
            if var target = preset {
                target.values = draft
                manager.applyPreset(target, completion: completion)
            } else {
                manager.applyDraft(draft, completion: completion)
            }
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func persist(name: String, values: [String: Int], activate: Bool) throws {
        if let preset {
            try store.rename(id: preset.id, newName: name)
            store.update(id: preset.id, values: values)
            self.preset = store.preset(id: preset.id)
            self.name = self.preset?.name ?? name
            // 兜底补齐的值要立刻反映到界面上，避免输入框还空着但方案里已经有值。
            self.values = values
            self.minutes = values.mapValues(String.init)
            setStatus("已保存方案「\(self.name)」")
        } else {
            let created = try store.add(name: name, values: values)
            if activate { store.setActive(id: created.id) }
            onExit()
        }
        notifyStoreChanged()
    }

    private func confirmDeletion() {
        guard let preset else { return }
        do {
            try store.validateDeletion(id: preset.id)
            confirmingDeletion = true
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func delete() {
        guard let preset else { return }
        do {
            try store.delete(id: preset.id)
            notifyStoreChanged()
            onExit()
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func notifyStoreChanged() {
        NotificationCenter.default.post(name: .presetStoreDidChange, object: nil)
    }

    private func setStatus(_ message: String, error: Bool = false) {
        status = message
        hasError = error
    }
}

enum PresetEditorDraft {
    /// 内置默认方案尚未采集快照时，避免把当前系统临时开启的禁止睡眠/屏幕常亮当作默认基线。
    static func baseline(builtinValues: [String: Int], snapshotValues: [String: Int]) -> [String: Int] {
        if !builtinValues.isEmpty { return builtinValues }
        var result = snapshotValues.filter { PowerKey.allKeys.contains($0.key) }
        if result["disablesleep"] != nil { result["disablesleep"] = 0 }
        if result["sleep"] == 0 { result["sleep"] = 10 }
        if result["displaysleep"] == 0 { result["displaysleep"] = 10 }
        return result
    }

    /// 合并待保存的键值：用户未改动过的原本缺失键继续保持缺席；用户主动清空的键用安全基线补齐。
    static func mergedForSave(values: [String: Int], defaults: [String: Int], inheritedKeys: Set<String>) -> [String: Int] {
        var result = values
        for info in PowerKey.all where result[info.key] == nil && !inheritedKeys.contains(info.key) {
            if let fallback = defaults[info.key] { result[info.key] = fallback }
        }
        return result
    }
}
