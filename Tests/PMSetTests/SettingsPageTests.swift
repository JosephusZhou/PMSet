import XCTest
@testable import PMSet

final class SettingsPageTests: XCTestCase {
    private final class Fixture {
        let suiteName = "PMSetTests.settingsPage.\(UUID().uuidString)"
        lazy var defaults = UserDefaults(suiteName: suiteName)!

        deinit { defaults.removePersistentDomain(forName: suiteName) }
    }

    func testVersionTextFallsBackToDevelopmentBuild() {
        XCTAssertEqual(AppVersion.text("1.2.3"), "v1.2.3")
        XCTAssertEqual(AppVersion.text(nil), "开发版")
        XCTAssertEqual(AppVersion.text(""), "开发版")
    }

    @MainActor
    func testAppearanceBindingReadsAndWritesThroughTheModel() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        let binding = SettingsPage.appearanceBinding(model)

        XCTAssertEqual(binding.wrappedValue, .system)

        binding.wrappedValue = .dark
        XCTAssertEqual(model.appearanceMode, .dark)
        XCTAssertEqual(binding.wrappedValue, .dark)
        XCTAssertEqual(fixture.defaults.string(forKey: PMSetAppModel.appearanceDefaultsKey), "dark")
    }

    @MainActor
    func testAppearanceCardBuilds() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        _ = AppearanceCard(model: model).body
    }
}
