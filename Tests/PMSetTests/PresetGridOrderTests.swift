import XCTest
@testable import PMSet

final class PresetGridOrderTests: XCTestCase {
    private let presets = [Preset.builtinDefaultID, "a", "b", "c", "d"].map {
        Preset(id: $0, name: $0, values: [:], isBuiltin: $0 == Preset.builtinDefaultID, createdAt: Date())
    }

    func testDropMovesTheCustomPresetIntoTheTargetSlotInEitherDirection() {
        XCTAssertEqual(PresetGridOrder.moving("a", onto: "c", in: presets), ["b", "c", "a", "d"])
        XCTAssertEqual(PresetGridOrder.moving("d", onto: "a", in: presets), ["d", "a", "b", "c"])
        XCTAssertEqual(PresetGridOrder.moving("a", onto: "d", in: presets), ["b", "c", "d", "a"])
    }

    func testDropIgnoresBuiltinMissingAndUnchangedSlots() {
        XCTAssertNil(PresetGridOrder.moving(Preset.builtinDefaultID, onto: "b", in: presets))
        XCTAssertNil(PresetGridOrder.moving("b", onto: Preset.builtinDefaultID, in: presets))
        XCTAssertNil(PresetGridOrder.moving("missing", onto: "b", in: presets))
        XCTAssertNil(PresetGridOrder.moving("b", onto: "missing", in: presets))
        XCTAssertNil(PresetGridOrder.moving("b", onto: "b", in: presets))
    }
}
