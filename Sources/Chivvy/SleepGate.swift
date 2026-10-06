import AppKit
import Combine
import SwiftUI

/// The nightly sleep gate: an advance popup at bedtime − 5 min, then a countdown
/// card at bedtime that puts the Mac to sleep. Acts at most once per night —
/// "tonight" is keyed by the bedtime Date, so an escaped or slept night never
/// re-runs, and the next evening starts clean.
///
/// Edits to the settings only look forward: turning the gate on (or moving the
/// bedtime) after tonight's bedtime already passed marks that night as handled
/// instead of sleeping the Mac on the spot.
@MainActor
final class SleepGateController: ObservableObject {
    static let shared = SleepGateController()

    @Published var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            persistSettings()
            settingsChanged()
        }
    }
    @Published var bedtimeHour: Int {
        didSet {
            guard oldValue != bedtimeHour else { return }
            persistSettings()
            settingsChanged()
        }
    }
    @Published var bedtimeMinute: Int {
        didSet {
            guard oldValue != bedtimeMinute else { return }
            persistSettings()
            settingsChanged()
        }
    }

    /// The night (bedtime Date) whose advance popup already showed
    private(set) var advanceShownNight: Date? {
        didSet { UserDefaults.standard.set(advanceShownNight, forKey: Self.advanceNightKey) }
    }
    /// The night whose gate already resolved — slept, escaped, or expired
    private(set) var resolvedNight: Date? {
        didSet { UserDefaults.standard.set(resolvedNight, forKey: Self.resolvedNightKey) }
    }

    private static let enabledKey = "sleepGateEnabled"
    private static let hourKey = "sleepGateBedtimeHour"
    private static let minuteKey = "sleepGateBedtimeMinute"
    private static let advanceNightKey = "sleepGateAdvanceNight"
    private static let resolvedNightKey = "sleepGateResolvedNight"
    /// Override for testing: `defaults write com.qingche.Tick sleepGateDryRun -bool true`
    /// runs the whole sequence except the actual `pmset sleepnow`.
    private static let dryRunKey = "sleepGateDryRun"

    static let countdownSeconds = 10

    private let advancePanel = AlertPanel()
    private var countdownPanel: SleepCountdownPanel?
    /// Backstop in case the card's own ticking stalls: fires the sleep regardless
    private var countdownBackstop: Timer?
    private var fireTimer: Timer?

    private init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        bedtimeHour = defaults.object(forKey: Self.hourKey) as? Int ?? 23
        bedtimeMinute = defaults.object(forKey: Self.minuteKey) as? Int ?? 30
        advanceShownNight = defaults.object(forKey: Self.advanceNightKey) as? Date
        resolvedNight = defaults.object(forKey: Self.resolvedNightKey) as? Date
    }

    func start() {
        // Timers don't count time asleep and the wall clock can jump; re-evaluate on these events
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    NSTimeZone.resetSystemTimeZone()
                    self?.check()
                }
            }
        }
        check()
    }

    // MARK: - Evaluation

    private func check() {
        guard isEnabled else { return }
        switch SleepGateSchedule.action(at: Date(), hour: bedtimeHour, minute: bedtimeMinute,
                                        advanceShownNight: advanceShownNight, resolvedNight: resolvedNight) {
        case .advance(let night):
            advanceShownNight = night
            showAdvancePopup()
        case .gate(let night):
            showCountdownCard(for: night)
        case .none:
            break
        }
        reschedule()
    }

    private func reschedule() {
        fireTimer?.invalidate()
        fireTimer = nil
        guard isEnabled,
              let wake = SleepGateSchedule.nextActionTime(after: Date(), hour: bedtimeHour, minute: bedtimeMinute)
        else { return }

        let timer = Timer(fire: wake, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        fireTimer = timer
    }

    /// One write for the pair, so a "23:30 → 00:15" edit never settles on a mixed state
    func setBedtime(hour: Int, minute: Int) {
        guard bedtimeHour != hour || bedtimeMinute != minute else { return }
        bedtimeHour = hour
        bedtimeMinute = minute
    }

    /// A picker-friendly view of the bedtime: pickers edit a Date, the gate stores hour + minute
    var bedtimeDate: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: self.bedtimeHour, minute: self.bedtimeMinute,
                                       second: 0, of: Date()) ?? Date()
            },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                if let hour = parts.hour, let minute = parts.minute {
                    self.setBedtime(hour: hour, minute: minute)
                }
            }
        )
    }

    /// The toggle was flipped or the bedtime moved
    private func settingsChanged() {
        // Panels showing the old bedtime go stale the moment it moves; stand them down
        advancePanel.close()
        if let panel = countdownPanel {
            countdownPanel = nil
            countdownBackstop?.invalidate()
            countdownBackstop = nil
            panel.close()
        }
        guard isEnabled else { return }

        // Edits only look forward: a bedtime that already passed tonight counts as handled
        if let anchor = SleepGateSchedule.nightKeyToResolve(onSettingsChange: Date(), hour: bedtimeHour, minute: bedtimeMinute) {
            resolvedNight = anchor
        }
        check()
    }

    private func persistSettings() {
        let defaults = UserDefaults.standard
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(bedtimeHour, forKey: Self.hourKey)
        defaults.set(bedtimeMinute, forKey: Self.minuteKey)
    }

    // MARK: - Popups

    private var bedtimeLabel: String {
        String(format: "%02d:%02d", bedtimeHour, bedtimeMinute)
    }

    private func showAdvancePopup() {
        advancePanel.show(AlertText(
            eyebrow: L("睡眠守门", "Sleep gate"),
            title: L("电脑将在 \(bedtimeLabel) 休眠", "This Mac sleeps at \(bedtimeLabel)"),
            snooze: nil
        ))
    }

    private func showCountdownCard(for night: Date) {
        guard countdownPanel == nil else { return }
        // The card supersedes the advance popup; don't center them on top of each other
        advancePanel.close()
        let panel = SleepCountdownPanel()
        panel.onEscape = { [weak self] in self?.resolve(night) }
        panel.onFinish = { [weak self] in self?.sleepNow(night) }
        countdownPanel = panel
        panel.show(bedtimeLabel: bedtimeLabel, seconds: Self.countdownSeconds)

        let backstop = Timer(fire: Date().addingTimeInterval(TimeInterval(Self.countdownSeconds) + 1),
                             interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.sleepNow(night) }
        }
        backstop.tolerance = 0.5
        RunLoop.main.add(backstop, forMode: .common)
        countdownBackstop = backstop
    }

    /// "Not sleeping tonight" was clicked: the night is done, nothing else fires
    private func resolve(_ night: Date) {
        resolvedNight = night
        countdownBackstop?.invalidate()
        countdownBackstop = nil
        countdownPanel?.close()
        countdownPanel = nil
    }

    private func sleepNow(_ night: Date) {
        // Already escaped (or already slept) — the backstop and the card can both report
        guard resolvedNight != night else { return }
        // The Mac slept through its own countdown and came back after the night's window:
        // it did sleep at bedtime after all; count the night as handled, don't sleep again
        if SleepGateSchedule.countdownExpired(at: Date(), night: night) {
            resolve(night)
            return
        }

        resolvedNight = night
        countdownBackstop?.invalidate()
        countdownBackstop = nil
        countdownPanel?.close()
        countdownPanel = nil
        reschedule()

        if UserDefaults.standard.bool(forKey: Self.dryRunKey) {
            print("[SleepGate] dry run — would run pmset sleepnow")
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["sleepnow"]
        task.terminationHandler = { process in
            guard process.terminationStatus != 0 else { return }
            print("Sleep gate: pmset exited \(process.terminationStatus)")
            // The night is marked done (no retry loops); say so, or the failure is invisible
            NotificationManager.shared.sendSleepGateFailure()
        }
        do {
            try task.run()
        } catch {
            print("Sleep gate: pmset failed to run: \(error)")
            NotificationManager.shared.sendSleepGateFailure()
        }
    }
}

// MARK: - Countdown card

/// A pinned card counting down to the actual sleep, with the one escape: 今晚不休眠
@MainActor
final class SleepCountdownPanel {
    private var panel: NSPanel?

    /// "今晚不休眠" was clicked
    var onEscape: (() -> Void)?
    /// The countdown ran out — sleep now
    var onFinish: (() -> Void)?

    func show(bedtimeLabel: String, seconds: Int) {
        close()

        let endDate = Date().addingTimeInterval(TimeInterval(seconds))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 0),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        // Show on whichever Space is active, including over full-screen apps
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let hostingView = NSHostingView(rootView: LanguageRoot {
            SleepCountdownView(
                bedtimeLabel: bedtimeLabel,
                endDate: endDate,
                onEscape: { [weak self] in self?.escapeTapped() },
                onFinish: { [weak self] in self?.finishReached() }
            )
        })
        hostingView.frame = NSRect(x: 0, y: 0, width: 320, height: 1)
        hostingView.setFrameSize(hostingView.fittingSize)
        panel.setContentSize(hostingView.fittingSize)
        panel.contentView = hostingView

        panel.center()
        panel.makeKeyAndOrderFront(nil)

        self.panel = panel
        NotificationManager.shared.startAlertSound(for: self)
    }

    func close() {
        guard let panel else { return }
        panel.close()
        self.panel = nil
        NotificationManager.shared.stopAlertSound(for: self)
    }

    private func escapeTapped() {
        let handler = onEscape
        close()
        handler?()
    }

    /// The controller closes the card when it sleeps the Mac (or resolves the night)
    private func finishReached() {
        onFinish?()
    }
}

// MARK: - Card content

/// Moon, headline, a big seconds counter, and the single escape button
struct SleepCountdownView: View {
    let bedtimeLabel: String
    let endDate: Date
    let onEscape: () -> Void
    let onFinish: () -> Void
    @State private var finishReported = false

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.brandText)
                .frame(width: 56, height: 56)
                .background(Theme.brandSoft, in: Circle())

            Text(L("睡眠守门 · \(bedtimeLabel)", "Sleep gate · \(bedtimeLabel)"))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.top, 14)

            Text(L("电脑即将休眠", "This Mac is going to sleep"))
                .font(Theme.Font.title)
                .multilineTextAlignment(.center)
                .padding(.top, Theme.Space.xs)

            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                let remaining = max(0, Int(ceil(endDate.timeIntervalSince(timeline.date))))
                Text("\(remaining)")
                    .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                    .frame(height: 84)
                    .padding(.top, Theme.Space.s)
                    .contentTransition(.numericText())
                    .onChange(of: remaining) { _ in
                        if remaining == 0 && !finishReported {
                            finishReported = true
                            onFinish()
                        }
                    }
            }

            Button(action: onEscape) {
                Text(L("今晚不休眠", "Not sleeping tonight"))
            }
            .buttonStyle(ChivvyButtonStyle(kind: .secondary, size: .large, fill: true))
            .keyboardShortcut(.cancelAction)
            .padding(.top, 10)

            Text(L("倒计时结束后电脑休眠", "The Mac sleeps when this reaches zero"))
                .font(Theme.Font.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, Theme.Space.m)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .frame(width: 320)
        .panelCard(radius: 20, glow: true)
    }
}
