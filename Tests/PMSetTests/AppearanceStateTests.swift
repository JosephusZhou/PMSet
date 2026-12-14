import XCTest
@testable import PMSet

@MainActor
final class AppearanceStateTests: XCTestCase {
    private final class Fixture {
        let suiteName = "PMSetTests.appearance.\(UUID().uuidString)"
        lazy var defaults = UserDefaults(suiteName: suiteName)!

        deinit { defaults.removePersistentDomain(forName: suiteName) }
    }

    func testDefaultsToSystemWhenNeverSet() {
        let fixture = Fixture()
        XCTAssertEqual(makeModel(fixture).appearanceMode, .system)
    }

    func testSetAppearanceModePersistsAndSurvivesNewModel() {
        let fixture = Fixture()
        let model = makeModel(fixture)
        model.setAppearanceMode(.dark)

        XCTAssertEqual(model.appearanceMode, .dark)
        XCTAssertEqual(fixture.defaults.string(forKey: PMSetAppModel.appearanceDefaultsKey), "dark")
        XCTAssertEqual(makeModel(fixture).appearanceMode, .dark)
    }

    func testUnknownStoredValueFallsBackToSystem() {
        let fixture = Fixture()
        fixture.defaults.set("neon", forKey: PMSetAppModel.appearanceDefaultsKey)
        XCTAssertEqual(makeModel(fixture).appearanceMode, .system)
    }

    func testPickingTheSameModeKeepsStoredValue() {
        let fixture = Fixture()
        let model = makeModel(fixture)
        model.setAppearanceMode(.light)
        model.setAppearanceMode(.light)

        XCTAssertEqual(model.appearanceMode, .light)
        XCTAssertEqual(fixture.defaults.string(forKey: PMSetAppModel.appearanceDefaultsKey), "light")
    }

    private func makeModel(_ fixture: Fixture) -> PMSetAppModel {
        PMSetAppModel(appearanceDefaults: fixture.defaults)
    }
}
