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
    func testFullHeightSidebarContainsWindowControlsOnMacOS26() throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Floating sidebar requires macOS 26") }
        NSApplication.shared.setActivationPolicy(.accessory)
        let mainWindow = MainWindow(model: PMSetAppModel())
        defer { mainWindow.window?.close() }
        mainWindow.show()
        let window = try visibleWindow(mainWindow)
        waitUntil("侧栏按钮完成布局") { self.sidebarToggle(in: window)?.view?.window === window }
        let content = try XCTUnwrap(window.contentView)
        let split = try XCTUnwrap(findSplitView(in: content))
        let sidebar = try XCTUnwrap(split.arrangedSubviews.first)
        let sidebarFrame = windowFrame(of: sidebar)

        XCTAssertEqual(sidebarFrame.maxY, window.frame.height, accuracy: 1, "侧栏延伸到窗口顶部")
        let lights = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
            windowFrame(of: try XCTUnwrap(window.standardWindowButton($0)))
        }
        for light in lights { XCTAssertTrue(sidebarFrame.contains(light), "红绿灯必须在侧栏内") }

        let toggle = try XCTUnwrap(sidebarToggle(in: window)?.view)
        let toggleFrame = windowFrame(of: toggle)
        XCTAssertTrue(sidebarFrame.contains(toggleFrame), "侧栏按钮必须在侧栏内，而不是正文工具栏")
        XCTAssertGreaterThan(toggleFrame.minX, lights.map(\.maxX).max() ?? 0)
        XCTAssertLessThan(sidebarFrame.maxX - toggleFrame.maxX, toggleFrame.width, "按钮靠侧栏右缘")
        XCTAssertEqual(toggleFrame.midY, lights[0].midY, accuracy: 4, "按钮与红绿灯同一行")

        let controller = try XCTUnwrap(split.delegate as? NSSplitViewController)
        controller.toggleSidebar(nil)
        waitUntil("侧栏已收起且仍可展开") {
            split.isSubviewCollapsed(sidebar) && self.sidebarToggle(in: window)?.view?.window === window
        }
        controller.toggleSidebar(nil)
        waitUntil("侧栏展开，按钮重新回到侧栏") {
            guard let restoredButton = self.sidebarToggle(in: window)?.view else { return false }
            return !split.isSubviewCollapsed(sidebar) && self.windowFrame(of: sidebar).contains(self.windowFrame(of: restoredButton))
        }
    }

    @MainActor
    private func sidebarToggle(in window: NSWindow) -> NSToolbarItem? {
        window.toolbar?.visibleItems?.first { !$0.label.isEmpty }
    }

    @MainActor
    private func findSplitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for child in view.subviews {
            if let split = findSplitView(in: child) { return split }
        }
        return nil
    }

    @MainActor
    private func windowFrame(of view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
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
