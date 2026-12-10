import XCTest
@testable import PMSet

final class PresetCombinationTests: XCTestCase {
    private var combination: PresetCombination {
        PresetCombination(name: "工作", fallbackID: "default", periods: [.init(start: 570, end: 1140, presetID: "work")])
    }

    func testSavedAndAppliedVersionsSurviveReload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("combinations.json")
        let store = CombinationStore(fileURL: url)
        XCTAssertNil(store.loadError)
        let applied = combination
        try store.save(applied)
        try store.setActive(applied)
        var edited = applied
        edited.name = "工作新版"
        edited.periods[0].presetID = "other"
        try store.save(edited)
        let second = PresetCombination(name: "另一套", fallbackID: "default", periods: [.init(start: 600, end: 720, presetID: "other")])
        try store.save(second)
        let reopened = CombinationStore(fileURL: url)
        XCTAssertEqual(reopened.active, applied)
        XCTAssertEqual(reopened.combinations, [edited, second])
        XCTAssertEqual(reopened.namesReferencing("other"), ["工作新版", "另一套"])
        XCTAssertEqual(reopened.namesReferencing("work"), ["工作（正在应用的时间表）"])
        XCTAssertNotNil(applied.validationIssue(availableIDs: ["default"]))
        XCTAssertNil(applied.validationIssue(availableIDs: ["default", "work"]))
    }

    func testDuplicateAndDeleteCombinations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CombinationStore(fileURL: directory.appendingPathComponent("combinations.json"))
        let original = combination
        try store.save(original)
        try store.setActive(original)

        let copy = try store.duplicate(id: original.id)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "工作 副本")
        XCTAssertEqual(copy.periods, original.periods)
        XCTAssertEqual(copy.fallbackID, original.fallbackID)
        XCTAssertEqual(store.combinations.map(\.name), ["工作", "工作 副本"])
        // 复制出来的第二份要接着编号，不能重名
        XCTAssertEqual(try store.duplicate(id: original.id).name, "工作 副本 2")

        // 删掉正在生效的那套时要一并清空启用状态
        try store.delete(id: original.id)
        XCTAssertEqual(store.combinations.map(\.name), ["工作 副本", "工作 副本 2"])
        XCTAssertNil(store.active)

        // 删非生效组合不能影响启用状态
        try store.setActive(store.combinations[0])
        try store.delete(id: store.combinations[1].id)
        XCTAssertEqual(store.combinations.map(\.name), ["工作 副本"])
        XCTAssertEqual(store.active?.name, "工作 副本")
    }

    func testSaveRejectsDuplicateNamesAndGeneratesUniqueDefaultName() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CombinationStore(fileURL: directory.appendingPathComponent("combinations.json"))

        XCTAssertEqual(store.nextDefaultName(), "我的组合")
        var first = PresetCombination(name: "我的组合", fallbackID: "default", periods: [.init(start: 570, end: 1140, presetID: "work")])
        try store.save(first)
        XCTAssertEqual(store.nextDefaultName(), "我的组合 2")

        // 原地更新自身名字允许通过
        first.periods[0].end = 1200
        try store.save(first)

        // 不同 id 使用同名（含首尾空白）必须被拒绝
        let duplicate = PresetCombination(name: " 我的组合 ", fallbackID: "default", periods: [.init(start: 600, end: 720, presetID: "work")])
        XCTAssertThrowsError(try store.save(duplicate)) { error in
            XCTAssertEqual(error as? CombinationError, .duplicateName)
        }
    }

    func testIncompleteFallbackMayInheritSleepSettings() {
        var schedule = combination
        schedule.fallbackID = "fallback"
        let work = Preset(id: "work", name: "工作", values: ["disablesleep": 1, "sleep": 0], isBuiltin: false, createdAt: Date())
        var fallback = Preset(id: "fallback", name: "兜底", values: [:], isBuiltin: false, createdAt: Date())
        XCTAssertEqual(schedule.inheritingSleepSettings(from: [work, fallback]), [fallback])
        fallback.values = ["disablesleep": 0, "sleep": 10]
        XCTAssertTrue(schedule.inheritingSleepSettings(from: [work, fallback]).isEmpty)
    }

    func testDailyBoundariesAndAdjacentRules() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = date("2026-12-09T09:30:00Z")
        let evening = date("2026-12-09T19:00:00Z")
        var schedule = combination
        schedule.periods = [.init(start: 570, end: 720, presetID: "work"), .init(start: 720, end: 1140, presetID: "work")]
        XCTAssertNil(schedule.timeIssue)
        XCTAssertEqual(schedule.presetID(at: morning.addingTimeInterval(-1), calendar: calendar), "default")
        XCTAssertEqual(schedule.presetID(at: morning, calendar: calendar), "work")
        XCTAssertEqual(schedule.nextSwitch(after: morning, calendar: calendar), evening)
        XCTAssertEqual(schedule.presetID(at: evening, calendar: calendar), "default")
    }

    func testOvernightConflictAndEmptyInterval() {
        var schedule = combination
        schedule.periods = [.init(start: 1320, end: 120, presetID: "work"), .init(start: 60, end: 180, presetID: "work")]
        XCTAssertNotNil(schedule.timeIssue)
        schedule.periods[1].start = 120
        XCTAssertNil(schedule.timeIssue)
        schedule.periods[1].end = 120
        XCTAssertNotNil(schedule.timeIssue)
    }

    func testDaylightSavingSkipsAndRepeatsLocalTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        var schedule = combination
        schedule.periods = [.init(start: 150, end: 240, presetID: "work")]
        XCTAssertEqual(schedule.nextSwitch(after: date("2026-03-08T06:00:00Z"), calendar: calendar), date("2026-03-08T07:00:00Z"))
        schedule.periods = [.init(start: 75, end: 105, presetID: "work")]
        XCTAssertEqual(schedule.nextSwitch(after: date("2026-11-01T05:45:00Z"), calendar: calendar), date("2026-11-01T06:15:00Z"))
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }
}
