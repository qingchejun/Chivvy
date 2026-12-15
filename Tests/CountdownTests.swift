import Foundation

private let t0 = date(2026, 12, 15, 14, 0)

private func added(_ result: CountdownBoard.AddResult) -> Countdown? {
    if case .added(let c) = result { return c }
    return nil
}

private func testRunsSeveralAtOnce() {
    var board = CountdownBoard()
    let noodles = added(board.add(seconds: 300, note: "煮面", now: t0))
    let focus = added(board.add(seconds: 1_500, note: "专注", now: t0))
    expect(noodles != nil && focus != nil, "both start")
    expect(board.items.count == 2, "two run together, got \(board.items.count)")
    expect(board.nearest?.note == "煮面", "the sooner one is on top")
    expect(board.items.first { $0.note == "专注" }?.remaining(at: t0.addingTimeInterval(60)) == 1_440,
           "the other keeps its own time")
}

private func testSortingPutsPausedLast() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 60, note: "a", now: t0))!
    _ = board.add(seconds: 600, note: "b", now: t0)
    _ = board.add(seconds: 300, note: "c", now: t0)
    expect(board.sorted.map(\.note) == ["a", "c", "b"], "running by end time, got \(board.sorted.map(\.note))")
    board.pause(a.id, now: t0.addingTimeInterval(10))
    expect(board.sorted.map(\.note) == ["c", "b", "a"], "paused goes last, got \(board.sorted.map(\.note))")
    expect(board.nearest?.note == "c", "menu bar shows the soonest running one")
}

private func testAllPausedStillHasNearest() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 60, note: "a", now: t0))!
    board.pause(a.id, now: t0)
    expect(board.nearest?.id == a.id, "a paused one still shows when nothing runs")
    expect(board.nearest?.isPaused == true, "and it is marked paused")
}

private func testPauseAndResumeKeepRemaining() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 300, note: "a", now: t0))!
    board.pause(a.id, now: t0.addingTimeInterval(100))
    let later = t0.addingTimeInterval(1_000)
    expect(board.items[0].remaining(at: later) == 200, "paused time does not run, got \(board.items[0].remaining(at: later))")
    board.resume(a.id, now: later)
    expect(board.items[0].remaining(at: later.addingTimeInterval(50)) == 150, "resumes where it left off")
    expect(board.collectDue(now: later.addingTimeInterval(199)).isEmpty, "not due yet")
    expect(board.collectDue(now: later.addingTimeInterval(200)).count == 1, "due at the new end")
}

private func testCollectDueOnlyRemovesFinished() {
    var board = CountdownBoard()
    _ = board.add(seconds: 60, note: "a", now: t0)
    _ = board.add(seconds: 61, note: "b", now: t0)
    _ = board.add(seconds: 600, note: "c", now: t0)
    let p = added(board.add(seconds: 30, note: "paused", now: t0))!
    board.pause(p.id, now: t0)
    let due = board.collectDue(now: t0.addingTimeInterval(61))
    expect(due.map(\.note) == ["a", "b"], "both finished ones, soonest first, got \(due.map(\.note))")
    expect(board.items.map(\.note).sorted() == ["c", "paused"], "the rest stay, got \(board.items.map(\.note))")
}

private func testLimit() {
    var board = CountdownBoard()
    for i in 1...CountdownBoard.maxCount {
        expect(added(board.add(seconds: i * 60, note: "\(i)", now: t0)) != nil, "#\(i) starts")
    }
    expect(board.isFull, "full at the limit")
    expect(board.add(seconds: 600, note: "six", now: t0) == .full, "the sixth is refused")
    board.cancel(board.items[0].id)
    expect(added(board.add(seconds: 600, note: "six", now: t0)) != nil, "room again after cancelling one")
}

private func testDoublePressIsIgnored() {
    var board = CountdownBoard()
    _ = board.add(seconds: 600, note: "喝水", now: t0)
    expect(board.add(seconds: 600, note: "喝水", now: t0.addingTimeInterval(1)) == .duplicate, "same one within 2 s is a double press")
    expect(board.items.count == 1, "still one")
    expect(added(board.add(seconds: 600, note: "喝水", now: t0.addingTimeInterval(3))) != nil, "on purpose after 2 s is fine")
    expect(added(board.add(seconds: 300, note: "喝水", now: t0.addingTimeInterval(3.5))) != nil, "different duration is fine")
    expect(added(board.add(seconds: 300, note: "喝水", now: t0.addingTimeInterval(4), allowDuplicate: true)) != nil,
           "snooze may add the same one")
}

private func testDuplicateAfterCancelIsAllowed() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 600, note: "", now: t0))!
    board.cancel(a.id)
    expect(added(board.add(seconds: 600, note: "", now: t0.addingTimeInterval(1))) != nil, "restart right after cancel works")
}

private func testMissedDetection() {
    var board = CountdownBoard()
    _ = board.add(seconds: 60, note: "a", now: t0)
    let onTime = t0.addingTimeInterval(60.3)
    expect(!CountdownBoard.wasMissed(board.items, now: onTime), "finishing on time is not missed")
    expect(CountdownBoard.wasMissed(board.items, now: t0.addingTimeInterval(600)), "found 9 min late is missed")
}

private func testPersistence() {
    let defaults = UserDefaults(suiteName: "ChivvyTests.countdowns")!
    defaults.removePersistentDomain(forName: "ChivvyTests.countdowns")
    expect(CountdownBoard.load(from: defaults).items.isEmpty, "empty when nothing saved")

    var board = CountdownBoard()
    _ = board.add(seconds: 600, note: "煮面", now: t0)
    let p = added(board.add(seconds: 300, note: "", now: t0))!
    board.pause(p.id, now: t0.addingTimeInterval(100))
    board.save(in: defaults)

    let restored = CountdownBoard.load(from: defaults)
    expect(restored.items == board.items, "restores running and paused ones exactly")
    expect(restored.items.first { $0.isPaused }?.remaining(at: t0.addingTimeInterval(9_999)) == 200, "paused time survives")

    defaults.set(Data("garbage".utf8), forKey: CountdownBoard.defaultsKey)
    expect(CountdownBoard.load(from: defaults).items.isEmpty, "bad data falls back to empty")
    defaults.removePersistentDomain(forName: "ChivvyTests.countdowns")
}

private func testCountdownLabel() {
    with(.zh) {
        expect(Countdown(note: "", totalSeconds: 600, endDate: t0).label == "10 分钟倒计时", "no note uses the duration")
        expect(Countdown(note: "关火", totalSeconds: 600, endDate: t0).label == "关火", "note wins")
    }
    expect(Countdown.clock(125) == "02:05", "clock format")
}

private func testCombinedAlertText() {
    let a = Countdown(note: "煮面", totalSeconds: 300, endDate: date(2026, 12, 15, 14, 32))
    let b = Countdown(note: "", totalSeconds: 600, endDate: date(2026, 12, 15, 14, 32, 3))
    with(.zh) {
        let one = AlertText.timers([a])
        expect(one == AlertText.timer(note: "煮面", seconds: 300), "one on time reads like before")

        let two = AlertText.timers([a, b])
        expect(two.eyebrow == "2 个倒计时到点了", "got \(two.eyebrow)")
        expect(two.title == "煮面、10 分钟倒计时", "lists both, got \(two.title)")

        let asleep = AlertText.timers([a], missed: .asleep, calendar: shanghai)
        expect(asleep.eyebrow == "电脑睡眠时到点（14:32）", "got \(asleep.eyebrow)")
        expect(asleep.title == "煮面", "title stays the note")

        let closed = AlertText.timers([a, b], missed: .appClosed, calendar: shanghai)
        expect(closed.eyebrow == "Chivvy 关闭期间有 2 个倒计时到点", "got \(closed.eyebrow)")
    }
    with(.en) {
        let two = AlertText.timers([a, b])
        expect(two.eyebrow == "2 countdowns done", "got \(two.eyebrow)")
        expect(two.title == "煮面, 10 min countdown", "got \(two.title)")
        let asleep = AlertText.timers([a], missed: .asleep, calendar: shanghai)
        expect(asleep.eyebrow == "Finished at 14:32 while your Mac was asleep", "got \(asleep.eyebrow)")
    }
}

let countdownTests: [(String, () -> Void)] = [
    ("several countdowns run at once", testRunsSeveralAtOnce),
    ("sorting puts paused last", testSortingPutsPausedLast),
    ("all paused still has a nearest", testAllPausedStillHasNearest),
    ("pause and resume keep the remaining time", testPauseAndResumeKeepRemaining),
    ("collectDue only removes finished ones", testCollectDueOnlyRemovesFinished),
    ("at most five at once", testLimit),
    ("a double press does not add twice", testDoublePressIsIgnored),
    ("restart right after cancel is allowed", testDuplicateAfterCancelIsAllowed),
    ("late finishes count as missed", testMissedDetection),
    ("countdowns survive a restart", testPersistence),
    ("countdown labels", testCountdownLabel),
    ("combined alert text", testCombinedAlertText),
]

private func testPauseAtZeroIsIgnored() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 60, note: "a", now: t0))!
    board.pause(a.id, now: t0.addingTimeInterval(60.1))
    expect(!board.items[0].isPaused, "a due countdown can't be paused into a stuck 00:00")
    expect(board.collectDue(now: t0.addingTimeInterval(60.2)).count == 1, "the next tick finishes it")
}

let countdownEdgeTests: [(String, () -> Void)] = [
    ("pausing a due countdown is ignored", testPauseAtZeroIsIgnored),
]

private func testRestoreAfterCancel() {
    var board = CountdownBoard()
    let a = added(board.add(seconds: 300, note: "a", now: t0))!
    board.cancel(a.id)
    expect(board.restore(a), "undo puts it back")
    expect(board.items.first?.remaining(at: t0.addingTimeInterval(10)) == 290, "time kept running while it was cancelled")
    expect(!board.restore(a), "can't restore twice")
    for i in 1..<CountdownBoard.maxCount { _ = board.add(seconds: i * 60, note: "\(i)", now: t0) }
    board.cancel(a.id)
    _ = board.add(seconds: 999, note: "new", now: t0)
    expect(!board.restore(a), "no room: undo refused")
}

private func testDisplayOrder() {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    // Normal: follows the sorted live order
    expect(CountdownBoard.displayOrder(previous: [a, b, c], live: [c, a, b], ghosts: [], frozen: false) == [c, a, b],
           "unfrozen re-sorts")
    // Frozen: keep places, append the new one
    expect(CountdownBoard.displayOrder(previous: [a, b, c], live: [d, c, a, b], ghosts: [], frozen: true) == [a, b, c, d],
           "frozen keeps rows still, new one at the end")
    // Ghost keeps its slot
    expect(CountdownBoard.displayOrder(previous: [a, b, c], live: [a, c], ghosts: [b], frozen: false) == [a, b, c],
           "cancelled row stays where it was")
    expect(CountdownBoard.displayOrder(previous: [a, b, c], live: [a, c], ghosts: [b], frozen: true) == [a, b, c],
           "frozen too")
    // Gone entirely
    expect(CountdownBoard.displayOrder(previous: [a, b, c], live: [a, c], ghosts: [], frozen: true) == [a, c],
           "removed rows drop out")
}

let countdownListTests: [(String, () -> Void)] = [
    ("undo restores a cancelled countdown", testRestoreAfterCancel),
    ("list order: frozen under the pointer, ghosts keep their slot", testDisplayOrder),
]
