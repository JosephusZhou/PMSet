import XCTest
@testable import PMSet

final class PowerApplicationTests: XCTestCase {
    func testQuietFailureReportsReadbackWithoutPasswordFallback() {
        let completed = expectation(description: "quiet readback")
        var reads = 0
        let manager = PMSetManager(readPower: {
            reads += 1
            return self.snapshot(sleep: reads == 1 ? 5 : 0)
        }, runHelper: { commands, allowInstallation, completion in
            XCTAssertEqual(commands, ["/usr/bin/pmset -a sleep 0"])
            XCTAssertFalse(allowInstallation)
            completion(false, false, "连接中断")
        }, runWithPassword: { _ in
            XCTFail("Quiet application requested a password")
            return (false, false, "")
        }, recordAppliedPreset: { _, _ in XCTFail("Failed application must not change the active preset") })
        manager.applyPreset(preset(values: ["sleep": 0]), silently: true) { report in
            XCTAssertEqual(report.failedKeys["辅助工具"], "连接中断")
            XCTAssertEqual(report.appliedKeys, ["sleep"])
            XCTAssertFalse(report.needsSleepPrompt)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testManualApplyFallsBackToPassword() {
        let completed = expectation(description: "manual fallback")
        var sleep = 5
        let manager = PMSetManager(readPower: { self.snapshot(sleep: sleep) }, runHelper: { _, allowInstallation, completion in
            XCTAssertTrue(allowInstallation)
            completion(false, false, "未安装")
        }, runWithPassword: { command in
            XCTAssertEqual(command, "/usr/bin/pmset -a sleep 0")
            sleep = 0
            return (true, false, "")
        }, recordAppliedPreset: { _, _ in })
        manager.applyPreset(preset(values: ["sleep": 0]), silently: false) { report in
            XCTAssertTrue(report.failedKeys.isEmpty)
            XCTAssertEqual(report.appliedKeys, ["sleep"])
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testQuietDefaultExplicitlyEnablesSleep() {
        let completed = expectation(description: "quiet default")
        let manager = PMSetManager(readPower: {
            self.snapshot(sleep: 5, disabled: 1)
        }, runHelper: { commands, allowInstallation, completion in
            XCTAssertEqual(commands, ["/usr/bin/pmset restoredefaults", "/usr/bin/pmset -a disablesleep 0"])
            XCTAssertFalse(allowInstallation)
            completion(true, false, "")
        }, recordAppliedPreset: { _, _ in XCTFail("Failed readback must not overwrite the default preset") })
        manager.applyPreset(builtinPreset, silently: true) { report in
            XCTAssertNotNil(report.failedKeys["disablesleep"])
            XCTAssertFalse(report.needsSleepPrompt)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testSleepPromptRequiresManualApplyAndVerifiedSleepSetting() {
        let scenarios = [
            (builtin: false, silently: false, readback: 0, lidClosed: true, expectsPrompt: true),
            (builtin: false, silently: false, readback: 0, lidClosed: false, expectsPrompt: false),
            (builtin: false, silently: false, readback: 1, lidClosed: true, expectsPrompt: false),
            (builtin: false, silently: true, readback: 0, lidClosed: true, expectsPrompt: false),
            (builtin: true, silently: false, readback: 0, lidClosed: true, expectsPrompt: true),
            (builtin: true, silently: true, readback: 0, lidClosed: true, expectsPrompt: false)
        ]
        for scenario in scenarios {
            let completed = expectation(description: "\(scenario)")
            let target = scenario.builtin ? builtinPreset : preset(values: ["disablesleep": 0])
            var disabled = 1
            let manager = PMSetManager(readPower: { self.snapshot(sleep: 5, disabled: disabled) }, runHelper: { commands, allowInstallation, completion in
                let expected = (scenario.builtin ? ["/usr/bin/pmset restoredefaults"] : []) + ["/usr/bin/pmset -a disablesleep 0"]
                XCTAssertEqual(commands, expected)
                XCTAssertEqual(allowInstallation, !scenario.silently)
                disabled = scenario.readback
                completion(true, false, "")
            }, readLidClosed: {
                XCTAssertFalse(scenario.silently)
                XCTAssertEqual(scenario.readback, 0)
                return scenario.lidClosed
            }, recordAppliedPreset: { id, values in
                XCTAssertEqual(id, target.id)
                XCTAssertEqual(values?["disablesleep"], scenario.builtin ? 0 : nil)
            })
            manager.applyPreset(target, silently: scenario.silently) { report in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(report.success, scenario.readback == 0)
                XCTAssertEqual(report.needsSleepPrompt, scenario.expectsPrompt)
                completed.fulfill()
            }
            wait(for: [completed], timeout: 2)
        }
    }

    func testSleepNowUsesTheManualPrivilegePath() {
        let completed = expectation(description: "sleep command")
        let manager = PMSetManager(runHelper: { commands, allowInstallation, completion in
            XCTAssertEqual(commands, ["/usr/bin/pmset sleepnow"])
            XCTAssertTrue(allowInstallation)
            completion(false, false, "未安装")
        }, runWithPassword: { command in
            XCTAssertEqual(command, "/usr/bin/pmset sleepnow")
            return (true, false, "")
        })
        manager.sleepNow { success, canceled, _ in
            XCTAssertTrue(success)
            XCTAssertFalse(canceled)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    @MainActor
    func testSleepPromptDoesNotRunCommandUntilConfirmed() {
        var commandCount = 0
        let manager = PMSetManager(runHelper: { commands, _, completion in
            XCTAssertEqual(commands, ["/usr/bin/pmset sleepnow"])
            commandCount += 1
            completion(true, false, "")
        })
        let model = PMSetAppModel(manager: manager)
        let report = ApplyReport(needsSleepPrompt: true)

        model.offerSleepIfNeeded(report)
        XCTAssertNotNil(model.prompt)
        XCTAssertEqual(commandCount, 0)
        model.resolvePrompt(confirmed: false)
        model.presentNextPrompt()
        XCTAssertEqual(commandCount, 0)

        model.offerSleepIfNeeded(report)
        model.resolvePrompt(confirmed: true)
        XCTAssertEqual(commandCount, 1)
    }

    func testEditorBaselineAvoidsUnsafeSystemValuesAndPreservesUntouchedInheritedKeys() {
        let unsafeSnapshot = [
            "disablesleep": 1,
            "sleep": 0,
            "displaysleep": 0,
            "hibernatemode": 3,
            "unknown": 99
        ]
        let baseline = PresetEditorDraft.baseline(builtinValues: [:], snapshotValues: unsafeSnapshot)
        XCTAssertEqual(baseline["disablesleep"], 0)
        XCTAssertEqual(baseline["sleep"], 10)
        XCTAssertEqual(baseline["displaysleep"], 10)
        XCTAssertEqual(baseline["hibernatemode"], 3)
        XCTAssertNil(baseline["unknown"])

        let recordedBuiltin = ["disablesleep": 0, "sleep": 5, "displaysleep": 3]
        XCTAssertEqual(PresetEditorDraft.baseline(builtinValues: recordedBuiltin, snapshotValues: unsafeSnapshot), recordedBuiltin)

        // 预置的「合盖不睡眠方案」仅设了 disablesleep=1，其余键未改动时不应把基线值写进去。
        let inherited = Set(PowerKey.allKeys.filter { $0 != "disablesleep" })
        let untouchedSave = PresetEditorDraft.mergedForSave(values: ["disablesleep": 1], defaults: baseline, inheritedKeys: inherited)
        XCTAssertEqual(untouchedSave, ["disablesleep": 1])

        // 用户主动清空了 displaysleep（移出 inheritedKeys），应回填安全基线；主动改了 sleep，应保留改动值。
        var editedInherited = inherited
        editedInherited.remove("displaysleep")
        editedInherited.remove("sleep")
        let editedSave = PresetEditorDraft.mergedForSave(
            values: ["disablesleep": 1, "sleep": 15],
            defaults: baseline,
            inheritedKeys: editedInherited
        )
        XCTAssertEqual(editedSave, ["disablesleep": 1, "sleep": 15, "displaysleep": 10])
    }

    private var builtinPreset: Preset {
        Preset(id: Preset.builtinDefaultID, name: "默认", values: [:], isBuiltin: true, createdAt: Date())
    }

    private func preset(values: [String: Int]) -> Preset {
        Preset(id: UUID().uuidString, name: "测试", values: values, isBuiltin: false, createdAt: Date())
    }

    private func snapshot(sleep: Int, disabled: Int = 0) -> PowerSnapshot {
        PowerSnapshot(values: ["sleep": sleep, "disablesleep": disabled], sectionValues: [:], availableKeys: ["sleep", "disablesleep"], sleepDisabled: disabled != 0)
    }
}
