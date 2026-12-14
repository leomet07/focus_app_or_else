import AppBlockerCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if model.hasPendingChanges { PendingChangesBanner() }
            tabs
        }
        .frame(width: 560, height: model.hasPendingChanges ? 600 : 520)
    }

    private var tabs: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppsSettingsView()
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
            SchedulesSettingsView()
                .tabItem { Label("Schedules", systemImage: "calendar") }
            UnlockingSettingsView()
                .tabItem { Label("Unlocking", systemImage: "function") }
        }
    }
}

/// Shown while changes that weaken blocking are waiting for a solve.
private struct PendingChangesBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        let reasons = model.pendingWeakenings
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text("Not applied yet").font(.headline)
                Text(reasons.isEmpty
                     ? "These changes apply when the current block ends."
                     : "This \(ListFormatter.localizedString(byJoining: reasons)). During a block that needs a solve, or it applies when the block ends.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button("Solve to Apply…") { coordinator.requestApplyChanges() }
                Button("Discard") { model.discardPendingChanges() }
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12))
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
                Toggle("Blocking enabled", isOn: $model.draft.blockingEnabled)
            } footer: {
                Text("When on, apps are blocked during your schedules and focus sessions.")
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

            Section {
                Toggle("Relaunch if force-quit", isOn: $model.draft.keepAlive)
            } footer: {
                Text("Uses a launchd agent, which also opens App Blocker at login. Quitting from the menu during a block needs a solve either way.")
                    .foregroundStyle(.secondary)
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
                ForEach($model.draft.blockedApps) { $app in
                    AppRow(app: $app).tag(app.bundleID)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 0) {
                Button { addApp() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                    .help("Add an app to block")
                Button {
                    if let selection { model.draft.removeApp(bundleID: selection) }
                    selection = nil
                } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                    .disabled(selection == nil)
                    .help("Remove the selected app")
                Spacer()
                Button("Restore Defaults") {
                    for app in BlockedApp.defaults {
                        model.draft.addApp(bundleID: app.bundleID, name: app.name)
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
            model.draft.addApp(bundleID: bundleID, name: name)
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

// MARK: - Schedules

private struct SchedulesSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($model.draft.schedules) { $window in
                        ScheduleRow(window: $window, apps: model.draft.blockedApps) {
                            model.draft.schedules.removeAll { $0.id == window.id }
                        }
                    }
                    if model.draft.schedules.isEmpty {
                        Text("No schedules. Apps are only blocked during focus sessions.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
                .padding(.horizontal, 2)
            }

            HStack {
                Button("Add Schedule") {
                    model.draft.schedules.append(BlockWindow(
                        name: "Schedule \(model.draft.schedules.count + 1)",
                        weekdays: BlockWindow.weekdaysMonFri, start: TimeOfDay(9), end: TimeOfDay(17)
                    ))
                }
                Spacer()
                Text("An end time earlier than the start runs past midnight.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

private struct ScheduleRow: View {
    @Binding var window: BlockWindow
    let apps: [BlockedApp]
    let onDelete: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("Enabled", isOn: $window.enabled).labelsHidden()
                    TextField("Name", text: $window.name).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    Spacer()
                    Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help("Delete this schedule")
                }
                WeekdayPicker(selection: $window.weekdays)
                HStack {
                    DatePicker("From", selection: time($window.start), displayedComponents: .hourAndMinute)
                        .fixedSize()
                    DatePicker("to", selection: time($window.end), displayedComponents: .hourAndMinute)
                        .fixedSize()
                    if window.crossesMidnight {
                        Text(window.start == window.end ? "(all day)" : "(next day)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    AppScopePicker(appIDs: $window.appIDs, apps: apps)
                }
            }
            .padding(4)
            .opacity(window.enabled ? 1 : 0.55)
        }
    }

    private func time(_ value: Binding<TimeOfDay>) -> Binding<Date> {
        Binding(
            get: { value.wrappedValue.date(on: .now) ?? .now },
            set: { value.wrappedValue = TimeOfDay(date: $0) }
        )
    }
}

private struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.shortWeekdaySymbols
        // Start the row on the locale's first weekday.
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                Toggle(symbols[day - 1], isOn: Binding(
                    get: { selection.contains(day) },
                    set: { on in if on { selection.insert(day) } else { selection.remove(day) } }
                ))
                .toggleStyle(.button)
                .controlSize(.small)
            }
            Spacer()
            Menu("Preset") {
                Button("Weekdays") { selection = BlockWindow.weekdaysMonFri }
                Button("Weekends") { selection = [1, 7] }
                Button("Every day") { selection = BlockWindow.everyDay }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

private struct AppScopePicker: View {
    @Binding var appIDs: Set<String>
    let apps: [BlockedApp]

    var body: some View {
        Menu {
            Button {
                appIDs = []
            } label: {
                if appIDs.isEmpty { Label("All blocked apps", systemImage: "checkmark") } else { Text("All blocked apps") }
            }
            Divider()
            ForEach(apps) { app in
                Toggle(app.name, isOn: Binding(
                    get: { appIDs.contains(app.bundleID) },
                    set: { on in if on { appIDs.insert(app.bundleID) } else { appIDs.remove(app.bundleID) } }
                ))
            }
        } label: {
            Text(summary)
        }
        .fixedSize()
    }

    private var summary: String {
        if appIDs.isEmpty { return "All blocked apps" }
        let names = apps.filter { appIDs.contains($0.bundleID) }.map(\.name)
        return names.isEmpty ? "No apps" : ListFormatter.localizedString(byJoining: names)
    }
}

// MARK: - Unlocking

private struct UnlockingSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var model = model
        let unlock = $model.draft.unlock

        Form {
            Section("Unlocking early") {
                Stepper("Unlock for \(unlock.wrappedValue.unlockMinutes) minutes",
                        value: unlock.unlockMinutes, in: 1...120)
                Stepper("Problems to solve: \(unlock.wrappedValue.problemsRequired)",
                        value: unlock.problemsRequired, in: 1...5)
                Stepper("Wait after a wrong answer: \(unlock.wrappedValue.cooldownAfterWrongSeconds) s",
                        value: unlock.cooldownAfterWrongSeconds, in: 0...120, step: 5)
                Picker("Solving unlocks", selection: unlock.scope) {
                    Text("Only the app I tried to open").tag(UnlockPolicy.Scope.blockedApp)
                    Text("All blocked apps").tag(UnlockPolicy.Scope.allApps)
                }
                Toggle("Limit unlocks per day", isOn: Binding(
                    get: { unlock.wrappedValue.maxUnlocksPerDay != nil },
                    set: { unlock.wrappedValue.maxUnlocksPerDay = $0 ? 5 : nil }
                ))
                if let cap = unlock.wrappedValue.maxUnlocksPerDay {
                    Stepper("At most \(cap) per day (\(model.state.unlocksToday(now: .now)) used today)",
                            value: Binding(get: { cap }, set: { unlock.wrappedValue.maxUnlocksPerDay = $0 }), in: 1...50)
                }
            }

            Section {
                Picker("Subject", selection: unlock.subjectID) {
                    ForEach(model.registry.subjects, id: \.id) { subject in
                        Text(subject.displayName).tag(subject.id)
                    }
                }
                Picker("Difficulty", selection: unlock.difficulty) {
                    ForEach(Difficulty.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                Button("Try a Practice Problem…") { coordinator.practice() }
            } header: {
                Text("Problems")
            } footer: {
                Text("Aim for problems that take 15–60 seconds. Practice to see your own times below.")
                    .foregroundStyle(.secondary)
            }

            Section("Problem types") {
                ForEach(model.registry.subject(id: unlock.wrappedValue.subjectID)?.generators ?? [], id: \.id) { generator in
                    GeneratorRow(generator: generator, difficulty: unlock.wrappedValue.difficulty, unlock: unlock)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct GeneratorRow: View {
    @Environment(AppModel.self) private var model
    let generator: any ProblemGenerator
    let difficulty: Difficulty
    @Binding var unlock: UnlockPolicy

    var body: some View {
        Toggle(isOn: Binding(
            get: { !unlock.disabledGeneratorIDs.contains(generator.id) },
            set: { on in
                if on { unlock.disabledGeneratorIDs.remove(generator.id) } else { unlock.disabledGeneratorIDs.insert(generator.id) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(generator.displayName)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        let estimate = generator.estimatedSeconds(for: difficulty)
        var text = "Est. \(estimate.lowerBound)–\(estimate.upperBound) s"
        let counts = model.stats.count(generatorID: generator.id)
        if let median = model.stats.medianSeconds(generatorID: generator.id) {
            text += " · your median \(Int(median.rounded())) s (\(counts.correct)/\(counts.total) correct)"
        } else if counts.total > 0 {
            text += " · 0/\(counts.total) correct"
        }
        return text
    }
}
