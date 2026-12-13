import AppKit
import XCTest
@testable import PMSet

@MainActor
final class MenuBarSubmenuTests: XCTestCase {
    private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        lazy var store = CombinationStore(fileURL: directory.appendingPathComponent("combinations.json"))
        let work = Preset(id: "work", name: "工作", values: ["sleep": 0], isBuiltin: false, createdAt: Date())
        let fallback = Preset(id: "fallback", name: "默认", values: ["sleep": 1], isBuiltin: false, createdAt: Date())
        var applied: [String] = []
        var clock = Date(timeIntervalSince1970: 10 * 3600)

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
                apply: { _, reply in reply(ApplyReport()) },
                checkHelper: { $0(nil) },
                now: { self.clock },
                calendar: { utc },
                timersEnabled: false
            )
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    func testCombinationMenuShowsDisabledPlaceholderWhenEmpty() {
        let menu = makeCoordinator(Fixture()).coordinator.makeCombinationMenu()
        XCTAssertEqual(menu.items.map(\.title), ["暂无组合"])
        XCTAssertFalse(menu.items[0].isEnabled)
        XCTAssertNil(menu.items[0].action)
    }

    func testCombinationMenuChecksTheActiveOneAndClickTogglesItOff() throws {
        let fixture = Fixture()
        let (coordinator, model) = makeCoordinator(fixture)
        let schedule = fixture.schedule
        try fixture.store.save(schedule)
        model.refreshCombinations()
        XCTAssertEqual(coordinator.makeCombinationMenu().items.map(\.title), ["工作日作息"])
        XCTAssertEqual(coordinator.makeCombinationMenu().items[0].state, .off)

        model.toggleCombination(schedule)
        let menu = coordinator.makeCombinationMenu()
        XCTAssertEqual(menu.items[0].state, .on)

        coordinator.toggleCombinationItem(menu.items[0])
        XCTAssertEqual(coordinator.makeCombinationMenu().items[0].state, .off)
    }

    func testPresetItemRoutesTheClickedPreset() {
        let fixture = Fixture()
        let (coordinator, _) = makeCoordinator(fixture)
        let menu = coordinator.makePresetMenu()
        XCTAssertEqual(menu.items.map(\.title), ["工作", "默认"])

        coordinator.applyPresetItem(menu.items[1])
        XCTAssertEqual(fixture.applied, ["fallback"])
    }

    private func makeCoordinator(_ fixture: Fixture) -> (coordinator: MenuBarSubmenuCoordinator, model: PMSetAppModel) {
        let model = PMSetAppModel(combinationStore: fixture.store,
                                  scheduler: fixture.scheduler(),
                                  presets: { [fixture.work, fixture.fallback] })
        model.prepareCombination = { $0(nil) }
        model.refreshPresets()
        let coordinator = MenuBarSubmenuCoordinator(model: model)
        coordinator.applyPreset = { fixture.applied.append($0.id) }
        return (coordinator, model)
    }
}
