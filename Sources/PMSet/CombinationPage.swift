import AppKit
import SwiftUI

struct CombinationPage: View {
    private static let menuWidth: CGFloat = 24

    @EnvironmentObject private var app: PMSetAppModel

    /// 是否是详情栏当前真正可见的一页。切到「方案」后本页只是留着保状态，
    /// 不能继续往窗口工具栏里挂返回按钮。
    let isActive: Bool

    private struct TimeRow: Identifiable {
        let id = UUID()
        var start: String
        var end: String
        var presetID: String

        init(_ period: PresetCombination.Period) {
            start = PresetCombination.Period.timeLabel(period.start)
            end = PresetCombination.Period.timeLabel(period.end)
            presetID = period.presetID
        }

        var period: PresetCombination.Period? {
            guard let start = Self.minute(start), let end = Self.minute(end) else { return nil }
            return .init(start: start, end: end, presetID: presetID)
        }

        private static func minute(_ text: String) -> Int? {
            let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
                  parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return hour * 60 + minute
        }
    }

    /// macOS 13 没有工具栏桥接，返回箭头只能退回内容区。
    private static var usesToolbarBackButton: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    private let store = CombinationStore.shared
    private let scheduler = CombinationScheduler.shared
    @State private var combinations = CombinationStore.shared.combinations
    @State private var active = CombinationScheduler.shared.active
    @State private var appliedPreset: Preset?
    @State private var nextSwitch: Date?
    @State private var schedulerIssue: String?
    @State private var editing: PresetCombination?
    @State private var name = ""
    @State private var editingName = false
    @State private var nameBeforeEditing = ""
    @State private var deleting: PresetCombination?
    @FocusState private var nameFocused: Bool
    @State private var fallbackID = ""
    @State private var rows: [TimeRow] = []
    @State private var message = ""
    @State private var hasError = false
    @State private var busy = false

    private var presets: [Preset] { app.presets }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                pageContent
            }
            // 按钮固定在底部，不跟内容一起滚（和方案详情页一致）。
            if editing != nil {
                footer
                    .padding(.horizontal, 28)
                    .padding(.vertical, 14)
            }
        }
        .toolbar {
            if Self.usesToolbarBackButton, isActive, editing != nil {
                ToolbarItem(placement: .navigation) { backButton }
            }
        }
        .disabled(busy)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: refreshStatus)
        .onReceive(NotificationCenter.default.publisher(for: CombinationScheduler.didChange)) { _ in refreshStatus() }
        .alert("删除组合？", isPresented: presenting($deleting), presenting: deleting) { combination in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { delete(combination) }
        } message: { combination in
            Text("「\(combination.name)」删除后无法恢复。系统当前的电源配置不会被修改。")
        }
    }

    private var backButton: some View {
        Button { editing = nil; message = "" } label: {
            Label("返回组合", systemImage: "chevron.left")
                .labelStyle(.iconOnly)
        }
        .help("返回组合")
    }

    /// macOS 13 内容区里的返回箭头，没有工具栏可依，需要自己给样式。
    private var inlineBackButton: some View {
        Button { editing = nil; message = "" } label: {
            Label("返回组合", systemImage: "chevron.left")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .imageScale(.large)
        .help("返回组合")
    }

    private var pageContent: some View {
        VStack(alignment: .leading, spacing: editing == nil ? 22 : 18) {
            VStack(alignment: .leading, spacing: 6) {
                if editing != nil {
                    // macOS 13 没有工具栏桥接，返回箭头只能留在内容区。
                    if #unavailable(macOS 14) { inlineBackButton }
                    title
                } else {
                    Text("组合").font(.largeTitle.bold())
                    Text("按时间自动切换睡眠方案。").font(.callout).foregroundStyle(.secondary)
                }
            }
            if editing == nil, let active {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("已启用「\(active.name)」").font(.headline)
                        if let schedulerIssue {
                            Text("自动切换暂不可用。\(schedulerIssue)").foregroundStyle(.red)
                        } else if let appliedPreset {
                            Text("当前方案：\(presets.first { $0.id == appliedPreset.id }?.name ?? appliedPreset.name)")
                        }
                        if let nextSwitch {
                            Text("下次切换：\(nextSwitch.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("停用", action: deactivate)
                }
                .padding(16)
                .background(panelBackground)
            }
            if editing == nil { combinationGrid } else { editor }
            if editing == nil, !message.isEmpty {
                Text(message).foregroundStyle(hasError ? Color.red : Color.secondary).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
    }

    private var combinationGrid: some View {
        let availableIDs = Set(presets.map(\.id))
        return VStack(alignment: .leading, spacing: 12) {
            if let error = store.loadError {
                Text("无法读取组合：\(error.localizedDescription)").foregroundStyle(.red)
            }
            LibraryGrid {
                ForEach(combinations) { combination in
                    combinationTile(combination, availableIDs: availableIDs)
                }
                LibraryCreateTile(title: "新建组合", action: create)
            }
        }
    }

    private func combinationTile(_ combination: PresetCombination, availableIDs: Set<String>) -> some View {
        let issue = combination.validationIssue(availableIDs: availableIDs)
        let fallback = presets.first { $0.id == combination.fallbackID }?.name ?? ""
        let summary = issue ?? "\(combination.periods.count) 个时间段 · 兜底：\(fallback)"

        return Button { edit(combination) } label: {
            VStack(alignment: .leading, spacing: 0) {
                LibraryTileIcon(systemImage: "clock", color: .accentColor)
                Text(combination.name)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.top, 12)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(issue == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            .modifier(LibraryTileSurface())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            combinationMenu(combination)
                .frame(width: Self.menuWidth, height: LibraryTileLayout.iconSize)
                .padding(LibraryTileLayout.inset)
        }
        .accessibilityLabel(combination.name)
        .accessibilityValue(summary)
        .accessibilityHint("编辑组合")
        .help(issue ?? combination.name)
    }

    private func combinationMenu(_ combination: PresetCombination) -> some View {
        Menu {
            Button("应用") { apply(combination) }
            Button("复制") { duplicate(combination) }
            Button("删除", role: .destructive) { deleting = combination }
        } label: {
            Text("⋮")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: Self.menuWidth, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(combination.name)的更多操作")
        .help("更多操作")
    }

    private func apply(_ combination: PresetCombination) {
        if let issue = combination.validationIssue(availableIDs: Set(presets.map(\.id))) {
            setMessage(issue, error: true)
            return
        }
        busy = true
        setMessage("正在应用组合…")
        scheduler.activate(combination, prepare: app.prepareHelperForSchedule) { issue in
            busy = false
            refreshStatus()
            setMessage(issue ?? "已应用「\(combination.name)」。", error: issue != nil)
        }
    }

    private func duplicate(_ combination: PresetCombination) {
        do {
            let copy = try store.duplicate(id: combination.id)
            refreshStatus()
            setMessage("已复制为「\(copy.name)」。")
        } catch {
            setMessage("复制失败：\(error.localizedDescription)", error: true)
        }
    }

    private func delete(_ combination: PresetCombination) {
        // 只有删的是正在生效的那套时才需要先停用，别把别的组合顺手停掉。
        guard store.active?.id == combination.id else {
            remove(combination)
            return
        }
        busy = true
        scheduler.deactivate(ifMatching: combination.id) { issue in
            busy = false
            if let issue {
                setMessage("删除失败：\(issue)", error: true)
                return
            }
            remove(combination)
        }
    }

    private func remove(_ combination: PresetCombination) {
        do {
            try store.delete(id: combination.id)
            refreshStatus()
            setMessage("已删除组合「\(combination.name)」。")
        } catch {
            setMessage("删除失败：\(error.localizedDescription)", error: true)
        }
    }

    private func presenting<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(.quaternary.opacity(0.45))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("兜底方案")
                picker("兜底方案", selection: $fallbackID)
                    .labelsHidden()
                    .frame(width: presetPickerWidth)
            }
            HStack {
                Text("自定义时间段").font(.headline)
                Spacer()
                Button { rows.append(TimeRow(.init(start: 570, end: 1140, presetID: ""))) } label: {
                    Label("添加", systemImage: "plus")
                }
            }
            VStack(spacing: 10) {
                ForEach($rows) { $row in
                    HStack(alignment: .center, spacing: 8) {
                        TextField("开始时间", text: $row.start, prompt: Text("09:30"))
                            .labelsHidden().frame(width: 64)
                        Text("–")
                        TextField("结束时间", text: $row.end, prompt: Text("19:00"))
                            .labelsHidden().frame(width: 64)
                        if let period = row.period, period.end < period.start { Text("次日结束").foregroundStyle(.secondary) }
                        picker("方案", selection: $row.presetID)
                            .labelsHidden()
                            .frame(width: presetPickerWidth)
                        Spacer(minLength: 8)
                        Button {
                            let id = row.id
                            rows.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Color.red))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("移除时段")
                        .accessibilityLabel("移除时段")
                    }
                    .padding(.vertical, 6)
                }
            }
            if let inheritanceHint { Text(inheritanceHint).foregroundStyle(.secondary) }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.isEmpty {
                Text(message).foregroundStyle(hasError ? Color.red : Color.secondary).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("保存") { save(apply: false) }.buttonStyle(.borderedProminent)
                Button("保存并应用") { save(apply: true) }.buttonStyle(.borderedProminent)
            }
        }
    }

    /// 组合名直接点标题改，回车收尾。
    @ViewBuilder
    private var title: some View {
        if editingName {
            TextField("组合名称", text: $name)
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
        } else {
            Text(name.isEmpty ? "新建组合" : name)
                .font(.largeTitle.bold())
                .contentShape(.rect)
                .onTapGesture(perform: beginNameEditing)
                .help("点击修改组合名称")
        }
    }

    private func beginNameEditing() {
        guard !editingName else { return }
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

    private func picker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("请选择方案").tag("")
            if !selection.wrappedValue.isEmpty, !presets.contains(where: { $0.id == selection.wrappedValue }) {
                Text("方案已缺失").tag(selection.wrappedValue)
            }
            ForEach(presets) { Text($0.name).tag($0.id) }
        }
    }

    /// 方案下拉的宽度按现有方案名里最长的那个算：几行能对齐，也不会像系统默认那样白撑一截。
    private var presetPickerWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let names = ["请选择方案", "方案已缺失"] + presets.map(\.name)
        let textWidth = names.reduce(CGFloat.zero) { widest, text in
            max(widest, (text as NSString).size(withAttributes: [.font: font]).width)
        }
        // 右侧箭头 + 左右内边距
        return ceil(textWidth) + 40
    }

    private var inheritanceHint: String? {
        let incomplete = draft?.inheritingSleepSettings(from: presets) ?? []
        guard !incomplete.isEmpty else { return nil }
        return "「\(incomplete.map(\.name).joined(separator: "、"))」可能沿用上一时段的睡眠设置。"
    }

    private var draft: PresetCombination? {
        guard var combination = editing else { return nil }
        combination.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        combination.fallbackID = fallbackID
        combination.periods = rows.compactMap(\.period)
        return combination
    }

    private func create() {
        edit(PresetCombination(name: store.nextDefaultName(), fallbackID: Preset.builtinDefaultID, periods: [.init(start: 570, end: 1140, presetID: "")]))
    }

    private func edit(_ combination: PresetCombination) {
        editing = combination
        name = combination.name
        fallbackID = combination.fallbackID
        rows = combination.periods.map(TimeRow.init)
        editingName = false
        nameFocused = false
        message = ""
    }

    private func save(apply: Bool) {
        endNameEditing()
        guard let combination = draft else { return }
        guard combination.periods.count == rows.count else {
            setMessage("请用 24 小时格式输入时间，例如 09:30。", error: true)
            return
        }
        if let issue = combination.validationIssue(availableIDs: Set(presets.map(\.id))) {
            let selectionMissing = fallbackID.isEmpty || combination.periods.contains { $0.presetID.isEmpty }
            setMessage(selectionMissing ? "请选择兜底方案及每个时间段的方案。" : issue, error: true)
            return
        }
        do {
            try store.save(combination)
        } catch {
            setMessage("保存失败：\(error.localizedDescription)", error: true)
            return
        }
        editing = combination
        refreshStatus()
        guard apply else {
            setMessage(active?.id == combination.id && active != combination ? "已保存。点击「保存并应用」更新当前时间表。" : "已保存。", error: false)
            return
        }
        busy = true
        setMessage("正在应用组合…", error: false)
        scheduler.activate(combination, prepare: app.prepareHelperForSchedule) { issue in
            busy = false
            setMessage(issue ?? "已应用。", error: issue != nil)
        }
    }

    private func deactivate() {
        busy = true
        scheduler.deactivate { issue in
            busy = false
            setMessage(issue ?? "已停用，保留当前电源设置。", error: issue != nil)
        }
    }

    private func refreshStatus() {
        combinations = store.combinations
        active = scheduler.active
        appliedPreset = scheduler.appliedPreset
        nextSwitch = scheduler.nextSwitch
        schedulerIssue = scheduler.issue
    }

    private func setMessage(_ string: String, error: Bool = false) {
        message = string
        hasError = error
    }
}
