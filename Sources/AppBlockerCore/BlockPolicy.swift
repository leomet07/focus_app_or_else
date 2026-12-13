import Foundation

/// Answers "should this app be blocked at this moment?".
/// The enforcer only talks to this protocol, so milestone 3 can swap in a
/// schedule/focus-session/unlock-grant aware policy without touching enforcement.
public protocol BlockPolicy: Sendable {
    func isBlocked(bundleID: String, at date: Date) -> Bool
    /// Human-readable reason shown in the gate panel, e.g. "Blocking is on" or "Blocked until 17:00".
    func blockDescription(bundleID: String, at date: Date) -> String?
}

/// Milestone 2 policy: every enabled app is blocked whenever the master switch is on.
public struct StaticBlockPolicy: BlockPolicy {
    public let config: AppConfig

    public init(config: AppConfig) {
        self.config = config
    }

    public func isBlocked(bundleID: String, at date: Date = .now) -> Bool {
        guard config.blockingEnabled else { return false }
        return config.blockedApps.contains { $0.enabled && $0.bundleID == bundleID }
    }

    public func blockDescription(bundleID: String, at date: Date = .now) -> String? {
        isBlocked(bundleID: bundleID, at: date) ? "Blocking is on" : nil
    }
}
