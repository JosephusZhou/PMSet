import AppKit
import SwiftUI
import XCTest
@testable import PMSet

final class MainWindowTests: XCTestCase {
    @MainActor
    func testWindowOpensOnDemandAndReopensAfterClosing() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = PMSetAppModel()
        let mainWindow = MainWindow(model: model)
        defer { mainWindow.window?.close() }
        XCTAssertNil(mainWindow.window)
        mainWindow.show()
        let window = try visibleWindow(mainWindow)
        XCTAssertEqual(window.title, "PMSet")
        XCTAssertTrue(window.contentViewController is NSHostingController<MainWindowView>)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(window.contentMinSize.width, 800)
        XCTAssertGreaterThanOrEqual(window.contentMinSize.height, 540)
        mainWindow.show()
        XCTAssertTrue(mainWindow.window === window)
        window.miniaturize(nil)
        waitUntil("窗口已最小化") { window.isMiniaturized }
        mainWindow.show()
        waitUntil("窗口从最小化恢复") { window.isVisible && !window.isMiniaturized }
        XCTAssertTrue(mainWindow.window === window)
        window.close()
        XCTAssertNil(mainWindow.window)
        mainWindow.show()
        XCTAssertFalse(try visibleWindow(mainWindow) === window)
    }

    @MainActor
    func testQueuedPromptAppearsAfterThePreviousSheetCloses() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = PMSetAppModel()
        let mainWindow = MainWindow(model: model)
        model.openMainWindow = { [weak mainWindow] in mainWindow?.show() }
        defer { mainWindow.window?.close() }

        model.present(.init(title: "第一条", message: "", confirm: {
            model.present(.init(title: "第二条", message: ""))
        }))
        let window = try visibleWindow(mainWindow)
        waitUntil("第一条提示已打开") { window.attachedSheet != nil }
        let firstSheet = try XCTUnwrap(window.attachedSheet)

        model.resolvePrompt(confirmed: true)
        waitUntil("下一条提示已打开") {
            model.prompt?.title == "第二条" && window.attachedSheet != nil && window.attachedSheet !== firstSheet
        }
        model.resolvePrompt(confirmed: true)
        waitUntil("所有提示已关闭") { window.attachedSheet == nil }
    }

    @MainActor
    func testClosingWindowWhileDismissingPromptDoesNotDeadlockFuturePrompts() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = PMSetAppModel()
        let mainWindow = MainWindow(model: model)
        model.openMainWindow = { [weak mainWindow] in mainWindow?.show() }
        defer { mainWindow.window?.close() }

        model.present(.init(title: "第一条", message: ""))
        let window = try visibleWindow(mainWindow)
        waitUntil("第一条提示已打开") { window.attachedSheet != nil }

        // 模拟 sheet 关闭回调尚未执行时窗口即被关闭，状态不能永久锁死。
        model.resolvePrompt(confirmed: true)
        XCTAssertTrue(model.isDismissingPrompt)
        XCTAssertFalse(mainWindow.windowShouldClose(window))
        window.close()
        XCTAssertFalse(model.isDismissingPrompt)

        model.present(.init(title: "恢复后的提示", message: ""))
        let reopened = try visibleWindow(mainWindow)
        waitUntil("新提示可正常弹出") {
            model.prompt?.title == "恢复后的提示" && reopened.attachedSheet != nil
        }
        model.resolvePrompt(confirmed: true)
        waitUntil("新提示已关闭") { reopened.attachedSheet == nil }
    }

    @MainActor
    func testSidebarToggleIsAvailableInTheHostedSwiftUIWindow() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("macOS 13 uses a SwiftUI button in the detail column") }
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = PMSetAppModel()
        let mainWindow = MainWindow(model: model)
        defer { mainWindow.window?.close() }
        mainWindow.show()
        let window = try visibleWindow(mainWindow)
        waitUntil("系统工具栏包含侧栏按钮") {
            window.toolbar?.visibleItems?.contains { !$0.label.isEmpty } == true
        }
        let visibleControls = window.toolbar?.visibleItems?.filter { !$0.label.isEmpty } ?? []
        XCTAssertEqual(visibleControls.count, 1)
    }

    @MainActor
    private func visibleWindow(_ mainWindow: MainWindow) throws -> NSWindow {
        waitUntil("主窗口可见") { mainWindow.window?.isVisible == true }
        return try XCTUnwrap(mainWindow.window)
    }

    @MainActor
    private func waitUntil(_ description: String, file: StaticString = #filePath, line: UInt = #line,
                           _ predicate: @escaping () -> Bool) {
        let condition = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)
        condition.expectationDescription = description
        XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: 3), .completed, description, file: file, line: line)
    }
}
