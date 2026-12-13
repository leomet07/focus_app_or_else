import AppBlockerCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppsSettingsView()
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
        }
        .frame(width: 480, height: 360)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(LoginItem.self) private var loginItem

    var body: some View {
        @Bindable var model = model

        Form {
            Section {
                Toggle("Blocking enabled", isOn: $model.config.blockingEnabled)
            } footer: {
                Text("Schedules and focus sessions arrive in the next milestone. For now, blocking is always on while this is enabled.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { loginItem.isEnabled || loginItem.needsApproval },
                    set: { loginItem.setEnabled($0) }
                ))
                if loginItem.needsApproval {
                    HStack {
                        Text("Allow App Blocker in System Settings to finish turning this on.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") { loginItem.openSystemSettings() }
                    }
                }
                if let error = loginItem.lastError {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }

            if let warning = model.storageWarning {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
    }
}

// MARK: - Apps

private struct AppsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 8) {
            List(selection: $selection) {
                ForEach($model.config.blockedApps) { $app in
                    AppRow(app: $app).tag(app.bundleID)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 0) {
                Button { addApp() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                    .help("Add an app to block")
                Button {
                    if let selection { model.config.removeApp(bundleID: selection) }
                    selection = nil
                } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                    .disabled(selection == nil)
                    .help("Remove the selected app")
                Spacer()
                Button("Restore Defaults") {
                    for app in BlockedApp.defaults {
                        model.config.addApp(bundleID: app.bundleID, name: app.name)
                    }
                }
            }
            .buttonStyle(.borderless)
        }
        .padding()
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Block"
        NSApp.activate()
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            guard bundleID != Bundle.main.bundleIdentifier else { continue } // don't block ourselves
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            model.config.addApp(bundleID: bundleID, name: name)
        }
    }
}

private struct AppRow: View {
    @Binding var app: BlockedApp

    private var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) }

    var body: some View {
        HStack(spacing: 10) {
            if let url = appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 24, height: 24)
            } else {
                Image(systemName: "app.dashed").font(.title2).frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                Text(appURL == nil ? "\(app.bundleID) — not installed" : app.bundleID)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Blocked", isOn: $app.enabled).labelsHidden()
        }
        .padding(.vertical, 2)
    }
}
