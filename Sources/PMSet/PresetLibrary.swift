import SwiftUI
import UniformTypeIdentifiers

struct PresetLibrary: View {
    private static let menuWidth: CGFloat = 24

    let onSelect: (Preset) -> Void
    let onCreate: () -> Void

    @EnvironmentObject private var app: PMSetAppModel
    @State private var deleting: Preset?
    @State private var errorMessage: String?
    @State private var dropTargetID: String?

    private var store: PresetStore { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("方案").font(.largeTitle.bold())
                    Text("点击可查看或编辑，长按拖动自定义方案可排序。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                LibraryGrid {
                    ForEach(app.presets, content: tile)
                    LibraryCreateTile(title: "新建方案", action: onCreate)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
        }
        .alert("删除方案？", isPresented: presenting($deleting), presenting: deleting) { preset in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { update { try store.delete(id: preset.id) } }
        } message: { preset in
            Text("「\(preset.name)」删除后无法恢复。系统当前的电源配置不会被修改。")
        }
        .alert("操作失败", isPresented: presenting($errorMessage), presenting: errorMessage) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    private func tile(_ preset: Preset) -> some View {
        let card = presetCard(preset)
        return Group {
            if preset.isBuiltin {
                card
            } else {
                card.onDrag { PresetCardDrop.provider(for: preset.id) }
                    .onDrop(of: [PresetCardDrop.type], delegate: PresetCardDrop(
                        targetID: preset.id,
                        highlightedID: $dropTargetID,
                        move: move
                    ))
            }
        }
        .overlay(alignment: .topTrailing) {
            presetMenu(for: preset)
                .frame(width: Self.menuWidth, height: LibraryTileLayout.iconSize)
                .padding(LibraryTileLayout.inset)
        }
    }

    private func presetCard(_ preset: Preset) -> some View {
        Button { onSelect(preset) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    LibraryTileIcon(systemImage: "moon.fill", color: preset.isBuiltin ? .indigo : .teal)
                    Spacer(minLength: 0)
                    badge(isBuiltin: preset.isBuiltin)
                        .padding(.trailing, Self.menuWidth + 4)
                }
                Text(preset.name)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.top, 12)
                Text(summary(preset.values))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            .modifier(LibraryTileSurface(isDropTarget: dropTargetID == preset.id))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityValue(summary(preset.values))
        .accessibilityHint(preset.isBuiltin ? "查看内置方案" : "编辑自定义方案")
        .help(preset.name)
    }

    private func presetMenu(for preset: Preset) -> some View {
        Menu {
            Button("应用") { app.apply(preset) }
            if !preset.isBuiltin {
                Button("复制") { update { _ = try store.duplicate(id: preset.id) } }
                Button("删除", role: .destructive) {
                    do {
                        try store.validateDeletion(id: preset.id)
                        deleting = preset
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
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
        .accessibilityLabel("\(preset.name)的更多操作")
        .help("更多操作")
    }

    private func badge(isBuiltin: Bool) -> some View {
        Group {
            if isBuiltin {
                Label("内置", systemImage: "lock.fill")
            } else {
                Text("自定义")
            }
        }
        .font(.caption2.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(isBuiltin ? Color.accentColor : Color.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(isBuiltin ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6))
    }

    private func summary(_ values: [String: Int]) -> String {
        var parts: [String] = []
        if values["disablesleep"] == 1 {
            parts.append("禁止一切睡眠")
        } else if let sleep = values["sleep"] {
            parts.append(sleep == 0 ? "空闲不睡" : "空闲 \(sleep) 分钟后睡")
        }
        if let display = values["displaysleep"] {
            parts.append(display == 0 ? "屏幕常亮" : "\(display) 分钟后熄屏")
        }
        return parts.isEmpty ? "沿用系统当前值" : parts.joined(separator: " · ")
    }

    private func move(sourceID: String, targetID: String) {
        guard let reordered = PresetGridOrder.moving(sourceID, onto: targetID, in: store.presets) else { return }
        store.reorderCustom(ids: reordered)
        NotificationCenter.default.post(name: .presetStoreDidChange, object: nil)
    }

    private func update(_ operation: () throws -> Void) {
        do {
            try operation()
            NotificationCenter.default.post(name: .presetStoreDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func presenting<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

private struct PresetCardDrop: DropDelegate {
    // macOS 需要 Info.plist 声明这个私有类型，才会接收拖放。
    static let type = UTType(exportedAs: "local.pmset.preset-reorder", conformingTo: .data)

    let targetID: String
    @Binding var highlightedID: String?
    let move: (String, String) -> Void

    static func provider(for id: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    func dropEntered(info: DropInfo) { highlightedID = targetID }

    func dropExited(info: DropInfo) {
        if highlightedID == targetID { highlightedID = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dropExited(info: info)
        guard let provider = info.itemProviders(for: [Self.type]).first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: Self.type.identifier) { data, _ in
            guard let data, let sourceID = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { move(sourceID, targetID) }
        }
        return true
    }
}

enum PresetGridOrder {
    static func moving(_ sourceID: String, onto targetID: String, in presets: [Preset]) -> [String]? {
        var ids = presets.filter { !$0.isBuiltin }.map(\.id)
        guard sourceID != targetID,
              let source = ids.firstIndex(of: sourceID), let target = ids.firstIndex(of: targetID) else { return nil }
        let moved = ids.remove(at: source)
        ids.insert(moved, at: target)
        return ids
    }
}
