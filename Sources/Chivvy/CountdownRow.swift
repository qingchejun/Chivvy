import SwiftUI

/// Every countdown as a row, soonest first. Shared by the menu bar popover and the main window.
/// - Rows hold still while the pointer is over the list, so a click never lands on a row that just moved
/// - A cancelled row turns into "已取消 · 撤销" for a few seconds; a finished one flashes green and fades
struct CountdownList: View {
    @ObservedObject var timer: TimerManager
    var timeSize: CGFloat = 20

    @State private var order: [UUID] = []
    @State private var hovering = false

    private enum Entry: Identifiable {
        case live(Countdown)
        case ghost(TimerManager.Ghost)
        var id: UUID {
            switch self {
            case .live(let c): return c.id
            case .ghost(let g): return g.id
            }
        }
    }

    private var computedOrder: [UUID] {
        CountdownBoard.displayOrder(previous: order, live: timer.countdowns.map(\.id),
                                    ghosts: timer.ghosts.map(\.id), frozen: hovering)
    }

    private var entries: [Entry] {
        let live = Dictionary(uniqueKeysWithValues: timer.countdowns.map { ($0.id, $0) })
        let ghosts = Dictionary(timer.ghosts.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return computedOrder.compactMap { id in
            if let c = live[id] { return .live(c) }
            if let g = ghosts[id] { return .ghost(g) }
            return nil
        }
    }

    /// Only worth pointing out when there is more than one
    private var nextID: UUID? {
        guard timer.countdowns.count > 1, let nearest = timer.nearest, !nearest.isPaused else { return nil }
        return nearest.id
    }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(entries) { entry in
                Group {
                    switch entry {
                    case .live(let c):
                        CountdownRow(timer: timer, countdown: c, timeSize: timeSize, isNext: c.id == nextID)
                    case .ghost(let g):
                        GhostRow(timer: timer, ghost: g)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: computedOrder)
        .onHover { inside in
            hovering = inside
            if !inside { order = computedOrder }
        }
        .onAppear { order = computedOrder }
        .onChange(of: computedOrder) { order = $0 }
    }
}

/// One live countdown: name, when it ends, time left, a thin progress bar, pause/resume and cancel
struct CountdownRow: View {
    @ObservedObject var timer: TimerManager
    let countdown: Countdown
    var timeSize: CGFloat = 20
    var isNext = false

    private var lastMinute: Bool { !countdown.isPaused && timer.remaining(countdown) <= 60 }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: Theme.Space.s) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(countdown.label)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if isNext {
                            Text(L("下一个", "Next"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.brandText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.brandSoft, in: Capsule())
                                .fixedSize()
                        }
                    }
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .help(countdown.label)
                Spacer(minLength: Theme.Space.xs)
                Text(timer.formatted(countdown))
                    .font(.system(size: timeSize, weight: .light).monospacedDigit())
                    .foregroundStyle(lastMinute ? Theme.brandText : Color.primary)
                    .opacity(countdown.isPaused ? 0.5 : 1)
                RowIconButton(symbol: countdown.isPaused ? "play.fill" : "pause.fill",
                              help: (countdown.isPaused ? L("继续", "Resume") : L("暂停", "Pause")) + " " + countdown.label) {
                    countdown.isPaused ? timer.resume(countdown.id) : timer.pause(countdown.id)
                }
                RowIconButton(symbol: "xmark", help: L("取消", "Cancel") + " " + countdown.label, tint: Theme.danger) {
                    withAnimation(.easeInOut(duration: 0.2)) { timer.cancel(countdown.id) }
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
    }

    /// "14:32 结束" while running, "已暂停" when paused
    private var subtitle: String {
        guard let end = countdown.endDate else { return L("已暂停", "Paused") }
        return L("\(clockLabel(end)) 结束", "Ends \(clockLabel(end))")
    }
}

/// A row that has left the board: cancelled (with Undo) or just finished (green, fading out)
private struct GhostRow: View {
    @ObservedObject var timer: TimerManager
    let ghost: TimerManager.Ghost

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            switch ghost.kind {
            case .cancelled:
                Text(L("已取消", "Cancelled"))
                    .foregroundStyle(.secondary)
                Text(ghost.countdown.label)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .strikethrough()
                Spacer(minLength: Theme.Space.xs)
                Button(L("撤销", "Undo")) {
                    withAnimation(.easeInOut(duration: 0.2)) { timer.undoCancel(ghost.id) }
                }
                .buttonStyle(.chivvy(.secondary, size: .small))
            case .finished:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                Text(ghost.countdown.label)
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.xs)
                Text(L("到点了", "Done"))
                    .foregroundStyle(Theme.success)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: 52) // same as a live row, so rows below don't jump
        .background(ghost.kind == .finished ? Theme.success.opacity(0.14) : Theme.fill,
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct RowIconButton: View {
    let symbol: String
    let help: String
    var tint: Color = .secondary
    let action: () -> Void

    var body: some View {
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
        .accessibilityLabel(help)
    }
}

func clockLabel(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
}

/// Shown where a start button is disabled because five are already running
struct CountdownLimitHint: View {
    var body: some View {
        Text(L("最多同时 \(CountdownBoard.maxCount) 个倒计时，先取消一个再开", "Up to \(CountdownBoard.maxCount) countdowns at once. Cancel one to start another."))
            .font(Theme.Font.caption)
            .foregroundStyle(.secondary)
    }
}
