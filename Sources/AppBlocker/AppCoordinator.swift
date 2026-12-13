import AppBlockerCore
import AppKit
import Observation

/// Wires the pieces together and is the one place UI actions go through
/// (menu bar, Settings, gate panel, challenge window).
@Observable @MainActor
final class AppCoordinator {
    let model: AppModel
    let loginItem = LoginItem()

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
        model.onChange = { [weak self] in self?.enforcer.sweep() }
        Notifier.setUp()
        enforcer.start()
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
        case .practice:
            break
        }
    }

    private static func launch(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
