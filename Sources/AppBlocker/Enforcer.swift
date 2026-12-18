import AppBlockerCore
import AppKit
import Darwin

/// Watches app launches/activations and quits anything the policy says is blocked.
///
/// Layers:
/// 1. `didLaunch` / `didActivate` workspace notifications, so blocking is immediate.
/// 2. A sweep every 2 s, for missed notifications and apps that were already running when blocking started.
///    The sweep looks at every BSD process, not just the apps NSWorkspace knows about, so a client spawned
///    directly by a launcher (Discord's updater/Phoenix setup does this) is still caught.
/// 3. A process is matched by bundle ID or by the name of any `.app` bundle in its executable path
///    (see `AppMatcher`), so `…/Application Support/discord/phoenix-*/Discord.app` counts as Discord.
/// 4. `terminate()` first (a normal Quit), then `forceTerminate()` / SIGKILL if it's still alive after 1.5 s.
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

    /// Checks every running process. Safe to call any time, e.g. right after the config changes.
    func sweep() {
        let now = Date()
        model.refresh(now: now) // expire grants/sessions, update the menu bar
        let policy = model.policy(at: now)
        let matcher = AppMatcher(apps: model.config.blockedApps)

        var seen = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications {
            seen.insert(app.processIdentifier)
            enforce(Target(app), matcher: matcher, policy: policy, now: now)
        }
        // Processes NSWorkspace doesn't report (not launched through LaunchServices).
        for pid in Self.allPIDs() where !seen.contains(pid) {
            guard let path = Self.executablePath(of: pid) else { continue }
            enforce(Target(pid: pid, path: path), matcher: matcher, policy: policy, now: now)
        }
    }

    private func check(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        let now = Date()
        enforce(Target(app), matcher: AppMatcher(apps: model.config.blockedApps), policy: model.policy(at: now), now: now)
    }

    // MARK: - Enforcement

    /// A process to check: either an `NSRunningApplication` or a bare PID + executable path.
    private struct Target {
        let pid: pid_t
        let path: String?
        let bundleID: String?
        let app: NSRunningApplication?

        init(_ app: NSRunningApplication) {
            self.pid = app.processIdentifier
            self.path = app.executableURL?.path ?? app.bundleURL?.path
            self.bundleID = app.bundleIdentifier
            self.app = app
        }

        init(pid: pid_t, path: String) {
            self.pid = pid
            self.path = path
            self.bundleID = nil
            self.app = nil
        }

        /// The outermost `.app` bundle in the path, for the gate's icon.
        var bundlePath: String? {
            if let url = app?.bundleURL { return url.path }
            guard let path, let range = path.range(of: ".app/", options: .caseInsensitive) else { return nil }
            return String(path[..<range.lowerBound]) + ".app"
        }
    }

    private func enforce(_ target: Target, matcher: AppMatcher, policy: any BlockPolicy, now: Date) {
        let pid = target.pid
        guard
            pid != ProcessInfo.processInfo.processIdentifier,
            pid > 1,
            target.app?.isTerminated != true,
            !terminating.contains(pid),
            let blocked = matcher.match(bundleID: target.bundleID, executablePath: target.path),
            policy.isBlocked(bundleID: blocked.bundleID, at: now)
        else { return }

        // Never kill ourselves, even if the user named a blocked app after this one.
        if let ownBundle = Bundle.main.bundleIdentifier, target.bundleID == ownBundle { return }
        if let path = target.path, path.hasPrefix(Bundle.main.bundlePath + "/") { return }

        let bundleID = blocked.bundleID
        terminating.insert(pid)
        log.notice("Blocking \(bundleID, privacy: .public) (pid \(pid), \(target.path ?? "?", privacy: .public))")

        if let app = target.app {
            app.hide() // get it off screen immediately while it quits
            app.terminate()
        } else {
            kill(pid, SIGTERM)
        }

        let icon = target.app?.icon ?? target.bundlePath.map { NSWorkspace.shared.icon(forFile: $0) }
        gate.show(
            bundleID: bundleID,
            appName: blocked.name,
            icon: icon,
            reason: policy.blockDescription(bundleID: bundleID, at: now) ?? "Blocked"
        )

        let originalPath = target.path
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.forceKillDelay)
            // Only kill if it's still the same process (guard against PID reuse).
            if let survivor = NSRunningApplication(processIdentifier: pid), !survivor.isTerminated {
                if (survivor.executableURL?.path ?? survivor.bundleURL?.path) == originalPath {
                    log.info("Force-quitting \(bundleID, privacy: .public) (pid \(pid))")
                    survivor.forceTerminate()
                }
            } else if let path = Self.executablePath(of: pid), path == originalPath {
                log.info("Killing \(bundleID, privacy: .public) (pid \(pid))")
                kill(pid, SIGKILL)
            }
            // Let the next sweep retry if somehow it's still alive.
            try? await Task.sleep(for: .seconds(1))
            self?.terminating.remove(pid)
        }
    }

    // MARK: - Process listing (libproc)

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBufferPointer { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<pid_t>.size))
        }
        guard filled > 0 else { return [] }
        return Array(pids.prefix(Int(filled)))
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4) // PROC_PIDPATHINFO_MAXSIZE
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }
}
