import Foundation

enum CombinationError: LocalizedError, Equatable {
    case duplicateName

    var errorDescription: String? {
        switch self {
        case .duplicateName: return "已存在同名组合"
        }
    }
}

final class CombinationStore {
    static let didChange = Notification.Name("PMSet.combinationStoreDidChange")
    static let shared = CombinationStore(fileURL: PresetStore.directoryURL.appendingPathComponent("combinations.json"))

    private struct Contents: Codable {
        var combinations: [PresetCombination] = []
        var active: PresetCombination?
    }

    private let fileURL: URL
    private var contents = Contents()
    private(set) var loadError: Error?

    var combinations: [PresetCombination] { contents.combinations }
    var active: PresetCombination? { contents.active }

    init(fileURL: URL) {
        self.fileURL = fileURL
        do {
            contents = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        } catch {
            loadError = error
        }
    }

    func save(_ combination: PresetCombination) throws {
        var normalized = combination
        normalized.name = combination.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if contents.combinations.contains(where: { $0.id != normalized.id && $0.name == normalized.name }) {
            throw CombinationError.duplicateName
        }
        var updated = contents
        if let index = updated.combinations.firstIndex(where: { $0.id == normalized.id }) {
            updated.combinations[index] = normalized
        } else {
            updated.combinations.append(normalized)
        }
        try commit(updated)
    }

    func nextDefaultName(base: String = "我的组合") -> String {
        guard combinations.contains(where: { $0.name == base }) else { return base }
        var index = 2
        while combinations.contains(where: { $0.name == "\(base) \(index)" }) { index += 1 }
        return "\(base) \(index)"
    }

    func setActive(_ combination: PresetCombination?) throws {
        guard contents.active != combination else { return }
        var updated = contents
        updated.active = combination
        try commit(updated)
    }

    /// 复制组合：新 id、名字加「副本」，其余配置照搬。
    func duplicate(id: UUID) throws -> PresetCombination {
        guard let source = combinations.first(where: { $0.id == id }) else { throw PresetError.notFound }
        var copy = source
        copy.id = UUID()
        copy.name = uniqueCopyName(of: source.name)
        try save(copy)
        return copy
    }

    /// 删除组合；删掉的正好是正在生效的那套时一并清空启用状态。
    func delete(id: UUID) throws {
        var updated = contents
        updated.combinations.removeAll { $0.id == id }
        if updated.active?.id == id { updated.active = nil }
        try commit(updated)
    }

    private func uniqueCopyName(of name: String) -> String {
        let base = "\(name) 副本"
        guard combinations.contains(where: { $0.name == base }) else { return base }
        var index = 2
        while combinations.contains(where: { $0.name == "\(base) \(index)" }) { index += 1 }
        return "\(base) \(index)"
    }

    func namesReferencing(_ presetID: String) -> [String] {
        var names = combinations.filter { $0.presetIDs.contains(presetID) }.map(\.name)
        if let active, active.presetIDs.contains(presetID) {
            names.append("\(active.name)（正在应用的时间表）")
        }
        return names
    }

    private func commit(_ updated: Contents) throws {
        if let loadError { throw loadError }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
        contents = updated
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
