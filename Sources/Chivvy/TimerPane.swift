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
    @AppStorage(MainWindowRouter.alwaysOnTopKey) private var alwaysOnTop = false

    @State private var showPresetEditor = false
    @State private var keyMonitor: Any?

    /// Two or more rows on screen (counting ones fading out or waiting for Undo): all become list rows.
    /// One: the big ring.
    private var listMode: Bool { Self.listMode(timer) }
    private static func listMode(_ timer: TimerManager) -> Bool {
        timer.countdowns.count + timer.ghosts.count >= 2
    }
    /// The countdown on the ring in single mode
    private var current: Countdown? { listMode ? nil : timer.countdowns.first }
    /// In ring mode, a just-cancelled countdown offers Undo under the buttons
    private var undoable: TimerManager.Ghost? {
        listMode ? nil : timer.ghosts.last { $0.kind == .cancelled }
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: MainSection.timer.title) {
                pinButton
            }

            Group {
                if listMode {
                    listLayout
                        .transition(.opacity)
                } else {
                    ringLayout
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: listMode)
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

    // MARK: Layouts

    private var ringLayout: some View {
        VStack(spacing: 18) {
            CircularProgressView(
                progress: current.map(timer.progress) ?? 1,
                timeString: current.map(timer.formatted) ?? input.timeString,
                caption: ringCaption,
                timerState: ringState,
                completionCount: timer.completionCount
            )
            presetRow
            inputRow
            ringButtons
            footerLine
        }
    }

    /// Rows on top (scrolling only when the window is too short), the "start another" form pinned below
    private var listLayout: some View {
        VStack(spacing: 12) {
            ScrollView {
                CountdownList(timer: timer)
                    .padding(.top, Theme.Space.xs)
            }
            .frame(maxHeight: .infinity, alignment: .top)

            presetRow
            inputRow
            startButton
            footerLine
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
        if current.isPaused { return current.note.isEmpty ? L("已暂停", "Paused") : L("已暂停 · ", "Paused · ") + current.note }
        guard let end = current.endDate else { return current.label }
        return current.note.isEmpty ? L("\(clockLabel(end)) 结束", "Ends \(clockLabel(end))") : "\(current.note) · \(clockLabel(end))"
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

    private var ringButtons: some View {
        HStack(spacing: 10) {
            if let current {
                Button(L("取消", "Cancel")) { timer.cancel(current.id) }
                    .buttonStyle(.chivvy(.danger, size: .large))
                if current.isPaused {
                    Button {
                        timer.resume(current.id)
                    } label: {
                        Label(L("继续", "Resume"), systemImage: "play.fill")
                    }
                    .buttonStyle(.chivvy(.secondary, size: .large))
                } else {
                    Button {
                        timer.pause(current.id)
                    } label: {
                        Label(L("暂停", "Pause"), systemImage: "pause.fill")
                    }
                    .buttonStyle(.chivvy(.secondary, size: .large))
                }
            } else if timer.hasLastTimer {
                Button {
                    timer.repeatLast()
                } label: {
                    Label(L("重复上次", "Repeat Last"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.chivvy(.secondary, size: .large))
                .disabled(timer.isFull)
                .help(durationLabel(timer.lastMinutes * 60 + timer.lastSeconds)
                      + (timer.lastNote.isEmpty ? "" : " · \(timer.lastNote)"))
            }
            startButton
        }
    }

    private var startButton: some View {
        Button(action: startIfValid) {
            Text(timer.isEmpty ? L("开始", "Start") : L("再开一个", "Start Another"))
                .frame(minWidth: 100)
        }
        .buttonStyle(.chivvy(.primary, size: .large))
        .disabled(!input.isValid || timer.isFull)
    }

    /// Undo for a cancel in ring mode, else the limit notice or keyboard hints
    @ViewBuilder
    private var footerLine: some View {
        if let undoable {
            HStack(spacing: Theme.Space.s) {
                Text(L("已取消「\(undoable.countdown.label)」", "Cancelled \"\(undoable.countdown.label)\""))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button(L("撤销", "Undo")) { timer.undoCancel(undoable.id) }
                    .buttonStyle(.chivvy(.text, size: .small))
            }
            .font(Theme.Font.caption)
            .frame(height: 16)
        } else {
            Text(shortcutHint)
                .font(Theme.Font.caption)
                .foregroundStyle(timer.isFull ? .secondary : .tertiary)
                .frame(height: 16)
        }
    }

    private var shortcutHint: String {
        if timer.isFull { return L("最多同时 \(CountdownBoard.maxCount) 个倒计时，先取消一个再开", "Up to \(CountdownBoard.maxCount) countdowns at once. Cancel one to start another.") }
        var parts: [String] = []
        if input.isValid { parts.append(L("回车 开始", "Return to start")) }
        if listMode {
            parts.append(L("用每一行的按钮暂停或取消", "Use each row's buttons to pause or cancel"))
        } else if let current {
            parts.append(current.isPaused ? L("空格 继续", "Space to resume") : L("空格 暂停", "Space to pause"))
            parts.append(L("Esc 取消", "Esc to cancel"))
        }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func startIfValid() {
        guard input.isValid, !timer.isFull else { return }
        let total = input.totalSeconds
        timer.start(minutes: total / 60, seconds: total % 60, note: input.note)
        input.clear()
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

    /// Return starts a new one. Space / Esc drive the countdown only when the big ring shows it:
    /// with several on screen there's no telling which one they would hit.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        let timer = self.timer
        let input = self.input
        let start = startIfValid
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = event.window,
                  MainWindowRouter.shared.isMainWindow(window),
                  window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            let editingText = window.firstResponder is NSTextView
            let single = Self.listMode(timer) ? nil : timer.countdowns.first
            switch event.keyCode {
            case 49 where !editingText: // Space
                guard let single else { return event }
                single.isPaused ? timer.resume(single.id) : timer.pause(single.id)
                return nil
            case 53: // Escape
                guard let single else { return event }
                timer.cancel(single.id)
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
