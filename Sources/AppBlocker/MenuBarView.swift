import AppBlockerCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let snapshot = model.snapshot

        Section {
            if !model.config.blockingEnabled {
                Text("Blocking is off")
            } else if snapshot.rows.isEmpty {
                Text("No apps selected")
            } else {
                ForEach(snapshot.rows) { row in
                    Text(statusLine(row))
                }
            }
        }

        Divider()

        Button("Unlock Early…") { coordinator.requestUnlock() }
            .disabled(!snapshot.anyBlocked)
        if snapshot.anyUnlocked {
            Button("Relock All Apps") { model.relockAll() }
        }

        if let end = snapshot.focusSessionEnd {
            Button("End Focus Session (until \(TimeFormat.short(end, relativeTo: .now)))…") {
                coordinator.requestEndFocusSession()
            }
        }
        Menu(snapshot.focusSessionEnd == nil ? "Start Focus Session" : "Extend Focus Session") {
            ForEach([30, 60, 120, 240], id: \.self) { minutes in
                Button(minutes < 60 ? "\(minutes) minutes" : "\(minutes / 60) hour\(minutes == 60 ? "" : "s")") {
                    coordinator.startFocusSession(minutes: minutes)
                }
            }
        }

        Divider()

        if model.hasPendingChanges {
            Button("Apply Settings Changes…") { coordinator.requestApplyChanges() }
            Button("Discard Settings Changes") { model.discardPendingChanges() }
        }
        Toggle("Blocking Enabled", isOn: Binding(
            get: { model.config.blockingEnabled },
            set: { on in coordinator.edit { $0.blockingEnabled = on } }
        ))
        Menu("Blocked Apps") {
            ForEach(model.config.blockedApps) { app in
                Toggle(app.name, isOn: Binding(
                    get: { app.enabled },
                    set: { on in
                        coordinator.edit { config in
                            if let i = config.blockedApps.firstIndex(where: { $0.bundleID == app.bundleID }) {
                                config.blockedApps[i].enabled = on
                            }
                        }
                    }
                ))
            }
        }

        Divider()

        Button("Practice Problem…") { coordinator.practice() }
        Button("Settings…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")

        Button(snapshot.inBlockPeriod ? "Quit App Blocker…" : "Quit App Blocker") {
            coordinator.requestQuit()
        }
        .keyboardShortcut("q")
    }

    private func statusLine(_ row: StatusSnapshot.Row) -> String {
        let now = Date()
        switch row.status {
        case .notBlocked:
            return "\(row.name): not blocked"
        case let .blocked(until, _):
            return "\(row.name): blocked until \(TimeFormat.short(until, relativeTo: now))"
        case let .unlocked(until, _):
            return "\(row.name): unlocked until \(TimeFormat.short(until, relativeTo: now))"
        }
    }
}
