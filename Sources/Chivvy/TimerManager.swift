import AppKit
import Combine

enum TimerState {
    case idle
    case running
    case paused
}

/// Runs every countdown, keeps them across restarts, and raises the alert when they finish.
/// The rules live in `CountdownBoard`; this class adds the clock, persistence and the alert panels.
@MainActor
final class TimerManager: ObservableObject {
    static let shared = TimerManager()

    enum StartResult: Equatable {
        case started(UUID)
        case duplicate
        case full
    }

    @Published private(set) var board: CountdownBoard
    /// Advances whenever a shown second changes, so views re-read `remaining`
    @Published private(set) var now = Date()
    @Published private(set) var lastMinutes: Int = 0
    @Published private(set) var lastSeconds: Int = 0
    @Published private(set) var lastNote: String = ""
    /// Increments each time a countdown finishes (not when cancelled)
    @Published private(set) var completionCount: Int = 0

    var hasLastTimer: Bool { lastMinutes > 0 || lastSeconds > 0 }

    /// Soonest running first, then paused
    var countdowns: [Countdown] { board.sorted }
    var nearest: Countdown? { board.nearest }
    var isFull: Bool { board.isFull }
    var isEmpty: Bool { board.items.isEmpty }

    /// Summary state for the menu bar: running if anything runs, paused if all are paused
    var timerState: TimerState {
        guard let nearest else { return .idle }
        return nearest.isPaused ? .paused : .running
    }

    private let defaults: UserDefaults
    private var timerCancellable: AnyCancellable?
    private var shownSeconds: [Int] = []

    /// Alerts on screen. Countdowns finishing within `mergeWindow` of an alert join it instead of stacking.
    private var alerts: [ShownAlert] = []
    private static let mergeWindow: TimeInterval = 5
    private static let snoozeSeconds = 5 * 60

    private struct ShownAlert {
        let panel: AlertPanel
        var finished: [Countdown]
        let missed: AlertText.Missed?
        let shownAt: Date
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        board = CountdownBoard.load(from: defaults)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }

        // Anything that finished while the app was closed: say so once the app is up
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.finishDue(missed: .appClosed)
            self.changed()
        }
    }

    // MARK: Actions

    @discardableResult
    func start(minutes: Int, seconds: Int, note: String = "") -> StartResult {
        start(totalSeconds: minutes * 60 + seconds, note: note)
    }

    @discardableResult
    func start(totalSeconds: Int, note: String, allowDuplicate: Bool = false) -> StartResult {
        guard totalSeconds > 0 else { return .duplicate }
        switch board.add(seconds: totalSeconds, note: note, now: Date(), allowDuplicate: allowDuplicate) {
        case .added(let countdown):
            // A snooze ("5 more min") is not something the user set up, so it doesn't become "Repeat Last"
            if !allowDuplicate {
                lastMinutes = totalSeconds / 60
                lastSeconds = totalSeconds % 60
                lastNote = note
            }
            changed()
            return .started(countdown.id)
        case .duplicate:
            return .duplicate
        case .full:
            return .full
        }
    }

    @discardableResult
    func repeatLast() -> StartResult {
        guard hasLastTimer else { return .duplicate }
        return start(minutes: lastMinutes, seconds: lastSeconds, note: lastNote)
    }

    func pause(_ id: UUID) {
        board.pause(id, now: Date())
        changed()
    }

    func resume(_ id: UUID) {
        board.resume(id, now: Date())
        changed()
    }

    /// Rows that stay on screen briefly after leaving the board
    struct Ghost: Identifiable, Equatable {
        enum Kind { case cancelled, finished }
        let countdown: Countdown
        let kind: Kind
        var id: UUID { countdown.id }
    }

    @Published private(set) var ghosts: [Ghost] = []
    static let undoSeconds: TimeInterval = 5
    static let finishFadeSeconds: TimeInterval = 1.5

    /// Removes it now but keeps an "Undo" row for a few seconds
    func cancel(_ id: UUID) {
        guard let countdown = board.items.first(where: { $0.id == id }) else { return }
        board.cancel(id)
        addGhost(Ghost(countdown: countdown, kind: .cancelled), for: Self.undoSeconds)
        changed()
    }

    func undoCancel(_ id: UUID) {
        guard let ghost = ghosts.first(where: { $0.id == id && $0.kind == .cancelled }) else { return }
        ghosts.removeAll { $0.id == id }
        if board.restore(ghost.countdown) {
            // Finished during the undo window: the next tick raises its alert as usual
            changed()
            tick()
        }
    }

    private func addGhost(_ ghost: Ghost, for seconds: TimeInterval) {
        ghosts.removeAll { $0.id == ghost.id }
        ghosts.append(ghost)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.ghosts.removeAll { $0.id == ghost.id && $0.kind == ghost.kind }
        }
    }

    func countdown(_ id: UUID?) -> Countdown? {
        guard let id else { return nil }
        return board.items.first { $0.id == id }
    }

    func remaining(_ countdown: Countdown) -> Int { countdown.remaining(at: now) }
    func formatted(_ countdown: Countdown) -> String { Countdown.clock(countdown.remaining(at: now)) }
    func progress(_ countdown: Countdown) -> Double { countdown.progress(at: now) }

    // MARK: Ticking

    /// Persist, refresh, and tick only while something is running
    private func changed() {
        board.save(in: defaults)
        refresh()
        let running = board.items.contains { !$0.isPaused }
        if running, timerCancellable == nil {
            timerCancellable = Timer.publish(every: 0.25, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                }
        } else if !running {
            timerCancellable?.cancel()
            timerCancellable = nil
        }
    }

    private func tick() {
        let date = Date()
        let due = board.collectDue(now: date)
        if !due.isEmpty {
            for c in due { addGhost(Ghost(countdown: c, kind: .finished), for: Self.finishFadeSeconds) }
            show(due, missed: CountdownBoard.wasMissed(due, now: date) ? .asleep : nil, at: date)
            changed()
            return
        }
        let seconds = board.items.map { $0.remaining(at: date) }
        if seconds != shownSeconds {
            shownSeconds = seconds
            now = date
            updateDockBadge()
        }
    }

    private func refresh() {
        now = Date()
        shownSeconds = board.items.map { $0.remaining(at: now) }
        updateDockBadge()
    }

    private func finishDue(missed: AlertText.Missed) {
        let date = Date()
        let due = board.collectDue(now: date)
        guard !due.isEmpty else { return }
        show(due, missed: CountdownBoard.wasMissed(due, now: date) ? missed : nil, at: date)
    }

    // MARK: Alerts

    private func show(_ due: [Countdown], missed: AlertText.Missed?, at date: Date) {
        completionCount += 1
        alerts.removeAll { !$0.panel.isShowing }

        // Finished a moment after another alert: fold into it so one doesn't hide the other
        if missed == nil, let i = alerts.lastIndex(where: { $0.missed == nil && date.timeIntervalSince($0.shownAt) <= Self.mergeWindow }) {
            alerts[i].finished += due
            present(alerts[i])
            NotificationManager.shared.sendTimerComplete(note: due.map(\.label).joined(separator: L("、", ", ")))
            return
        }

        let alert = ShownAlert(panel: AlertPanel(), finished: due, missed: missed, shownAt: date)
        alerts.append(alert)
        present(alert)
        let note = due.count == 1 ? due[0].note : due.map(\.label).joined(separator: L("、", ", "))
        NotificationManager.shared.sendTimerComplete(note: note)
    }

    private func present(_ alert: ShownAlert) {
        let finished = alert.finished
        let snoozeLabel = finished.count == 1 ? L("再来 5 分钟", "5 more min") : L("都再来 5 分钟", "5 more min for all")
        let snooze = AlertAction(label: snoozeLabel) { [weak self] in
            guard let self else { return }
            let refused = finished.filter {
                self.start(totalSeconds: Self.snoozeSeconds, note: $0.note, allowDuplicate: true) == .full
            }
            if !refused.isEmpty { self.showSnoozeRefused(refused) }
        }
        alert.panel.show(.timers(finished, missed: alert.missed), snoozeActions: [snooze])
    }

    /// Five are already running, so "5 more min" had no room: say which ones didn't restart
    private func showSnoozeRefused(_ refused: [Countdown]) {
        let panel = AlertPanel()
        alerts.append(ShownAlert(panel: panel, finished: [], missed: .asleep, shownAt: Date()))
        panel.show(AlertText(
            eyebrow: L("已经有 \(CountdownBoard.maxCount) 个倒计时在跑，没能再来 5 分钟",
                       "\(CountdownBoard.maxCount) countdowns already running, couldn't add 5 more min"),
            title: refused.map(\.label).joined(separator: L("、", ", ")),
            snooze: nil
        ))
    }

    private func updateDockBadge() {
        NSApp?.dockTile.badgeLabel = nearest.map { Countdown.clock($0.remaining(at: now)) }
    }
}
