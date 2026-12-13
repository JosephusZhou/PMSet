import XCTest
@testable import PMSet

final class SettingsPageTests: XCTestCase {
    func testVersionTextFallsBackToDevelopmentBuild() {
        XCTAssertEqual(AppVersion.text("1.2.3"), "v1.2.3")
        XCTAssertEqual(AppVersion.text(nil), "开发版")
        XCTAssertEqual(AppVersion.text(""), "开发版")
    }
}
