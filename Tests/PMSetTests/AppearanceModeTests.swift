import AppKit
import SwiftUI
import XCTest
@testable import PMSet

final class AppearanceModeTests: XCTestCase {
    func testMenuOrderAndTitles() {
        XCTAssertEqual(AppearanceMode.allCases.map(\.title), ["跟随系统", "深色模式", "浅色模式"])
    }

    func testRawValueRoundTripAndUnknownValue() {
        for mode in AppearanceMode.allCases {
            XCTAssertEqual(AppearanceMode(rawValue: mode.rawValue), mode)
        }
        XCTAssertNil(AppearanceMode(rawValue: "neon"))
    }

    func testExplicitModesResolveToFixedAppearance() {
        XCTAssertEqual(AppearanceMode.dark.resolvedColorScheme, .dark)
        XCTAssertEqual(AppearanceMode.dark.resolvedAppearance.name, .darkAqua)
        XCTAssertEqual(AppearanceMode.light.resolvedColorScheme, .light)
        XCTAssertEqual(AppearanceMode.light.resolvedAppearance.name, .aqua)
    }

    func testSystemModeFollowsCurrentSystemAppearance() {
        let systemIsDark = AppearanceMode.systemIsDark()
        XCTAssertEqual(AppearanceMode.system.resolvedColorScheme, systemIsDark ? .dark : .light)
        XCTAssertEqual(AppearanceMode.system.resolvedAppearance.name, systemIsDark ? .darkAqua : .aqua)
    }

    func testSystemIsDarkReadsGlobalDomain() {
        XCTAssertTrue(AppearanceMode.systemIsDark(domain: ["AppleInterfaceStyle": "Dark"]))
        XCTAssertFalse(AppearanceMode.systemIsDark(domain: ["AppleInterfaceStyle": "Light"]))
        XCTAssertFalse(AppearanceMode.systemIsDark(domain: [:]))
        XCTAssertFalse(AppearanceMode.systemIsDark(domain: nil))
    }

    func testResolvedAppearanceIsNeverNilForEveryMode() {
        for mode in AppearanceMode.allCases {
            XCTAssertNotNil(mode.resolvedAppearance)
        }
    }
}
