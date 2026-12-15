import AppKit
import SwiftUI

// MARK: - Countdown Pane

/// What's typed into the countdown pane. A reference type so the key monitor sees current values.
@MainActor
private final class TimerInput: ObservableObject {
    @Published var minutes = ""
    @Published var seconds = ""
    @Published var note = ""
    @Published var selectedPreset: UUID?

    var totalSeconds: Int { (Int(minutes) ?? 0) * 60 + (Int(seconds) ?? 0) }
    var isValid: Bool { totalSeconds > 0 }

    var timeString: String {
        String(format: "%02d:%02d", Int(minutes) ?? 0, Int(seconds) ?? 0)
    }

    func clear() {
        minutes = ""
        seconds = ""
        note = ""
        selectedPreset = nil
    }
}

struct TimerPane: View {
    @ObservedObject private var timer = TimerManager.shared
    @ObservedObject private var presetStore = PresetStore.shared
    @StateObject private var input = TimerInput()
    @StateObject private var focus = RingFocus()
    @AppStorage(MainWindowRouter.alwaysOnTopKey) private var alwaysOnTop = false

    @State private var showPresetEditor = false
    @State private var keyMonitor: Any?

    /// The countdown on the big ring: the one last touched here, else the soonest
    private var current: Countdown? { timer.countdown(focus.id) ?? timer.nearest }
    private var others: [Countdown] { timer.countdowns.filter { $0.id != current?.id } }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: MainSection.timer.title) {
                pinButton
            }

            VStack(spacing: others.isEmpty ? 18 : 10) {
                CircularProgressView(
                    progress: current.map(timer.progress) ?? 1,
                    timeString: current.map(timer.formatted) ?? input.timeString,
                    caption: ringCaption,
                    timerState: ringState,
                    completionCount: timer.completionCount,
                    size: others.isEmpty ? 196 : 128
                )

                if !others.isEmpty {
                    othersList
                }

                presetRow

                inputRow

                controlButtons

                Text(shortcutHint)
                    .font(Theme.Font.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.bottom, 20)
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            installKeyMonitor()
            // AppKit focuses the note field on open; start unfocused so Space works and no input popup shows
            DispatchQueue.main.async { MainWindowRouter.shared.window?.makeFirstResponder(nil) }
        }
        .onDisappear(perform: removeKeyMonitor)
        .sheet(isPresented: $showPresetEditor) {
            PresetEditorView(store: presetStore)
        }
    }

    // MARK: Header

    private var pinButton: some View {
        Button {
            alwaysOnTop.toggle()
            MainWindowRouter.shared.applyPin()
        } label: {
            Image(systemName: alwaysOnTop ? "pin.fill" : "pin")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(alwaysOnTop ? Theme.brandText : Color.secondary)
                .frame(width: 28, height: 28)
                .background(alwaysOnTop ? Theme.brandSoft : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(alwaysOnTop ? L("取消置顶", "Unpin window") : L("窗口置顶", "Keep window on top"))
        .accessibilityLabel(L("窗口置顶", "Keep window on top"))
        .accessibilityValue(alwaysOnTop ? L("开", "On") : L("关", "Off"))
    }

    // MARK: Ring

    private var ringState: TimerState {
        guard let current else { return .idle }
        return current.isPaused ? .paused : .running
    }

    private var ringCaption: String {
        guard let current else {
            return input.isValid ? L("准备好了", "Ready") : L("选个预设，或输入时间", "Pick a preset or a time")
        }
        if current.isPaused { return L("已暂停 · ", "Paused · ") + current.label }
        guard let end = current.endDate else { return current.label }
        let c = Calendar.current.dateComponents([.hour, .minute], from: end)
        let at = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return current.note.isEmpty ? L("\(at) 结束", "Ends \(at)") : "\(current.note) · \(at)"
    }

    /// The other countdowns; click one to put it on the ring
    private var othersList: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(others) { countdown in
                    CountdownRow(timer: timer, countdown: countdown, timeSize: 17) {
                        focus.id = countdown.id
                    }
                    .help(L("点一下放到圆环上", "Click to show on the ring"))
                }
            }
        }
        .frame(height: others.count <= 2 ? CGFloat(others.count) * 58 - 6 : 132) // a third row peeks out so it reads as scrollable
    }

    // MARK: Presets

    private var presetRow: some View {
        HStack(spacing: 6) {
            SegmentedChips(
                items: presetStore.presets.map(\.id),
                selection: input.selectedPreset,
                label: { id in presetStore.presets.first { $0.id == id }?.displayLabel ?? "" },
                onSelect: { id in
                    guard let preset = presetStore.presets.first(where: { $0.id == id }) else { return }
                    input.selectedPreset = id
                    input.minutes = String(preset.minutes)
                    input.seconds = "0"
                }
            )
            Button {
                showPresetEditor = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("编辑预设", "Edit presets"))
            .accessibilityLabel(L("编辑预设", "Edit presets"))
        }
        .disabled(timer.isFull)
        .opacity(timer.isFull ? 0.4 : 1)
    }

    // MARK: Input

    private var inputRow: some View {
        HStack(spacing: Theme.Space.m) {
            TextField(L("备注（可选）", "Note (optional)"), text: $input.note)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
                .onSubmit(startIfValid)

            HStack(spacing: Theme.Space.xs) {
                numberField($input.minutes, max: 999)
                Text(":")
                    .foregroundStyle(.secondary)
                numberField($input.seconds, max: 59)
            }
        }
        .font(Theme.Font.body)
        .disabled(timer.isFull)
    }

    private func numberField(_ text: Binding<String>, max: Int) -> some View {
        TextField("00", text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .frame(width: 44)
            .onChange(of: text.wrappedValue) { newValue in
                text.wrappedValue = Self.filterNumericInput(newValue, max: max)
                input.selectedPreset = nil
            }
            .onSubmit(startIfValid)
    }

    // MARK: Controls

    private var controlButtons: some View {
        HStack(spacing: 10) {
            if let current {
                Button(L("取消", "Cancel")) { cancel(current) }
                    .buttonStyle(.chivvy(.danger, size: .large))
                if current.isPaused {
                    Button {
                        resume(current)
                    } label: {
                        Label(L("继续", "Resume"), systemImage: "play.fill")
                    }
                    .buttonStyle(.chivvy(.secondary, size: .large))
                } else {
                    Button {
                        pause(current)
                    } label: {
                        Label(L("暂停", "Pause"), systemImage: "pause.fill")
                    }
                    .buttonStyle(.chivvy(.secondary, size: .large))
                }
            } else if timer.hasLastTimer {
                Button {
                    if case .started(let id) = timer.repeatLast() { focus.id = id }
                } label: {
                    Label(L("重复上次", "Repeat Last"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.chivvy(.secondary, size: .large))
                .help(durationLabel(timer.lastMinutes * 60 + timer.lastSeconds)
                      + (timer.lastNote.isEmpty ? "" : " · \(timer.lastNote)"))
            }
            Button(action: startIfValid) {
                Text(current == nil ? L("开始", "Start") : L("再开一个", "Start Another"))
                    .frame(minWidth: 100)
            }
            .buttonStyle(.chivvy(.primary, size: .large))
            .disabled(!input.isValid || timer.isFull)
        }
    }

    private var shortcutHint: String {
        if timer.isFull { return L("最多同时 \(CountdownBoard.maxCount) 个倒计时，先取消一个再开", "Up to \(CountdownBoard.maxCount) countdowns at once. Cancel one to start another.") }
        var parts: [String] = []
        if input.isValid { parts.append(L("回车 开始", "Return to start")) }
        if let current {
            parts.append(current.isPaused ? L("空格 继续", "Space to resume") : L("空格 暂停", "Space to pause"))
            // Esc only when there is just one, so it can't cancel the wrong countdown
            if timer.countdowns.count == 1 { parts.append(L("Esc 取消", "Esc to cancel")) }
        }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func startIfValid() {
        guard input.isValid, !timer.isFull else { return }
        let total = input.totalSeconds
        if case .started(let id) = timer.start(minutes: total / 60, seconds: total % 60, note: input.note) {
            focus.id = id
        }
        input.clear()
    }

    private func pause(_ countdown: Countdown) {
        focus.id = countdown.id
        timer.pause(countdown.id)
    }

    private func resume(_ countdown: Countdown) {
        focus.id = countdown.id
        timer.resume(countdown.id)
    }

    private func cancel(_ countdown: Countdown) {
        timer.cancel(countdown.id)
        focus.id = nil
    }

    static func filterNumericInput(_ value: String, max: Int) -> String {
        // isNumber alone would accept full-width "５" from Chinese IMEs, which Int() rejects
        let filtered = value.filter { $0.isASCII && $0.isNumber }
        if let num = Int(filtered), num > max {
            return String(max)
        }
        return filtered
    }

    // MARK: Keyboard

    /// Space / Esc / Return drive the ring's countdown while this pane shows, unless a text field is being edited
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        let timer = self.timer
        let input = self.input
        let focus = self.focus
        let start = startIfValid
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = event.window,
                  MainWindowRouter.shared.isMainWindow(window),
                  window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            let editingText = window.firstResponder is NSTextView
            let current = timer.countdown(focus.id) ?? timer.nearest
            switch event.keyCode {
            case 49 where !editingText: // Space
                guard let current else { return event }
                // Keep the ring on this one, so a second Space resumes it instead of pausing the next
                focus.id = current.id
                current.isPaused ? timer.resume(current.id) : timer.pause(current.id)
                return nil
            case 53 where timer.countdowns.count == 1: // Escape: only when there is no doubt which one
                if let current { timer.cancel(current.id) }
                focus.id = nil
                return nil
            case 36 where !editingText && input.isValid && !timer.isFull: // Return
                start()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

/// Which countdown the main window's ring follows. A reference type so the key monitor sees the current value.
@MainActor
private final class RingFocus: ObservableObject {
    @Published var id: UUID?
}

// MARK: - Language Root

/// Rebuilds its content when the UI language changes, so every nested L(...) is re-read
struct LanguageRoot<Content: View>: View {
    @ObservedObject private var languages = LanguageStore.shared
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().id(languages.language)
    }
}

// MARK: - Preset Editor

struct PresetEditorView: View {
    @ObservedObject var store: PresetStore
    @Environment(\.dismiss) private var dismiss

    @State private var editingPresets: [TimerPreset] = []
    @State private var newLabel: String = ""
    @State private var newMinutes: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(L("编辑预设", "Edit presets"))
                .font(Theme.Font.headline)

            List {
                ForEach($editingPresets) { $preset in
                    HStack(spacing: Theme.Space.s) {
                        TextField(L("名称", "Name"), text: $preset.label)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)

                        TextField(L("分钟", "min"), text: Binding(
                            get: { String(preset.minutes) },
                            set: { preset.minutes = Int($0).map { min(max($0, 1), 999) } ?? preset.minutes }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .monospacedDigit()
                        .frame(width: 50)

                        Text(L("分钟", "min"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button {
                            editingPresets.removeAll { $0.id == preset.id }
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(Theme.danger)
                        }
                        .buttonStyle(.plain)
                        .help(L("删除", "Delete"))
                    }
                    .padding(.vertical, 2)
                }
                .onMove { from, to in
                    editingPresets.move(fromOffsets: from, toOffset: to)
                }
            }
            .frame(height: 170)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.separator.opacity(0.6)))

            if editingPresets.count < TimerPreset.maxCount {
                HStack(spacing: Theme.Space.s) {
                    TextField(L("名称", "Name"), text: $newLabel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)

                    TextField(L("分钟", "min"), text: $newMinutes)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 50)

                    Button(L("添加", "Add")) {
                        if let mins = Int(newMinutes), mins > 0, !newLabel.isEmpty {
                            editingPresets.append(TimerPreset(label: newLabel, minutes: min(mins, 999)))
                            newLabel = ""
                            newMinutes = ""
                        }
                    }
                    .buttonStyle(.chivvy(.secondary))
                    .disabled(newLabel.isEmpty || Int(newMinutes) ?? 0 <= 0)
                }
            }

            HStack(spacing: Theme.Space.s) {
                Button(L("恢复默认", "Restore Defaults")) {
                    editingPresets = TimerPreset.builtIn
                }
                .buttonStyle(.chivvy(.text))

                Spacer()

                Button(L("取消", "Cancel")) { dismiss() }
                    .buttonStyle(.chivvy(.secondary))
                    .keyboardShortcut(.cancelAction)

                Button(L("保存", "Save")) {
                    store.presets = editingPresets
                    dismiss()
                }
                .buttonStyle(.chivvy(.primary))
                .keyboardShortcut(.defaultAction)
                .disabled(editingPresets.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            // Show auto-generated labels ("25 分钟" / "25 min") in the current language
            editingPresets = store.presets.map { preset in
                var preset = preset
                preset.label = preset.displayLabel
                return preset
            }
        }
    }
}
