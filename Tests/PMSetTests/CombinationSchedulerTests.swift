import AppKit
import XCTest
@testable import PMSet

final class CombinationSchedulerTests: XCTestCase {
    private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        lazy var store = CombinationStore(fileURL: directory.appendingPathComponent("combinations.json"))
        let work = Preset(id: "work", name: "工作", values: ["sleep": 0], isBuiltin: false, createdAt: Date())
        let fallback = Preset(id: "fallback", name: "默认", values: ["sleep": 1], isBuiltin: false, createdAt: Date())
        var clock = Date(timeIntervalSince1970: 10 * 3600)
        var helperIssue: String?
        var applied: [String] = []
        var replies: [(ApplyReport) -> Void] = []
        var pauseApply = false
        var failApply = false
        var availablePresets: [Preset]?

        var schedule: PresetCombination {
            PresetCombination(name: "工作", fallbackID: fallback.id, periods: [.init(start: 570, end: 1140, presetID: work.id)])
        }

        func scheduler() -> CombinationScheduler {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            return CombinationScheduler(
                store: store,
                presets: { self.availablePresets ?? [self.work, self.fallback] },
                apply: { preset, reply in
                    self.applied.append(preset.id)
                    var report = ApplyReport()
                    if self.failApply {
                        report.failedKeys["sleep"] = "写入失败"
                        report.message = "写入失败"
                    }
                    if self.pauseApply { self.replies.append(reply) } else { reply(report) }
                },
                checkHelper: { $0(self.helperIssue) },
                now: { self.clock },
                calendar: { utc },
                timersEnabled: false
            )
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    func testOnlySuccessfulReplacementChangesActiveSchedule() {
        let fixture = Fixture()
        let scheduler = fixture.scheduler()
        let original = fixture.schedule
        var replacement = fixture.schedule
        replacement.name = "另一套"
        scheduler.activate(original, prepare: { $0(nil) }) { XCTAssertNil($0) }
        scheduler.activate(replacement, prepare: { $0("已取消授权") }) { XCTAssertEqual($0, "已取消授权") }
        XCTAssertEqual(scheduler.active, original)
        fixture.helperIssue = "辅助工具不可用"
        scheduler.activate(replacement, prepare: { $0(nil) }) { XCTAssertEqual($0, fixture.helperIssue) }
        XCTAssertEqual(scheduler.active, original)
        fixture.helperIssue = nil
        fixture.failApply = true
        scheduler.activate(replacement, prepare: { $0(nil) }) { XCTAssertEqual($0, "写入失败") }
        XCTAssertEqual(scheduler.active, original)
        fixture.failApply = false
        scheduler.activate(replacement, prepare: { $0(nil) }) { XCTAssertNil($0) }
        XCTAssertEqual(scheduler.active, replacement)
    }

    func testManualSelectionWinsOverQueuedRefresh() {
        let fixture = Fixture()
        let scheduler = fixture.scheduler()
        fixture.pauseApply = true
        scheduler.activate(fixture.schedule, prepare: { $0(nil) }) { XCTAssertNil($0) }
        scheduler.applyManually(completion: { _ in }) { finish in
            fixture.applied.append("manual")
            finish(ApplyReport())
        }
        fixture.clock.addTimeInterval(10 * 3600)
        scheduler.refresh(force: true)
        XCTAssertEqual(fixture.applied, ["work"])
        fixture.replies.removeFirst()(ApplyReport())
        XCTAssertEqual(fixture.applied, ["work", "manual"])
        XCTAssertNil(scheduler.active)
    }

    func testWakeRecomputesCurrentPeriodAndHelperRecovery() throws {
        let fixture = Fixture()
        let schedule = fixture.schedule
        try fixture.store.setActive(schedule)
        let scheduler = fixture.scheduler()
        scheduler.start()
        XCTAssertEqual(fixture.applied, ["work"])
        fixture.clock.addTimeInterval(34 * 3600)
        fixture.helperIssue = "辅助工具已卸载"
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(scheduler.issue, fixture.helperIssue)
        XCTAssertNil(scheduler.appliedPreset)
        fixture.helperIssue = nil
        scheduler.refresh(force: true)
        XCTAssertEqual(fixture.applied, ["work", "fallback"])
        XCTAssertNil(scheduler.issue)
        fixture.availablePresets = [fixture.fallback]
        scheduler.refresh(force: true)
        XCTAssertNotNil(scheduler.issue)
        XCTAssertEqual(scheduler.active, schedule)
    }

    @MainActor
    func testQuitWaitsForCurrentWriteAndStopsFutureWrites() throws {
        let fixture = Fixture()
        let schedule = fixture.schedule
        try fixture.store.setActive(schedule)
        let scheduler = fixture.scheduler()
        fixture.pauseApply = true
        scheduler.refresh()
        var quit = false
        let app = PMSetAppModel()
        app.confirmQuit(scheduler: scheduler) { quit = true }
        XCTAssertEqual(app.prompt?.title, "退出 PMSet？")
        XCTAssertFalse(quit)
        app.resolvePrompt(confirmed: true)
        XCTAssertFalse(quit)
        fixture.replies.removeFirst()(ApplyReport())
        XCTAssertTrue(quit)
        fixture.clock.addTimeInterval(10 * 3600)
        scheduler.refresh(force: true)
        XCTAssertEqual(fixture.applied, ["work"])
        XCTAssertEqual(fixture.store.active, schedule)
        let restarted = fixture.scheduler()
        fixture.pauseApply = false
        restarted.refresh()
        XCTAssertEqual(fixture.applied, ["work", "fallback"])
    }

    /// 正在写入系统时按退出：即使底层一直不回回调，也要在超时后放行。
    func testQuitCompletesWhenCurrentWriteNeverReplies() throws {
        let fixture = Fixture()
        try fixture.store.setActive(fixture.schedule)
        let scheduler = fixture.scheduler()
        fixture.pauseApply = true
        scheduler.refresh()

        var quit = false
        let finished = expectation(description: "quit")
        scheduler.stopForQuit {
            quit = true
            finished.fulfill()
        }
        XCTAssertFalse(quit)

        wait(for: [finished], timeout: CombinationScheduler.quitTimeout + 2)
        XCTAssertTrue(quit)
    }

    @MainActor
    func testCancelQuitKeepsSchedulingAndInactiveAppSkipsConfirmation() throws {
        let fixture = Fixture()
        try fixture.store.setActive(fixture.schedule)
        let scheduler = fixture.scheduler()
        let app = PMSetAppModel()
        scheduler.refresh()
        app.confirmQuit(scheduler: scheduler) { XCTFail("Quit was canceled") }
        XCTAssertNotNil(app.prompt)
        app.resolvePrompt(confirmed: false)
        app.presentNextPrompt()
        fixture.clock.addTimeInterval(10 * 3600)
        scheduler.refresh()
        XCTAssertEqual(fixture.applied, ["work", "fallback"])

        scheduler.deactivate { XCTAssertNil($0) }
        var quit = false
        app.confirmQuit(scheduler: scheduler) { quit = true }
        XCTAssertNil(app.prompt)
        XCTAssertTrue(quit)
    }

    @MainActor
    func testStoppingSchedulerRepliesToNewRequestsAndBlockedTerminateKeepsSchedulerAlive() throws {
        let fixture = Fixture()
        try fixture.store.setActive(fixture.schedule)
        let scheduler = fixture.scheduler()
        let app = PMSetAppModel()

        // 模拟生产退出路径：如果 terminate 被系统弹窗吞掉，调度器尚未停机，后续手动操作仍可正常执行。
        var terminateCalls = 0
        app.confirmQuit(scheduler: scheduler, stopBeforeTerminate: false) { terminateCalls += 1 }
        app.confirmQuit(scheduler: scheduler, stopBeforeTerminate: false) { terminateCalls += 1 }
        XCTAssertEqual(app.prompt?.title, "退出 PMSet？")
        app.resolvePrompt(confirmed: true)
        app.presentNextPrompt()
        XCTAssertNil(app.prompt)
        XCTAssertEqual(terminateCalls, 1)

        var manualAfterBlockedQuit = false
        scheduler.applyManually(completion: { report in
            XCTAssertTrue(report.success)
            manualAfterBlockedQuit = true
        }) { finish in
            finish(ApplyReport())
        }
        XCTAssertTrue(manualAfterBlockedQuit)

        // 一旦真正进入 stopping，任何新请求都不能静默吞掉回调。
        scheduler.stopForQuit {}
        var activateError: String?
        scheduler.activate(fixture.schedule, prepare: { $0(nil) }) { activateError = $0 }
        XCTAssertNotNil(activateError)

        var deactivateError: String?
        scheduler.deactivate { deactivateError = $0 }
        XCTAssertNotNil(deactivateError)

        var manualReport: ApplyReport?
        scheduler.applyManually(completion: { manualReport = $0 }) { finish in
            XCTFail("Stopping scheduler must not run queued operation")
            finish(ApplyReport())
        }
        XCTAssertEqual(manualReport?.success, false)
    }

    func testDeactivateIfMatchingDoesNotStopDifferentActiveCombination() throws {
        let fixture = Fixture()
        let first = fixture.schedule
        var second = fixture.schedule
        second.id = UUID()
        second.name = "另一套"
        try fixture.store.setActive(second)
        let scheduler = fixture.scheduler()

        var error: String?
        scheduler.deactivate(ifMatching: first.id) { error = $0 }
        XCTAssertNil(error)
        XCTAssertEqual(scheduler.active, second)

        scheduler.deactivate(ifMatching: second.id) { error = $0 }
        XCTAssertNil(error)
        XCTAssertNil(scheduler.active)
    }
}
