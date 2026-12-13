import AppKit
import XCTest
@testable import PMSet

@MainActor
final class MenuBarStateTests: XCTestCase {
    private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        lazy var store = CombinationStore(fileURL: directory.appendingPathComponent("combinations.json"))
        let work = Preset(id: "work", name: "工作", values: ["sleep": 0], isBuiltin: false, createdAt: Date())
        let fallback = Preset(id: "fallback", name: "默认", values: ["sleep": 1], isBuiltin: false, createdAt: Date())
        var clock = Date(timeIntervalSince1970: 10 * 3600)
        var applied: [String] = []

        var schedule: PresetCombination {
            PresetCombination(name: "工作日作息", fallbackID: fallback.id,
                              periods: [.init(start: 570, end: 1140, presetID: work.id)])
        }

        func scheduler() -> CombinationScheduler {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            return CombinationScheduler(
                store: store,
                presets: { [self.work, self.fallback] },
                apply: { preset, reply in
                    self.applied.append(preset.id)
                    reply(ApplyReport())
                },
                checkHelper: { $0(nil) },
                now: { self.clock },
                calendar: { utc },
                timersEnabled: false
            )
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    func testCurrentPresetDisplayNameFallsBackWhenNothingMatches() {
        let preset = Preset(id: "work", name: "工作", values: ["sleep": 0], isBuiltin: false, createdAt: Date())
        XCTAssertEqual(PMSetAppModel.presetDisplayName(checkedID: "work", presets: [preset]), "工作")
        XCTAssertEqual(PMSetAppModel.presetDisplayName(checkedID: nil, presets: [preset]), "未匹配，外部修改")
        XCTAssertEqual(PMSetAppModel.presetDisplayName(checkedID: "missing", presets: [preset]), "未匹配，外部修改")
    }

    func testStorePostsDidChangeAfterEveryCommit() throws {
        let fixture = Fixture()
        let counter = Counter()
        let observer = NotificationCenter.default.addObserver(forName: CombinationStore.didChange,
                                                              object: fixture.store, queue: nil) { _ in
            counter.value += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let schedule = fixture.schedule
        try fixture.store.save(schedule)
        XCTAssertEqual(counter.value, 1)
        _ = try fixture.store.duplicate(id: schedule.id)
        XCTAssertEqual(counter.value, 2)
    }

    func testCombinationListFollowsStoreChanges() throws {
        let fixture = Fixture()
        let model = makeModel(fixture, scheduler: fixture.scheduler())
        XCTAssertTrue(model.combinations.isEmpty)

        let schedule = fixture.schedule
        try fixture.store.save(schedule)
        model.refreshCombinations()
        XCTAssertEqual(model.combinations.map(\.name), ["工作日作息"])

        _ = try fixture.store.duplicate(id: schedule.id)
        model.refreshCombinations()
        XCTAssertEqual(model.combinations.map(\.name), ["工作日作息", "工作日作息 副本"])

        try fixture.store.delete(id: schedule.id)
        model.refreshCombinations()
        XCTAssertEqual(model.combinations.map(\.name), ["工作日作息 副本"])
    }

    func testToggleCombinationActivatesThenDeactivates() throws {
        let fixture = Fixture()
        let scheduler = fixture.scheduler()
        let model = makeModel(fixture, scheduler: scheduler)
        let schedule = fixture.schedule
        try fixture.store.save(schedule)

        model.toggleCombination(schedule)
        XCTAssertEqual(scheduler.active, schedule)
        XCTAssertEqual(model.activeCombination, schedule)
        XCTAssertNil(model.prompt)

        model.toggleCombination(schedule)
        XCTAssertNil(scheduler.active)
        XCTAssertNil(model.activeCombination)
        XCTAssertNil(model.prompt)
    }

    func testToggleCombinationRejectsCombinationWithMissingPreset() throws {
        let fixture = Fixture()
        let scheduler = fixture.scheduler()
        let model = makeModel(fixture, scheduler: scheduler)
        var broken = fixture.schedule
        broken.periods = [.init(start: 570, end: 1140, presetID: "missing")]
        try fixture.store.save(broken)

        model.toggleCombination(broken)
        XCTAssertNil(scheduler.active)
        XCTAssertEqual(model.prompt?.title, "无法启用「工作日作息」")
        XCTAssertEqual(fixture.applied, [])
    }

    func testPanelOriginPrefersLeftAlignAndFlipsRightNearScreenEdge() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = NSSize(width: MenuBarPopoverView.width, height: 220)

        // 右侧空间足够：与状态栏图标左对齐
        let middleIcon = NSRect(x: 1100, y: 876, width: 24, height: 24)
        let leftOrigin = MenuBarPopoverView.panelOrigin(itemRect: middleIcon, panelSize: panel, visibleFrame: screen)
        XCTAssertEqual(leftOrigin.x, 1100)
        XCTAssertEqual(leftOrigin.y, 876 - 220 - 2)

        // 右侧空间不足：切为与状态栏图标右对齐
        let rightIcon = NSRect(x: 1360, y: 876, width: 24, height: 24)
        let rightOrigin = MenuBarPopoverView.panelOrigin(itemRect: rightIcon, panelSize: panel, visibleFrame: screen)
        XCTAssertEqual(rightOrigin.x, 1360 + 24 - panel.width)

        // 紧贴右边缘：钳制在屏幕右边界内留 4pt 边距
        let edgeIcon = NSRect(x: 1418, y: 876, width: 24, height: 24)
        let clampedOrigin = MenuBarPopoverView.panelOrigin(itemRect: edgeIcon, panelSize: panel, visibleFrame: screen)
        XCTAssertEqual(clampedOrigin.x, screen.maxX - panel.width - 4)
    }

    func testSubmenuOriginPlacesRightOfPanelWithoutOverlap() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelRect = NSRect(x: 600, y: 650, width: MenuBarPopoverView.width, height: 220)
        // 行在面板内有 14pt 左右内边距
        let anchorRect = NSRect(x: panelRect.minX + 14, y: 740, width: panelRect.width - 28, height: 28)
        let menuSize = NSSize(width: 140, height: 100)

        let origin = MenuBarSubmenuCoordinator.submenuOrigin(panelRect: panelRect,
                                                             anchorRect: anchorRect,
                                                             menuSize: menuSize,
                                                             visibleFrame: screen)
        XCTAssertEqual(origin.x, panelRect.maxX + 6)
        XCTAssertGreaterThanOrEqual(origin.x, panelRect.maxX)
        XCTAssertEqual(origin.y, anchorRect.midY)
    }

    func testSubmenuOriginFlipsLeftNearScreenRightEdgeWithoutOverlap() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        // 面板贴近屏幕右缘（留 4pt 边距），右侧放不下二级菜单
        let panelRect = NSRect(x: screen.maxX - 4 - MenuBarPopoverView.width, y: 650,
                               width: MenuBarPopoverView.width, height: 220)
        let anchorRect = NSRect(x: panelRect.minX + 14, y: 740, width: panelRect.width - 28, height: 28)
        let menuSize = NSSize(width: 140, height: 100)

        let origin = MenuBarSubmenuCoordinator.submenuOrigin(panelRect: panelRect,
                                                             anchorRect: anchorRect,
                                                             menuSize: menuSize,
                                                             visibleFrame: screen)
        XCTAssertEqual(origin.x, panelRect.minX - 6 - menuSize.width)
        XCTAssertLessThanOrEqual(origin.x + menuSize.width, panelRect.minX)
        XCTAssertEqual(origin.y, anchorRect.midY)
    }

    func testSubmenuOriginFallsBackToRightWhenNeitherSideFits() {
        let screen = NSRect(x: 0, y: 0, width: 320, height: 600)
        let panelRect = NSRect(x: 55, y: 300, width: MenuBarPopoverView.width, height: 220)
        let anchorRect = NSRect(x: panelRect.minX + 14, y: 390, width: panelRect.width - 28, height: 28)
        let menuSize = NSSize(width: 140, height: 100)

        let origin = MenuBarSubmenuCoordinator.submenuOrigin(panelRect: panelRect,
                                                             anchorRect: anchorRect,
                                                             menuSize: menuSize,
                                                             visibleFrame: screen)
        XCTAssertEqual(origin.x, panelRect.maxX + 6)
        XCTAssertEqual(origin.y, anchorRect.midY)
    }

    private func makeModel(_ fixture: Fixture, scheduler: CombinationScheduler) -> PMSetAppModel {
        let model = PMSetAppModel(combinationStore: fixture.store,
                                  scheduler: scheduler,
                                  presets: { [fixture.work, fixture.fallback] })
        model.prepareCombination = { $0(nil) }
        model.refreshPresets()
        return model
    }
}
