import Foundation

struct PresetCombination: Codable, Equatable, Identifiable {
    struct Period: Codable, Equatable {
        var start: Int
        var end: Int
        var presetID: String

        var ranges: [Range<Int>] {
            if start < end { return [start..<end] }
            return [start..<1440, 0..<end].filter { !$0.isEmpty }
        }

        var label: String {
            "\(Self.timeLabel(start))–\(end < start ? "次日 " : "")\(Self.timeLabel(end))"
        }

        static func timeLabel(_ minute: Int) -> String {
            String(format: "%02d:%02d", minute / 60, minute % 60)
        }
    }

    var id = UUID()
    var name: String
    var fallbackID: String
    var periods: [Period]

    var presetIDs: Set<String> { Set(periods.map(\.presetID) + [fallbackID]) }

    var timeIssue: String? {
        guard !periods.isEmpty else { return "至少添加一个时间段。" }
        for (index, period) in periods.enumerated() {
            guard (0..<1440).contains(period.start), (0..<1440).contains(period.end), period.start != period.end else {
                return "第 \(index + 1) 个时间段的起止时间无效或相同。"
            }
            for previous in periods.prefix(index) {
                if period.ranges.contains(where: { range in previous.ranges.contains(where: range.overlaps) }) {
                    return "时间段 \(previous.label) 与 \(period.label) 重叠。"
                }
            }
        }
        return nil
    }

    func validationIssue(availableIDs: Set<String>) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请输入组合名称。" }
        if let timeIssue { return timeIssue }
        if !presetIDs.isSubset(of: availableIDs) { return "组合引用的方案缺失，请重新选择。" }
        if presetIDs.count < 2 { return "至少选择两个不同的方案（含兜底方案）。" }
        return nil
    }

    func inheritingSleepSettings(from presets: [Preset]) -> [Preset] {
        let selected = presets.filter { presetIDs.contains($0.id) }
        return selected.filter { preset in
            !preset.isBuiltin && ["disablesleep", "sleep"].contains { key in
                preset.values[key] == nil && selected.contains { other in
                    other.id != preset.id && (other.isBuiltin || other.values[key] != nil)
                }
            }
        }
    }

    func presetID(at date: Date, calendar: Calendar) -> String {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return presetID(atMinute: minute)
    }

    private func presetID(atMinute minute: Int) -> String {
        periods.first { $0.ranges.contains { $0.contains(minute) } }?.presetID ?? fallbackID
    }

    func nextSwitch(after date: Date, calendar: Calendar) -> Date? {
        let boundaries = Set(periods.flatMap { [$0.start, $0.end] }).filter { minute in
            presetID(atMinute: minute) != presetID(atMinute: (minute + 1439) % 1440)
        }
        var candidates = boundaries.flatMap { minute in
            let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
            return [Calendar.RepeatedTimePolicy.first, .last].compactMap { repeated in
                calendar.nextDate(after: date, matching: time, matchingPolicy: .strict, repeatedTimePolicy: repeated)
            }
        }
        if let transition = calendar.timeZone.nextDaylightSavingTimeTransition(after: date) {
            candidates.append(transition)
            // Searching from the clock change also finds the second pass through a repeated hour.
            for minute in boundaries {
                let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
                if let next = calendar.nextDate(after: transition, matching: time, matchingPolicy: .strict, repeatedTimePolicy: .last) {
                    candidates.append(next)
                }
            }
        }
        return candidates.filter { candidate in
            presetID(at: candidate.addingTimeInterval(-1), calendar: calendar) != presetID(at: candidate, calendar: calendar)
        }.min()
    }
}
