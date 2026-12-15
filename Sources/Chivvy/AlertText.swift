import Foundation

/// What the full-screen alert says. Kept apart from the view so the wording is testable.
struct AlertText: Equatable {
    struct Snooze: Equatable {
        let used: Int
        let exhausted: Bool
        let text: String
    }

    /// Small line above the headline: when, and what kind of alert
    let eyebrow: String
    /// The thing to do, in large type
    let title: String
    /// Snooze progress; nil before the first snooze
    let snooze: Snooze?

    static func reminder(_ reminder: DailyReminder, snoozeCount: Int) -> AlertText {
        let kind = reminder.isOneOff ? L("提醒", "Reminder") : L("每日提醒", "Daily reminder")
        let hasNote = !reminder.note.isEmpty
        return AlertText(
            eyebrow: hasNote ? "\(reminder.timeLabel) · \(kind)" : kind,
            title: hasNote ? reminder.note : L("\(reminder.timeLabel) 到了", "It's \(reminder.timeLabel)"),
            snooze: snoozeCount > 0 ? snooze(used: snoozeCount) : nil
        )
    }

    static func timer(note: String, seconds: Int) -> AlertText {
        AlertText(
            eyebrow: L("\(durationLabel(seconds))倒计时结束", "\(durationLabel(seconds)) countdown done"),
            title: note.isEmpty ? L("时间到", "Time's up") : note,
            snooze: nil
        )
    }

    /// Why nobody saw these countdowns finish on time
    enum Missed: Equatable {
        case asleep
        case appClosed
    }

    /// One alert for countdowns that finished together. `missed` says they finished while nobody was looking.
    static func timers(_ finished: [Countdown], missed: Missed? = nil, calendar: Calendar = .current) -> AlertText {
        guard let first = finished.first else { return timer(note: "", seconds: 0) }
        let title = finished.count == 1
            ? (first.note.isEmpty ? L("时间到", "Time's up") : first.note)
            : finished.map(\.label).joined(separator: L("、", ", "))

        let eyebrow: String
        switch missed {
        case nil:
            if finished.count == 1 { return timer(note: first.note, seconds: first.totalSeconds) }
            eyebrow = L("\(finished.count) 个倒计时到点了", "\(finished.count) countdowns done")
        case .some(let why):
            let whenZh = why == .asleep ? "电脑睡眠时" : "Chivvy 关闭期间"
            let whenEn = why == .asleep ? "while your Mac was asleep" : "while Chivvy was closed"
            if finished.count == 1 {
                let at = first.endDate.map { clockLabel($0, calendar: calendar) } ?? ""
                eyebrow = L("\(whenZh)到点（\(at)）", "Finished at \(at) \(whenEn)")
            } else {
                eyebrow = L("\(whenZh)有 \(finished.count) 个倒计时到点", "\(finished.count) countdowns finished \(whenEn)")
            }
        }
        return AlertText(eyebrow: eyebrow, title: title, snooze: nil)
    }

    private static func clockLabel(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private static func snooze(used: Int) -> Snooze {
        let left = max(SnoozeState.maxCount - used, 0)
        let text: String
        if left == 0 {
            text = L("已推迟 \(used) 次，不能再推迟了", "Snoozed \(used) times · no more snoozes")
        } else {
            text = L("已推迟 \(used) 次，还能推迟 \(left) 次",
                     used == 1 ? "Snoozed once · \(left) left" : "Snoozed \(used) times · \(left) left")
        }
        return Snooze(used: used, exhausted: left == 0, text: text)
    }
}
