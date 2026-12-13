import AppBlockerCore
import Foundation
import Observation
import os

let log = Logger(subsystem: "AppBlocker", category: "app")

/// Holds the user's config and saves every change to disk.
@Observable @MainActor
final class AppModel {
    var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            persist()
            onConfigChange?()
        }
    }

    /// Last persistence problem, shown in Settings → General.
    private(set) var storageWarning: String?

    /// Called after every config change (the enforcer re-sweeps so changes apply immediately).
    @ObservationIgnored var onConfigChange: (() -> Void)?

    @ObservationIgnored private let store: JSONStore<AppConfig>?

    var policy: any BlockPolicy { StaticBlockPolicy(config: config) }

    init() {
        do {
            let url = try AppSupport.directory().appendingPathComponent("Config.json")
            let store = JSONStore<AppConfig>(url: url)
            let (config, outcome) = store.loadOrDefault(.default)
            self.store = store
            self.config = config
            switch outcome {
            case .loaded:
                break
            case .missingUsedDefault:
                persist() // write the defaults so the file exists and can be inspected
            case let .corruptUsedDefault(backupURL):
                storageWarning = "Config was unreadable and was reset. The old file was saved as \(backupURL.lastPathComponent)."
                log.error("Corrupt config moved to \(backupURL.path, privacy: .public)")
                persist()
            }
        } catch {
            // No Application Support dir: still run (and still block) with defaults, just without saving.
            self.store = nil
            self.config = .default
            storageWarning = "Can't save settings: \(error.localizedDescription)"
            log.error("No storage: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func persist() {
        guard let store else { return }
        do {
            try store.save(config)
            storageWarning = nil
        } catch {
            storageWarning = "Couldn't save settings: \(error.localizedDescription)"
            log.error("Save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    var enabledApps: [BlockedApp] { config.blockedApps.filter(\.enabled) }
}
