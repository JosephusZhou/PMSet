import AppKit
import XCTest
@testable import PMSet

@MainActor
final class AppearanceApplicationTests: XCTestCase {
    private final class Fixture {
        let suiteName = "PMSetTests.appearanceApply.\(UUID().uuidString)"
        lazy var defaults = UserDefaults(suiteName: suiteName)!

        deinit { defaults.removePersistentDomain(forName: suiteName) }
    }

    func testRegisteredWindowFollowsModeChanges() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        let window = makeWindow()

        model.followAppearance(of: window)
        XCTAssertEqual(window.appearance?.name, AppearanceMode.system.resolvedAppearance.name)

        model.setAppearanceMode(.dark)
        XCTAssertEqual(window.appearance?.name, .darkAqua)

        model.setAppearanceMode(.light)
        XCTAssertEqual(window.appearance?.name, .aqua)
    }

    func testOnlyRegisteredWindowsAreTouchedAndAppAppearanceStaysNil() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        let registered = makeWindow()
        let stranger = makeWindow()

        model.followAppearance(of: registered)
        model.setAppearanceMode(.dark)

        XCTAssertEqual(registered.appearance?.name, .darkAqua)
        XCTAssertNil(stranger.appearance)
        XCTAssertNil(NSApplication.shared.appearance)
    }

    func testRegisteringTheSameWindowTwiceKeepsItApplied() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        let window = makeWindow()

        model.followAppearance(of: window)
        model.followAppearance(of: window)
        model.setAppearanceMode(.dark)

        XCTAssertEqual(window.appearance?.name, .darkAqua)
    }

    func testSystemThemeChangeRefreshesRegisteredWindowInSystemMode() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)
        let window = makeWindow()
        model.followAppearance(of: window)
        model.setAppearanceMode(.system)

        let expected = AppearanceMode.system.resolvedAppearance.name
        // 模拟系统主题变化后窗口外观停在旧值，重刷必须把它拉回当前解析值。
        window.appearance = NSAppearance(named: expected == .darkAqua ? .aqua : .darkAqua)
        model.systemThemeDidChange()

        XCTAssertEqual(window.appearance?.name, expected)
    }

    func testObservingSystemThemeIsIdempotentAndStoppable() {
        let fixture = Fixture()
        let model = PMSetAppModel(appearanceDefaults: fixture.defaults)

        XCTAssertFalse(model.isObservingSystemTheme)
        model.startObservingSystemTheme()
        model.startObservingSystemTheme()
        XCTAssertTrue(model.isObservingSystemTheme)

        model.stopObservingSystemTheme()
        XCTAssertFalse(model.isObservingSystemTheme)
    }

    private func makeWindow() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                 styleMask: [.titled], backing: .buffered, defer: false)
    }
}
