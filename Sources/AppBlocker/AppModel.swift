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
    /// Inside a block (even if unlocked early): weakening settings and quitting need a solve.
    var inBlockPeriod: Bool { rows.contains { $0.status != .notBlocked } }
    /// When the longest current block ends.
    var latestBlockEnd: Date? { rows.compactMap(\.status.blockEnd).max() }
}

/// Owns everything persisted: the user's config, runtime state (focus session, unlock grants) and stats.
@Observable @MainActor
final class AppModel {
    /// The settings in effect. Only changed through `draft` (or `applyPendingChanges` after a solve).
    private(set) var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            save(config, to: configStore)
            changed()
        }
    }

    /// What Settings and the menu edit. Changes apply at once unless they weaken blocking during a block;
    /// those wait here until you solve a problem, discard them, or the block ends.
    var draft: AppConfig {
        didSet { if draft != oldValue { applyDraftIfAllowed() } }
    }

    var hasPendingChanges: Bool { draft != config }
    var pendingWeakenings: [String] { ConfigChange.weakenings(from: config, to: draft) }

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
    @ObservationIgnored private var clockGuard = ClockGuard()
    @ObservationIgnored private var lastRefresh: Date?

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

        let (configStore, loadedConfig) = open("Config.json", AppConfig.default)
        self.configStore = configStore
        config = loadedConfig
        draft = loadedConfig
        (stateStore, state) = open("State.json", RuntimeState())
        (statsStore, stats) = open("Stats.json", StatsLog())
        storageWarning = warnings.isEmpty ? nil : warnings.joined(separator: "\n")

        // Older config files predate schedules; upgrade the version marker once decoded.
        if config.schemaVersion < AppConfig.currentSchemaVersion {
            config.schemaVersion = AppConfig.currentSchemaVersion
            draft = config
        }
        refresh()
    }

    // MARK: - Policy and status

    func policy(at date: Date = .now) -> ScheduledBlockPolicy {
        ScheduledBlockPolicy(config: config, state: state)
    }

    /// Drops expired grants/sessions and recomputes the menu bar snapshot. Called by every enforcer sweep.
    func refresh(now: Date = .now) {
        checkClock(now: now)
        if state.prune(now: now) { save(state, to: stateStore) }
        let policy = policy(at: now)
        let next = StatusSnapshot(
            rows: config.blockedApps.filter(\.enabled).map {
                .init(bundleID: $0.bundleID, name: $0.name, status: policy.status(bundleID: $0.bundleID, at: now))
            },
            focusSessionEnd: state.focusSession?.end
        )
        if next != snapshot { snapshot = next }

        // Changes held back during a block apply once it's over.
        if hasPendingChanges && !snapshot.inBlockPeriod {
            log.notice("Block ended; applying held settings changes")
            config = draft
        }
    }

    /// If the clock was changed by more than a few minutes, cancel unlocks and keep blocking for as long
    /// as the block had left, so changing the clock can't shorten a block.
    private func checkClock(now: Date) {
        let monotonic = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
        defer { lastRefresh = now }
        guard let jump = clockGuard.observe(wall: now, monotonic: monotonic) else { return }
        let remaining = lastRefresh.flatMap { last in snapshot.latestBlockEnd.map { $0.timeIntervalSince(last) } }
        log.notice("Clock changed by \(Int(jump), privacy: .public) s; cancelling unlocks, block time left: \(Int(remaining ?? 0), privacy: .public) s")
        state.handleClockJump(now: now, remainingBlock: remaining)
        save(state, to: stateStore)
        // Don't call changed() here: refresh() is already running and the enforcer sweeps right after it.
    }

    // MARK: - Settings changes

    private func applyDraftIfAllowed() {
        let weakenings = pendingWeakenings
        if weakenings.isEmpty || !snapshot.inBlockPeriod {
            config = draft
        } else {
            log.notice("Holding settings change until solved: \(weakenings.joined(separator: "; "), privacy: .public)")
        }
    }

    /// After a solve: apply everything in the draft.
    func applyPendingChanges() {
        guard hasPendingChanges else { return }
        log.notice("Applied settings changes after a solve")
        config = draft
    }

    func discardPendingChanges() {
        draft = config
    }

    func markFirstLaunchDone() {
        config.hasCompletedFirstLaunch = true
        draft.hasCompletedFirstLaunch = true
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
