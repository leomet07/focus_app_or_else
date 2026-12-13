import AppBlockerCore
import Foundation
import Observation
import os

let log = Logger(subsystem: "AppBlocker", category: "app")

/// What the menu bar shows: each enabled app and whether it's blocked right now.
struct StatusSnapshot: Equatable {
    struct Row: Equatable, Identifiable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
        let status: BlockStatus
    }

    var rows: [Row] = []
    var focusSessionEnd: Date?

    var anyBlocked: Bool { rows.contains { $0.status.isBlocked } }
    var anyUnlocked: Bool {
        rows.contains { if case .unlocked = $0.status { true } else { false } }
    }
    var blockedIDs: Set<String> { Set(rows.filter { $0.status.isBlocked }.map(\.bundleID)) }
}

/// Owns everything persisted: the user's config, runtime state (focus session, unlock grants) and stats.
@Observable @MainActor
final class AppModel {
    var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            save(config, to: configStore)
            changed()
        }
    }

    private(set) var state: RuntimeState
    private(set) var stats: StatsLog
    private(set) var snapshot = StatusSnapshot()
    /// Last persistence problem, shown in Settings → General.
    private(set) var storageWarning: String?

    let registry = ProblemRegistry.standard

    /// Called after any change that can affect blocking (the enforcer re-sweeps immediately).
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let configStore: JSONStore<AppConfig>?
    @ObservationIgnored private let stateStore: JSONStore<RuntimeState>?
    @ObservationIgnored private let statsStore: JSONStore<StatsLog>?

    init() {
        var warnings: [String] = []
        let dir: URL?
        do {
            dir = try AppSupport.directory()
        } catch {
            dir = nil
            warnings.append("Can't save settings: \(error.localizedDescription)")
        }

        func open<T: Codable & Sendable>(_ name: String, _ fallback: T) -> (JSONStore<T>?, T) {
            guard let dir else { return (nil, fallback) }
            let store = JSONStore<T>(url: dir.appendingPathComponent(name))
            let (value, outcome) = store.loadOrDefault(fallback)
            if case let .corruptUsedDefault(backup) = outcome {
                warnings.append("\(name) was unreadable and was reset. The old file was saved as \(backup.lastPathComponent).")
                log.error("Corrupt \(name, privacy: .public) moved to \(backup.path, privacy: .public)")
            }
            if outcome != .loaded { try? store.save(value) }
            return (store, value)
        }

        (configStore, config) = open("Config.json", AppConfig.default)
        (stateStore, state) = open("State.json", RuntimeState())
        (statsStore, stats) = open("Stats.json", StatsLog())
        storageWarning = warnings.isEmpty ? nil : warnings.joined(separator: "\n")

        // Older config files predate schedules; upgrade the version marker once decoded.
        if config.schemaVersion < AppConfig.currentSchemaVersion {
            config.schemaVersion = AppConfig.currentSchemaVersion
        }
        refresh()
    }

    // MARK: - Policy and status

    func policy(at date: Date = .now) -> ScheduledBlockPolicy {
        ScheduledBlockPolicy(config: config, state: state)
    }

    /// Drops expired grants/sessions and recomputes the menu bar snapshot. Called by every enforcer sweep.
    func refresh(now: Date = .now) {
        if state.prune(now: now) { save(state, to: stateStore) }
        let policy = policy(at: now)
        let next = StatusSnapshot(
            rows: config.blockedApps.filter(\.enabled).map {
                .init(bundleID: $0.bundleID, name: $0.name, status: policy.status(bundleID: $0.bundleID, at: now))
            },
            focusSessionEnd: state.focusSession?.end
        )
        if next != snapshot { snapshot = next }
    }

    func name(of bundleID: String) -> String {
        config.blockedApps.first { $0.bundleID == bundleID }?.name ?? bundleID
    }

    // MARK: - Actions

    func startFocusSession(minutes: Int, now: Date = .now) {
        let end = now.addingTimeInterval(TimeInterval(minutes * 60))
        // Starting a session while one runs extends it (never shortens it).
        let currentEnd = state.focusSession?.end ?? now
        state.focusSession = FocusSession(start: state.focusSession?.start ?? now, end: max(end, currentEnd))
        stateChanged()
    }

    func endFocusSession() {
        state.focusSession = nil
        stateChanged()
    }

    /// Nil if an unlock is allowed now, otherwise why not.
    func unlockRefusal(now: Date = .now) -> String? {
        guard let cap = config.unlock.maxUnlocksPerDay else { return nil }
        let used = state.unlocksToday(now: now)
        return used >= cap ? "You've used all \(cap) unlock\(cap == 1 ? "" : "s") for today." : nil
    }

    @discardableResult
    func grantUnlock(appIDs: Set<String>, now: Date = .now) -> UnlockGrant {
        let grant = state.addGrant(appIDs: appIDs, minutes: config.unlock.unlockMinutes, now: now)
        log.notice("Unlocked \(appIDs.sorted().joined(separator: ","), privacy: .public) until \(grant.expiresAt, privacy: .public)")
        stateChanged()
        return grant
    }

    func recordEmergencySkip(now: Date = .now) {
        state.emergencySkips.append(now)
        log.notice("Emergency skip used")
        save(state, to: stateStore)
    }

    /// Ends all early unlocks, so anything still within a block gets quit on the next sweep.
    func relockAll() {
        guard state.revokeAllGrants() else { return }
        log.notice("Relocked all apps")
        stateChanged()
    }

    func record(_ attempt: SolveAttempt) {
        stats.record(attempt)
        save(stats, to: statsStore)
    }

    // MARK: - Persistence

    private func stateChanged() {
        save(state, to: stateStore)
        changed()
    }

    private func changed() {
        refresh()
        onChange?()
    }

    private func save<T: Codable & Sendable>(_ value: T, to store: JSONStore<T>?) {
        guard let store else { return }
        do {
            try store.save(value)
        } catch {
            storageWarning = "Couldn't save \(store.url.lastPathComponent): \(error.localizedDescription)"
            log.error("Save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
