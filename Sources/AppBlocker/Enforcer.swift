import AppBlockerCore
import AppKit

/// Watches app launches/activations and quits anything the policy says is blocked.
///
/// Layers:
/// 1. `didLaunch` / `didActivate` workspace notifications, so blocking is immediate.
/// 2. A sweep every 2 s, for missed notifications and apps that were already running when blocking started.
/// 3. `terminate()` first (a normal Quit), then `forceTerminate()` if the app is still alive after 1.5 s.
@MainActor
final class Enforcer {
    private let model: AppModel
    private let gate: GateWindowController

    private var observers: [NSObjectProtocol] = []
    private var sweepTimer: Timer?
    /// PIDs we've already asked to quit. Avoids repeated terminate calls and repeated gate pop-ups.
    private var terminating: Set<pid_t> = []

    static let sweepInterval: TimeInterval = 2
    static let forceKillDelay: Duration = .milliseconds(1500)

    init(model: AppModel, gate: GateWindowController) {
        self.model = model
        self.gate = gate
    }

    func start() {
        guard observers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter

        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                MainActor.assumeIsolated { self?.check(pid: pid) }
            })
        }

        observers.append(nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { _ = self?.terminating.remove(pid) }
        })

        let timer = Timer(timeInterval: Self.sweepInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer

        sweep()
        log.info("Enforcer started")
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        sweepTimer?.invalidate()
        sweepTimer = nil
    }

    /// Checks every running app. Safe to call any time, e.g. right after the config changes.
    func sweep() {
        let now = Date()
        model.refresh(now: now) // expire grants/sessions, update the menu bar
        let policy = model.policy(at: now)
        for app in NSWorkspace.shared.runningApplications {
            enforce(app, policy: policy, now: now)
        }
    }

    private func check(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        let now = Date()
        enforce(app, policy: model.policy(at: now), now: now)
    }

    private func enforce(_ app: NSRunningApplication, policy: any BlockPolicy, now: Date) {
        guard
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            !app.isTerminated,
            let bundleID = app.bundleIdentifier,
            policy.isBlocked(bundleID: bundleID, at: now),
            !terminating.contains(app.processIdentifier)
        else { return }

        let pid = app.processIdentifier
        let name = app.localizedName ?? bundleID
        terminating.insert(pid)
        log.notice("Blocking \(bundleID, privacy: .public) (pid \(pid))")

        app.hide() // get it off screen immediately while it quits
        app.terminate()
        gate.show(
            bundleID: bundleID,
            appName: name,
            icon: app.icon,
            reason: policy.blockDescription(bundleID: bundleID, at: now) ?? "Blocked"
        )

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.forceKillDelay)
            if let survivor = NSRunningApplication(processIdentifier: pid),
               !survivor.isTerminated,
               survivor.bundleIdentifier == bundleID // guard against PID reuse
            {
                log.info("Force-quitting \(bundleID, privacy: .public)")
                survivor.forceTerminate()
            }
            // Let the next sweep retry if somehow it's still alive.
            try? await Task.sleep(for: .seconds(1))
            self?.terminating.remove(pid)
        }
    }
}
