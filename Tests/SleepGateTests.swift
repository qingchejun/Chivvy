import Foundation

// The sleep gate acts once a night at bedtime. Bedtime 23:30 unless noted.
// 2026-09-30 is a Wednesday.

private func gateAction(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0,
                        hour: Int = 23, minute: Int = 30,
                        advanceShown: Date? = nil, resolved: Date? = nil) -> SleepGateSchedule.Action {
    SleepGateSchedule.action(at: date(y, mo, d, h, mi, s, cal: shanghai), hour: hour, minute: minute,
                             advanceShownNight: advanceShown, resolvedNight: resolved, calendar: shanghai)
}

private func testNextBedtimeLaterToday() {
    let next = SleepGateSchedule.nextBedtime(after: date(2026, 9, 30, 22, 0), hour: 23, minute: 30, calendar: shanghai)
    expect(next == date(2026, 9, 30, 23, 30), "later today, got \(String(describing: next))")
}

private func testNextBedtimeRollsToTomorrow() {
    let next = SleepGateSchedule.nextBedtime(after: date(2026, 9, 30, 23, 31), hour: 23, minute: 30, calendar: shanghai)
    expect(next == date(2026, 10, 1, 23, 30), "rolls to tomorrow, got \(String(describing: next))")
}

private func testNextBedtimeAfterMidnightBedtime() {
    // Bedtime 00:30: at 23:00 the coming bedtime is 00:30 tomorrow
    let next = SleepGateSchedule.nextBedtime(after: date(2026, 9, 30, 23, 0), hour: 0, minute: 30, calendar: shanghai)
    expect(next == date(2026, 10, 1, 0, 30), "after-midnight bedtime lands tomorrow, got \(String(describing: next))")
}

private func testLastBedtimeSameEvening() {
    let last = SleepGateSchedule.lastBedtime(onOrBefore: date(2026, 9, 30, 23, 35), hour: 23, minute: 30, calendar: shanghai)
    expect(last == date(2026, 9, 30, 23, 30), "same evening, got \(String(describing: last))")
}

private func testLastBedtimeAfterMidnightIsYesterday() {
    let last = SleepGateSchedule.lastBedtime(onOrBefore: date(2026, 10, 1, 0, 35), hour: 23, minute: 30, calendar: shanghai)
    expect(last == date(2026, 9, 30, 23, 30), "the small hours still belong to yesterday's bedtime")
}

private func testLastBedtimeEarlyEveningFallsBackToYesterday() {
    let last = SleepGateSchedule.lastBedtime(onOrBefore: date(2026, 9, 30, 10, 0), hour: 23, minute: 30, calendar: shanghai)
    expect(last == date(2026, 9, 29, 23, 30), "the morning belongs to the previous night")
}

private func testActionIdleEarlyEvening() {
    expect(gateAction(2026, 9, 30, 22, 0) == .none, "well before bedtime → nothing")
}

private func testActionAdvanceAtWindowStart() {
    expect(gateAction(2026, 9, 30, 23, 25) == .advance(night: date(2026, 9, 30, 23, 30)),
           "the advance window opens exactly at bedtime - 5 min")
}

private func testActionAdvanceJustBeforeBedtime() {
    expect(gateAction(2026, 9, 30, 23, 29) == .advance(night: date(2026, 9, 30, 23, 30)),
           "still advance right before bedtime")
}

private func testActionGateAtBedtime() {
    expect(gateAction(2026, 9, 30, 23, 30) == .gate(night: date(2026, 9, 30, 23, 30)),
           "bedtime itself → gate")
}

private func testActionGateWithinCatchUp() {
    expect(gateAction(2026, 9, 30, 23, 39) == .gate(night: date(2026, 9, 30, 23, 30)),
           "waking 9 min past bedtime still gates")
}

private func testActionIdleAfterCatchUp() {
    expect(gateAction(2026, 9, 30, 23, 40) == .none, "past bedtime + 10 min → nothing more tonight")
}

private func testActionIdleNextMorning() {
    expect(gateAction(2026, 10, 1, 8, 0) == .none, "opening the lid in the morning never gates")
}

private func testActionGateSuppressedOnceResolved() {
    expect(gateAction(2026, 9, 30, 23, 31, resolved: date(2026, 9, 30, 23, 30)) == .none,
           "an escaped or fired night doesn't re-gate")
}

private func testActionAdvanceSuppressedOnceShown() {
    expect(gateAction(2026, 9, 30, 23, 26, advanceShown: date(2026, 9, 30, 23, 30)) == .none,
           "the advance popup shows once per night")
    expect(gateAction(2026, 9, 30, 23, 31, advanceShown: date(2026, 9, 30, 23, 30))
           == .gate(night: date(2026, 9, 30, 23, 30)),
           "advance shown doesn't suppress the bedtime gate")
}

private func testActionAfterMidnightBedtime() {
    // Bedtime 00:30: advance at 00:25, gate at 00:30, done once the catch-up window closes
    expect(gateAction(2026, 10, 1, 0, 28, hour: 0, minute: 30) == .advance(night: date(2026, 10, 1, 0, 30)),
           "advance before an after-midnight bedtime")
    expect(gateAction(2026, 10, 1, 0, 35, hour: 0, minute: 30) == .gate(night: date(2026, 10, 1, 0, 30)),
           "gate after an after-midnight bedtime")
    expect(gateAction(2026, 10, 1, 0, 41, hour: 0, minute: 30) == .none,
           "done once the catch-up window closes")
}

private func testNextActionTimeBeforeWindow() {
    let t = SleepGateSchedule.nextActionTime(after: date(2026, 9, 30, 22, 0), hour: 23, minute: 30, calendar: shanghai)
    expect(t == date(2026, 9, 30, 23, 25), "next action is the advance popup, got \(String(describing: t))")
}

private func testNextActionTimeDuringAdvanceWindow() {
    let t = SleepGateSchedule.nextActionTime(after: date(2026, 9, 30, 23, 26), hour: 23, minute: 30, calendar: shanghai)
    expect(t == date(2026, 9, 30, 23, 30), "next action is bedtime itself, got \(String(describing: t))")
}

private func testNextActionTimeAfterTheNightIsOver() {
    let t = SleepGateSchedule.nextActionTime(after: date(2026, 9, 30, 23, 45), hour: 23, minute: 30, calendar: shanghai)
    expect(t == date(2026, 10, 1, 23, 25), "next action is tomorrow's advance, got \(String(describing: t))")
}

private func testNextActionTimeInSmallHours() {
    // 00:35, still inside tonight's catch-up: the next scheduled action is the coming evening's advance
    let t = SleepGateSchedule.nextActionTime(after: date(2026, 10, 1, 0, 35), hour: 23, minute: 30, calendar: shanghai)
    expect(t == date(2026, 10, 1, 23, 25), "small hours point to the coming evening, got \(String(describing: t))")
}

private func testLastBedtimeAcrossFallBack() {
    // US fall-back: 2026-11-01 02:00 → 01:00 in New York
    let ny = calendar("America/New_York")
    let last = SleepGateSchedule.lastBedtime(onOrBefore: date(2026, 11, 1, 10, 0, cal: ny),
                                             hour: 23, minute: 30, calendar: ny)
    expect(last == date(2026, 10, 31, 23, 30, cal: ny), "morning after fall-back anchors to the previous bedtime")
}

private func testSettingsChangeAfterBedtimeMarksNightHandled() {
    let key = SleepGateSchedule.nightKeyToResolve(onSettingsChange: date(2026, 9, 30, 23, 35),
                                                   hour: 23, minute: 30, calendar: shanghai)
    expect(key == date(2026, 9, 30, 23, 30), "enabling the gate after bedtime marks that night handled")
}

private func testSettingsChangeBeforeBedtimeMarksNothing() {
    expect(SleepGateSchedule.nightKeyToResolve(onSettingsChange: date(2026, 9, 30, 23, 28),
                                               hour: 23, minute: 30, calendar: shanghai) == nil,
           "bedtime still ahead → nothing to mark")
    expect(SleepGateSchedule.nightKeyToResolve(onSettingsChange: date(2026, 9, 30, 23, 45),
                                               hour: 23, minute: 30, calendar: shanghai) == nil,
           "window long past → nothing to mark")
    // Moving the bedtime earlier, landing inside the new window: that night is suppressed
    expect(SleepGateSchedule.nightKeyToResolve(onSettingsChange: date(2026, 9, 30, 23, 26),
                                               hour: 23, minute: 25, calendar: shanghai)
           == date(2026, 9, 30, 23, 25),
           "an edit landing in the moved bedtime's window marks that night handled")
}

private func testCountdownExpiredBoundary() {
    let night = date(2026, 9, 30, 23, 30)
    expect(!SleepGateSchedule.countdownExpired(at: night.addingTimeInterval(9 * 60 + 59), night: night),
           "9:59 past bedtime is still the night's window")
    expect(SleepGateSchedule.countdownExpired(at: night.addingTimeInterval(10 * 60), night: night),
           "exactly 10 min past bedtime is expired")
}

private func testLastBedtimeInDSTGapResolvesForward() {
    // US spring-forward 2026-03-08: 02:30 doesn't exist in New York; bedtime resolves to 03:00
    let ny = calendar("America/New_York")
    let anchor = SleepGateSchedule.lastBedtime(onOrBefore: date(2026, 3, 8, 3, 5, cal: ny),
                                               hour: 2, minute: 30, calendar: ny)
    expect(anchor == date(2026, 3, 8, 3, 0, cal: ny),
           "bedtime in the skipped hour resolves to the first moment after it, got \(anchor)")
}

let sleepGateTests: [(String, () -> Void)] = [
    ("nextBedtimeLaterToday", testNextBedtimeLaterToday),
    ("nextBedtimeRollsToTomorrow", testNextBedtimeRollsToTomorrow),
    ("nextBedtimeAfterMidnightBedtime", testNextBedtimeAfterMidnightBedtime),
    ("lastBedtimeSameEvening", testLastBedtimeSameEvening),
    ("lastBedtimeAfterMidnightIsYesterday", testLastBedtimeAfterMidnightIsYesterday),
    ("lastBedtimeEarlyEveningFallsBackToYesterday", testLastBedtimeEarlyEveningFallsBackToYesterday),
    ("actionIdleEarlyEvening", testActionIdleEarlyEvening),
    ("actionAdvanceAtWindowStart", testActionAdvanceAtWindowStart),
    ("actionAdvanceJustBeforeBedtime", testActionAdvanceJustBeforeBedtime),
    ("actionGateAtBedtime", testActionGateAtBedtime),
    ("actionGateWithinCatchUp", testActionGateWithinCatchUp),
    ("actionIdleAfterCatchUp", testActionIdleAfterCatchUp),
    ("actionIdleNextMorning", testActionIdleNextMorning),
    ("actionGateSuppressedOnceResolved", testActionGateSuppressedOnceResolved),
    ("actionAdvanceSuppressedOnceShown", testActionAdvanceSuppressedOnceShown),
    ("actionAfterMidnightBedtime", testActionAfterMidnightBedtime),
    ("nextActionTimeBeforeWindow", testNextActionTimeBeforeWindow),
    ("nextActionTimeDuringAdvanceWindow", testNextActionTimeDuringAdvanceWindow),
    ("nextActionTimeAfterTheNightIsOver", testNextActionTimeAfterTheNightIsOver),
    ("nextActionTimeInSmallHours", testNextActionTimeInSmallHours),
    ("lastBedtimeAcrossFallBack", testLastBedtimeAcrossFallBack),
    ("lastBedtimeInDSTGapResolvesForward", testLastBedtimeInDSTGapResolvesForward),
    ("settingsChangeAfterBedtimeMarksNightHandled", testSettingsChangeAfterBedtimeMarksNightHandled),
    ("settingsChangeBeforeBedtimeMarksNothing", testSettingsChangeBeforeBedtimeMarksNothing),
    ("countdownExpiredBoundary", testCountdownExpiredBoundary),
]
