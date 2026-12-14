import AppKit
import Foundation

/// Optional launchd agent that relaunches App Blocker if it's force-quit or crashes.
///
/// `~/Library/LaunchAgents/local.appblocker.keepalive.plist` runs the app at login and, with
/// `KeepAlive.SuccessfulExit = false`, again whenever it exits abnormally. A normal Quit (exit 0) isn't relaunched.
///
/// launchd only watches the copy it started itself. So when the agent is on, the launchd copy is the one that
/// keeps running: it asks any other copy to quit, and other copies quit if they find it running (`resolveDuplicates`).
@MainActor
enum KeepAlive {
    static let label = "local.appblocker.keepalive"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    /// launchd sets this to the job's label for processes it starts.
    static var isLaunchdCopy: Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label
    }

    private static var domain: String { "gui/\(getuid())" }

    /// Makes sure only one copy runs. Returns false if this copy should quit.
    static func resolveDuplicates() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return true }
        // Same bundle on disk only, so a dev copy in build/ is left alone.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0 != NSRunningApplication.current && $0.bundleURL == Bundle.main.bundleURL }
        guard !others.isEmpty else { return true }
        if isLaunchdCopy {
            log.notice("Taking over from \(others.count) other running copy/copies")
            // Force-quit: a normal quit would be refused during a block. Their state is already on disk.
            others.forEach { $0.forceTerminate() }
            return true
        }
        log.notice("Another copy is already running; quitting")
        return false
    }

    /// Installs or removes the agent to match the setting.
    static func sync(enabled: Bool) {
        if enabled { install() } else { uninstall() }
    }

    private static func install() {
        guard let executable = Bundle.main.executableURL?.path, Bundle.main.bundleURL.pathExtension == "app" else {
            log.error("Keep-alive needs the .app bundle; not installing")
            return
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 5,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
        let fm = FileManager.default
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            let changed = (try? Data(contentsOf: plistURL)) != data
            if changed {
                try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: plistURL, options: .atomic)
            }
            if isLoaded && changed && !isLaunchdCopy {
                launchctl("bootout", "\(domain)/\(label)") // reload with the new path
            }
            if !isLoaded {
                // RunAtLoad starts the launchd copy now; it takes over and this copy quits.
                launchctl("bootstrap", domain, plistURL.path)
                log.notice("Keep-alive agent installed")
            }
        } catch {
            log.error("Keep-alive install failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func uninstall() {
        guard FileManager.default.fileExists(atPath: plistURL.path) || isLoaded else { return }
        try? FileManager.default.removeItem(at: plistURL)
        // Booting out the job kills the copy launchd started. If that's us, leave the job loaded:
        // with the plist gone it won't start at the next login, and a normal Quit isn't relaunched.
        if isLoaded && !isLaunchdCopy {
            launchctl("bootout", "\(domain)/\(label)")
        }
        log.notice("Keep-alive agent removed")
    }

    private static var isLoaded: Bool {
        launchctl("print", "\(domain)/\(label)", quiet: true) == 0
    }

    @discardableResult
    private static func launchctl(_ args: String..., quiet: Bool = false) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            log.error("launchctl failed to run: \(error.localizedDescription, privacy: .public)")
            return -1
        }
        if process.terminationStatus != 0 && !quiet {
            log.error("launchctl \(args.joined(separator: " "), privacy: .public) exited \(process.terminationStatus)")
        }
        return process.terminationStatus
    }
}
