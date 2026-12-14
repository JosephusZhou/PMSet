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
        // 最小尺寸由 windowWillResize 卡：托管视图会把 SwiftUI 的最小尺寸写回 contentMinSize，
        // 直接断言 contentMinSize 会随 SwiftUI 内容变化，所以按窗口边框换算后断言返回值。
        let chrome = NSSize(width: window.frame.width - window.contentRect(forFrameRect: window.frame).width,
                            height: window.frame.height - window.contentRect(forFrameRect: window.frame).height)
        let shrunk = mainWindow.windowWillResize(window, to: NSSize(width: 400, height: 300))
        XCTAssertEqual(shrunk.width, MainWindow.minContentSize.width + chrome.width, accuracy: 0.5)
        XCTAssertEqual(shrunk.height, MainWindow.minContentSize.height + chrome.height, accuracy: 0.5)
        let larger = NSSize(width: 1200, height: 900)
        XCTAssertEqual(mainWindow.windowWillResize(window, to: larger), larger)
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

    /// 回归：SwiftUI 侧不能再给 split view 加最小宽度。
    ///
    /// 根因：split view 上的 `.frame(minWidth:)` 会变成 detail 列的最小宽度，侧栏一展开 detail
    /// 不肯收缩，整块 split view 被撑出窗口——右侧内容被裁、侧栏按钮被移除，等动画结束才补回来。
    /// 窗口最小尺寸改由 `MainWindow.windowWillResize` 卡，SwiftUI 侧必须给最宽的侧栏留出位置。
    @MainActor
    func testSwiftUISideLeavesRoomForTheWidestSidebarInTheMinimumWidth() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = PMSetAppModel()
        let mainWindow = MainWindow(model: model)
        defer { mainWindow.window?.close() }
        mainWindow.show()
        let window = try visibleWindow(mainWindow)
        window.contentView?.layoutSubtreeIfNeeded()
        // 托管视图会把 SwiftUI 的最小尺寸写回 contentMinSize，这里读到的就是 SwiftUI 侧的最小宽度。
        // 先确认同步确实发生了：一旦系统不再同步，下面那条上限断言会变成永远成立，守卫就废了。
        XCTAssertGreaterThan(window.contentMinSize.width, 0)
        XCTAssertLessThanOrEqual(window.contentMinSize.width,
                                 MainWindow.minContentSize.width - MainWindowView.sidebarMaxWidth)
    }

    /// 窗口尺寸：没有存档时用默认尺寸并居中；有存档时恢复存档，而不是回到默认尺寸。
    ///
    /// 顺带守住两件事：关窗时让出自动保存名（关掉的窗口还会挂在 NSApp.windows 上一阵，
    /// 名字不让出来，下一次新建的窗口会因同名被拒，既不恢复也不保存）；恢复出来的帧比最小尺寸
    /// 还小时要补到最小（恢复是程序化设帧，不走 windowWillResize）。
    @MainActor
    func testWindowRestoresSavedFrameAndFallsBackToDefaultSize() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try XCTSkipIf(NSScreen.screens.isEmpty, "没有屏幕的环境跳过")
        // 存档写在测试进程自己的偏好域里，不会碰真实 App 的 local.pmset.app。
        let key = "NSWindow Frame \(MainWindow.frameAutosaveName)"
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: key) }

        // 1) 没有存档：默认尺寸 + 居中。
        UserDefaults.standard.removeObject(forKey: key)
        let first = MainWindow(model: PMSetAppModel())
        defer { first.window?.close() }
        first.show()
        let window = try visibleWindow(first)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, MainWindow.defaultContentSize)
        XCTAssertEqual(window.frameAutosaveName, MainWindow.frameAutosaveName)
        let chrome = NSSize(width: window.frame.width - window.contentRect(forFrameRect: window.frame).width,
                            height: window.frame.height - window.contentRect(forFrameRect: window.frame).height)
        window.close()

        // 存档格式是「窗口 frame + 所在屏幕的 visibleFrame」。屏幕要取真正放得下这个 frame 的那块，
        // 且写 visibleFrame（AppKit 自己存的就是它）：写成 frame 或写到别的屏幕上，
        // 恢复时 AppKit 会把窗口挪到另一块屏幕。
        func save(_ frame: NSRect) throws {
            let center = NSPoint(x: frame.midX, y: frame.midY)
            let screen = try XCTUnwrap(NSScreen.screens.first { $0.visibleFrame.contains(center) },
                                       "存档帧不落在任何屏幕上")
            let screenFrame = screen.visibleFrame
            UserDefaults.standard.set("\(frame.origin.x) \(frame.origin.y) \(frame.width) \(frame.height) "
                                     + "\(screenFrame.origin.x) \(screenFrame.origin.y) "
                                     + "\(screenFrame.width) \(screenFrame.height)", forKey: key)
        }

        // 2) 有存档：恢复存档，而不是回到默认尺寸。
        try save(NSRect(x: 100, y: 100, width: 900, height: 600))
        let second = MainWindow(model: PMSetAppModel())
        defer { second.window?.close() }
        second.show()
        let restored = try visibleWindow(second)
        restored.contentView?.layoutSubtreeIfNeeded()
        // 只断言尺寸：位置会被 AppKit 约束到可见区域内，跨机器不固定。
        XCTAssertEqual(restored.frame.width, 900, accuracy: 1)
        XCTAssertEqual(restored.frame.height, 600, accuracy: 1)
        XCTAssertEqual(restored.frameAutosaveName, MainWindow.frameAutosaveName)
        restored.close()

        // 3) 存档帧比最小尺寸还小：恢复是程序化设帧、不走 windowWillResize，得自己补到最小尺寸。
        try save(NSRect(x: 100, y: 100, width: 500, height: 300))
        let fourth = MainWindow(model: PMSetAppModel())
        defer { fourth.window?.close() }
        fourth.show()
        let clamped = try visibleWindow(fourth)
        clamped.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(clamped.contentRect(forFrameRect: clamped.frame).size, MainWindow.minContentSize)
        clamped.close()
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
