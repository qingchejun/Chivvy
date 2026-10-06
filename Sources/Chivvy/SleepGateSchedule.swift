import Foundation

/// When the one-shot nightly sleep gate acts. Pure date math so the night
/// boundaries — which cross midnight — stay testable.
enum SleepGateSchedule {
    /// The advance popup lands this many minutes before bedtime
    static let advanceMinutes = 5
    /// A bedtime missed while the Mac was asleep (or before Chivvy launched) is still enforced within this window
    static let catchUpMinutes = 10

    enum Action: Equatable {
        /// Show the "sleeping soon" popup; `night` is that night's bedtime, the per-night key
        case advance(night: Date)
        /// Show the countdown card and sleep the Mac; `night` is that night's bedtime
        case gate(night: Date)
        case none
    }

    /// Bedtime on the day starting `dayStart`. A time that doesn't exist that day (the
    /// skipped hour on a spring-forward night) resolves to the first moment after it,
    /// never to midnight.
    static func bedtime(onDayStart dayStart: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        if let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) {
            return date
        }
        return calendar.nextDate(after: dayStart, matching: DateComponents(hour: hour, minute: minute),
                                 matchingPolicy: .nextTime) ?? dayStart
    }

    /// The most recent bedtime at or before `now` — the anchor identifying "tonight".
    /// Stays at yesterday's bedtime through the small hours, so a 23:30 bedtime and a
    /// wake-up at 00:35 belong to the same night.
    static func lastBedtime(onOrBefore now: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        let today = bedtime(onDayStart: calendar.startOfDay(for: now), hour: hour, minute: minute, calendar: calendar)
        if today <= now { return today }
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
        return bedtime(onDayStart: yesterdayStart, hour: hour, minute: minute, calendar: calendar)
    }

    /// The next bedtime strictly after `now`
    static func nextBedtime(after now: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime)!
    }

    /// What should happen right now, given which nights already had their popup / their gate.
    /// A night is keyed by its bedtime, so an escaped or slept night is never re-run.
    static func action(at now: Date, hour: Int, minute: Int,
                       advanceShownNight: Date?, resolvedNight: Date?, calendar: Calendar = .current) -> Action {
        // Gate first: a bedtime just missed (late wake, late launch) beats the next evening's popup
        let anchor = lastBedtime(onOrBefore: now, hour: hour, minute: minute, calendar: calendar)
        if anchor <= now, !countdownExpired(at: now, night: anchor), resolvedNight != anchor {
            return .gate(night: anchor)
        }

        let upcoming = nextBedtime(after: now, hour: hour, minute: minute, calendar: calendar)
        if now < upcoming,
           upcoming.timeIntervalSince(now) <= TimeInterval(advanceMinutes * 60),
           advanceShownNight != upcoming {
            return .advance(night: upcoming)
        }
        return .none
    }

    /// True once a countdown card has outlived its night's window: the Mac slept through
    /// the countdown on its own, so the gate should stand down on wake, not sleep again.
    static func countdownExpired(at now: Date, night: Date) -> Bool {
        now.timeIntervalSince(night) >= TimeInterval(catchUpMinutes * 60)
    }

    /// The night whose gate window a settings edit at `now` lands in, if any — that night
    /// counts as handled, so enabling the gate at 23:35 with a 23:30 bedtime (or moving the
    /// bedtime to 23:25 at 23:26) never sleeps the Mac on the spot. nil when no window is
    /// live: bedtime ahead, or long past.
    static func nightKeyToResolve(onSettingsChange now: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date? {
        let anchor = lastBedtime(onOrBefore: now, hour: hour, minute: minute, calendar: calendar)
        return countdownExpired(at: now, night: anchor) ? nil : anchor
    }

    /// The next moment worth waking the timer for: the coming advance popup, or bedtime itself
    static func nextActionTime(after now: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date? {
        let upcoming = nextBedtime(after: now, hour: hour, minute: minute, calendar: calendar)
        return [upcoming.addingTimeInterval(-TimeInterval(advanceMinutes * 60)), upcoming]
            .filter { $0 > now }
            .min()
    }
}
