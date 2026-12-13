import Foundation

/// A wall-clock time (hour + minute) with no date attached.
public struct TimeOfDay: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(_ hour: Int, _ minute: Int = 0) {
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }

    public static func < (a: TimeOfDay, b: TimeOfDay) -> Bool {
        a.minutesSinceMidnight < b.minutesSinceMidnight
    }

    public init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        self.init(c.hour ?? 0, c.minute ?? 0)
    }

    /// This time on the same day as `day`, in `calendar`'s time zone.
    public func date(on day: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.startOfDay(for: day))
    }
}

/// A recurring weekly block period, e.g. Mon–Fri 09:00–17:00.
///
/// If `end <= start`, the window runs past midnight into the next day (`end == start` means 24 hours).
/// `weekdays` refers to the day the window *starts* on, so "Fri 23:00–02:00" covers early Saturday.
public struct BlockWindow: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    /// `Calendar` weekday numbers: 1 = Sunday … 7 = Saturday.
    public var weekdays: Set<Int>
    public var start: TimeOfDay
    public var end: TimeOfDay
    /// Bundle IDs this window applies to. Empty = every blocked app.
    public var appIDs: Set<String>

    public init(
        id: UUID = UUID(), name: String, enabled: Bool = true, weekdays: Set<Int>,
        start: TimeOfDay, end: TimeOfDay, appIDs: Set<String> = []
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.weekdays = weekdays
        self.start = start
        self.end = end
        self.appIDs = appIDs
    }

    public static let weekdaysMonFri: Set<Int> = [2, 3, 4, 5, 6]
    public static let everyDay: Set<Int> = Set(1...7)

    public static func workday() -> BlockWindow {
        // Fixed ID so `AppConfig.default` is deterministic (and equal to itself across calls).
        BlockWindow(
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000B10C")!,
            name: "Workday", weekdays: weekdaysMonFri, start: TimeOfDay(9), end: TimeOfDay(17)
        )
    }

    public var crossesMidnight: Bool { end <= start }

    public func applies(to bundleID: String) -> Bool {
        appIDs.isEmpty || appIDs.contains(bundleID)
    }

    /// The occurrence of this window that contains `date`, if any.
    public func occurrence(containing date: Date, calendar: Calendar = .current) -> DateInterval? {
        guard enabled, !weekdays.isEmpty else { return nil }
        let today = calendar.startOfDay(for: date)
        // An occurrence containing `date` started today, or yesterday if it crosses midnight.
        for offset in [0, -1] {
            guard
                let day = calendar.date(byAdding: .day, value: offset, to: today),
                weekdays.contains(calendar.component(.weekday, from: day)),
                let s = start.date(on: day, calendar: calendar),
                let endDay = calendar.date(byAdding: .day, value: crossesMidnight ? 1 : 0, to: day),
                let e = end.date(on: endDay, calendar: calendar),
                e > s
            else { continue }
            if date >= s && date < e { return DateInterval(start: s, end: e) }
        }
        return nil
    }
}

/// A one-off "block for the next N minutes".
public struct FocusSession: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    /// Empty = every blocked app.
    public var appIDs: Set<String>

    public init(start: Date, end: Date, appIDs: Set<String> = []) {
        self.start = start
        self.end = end
        self.appIDs = appIDs
    }

    public func isActive(at date: Date) -> Bool { date >= start && date < end }
    public func applies(to bundleID: String) -> Bool { appIDs.isEmpty || appIDs.contains(bundleID) }
}

/// Temporary permission to use apps that would otherwise be blocked. Earned by solving problems.
public struct UnlockGrant: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var appIDs: Set<String>
    public var grantedAt: Date
    public var expiresAt: Date

    public init(id: UUID = UUID(), appIDs: Set<String>, grantedAt: Date, expiresAt: Date) {
        self.id = id
        self.appIDs = appIDs
        self.grantedAt = grantedAt
        self.expiresAt = expiresAt
    }

    public func covers(_ bundleID: String, at date: Date) -> Bool {
        date >= grantedAt && date < expiresAt && appIDs.contains(bundleID)
    }
}

/// State that changes while the app runs (as opposed to `AppConfig`, which the user edits).
/// Persisted separately so that restarting the app doesn't reset a focus session or an unlock.
public struct RuntimeState: Codable, Equatable, Sendable {
    public var focusSession: FocusSession?
    public var grants: [UnlockGrant]
    /// When each unlock was granted, used for the daily unlock cap. Pruned to the last 2 days.
    public var unlockHistory: [Date]
    /// When the emergency skip was used (kept 30 days, so you can see how often it happens).
    public var emergencySkips: [Date]

    public init(focusSession: FocusSession? = nil, grants: [UnlockGrant] = [], unlockHistory: [Date] = [], emergencySkips: [Date] = []) {
        self.focusSession = focusSession
        self.grants = grants
        self.unlockHistory = unlockHistory
        self.emergencySkips = emergencySkips
    }

    private enum CodingKeys: String, CodingKey { case focusSession, grants, unlockHistory, emergencySkips }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        focusSession = try c.decodeIfPresent(FocusSession.self, forKey: .focusSession)
        grants = try c.decodeIfPresent([UnlockGrant].self, forKey: .grants) ?? []
        unlockHistory = try c.decodeIfPresent([Date].self, forKey: .unlockHistory) ?? []
        emergencySkips = try c.decodeIfPresent([Date].self, forKey: .emergencySkips) ?? []
    }

    /// Drops expired grants, finished focus sessions and old history. Returns true if anything changed.
    @discardableResult
    public mutating func prune(now: Date) -> Bool {
        let before = self
        grants.removeAll { $0.expiresAt <= now }
        if let session = focusSession, session.end <= now { focusSession = nil }
        unlockHistory.removeAll { now.timeIntervalSince($0) > 2 * 86_400 }
        emergencySkips.removeAll { now.timeIntervalSince($0) > 30 * 86_400 }
        return before != self
    }

    public func unlocksToday(now: Date, calendar: Calendar = .current) -> Int {
        unlockHistory.filter { calendar.isDate($0, inSameDayAs: now) }.count
    }

    /// Ends every unlock grant now. Returns true if any were active.
    @discardableResult
    public mutating func revokeAllGrants() -> Bool {
        let hadGrants = !grants.isEmpty
        grants.removeAll()
        return hadGrants
    }

    public mutating func addGrant(appIDs: Set<String>, minutes: Int, now: Date) -> UnlockGrant {
        let grant = UnlockGrant(appIDs: appIDs, grantedAt: now, expiresAt: now.addingTimeInterval(TimeInterval(minutes * 60)))
        grants.append(grant)
        unlockHistory.append(now)
        return grant
    }
}
