import AppKit
import SwiftUI

@main
struct AppBlockerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(delegate.model)
        } label: {
            Image(systemName: delegate.model.config.blockingEnabled ? "lock.fill" : "lock.open")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(delegate.model)
                .environment(delegate.loginItem)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let loginItem = LoginItem()
    private let gate = GateWindowController()
    private lazy var enforcer = Enforcer(model: model, gate: gate)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt and braces: Info.plist sets LSUIElement, but `swift run` has no Info.plist.
        NSApp.setActivationPolicy(.accessory)

        // Dev runs (scripts/run.sh) skip first-launch setup so they don't register the build/ copy as a
        // login item or use up the setup the installed copy should do.
        let isDevRun = ProcessInfo.processInfo.environment["APPBLOCKER_DEV"] != nil
        if !isDevRun && !model.config.hasCompletedFirstLaunch {
            loginItem.setEnabled(true)
            model.config.hasCompletedFirstLaunch = true
        }

        model.onConfigChange = { [weak self] in self?.enforcer.sweep() }
        enforcer.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        enforcer.stop()
    }
}
