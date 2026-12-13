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

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt and braces: Info.plist sets LSUIElement, but `swift run` has no Info.plist.
        NSApp.setActivationPolicy(.accessory)

        // Dev runs (scripts/run.sh) skip first-launch setup so they don't register the build/ copy as a
        // login item or use up the setup the installed copy should do.
        let isDevRun = ProcessInfo.processInfo.environment["APPBLOCKER_DEV"] != nil
        let model = coordinator.model
        if !isDevRun && !model.config.hasCompletedFirstLaunch {
            coordinator.loginItem.setEnabled(true)
            model.config.hasCompletedFirstLaunch = true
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

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }
}
