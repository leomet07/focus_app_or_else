import Foundation

/// Answers "should this app be blocked at this moment?".
/// The enforcer only talks to this protocol, so enforcement doesn't care where blocks come from.
public protocol BlockPolicy: Sendable {
    func isBlocked(bundleID: String, at date: Date) -> Bool
    /// Human-readable reason shown in the gate panel, e.g. "Blocked until 17:00 · Workday".
    func blockDescription(bundleID: String, at date: Date) -> String?
}

/// Why an app is (or isn't) blocked right now.
public enum BlockStatus: Equatable, Sendable {
    case notBlocked
    case blocked(until: Date, reason: String)
    /// Would be blocked, but an unlock grant is active.
    case unlocked(until: Date, blockedUntil: Date)

    public var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }
}

/// The real policy: an app is blocked when the master switch is on, the app is enabled,
/// and a schedule window or focus session covers it, unless an unlock grant is active for it.
public struct ScheduledBlockPolicy: BlockPolicy {
    public let config: AppConfig
    public let state: RuntimeState
    public let calendar: Calendar

    public init(config: AppConfig, state: RuntimeState, calendar: Calendar = .current) {
        self.config = config
        self.state = state
        self.calendar = calendar
    }

    public func status(bundleID: String, at date: Date) -> BlockStatus {
        guard config.blockingEnabled,
              config.blockedApps.contains(where: { $0.enabled && $0.bundleID == bundleID })
        else { return .notBlocked }

        // Collect every active block covering this app. The block lasts until the latest of them ends.
        var until: Date?
        var reasons: [String] = []

        if let session = state.focusSession, session.isActive(at: date), session.applies(to: bundleID) {
            until = session.end
            reasons.append("Focus session")
        }
        for window in config.schedules where window.applies(to: bundleID) {
            if let occurrence = window.occurrence(containing: date, calendar: calendar) {
                until = max(until ?? occurrence.end, occurrence.end)
                reasons.append(window.name.isEmpty ? "Schedule" : window.name)
            }
        }

        guard let until else { return .notBlocked }

        if let grant = state.grants.filter({ $0.covers(bundleID, at: date) }).max(by: { $0.expiresAt < $1.expiresAt }) {
            return .unlocked(until: min(grant.expiresAt, until), blockedUntil: until)
        }
        return .blocked(until: until, reason: reasons.joined(separator: ", "))
    }

    public func isBlocked(bundleID: String, at date: Date) -> Bool {
        status(bundleID: bundleID, at: date).isBlocked
    }

    public func blockDescription(bundleID: String, at date: Date) -> String? {
        guard case let .blocked(until, reason) = status(bundleID: bundleID, at: date) else { return nil }
        return "Blocked until \(TimeFormat.short(until, relativeTo: date, calendar: calendar)) · \(reason)"
    }
}

public enum TimeFormat {
    /// "17:00" if `date` is the same day as `now`, otherwise "Mon 09:00" (in the user's locale style).
    public static func short(_ date: Date, relativeTo now: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if !calendar.isDate(date, inSameDayAs: now) {
            style = style.weekday(.abbreviated)
        }
        return date.formatted(style)
    }
}
