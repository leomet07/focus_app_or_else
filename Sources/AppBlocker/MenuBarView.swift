import AppBlockerCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model

        Text(statusLine)

        Divider()

        Toggle("Blocking Enabled", isOn: $model.config.blockingEnabled)

        Section("Blocked Apps") {
            ForEach($model.config.blockedApps) { $app in
                Toggle(app.name, isOn: $app.enabled)
            }
        }

        Divider()

        Button("Settings…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")

        Button("Quit App Blocker") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var statusLine: String {
        guard model.config.blockingEnabled else { return "Blocking is off" }
        let names = model.enabledApps.map(\.name)
        return names.isEmpty ? "No apps selected" : "Blocking \(ListFormatter.localizedString(byJoining: names))"
    }
}
