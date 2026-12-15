import SwiftUI

/// One countdown in a list: name, when it ends, time left, a thin progress bar, pause/resume and cancel.
struct CountdownRow: View {
    @ObservedObject var timer: TimerManager
    let countdown: Countdown
    var timeSize: CGFloat = 20
    /// Called when the row itself is clicked (the main window uses it to show this one on the ring)
    var onSelect: (() -> Void)?

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: Theme.Space.s) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(countdown.label)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: Theme.Space.xs)
                Text(timer.formatted(countdown))
                    .font(.system(size: timeSize, weight: .light).monospacedDigit())
                    .opacity(countdown.isPaused ? 0.5 : 1)
                iconButton(countdown.isPaused ? "play.fill" : "pause.fill",
                           help: countdown.isPaused ? L("继续", "Resume") : L("暂停", "Pause")) {
                    countdown.isPaused ? timer.resume(countdown.id) : timer.pause(countdown.id)
                }
                iconButton("xmark", help: L("取消", "Cancel"), tint: Theme.danger) {
                    timer.cancel(countdown.id)
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fillStrong)
                    Capsule().fill(countdown.isPaused ? Theme.brand.opacity(0.4) : Theme.brand)
                        .frame(width: proxy.size.width * timer.progress(countdown))
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { onSelect?() }
    }

    /// "14:32 结束" while running, "已暂停" when paused
    private var subtitle: String {
        guard let end = countdown.endDate else { return L("已暂停", "Paused") }
        let c = Calendar.current.dateComponents([.hour, .minute], from: end)
        let at = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return L("\(at) 结束", "Ends \(at)")
    }

    private func iconButton(_ symbol: String, help: String, tint: Color = .secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Theme.fillStrong, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("\(help) \(countdown.label)")
    }
}

/// Shown where a start button is disabled because five are already running
struct CountdownLimitHint: View {
    var body: some View {
        Text(L("最多同时 \(CountdownBoard.maxCount) 个倒计时，先取消一个再开", "Up to \(CountdownBoard.maxCount) countdowns at once. Cancel one to start another."))
            .font(Theme.Font.caption)
            .foregroundStyle(.secondary)
    }
}
