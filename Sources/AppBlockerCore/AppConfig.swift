import Foundation

/// An app the user wants blocked, identified by bundle ID.
public struct BlockedApp: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var enabled: Bool

    public init(bundleID: String, name: String, enabled: Bool = true) {
        self.bundleID = bundleID
        self.name = name
        self.enabled = enabled
    }

    public static let messages = BlockedApp(bundleID: "com.apple.MobileSMS", name: "Messages")
    public static let discord = BlockedApp(bundleID: "com.hnc.Discord", name: "Discord")
    public static let signal = BlockedApp(bundleID: "org.whispersystems.signal-desktop", name: "Signal")

    public static let defaults: [BlockedApp] = [.messages, .discord, .signal]
}

/// Persisted user configuration. Decoding tolerates missing keys so older files keep loading
/// as new fields are added in later milestones (schedules, unlock policy, ...).
public struct AppConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    /// Master switch. When off, nothing is blocked regardless of schedules or focus sessions.
    public var blockingEnabled: Bool
    public var blockedApps: [BlockedApp]
    /// Recurring weekly block windows.
    public var schedules: [BlockWindow]
    public var unlock: UnlockPolicy
    /// Set after the first launch's one-time setup (e.g. registering the login item).
    public var hasCompletedFirstLaunch: Bool
    /// Relaunch the app (via a launchd agent) if it's force-quit or crashes.
    public var keepAlive: Bool

    public init(
        blockingEnabled: Bool = true,
        blockedApps: [BlockedApp] = BlockedApp.defaults,
        schedules: [BlockWindow] = [.workday()],
        unlock: UnlockPolicy = UnlockPolicy(),
        hasCompletedFirstLaunch: Bool = false,
        keepAlive: Bool = false
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.blockingEnabled = blockingEnabled
        self.blockedApps = blockedApps
        self.schedules = schedules
        self.unlock = unlock
        self.hasCompletedFirstLaunch = hasCompletedFirstLaunch
        self.keepAlive = keepAlive
    }

    public static var `default`: AppConfig { AppConfig() }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, blockingEnabled, blockedApps, schedules, unlock, hasCompletedFirstLaunch, keepAlive
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig.default
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        blockingEnabled = try c.decodeIfPresent(Bool.self, forKey: .blockingEnabled) ?? d.blockingEnabled
        blockedApps = try c.decodeIfPresent([BlockedApp].self, forKey: .blockedApps) ?? d.blockedApps
        schedules = try c.decodeIfPresent([BlockWindow].self, forKey: .schedules) ?? d.schedules
        unlock = try c.decodeIfPresent(UnlockPolicy.self, forKey: .unlock) ?? d.unlock
        hasCompletedFirstLaunch = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedFirstLaunch) ?? false
        keepAlive = try c.decodeIfPresent(Bool.self, forKey: .keepAlive) ?? d.keepAlive
    }

    // MARK: - Mutations

    /// Adds an app, or re-enables it if it's already in the list. Returns false if it was already enabled.
    @discardableResult
    public mutating func addApp(bundleID: String, name: String) -> Bool {
        if let i = blockedApps.firstIndex(where: { $0.bundleID == bundleID }) {
            let wasEnabled = blockedApps[i].enabled
            blockedApps[i].enabled = true
            return !wasEnabled
        }
        blockedApps.append(BlockedApp(bundleID: bundleID, name: name))
        return true
    }

    public mutating func removeApp(bundleID: String) {
        blockedApps.removeAll { $0.bundleID == bundleID }
    }
}

/// How early unlocking works.
public struct UnlockPolicy: Codable, Equatable, Sendable {
    public enum Scope: String, Codable, CaseIterable, Sendable {
        /// Unlock only the app(s) you tried to open.
        case blockedApp
        /// Unlock every currently blocked app.
        case allApps
    }

    public var unlockMinutes: Int
    /// Problems to solve in a row (a wrong answer doesn't reset progress, it just costs a cooldown).
    public var problemsRequired: Int
    public var cooldownAfterWrongSeconds: Int
    public var subjectID: String
    public var difficulty: Difficulty
    public var scope: Scope
    /// nil = unlimited.
    public var maxUnlocksPerDay: Int?
    /// Generators the user switched off (e.g. ones that turned out too slow or too easy).
    public var disabledGeneratorIDs: Set<String>

    public init(
        unlockMinutes: Int = 15,
        problemsRequired: Int = 1,
        cooldownAfterWrongSeconds: Int = 20,
        subjectID: String = "precalc",
        difficulty: Difficulty = .standard,
        scope: Scope = .blockedApp,
        maxUnlocksPerDay: Int? = nil,
        disabledGeneratorIDs: Set<String> = []
    ) {
        self.unlockMinutes = unlockMinutes
        self.problemsRequired = problemsRequired
        self.cooldownAfterWrongSeconds = cooldownAfterWrongSeconds
        self.subjectID = subjectID
        self.difficulty = difficulty
        self.scope = scope
        self.maxUnlocksPerDay = maxUnlocksPerDay
        self.disabledGeneratorIDs = disabledGeneratorIDs
    }

    private enum CodingKeys: String, CodingKey {
        case unlockMinutes, problemsRequired, cooldownAfterWrongSeconds, subjectID, difficulty, scope,
             maxUnlocksPerDay, disabledGeneratorIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = UnlockPolicy()
        unlockMinutes = try c.decodeIfPresent(Int.self, forKey: .unlockMinutes) ?? d.unlockMinutes
        problemsRequired = try c.decodeIfPresent(Int.self, forKey: .problemsRequired) ?? d.problemsRequired
        cooldownAfterWrongSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldownAfterWrongSeconds) ?? d.cooldownAfterWrongSeconds
        subjectID = try c.decodeIfPresent(String.self, forKey: .subjectID) ?? d.subjectID
        difficulty = (try? c.decodeIfPresent(Difficulty.self, forKey: .difficulty)) ?? d.difficulty
        scope = (try? c.decodeIfPresent(Scope.self, forKey: .scope)) ?? d.scope
        maxUnlocksPerDay = try c.decodeIfPresent(Int.self, forKey: .maxUnlocksPerDay)
        disabledGeneratorIDs = try c.decodeIfPresent(Set<String>.self, forKey: .disabledGeneratorIDs) ?? []
    }
}
