import Foundation
import Testing
@testable import AppBlockerCore

@Suite struct AppConfigTests {
    @Test func defaultsBlockTheThreeApps() {
        let ids = AppConfig.default.blockedApps.map(\.bundleID)
        #expect(ids == ["com.apple.MobileSMS", "com.hnc.Discord", "org.whispersystems.signal-desktop"])
        #expect(AppConfig.default.blockingEnabled)
    }

    @Test func decodesOlderFileWithMissingKeys() throws {
        let json = #"{"blockingEnabled": false}"#.data(using: .utf8)!
        let config = try JSONDecoder().decode(AppConfig.self, from: json)
        #expect(config.blockingEnabled == false)
        #expect(config.blockedApps == BlockedApp.defaults)
        #expect(config.hasCompletedFirstLaunch == false)
    }

    @Test func addAppReenablesExistingInsteadOfDuplicating() {
        var config = AppConfig.default
        config.blockedApps[1].enabled = false
        #expect(config.addApp(bundleID: "com.hnc.Discord", name: "Discord") == true)
        #expect(config.blockedApps.count == 3)
        #expect(config.blockedApps[1].enabled)
        #expect(config.addApp(bundleID: "com.hnc.Discord", name: "Discord") == false)
    }

    @Test func addAndRemoveNewApp() {
        var config = AppConfig.default
        config.addApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
        #expect(config.blockedApps.last?.bundleID == "com.tinyspeck.slackmacgap")
        config.removeApp(bundleID: "com.tinyspeck.slackmacgap")
        #expect(config.blockedApps == BlockedApp.defaults)
    }
}

@Suite struct StaticBlockPolicyTests {
    @Test func blocksEnabledAppsOnlyWhenMasterSwitchOn() {
        var config = AppConfig.default
        config.blockedApps[2].enabled = false // Signal off

        let on = StaticBlockPolicy(config: config)
        #expect(on.isBlocked(bundleID: "com.apple.MobileSMS"))
        #expect(on.isBlocked(bundleID: "com.hnc.Discord"))
        #expect(!on.isBlocked(bundleID: "org.whispersystems.signal-desktop"))
        #expect(!on.isBlocked(bundleID: "com.apple.Safari"))
        #expect(on.blockDescription(bundleID: "com.hnc.Discord") != nil)

        config.blockingEnabled = false
        let off = StaticBlockPolicy(config: config)
        #expect(!off.isBlocked(bundleID: "com.apple.MobileSMS"))
        #expect(off.blockDescription(bundleID: "com.apple.MobileSMS") == nil)
    }

    @Test func doesNotMatchHelperBundlePrefixes() {
        let policy = StaticBlockPolicy(config: .default)
        #expect(!policy.isBlocked(bundleID: "com.hnc.Discord.helper"))
    }
}

@Suite struct JSONStoreTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AppBlockerTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Config.json")
    }

    @Test func roundTrips() throws {
        let store = JSONStore<AppConfig>(url: tempURL())
        #expect(try store.load() == nil)

        var config = AppConfig.default
        config.blockingEnabled = false
        config.hasCompletedFirstLaunch = true
        try store.save(config)
        #expect(try store.load() == config)

        let (loaded, outcome) = store.loadOrDefault(.default)
        #expect(loaded == config)
        #expect(outcome == .loaded)
    }

    @Test func missingFileUsesDefault() {
        let store = JSONStore<AppConfig>(url: tempURL())
        let (value, outcome) = store.loadOrDefault(.default)
        #expect(value == .default)
        #expect(outcome == .missingUsedDefault)
    }

    @Test func corruptFileIsMovedAsideNotLost() throws {
        let url = tempURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: url)

        let store = JSONStore<AppConfig>(url: url)
        let (value, outcome) = store.loadOrDefault(.default)
        #expect(value == .default)
        guard case let .corruptUsedDefault(backup) = outcome else {
            Issue.record("expected corrupt outcome, got \(outcome)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: backup, encoding: .utf8) == "{ not json")
    }
}
