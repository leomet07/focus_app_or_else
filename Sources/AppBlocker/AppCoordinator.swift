import AppBlockerCore
import AppKit
import Observation

/// Wires the pieces together and is the one place UI actions go through
/// (menu bar, Settings, gate panel, challenge window).
@Observable @MainActor
final class AppCoordinator {
    let model: AppModel
    let loginItem = LoginItem()

    /// Set after the quit challenge is solved, so `applicationShouldTerminate` lets the quit through.
    @ObservationIgnored private(set) var quitAuthorized = false

    @ObservationIgnored private let gate = GateWindowController()
    @ObservationIgnored private let enforcer: Enforcer
    @ObservationIgnored private let challenge: ChallengeWindowController

    init() {
        let model = AppModel()
        self.model = model
        enforcer = Enforcer(model: model, gate: gate)
        challenge = ChallengeWindowController(model: model)

        gate.onSolve = { [weak self] ids in self?.requestUnlock(triggeredBy: ids) }
        challenge.onFinished = { [weak self] purpose in self?.challengeFinished(purpose) }
    }

    func start() {
        var keepAlive = model.config.keepAlive
        model.onChange = { [weak self] in
            guard let self else { return }
            enforcer.sweep()
            if model.config.keepAlive != keepAlive {
                keepAlive = model.config.keepAlive
                if !Runtime.isDevRun { KeepAlive.sync(enabled: keepAlive) }
            }
        }
        Notifier.setUp()
        enforcer.start()
        if !Runtime.isDevRun { KeepAlive.sync(enabled: keepAlive) }
    }

    func stop() {
        enforcer.stop()
    }

    // MARK: - Actions

    /// Opens a challenge to unlock apps early.
    /// - Parameter ids: the apps that triggered the gate, or nil when coming from the menu (unlock everything blocked).
    func requestUnlock(triggeredBy ids: Set<String>? = nil) {
        let blocked = model.snapshot.blockedIDs
        var target = blocked
        if let ids, model.config.unlock.scope == .blockedApp {
            target = ids.intersection(blocked)
        }
        guard !target.isEmpty else {
            gate.dismiss() // nothing left to unlock (the block ended while the panel was up)
            return
        }
        gate.dismiss() // the challenge window replaces the panel
        challenge.present(.unlock(appIDs: target, relaunch: ids != nil))
    }

    func startFocusSession(minutes: Int) {
        model.startFocusSession(minutes: minutes)
    }

    func requestEndFocusSession() {
        challenge.present(.endFocusSession)
    }

    func practice() {
        challenge.present(.practice)
    }

    /// Edits settings from the menu. A change that weakens blocking during a block asks for a solve right away.
    func edit(_ change: (inout AppConfig) -> Void) {
        change(&model.draft)
        if model.hasPendingChanges { requestApplyChanges() }
    }

    func requestApplyChanges() {
        guard model.hasPendingChanges else { return }
        challenge.present(.applySettings)
    }

    /// Quitting during a block needs a solve.
    func requestQuit() {
        if model.snapshot.inBlockPeriod {
            challenge.present(.quit)
        } else {
            NSApp.terminate(nil)
        }
    }

    private func challengeFinished(_ purpose: ChallengeWindowController.Purpose) {
        switch purpose {
        case let .unlock(appIDs, relaunch):
            let grant = model.grantUnlock(appIDs: appIDs)
            gate.dismiss()
            let names = appIDs.map(model.name(of:)).sorted()
            Notifier.scheduleExpiryWarning(for: grant, appNames: names)
            if relaunch { appIDs.forEach(Self.launch) }
        case .endFocusSession:
            model.endFocusSession()
        case .applySettings:
            model.applyPendingChanges()
        case .quit:
            log.notice("Quitting after a solve")
            quitAuthorized = true
            NSApp.terminate(nil)
        case .practice:
            break
        }
    }

    private static func launch(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
