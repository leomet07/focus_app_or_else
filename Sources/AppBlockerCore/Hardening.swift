import Foundation

// Friction against bypassing the blocker yourself (milestone 7). Pure logic; the app decides when to apply it.

// MARK: - Weakening settings

public enum ConfigChange {
    /// Ways `new` blocks less than `old`, in plain words. Empty means the change is neutral or stricter,
    /// so it can be applied without a solve.
    public static func weakenings(from old: AppConfig, to new: AppConfig) -> [String] {
        var reasons: [String] = []

        if old.blockingEnabled && !new.blockingEnabled { reasons.append("turns blocking off") }
        if old.keepAlive && !new.keepAlive { reasons.append("turns off relaunch after force-quit") }

        // Block coverage: every minute of the week that blocked an app before must still block it.
        if old.blockingEnabled && new.blockingEnabled {
            let newEnabled = Set(new.blockedApps.filter(\.enabled).map(\.bundleID))
            for app in old.blockedApps where app.enabled {
                if !newEnabled.contains(app.bundleID) {
                    reasons.append("stops blocking \(app.name)")
                } else if !coverage(of: app.bundleID, in: new.schedules)
                    .isSuperset(of: coverage(of: app.bundleID, in: old.schedules)) {
                    reasons.append("shortens block times for \(app.name)")
                }
            }
        }

        let a = old.unlock, b = new.unlock
        if b.unlockMinutes > a.unlockMinutes { reasons.append("makes unlocks longer") }
        if b.problemsRequired < a.problemsRequired { reasons.append("needs fewer problems") }
        if b.cooldownAfterWrongSeconds < a.cooldownAfterWrongSeconds { reasons.append("shortens the wait after a wrong answer") }
        if b.difficulty.rank < a.difficulty.rank { reasons.append("lowers the difficulty") }
        if a.scope == .blockedApp && b.scope == .allApps { reasons.append("unlocks every app at once") }
        if let capA = a.maxUnlocksPerDay, (b.maxUnlocksPerDay ?? .max) > capA { reasons.append("allows more unlocks per day") }
        if !b.disabledGeneratorIDs.isSubset(of: a.disabledGeneratorIDs) { reasons.append("turns off problem types") }
        if b.subjectID != a.subjectID { reasons.append("changes the subject") }

        return reasons
    }

    static let minutesPerWeek = 7 * 24 * 60

    /// Minutes of the week (0 = Sunday 00:00) during which the enabled `schedules` block `bundleID`.
    static func coverage(of bundleID: String, in schedules: [BlockWindow]) -> IndexSet {
        var set = IndexSet()
        for window in schedules where window.enabled && window.applies(to: bundleID) {
            let start = window.start.minutesSinceMidnight
            var length = window.end.minutesSinceMidnight - start
            if length <= 0 { length += 24 * 60 }
            for day in window.weekdays where (1...7).contains(day) {
                let from = (day - 1) * 24 * 60 + start
                let to = from + length
                if to <= minutesPerWeek {
                    set.insert(integersIn: from..<to)
                } else { // Saturday night into Sunday morning wraps to the start of the week
                    set.insert(integersIn: from..<minutesPerWeek)
                    set.insert(integersIn: 0..<(to - minutesPerWeek))
                }
            }
        }
        return set
    }
}

extension BlockStatus {
    /// When the block ends, whether or not it's unlocked early right now. Nil if not blocked.
    public var blockEnd: Date? {
        switch self {
        case .notBlocked: nil
        case let .blocked(until, _): until
        case let .unlocked(_, blockedUntil): blockedUntil
        }
    }
}

extension Difficulty {
    /// easy < standard < hard.
    public var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

// MARK: - Clock changes

/// Notices when the wall clock is changed while the app runs, by comparing it against a clock that the
/// user can't set (one that keeps counting during sleep, so sleeping isn't mistaken for a change).
public struct ClockGuard: Sendable {
    /// Bigger than any normal network time correction.
    public static let tolerance: TimeInterval = 5 * 60

    private var last: (wall: Date, monotonic: TimeInterval)?

    public init() {}

    /// Records a reading. Returns how far the wall clock moved relative to real elapsed time
    /// (positive = set forward, negative = set back), or nil if it's within `tolerance`.
    public mutating func observe(wall: Date, monotonic: TimeInterval) -> TimeInterval? {
        defer { last = (wall, monotonic) }
        guard let last else { return nil }
        let jump = wall.timeIntervalSince(last.wall) - (monotonic - last.monotonic)
        return abs(jump) > Self.tolerance ? jump : nil
    }
}

extension RuntimeState {
    /// Handles a clock change so it can't shorten a block: cancels unlocks and, if something was blocked,
    /// starts a focus session for however much of that block was left.
    /// - Parameter remainingBlock: time left on the longest block just before the change (nil if none).
    public mutating func handleClockJump(now: Date, remainingBlock: TimeInterval?) {
        grants.removeAll()
        if let remainingBlock, remainingBlock > 0 {
            focusSession = FocusSession(start: now, end: now.addingTimeInterval(remainingBlock))
        }
    }
}
