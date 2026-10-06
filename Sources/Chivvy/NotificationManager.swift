import AppKit
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    private var soundTimer: Timer?
    private var autoStopTimer: Timer?
    /// Alerts currently wanting the sound; it keeps looping until all are dismissed
    private var soundOwners = Set<ObjectIdentifier>()

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                print("Notification permission error: \(error)")
            }
        }
    }

    /// Loop alert sound until every owner stops it (auto-stop 45s after the latest start)
    func startAlertSound(for owner: AnyObject) {
        soundOwners.insert(ObjectIdentifier(owner))

        autoStopTimer?.invalidate()
        autoStopTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { [weak self] _ in
            self?.stopAllSounds()
        }

        // Already looping for another alert; don't start a second loop
        guard soundTimer == nil else { return }
        NSSound(named: .init("Glass"))?.play()
        soundTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            NSSound(named: .init("Glass"))?.play()
        }
    }

    func stopAlertSound(for owner: AnyObject) {
        soundOwners.remove(ObjectIdentifier(owner))
        if soundOwners.isEmpty {
            stopAllSounds()
        }
    }

    func sendTimerComplete(note: String = "") {
        // System notification as backup
        let content = UNMutableNotificationContent()
        content.title = L("时间到！", "Time's up!")
        content.body = note.isEmpty ? L("倒计时已结束。", "Your countdown has finished.") : note
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("Notification error: \(error)")
            }
        }
    }

    /// The gate ran but couldn't sleep the Mac; surfaced so the failure isn't silent
    func sendSleepGateFailure() {
        let content = UNMutableNotificationContent()
        content.title = L("睡眠守门：没能让电脑休眠", "Sleep gate: couldn't put this Mac to sleep")
        content.body = L("休眠命令执行失败，今晚不再重试。", "The sleep command failed; it won't retry tonight.")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "sleepGateFailed",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("Sleep gate failure notification error: \(error)")
            }
        }
    }

    private func stopAllSounds() {
        soundOwners.removeAll()
        soundTimer?.invalidate()
        soundTimer = nil
        autoStopTimer?.invalidate()
        autoStopTimer = nil
        NSSound(named: .init("Glass"))?.stop()
    }

    // Show notification even when app is in foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // While Chivvy runs, daily reminders are shown by the in-app alert panel instead
        if notification.request.identifier.hasPrefix(ReminderScheduler.notificationPrefix) {
            completionHandler([])
            return
        }
        completionHandler([.banner, .sound])
    }
}
