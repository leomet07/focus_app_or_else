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
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// Master switch. In milestone 2 blocking is "always on" while this is true;
    /// milestone 3 replaces this with schedules + focus sessions.
    public var blockingEnabled: Bool
    public var blockedApps: [BlockedApp]
    /// Set after the first launch's one-time setup (e.g. registering the login item).
    public var hasCompletedFirstLaunch: Bool

    public init(
        blockingEnabled: Bool = true,
        blockedApps: [BlockedApp] = BlockedApp.defaults,
        hasCompletedFirstLaunch: Bool = false
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.blockingEnabled = blockingEnabled
        self.blockedApps = blockedApps
        self.hasCompletedFirstLaunch = hasCompletedFirstLaunch
    }

    public static let `default` = AppConfig()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, blockingEnabled, blockedApps, hasCompletedFirstLaunch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig.default
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        blockingEnabled = try c.decodeIfPresent(Bool.self, forKey: .blockingEnabled) ?? d.blockingEnabled
        blockedApps = try c.decodeIfPresent([BlockedApp].self, forKey: .blockedApps) ?? d.blockedApps
        hasCompletedFirstLaunch = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedFirstLaunch) ?? false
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
