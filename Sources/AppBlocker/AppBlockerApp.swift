import AppKit
import SwiftUI

@main
struct AppBlockerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(delegate.coordinator)
                .environment(delegate.coordinator.model)
        } label: {
            MenuBarIcon(model: delegate.coordinator.model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(delegate.coordinator)
                .environment(delegate.coordinator.model)
                .environment(delegate.coordinator.loginItem)
        }
    }
}

private struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        let symbol =
            !model.config.blockingEnabled ? "lock.slash" :
            model.snapshot.anyBlocked ? "lock.fill" : "lock.open"
        Image(systemName: symbol)
    }
}

enum Runtime {
    /// Dev runs (scripts/run.sh) skip first-launch setup, keep-alive and the single-copy check, so they don't
    /// register the build/ copy with the system or fight with the installed copy.
    static let isDevRun = ProcessInfo.processInfo.environment["APPBLOCKER_DEV"] != nil
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt and braces: Info.plist sets LSUIElement, but `swift run` has no Info.plist.
        NSApp.setActivationPolicy(.accessory)

        let isDevRun = Runtime.isDevRun
        if !isDevRun && !KeepAlive.resolveDuplicates() {
            exit(0) // another copy is running (exit 0 so launchd doesn't relaunch this one)
        }

        let model = coordinator.model
        if !isDevRun && !model.config.hasCompletedFirstLaunch {
            coordinator.loginItem.setEnabled(true)
            model.markFirstLaunchDone()
        }

        coordinator.start()

        // Dev only: APPBLOCKER_OPEN=practice|unlock opens a challenge window at launch (for testing/screenshots).
        if isDevRun, let open = ProcessInfo.processInfo.environment["APPBLOCKER_OPEN"] {
            switch open {
            case "practice": coordinator.practice()
            case "unlock": coordinator.requestUnlock()
            default: break
            }
        }
    }

    /// Every quit (menu, ⌘Q in Settings, AppleScript) needs a solve during a block, except logout and shutdown.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if coordinator.quitAuthorized || !coordinator.model.snapshot.inBlockPeriod || Self.isLogoutOrShutdown {
            return .terminateNow
        }
        coordinator.requestQuit()
        return .terminateCancel
    }

    /// The system's quit event for logout/restart/shutdown carries a reason; a plain Quit doesn't.
    private static var isLogoutOrShutdown: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}
