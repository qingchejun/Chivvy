import Foundation

/// One countdown. Running ones keep an end date; paused ones keep the seconds that were left.
struct Countdown: Codable, Identifiable, Equatable {
    let id: UUID
    var note: String
    var totalSeconds: Int
    /// Set while running
    var endDate: Date?
    /// Set while paused
    var pausedRemaining: Int?

    init(id: UUID = UUID(), note: String, totalSeconds: Int, endDate: Date) {
        self.id = id
        self.note = note
        self.totalSeconds = totalSeconds
        self.endDate = endDate
    }

    var isPaused: Bool { endDate == nil }

    func remaining(at now: Date) -> Int {
        if let endDate { return max(Int(ceil(endDate.timeIntervalSince(now))), 0) }
        return pausedRemaining ?? 0
    }

    func progress(at now: Date) -> Double {
        guard totalSeconds > 0 else { return 0 }
        return Double(remaining(at: now)) / Double(totalSeconds)
    }

    /// What to call it in lists and alerts: the note, or "10 分钟倒计时" when there is none
    var label: String {
        note.isEmpty ? L("\(durationLabel(totalSeconds))倒计时", "\(durationLabel(totalSeconds)) countdown") : note
    }

    static func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// All countdowns at once, with the rules for adding, pausing and finishing them.
/// Pure value type: every call takes `now`, so tests can drive time.
struct CountdownBoard: Codable, Equatable {
    static let maxCount = 5
    /// The same duration and note started again this soon is treated as a double press
    static let duplicateWindow: TimeInterval = 2
    /// Finishing this much later than planned means the Mac was asleep (or the app closed)
    static let lateThreshold: TimeInterval = 10

    enum AddResult: Equatable {
        case added(Countdown)
        case duplicate
        case full
    }

    private(set) var items: [Countdown] = []
    private var lastAdd: LastAdd?

    private struct LastAdd: Codable, Equatable {
        let seconds: Int
        let note: String
        let at: Date
    }

    init(items: [Countdown] = []) {
        self.items = items
    }

    var isFull: Bool { items.count >= Self.maxCount }

    mutating func add(seconds: Int, note: String, now: Date, allowDuplicate: Bool = false) -> AddResult {
        guard seconds > 0 else { return .duplicate }
        if !allowDuplicate, let lastAdd, lastAdd.seconds == seconds, lastAdd.note == note,
           now.timeIntervalSince(lastAdd.at) < Self.duplicateWindow,
           items.contains(where: { $0.note == note && $0.totalSeconds == seconds }) {
            return .duplicate
        }
        guard !isFull else { return .full }
        let countdown = Countdown(note: note, totalSeconds: seconds, endDate: now.addingTimeInterval(Double(seconds)))
        items.append(countdown)
        lastAdd = LastAdd(seconds: seconds, note: note, at: now)
        return .added(countdown)
    }

    mutating func pause(_ id: UUID, now: Date) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].isPaused,
              items[i].remaining(at: now) > 0 else { return } // already due: let the next tick finish it
        items[i].pausedRemaining = items[i].remaining(at: now)
        items[i].endDate = nil
    }

    mutating func resume(_ id: UUID, now: Date) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isPaused else { return }
        items[i].endDate = now.addingTimeInterval(Double(items[i].pausedRemaining ?? 0))
        items[i].pausedRemaining = nil
    }

    mutating func cancel(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Puts a just-cancelled countdown back exactly as it was (its end time kept running meanwhile)
    @discardableResult
    mutating func restore(_ countdown: Countdown) -> Bool {
        guard !isFull, !items.contains(where: { $0.id == countdown.id }) else { return false }
        items.append(countdown)
        return true
    }

    /// Row order for a list. `live` is already sorted by finish time; `ghosts` are rows still on screen
    /// after leaving the board (cancelled with undo pending, or just finished).
    /// While `frozen` (the pointer is over the list) rows keep their places so nothing moves under a click;
    /// new rows go to the end. Otherwise live rows take their sorted order and ghosts stay where they were.
    static func displayOrder(previous: [UUID], live: [UUID], ghosts: [UUID], frozen: Bool) -> [UUID] {
        let present = Set(live).union(ghosts)
        if frozen {
            let kept = previous.filter { present.contains($0) }
            let keptSet = Set(kept)
            return kept + (live + ghosts).filter { !keptSet.contains($0) }
        }
        var order = live
        for ghost in ghosts {
            let index = previous.firstIndex(of: ghost) ?? order.count
            order.insert(ghost, at: min(index, order.count))
        }
        return order
    }

    /// Running ones first, soonest to finish on top; paused ones after, in the order they were started
    var sorted: [Countdown] {
        let running = items.filter { !$0.isPaused }.sorted { $0.endDate! < $1.endDate! }
        return running + items.filter(\.isPaused)
    }

    /// The one the menu bar and Dock show: the soonest running one, or the first paused one if all are paused
    var nearest: Countdown? { sorted.first }

    /// Removes the running countdowns whose time is up, soonest first
    mutating func collectDue(now: Date) -> [Countdown] {
        let due = items.filter { c in c.endDate.map { $0 <= now } ?? false }
            .sorted { $0.endDate! < $1.endDate! }
        let ids = Set(due.map(\.id))
        items.removeAll { ids.contains($0.id) }
        return due
    }

    /// True if any of these finished well before `now`, i.e. nobody was around to see it on time
    static func wasMissed(_ due: [Countdown], now: Date) -> Bool {
        due.contains { c in c.endDate.map { now.timeIntervalSince($0) > lateThreshold } ?? false }
    }

    // MARK: Persistence

    static let defaultsKey = "countdowns.v1"

    func save(in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    static func load(from defaults: UserDefaults) -> CountdownBoard {
        guard let data = defaults.data(forKey: defaultsKey),
              let items = try? JSONDecoder().decode([Countdown].self, from: data) else { return CountdownBoard() }
        return CountdownBoard(items: Array(items.prefix(maxCount)))
    }
}
