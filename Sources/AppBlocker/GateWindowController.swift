import AppKit
import Observation
import SwiftUI

/// What the gate panel is currently showing.
@Observable @MainActor
final class GateState {
    struct Entry: Identifiable {
        let id: String // bundle ID
        let name: String
        var icon: NSImage?
        var reason: String
    }

    var entries: [Entry] = []

    func add(bundleID: String, appName: String, icon: NSImage?, reason: String) {
        if let i = entries.firstIndex(where: { $0.id == bundleID }) {
            entries[i].reason = reason
        } else {
            entries.append(Entry(id: bundleID, name: appName, icon: icon, reason: reason))
        }
    }
}

/// A small floating, non-activating panel telling you an app was blocked.
/// It floats above other windows, appears on every Space and over full-screen apps, and doesn't steal focus.
@MainActor
final class GateWindowController {
    private let state = GateState()
    /// Called with the bundle IDs shown in the panel when "Solve to unlock…" is clicked.
    var onSolve: ((Set<String>) -> Void)?
    private lazy var panel: NSPanel = makePanel()
    private var host: NSView?

    func show(bundleID: String, appName: String, icon: NSImage?, reason: String) {
        state.add(bundleID: bundleID, appName: appName, icon: icon, reason: reason)
        let wasVisible = panel.isVisible
        fitToContent()
        if !wasVisible {
            panel.center()
        }
        panel.orderFrontRegardless()
        // SwiftUI may apply the new entry on the next runloop pass; fit again once it has.
        Task { @MainActor [weak self] in self?.fitToContent() }
    }

    /// Grow/shrink the panel to the SwiftUI content, keeping the top edge fixed.
    private func fitToContent() {
        guard let host else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        var frame = panel.frame
        guard size.height > 0, frame.size != size else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        panel.setFrame(frame, display: true)
    }

    func dismiss() {
        panel.orderOut(nil)
        state.entries.removeAll()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 200),
            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false // we're an accessory app, so we're almost never "active"
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }

        let host = NSHostingView(rootView: GateView(
            state: state,
            onSolve: { [weak self] in
                guard let self else { return }
                self.onSolve?(Set(self.state.entries.map(\.id)))
            },
            onDismiss: { [weak self] in self?.dismiss() }
        ))
        panel.contentView = host
        self.host = host
        return panel
    }
}

private struct GateView: View {
    let state: GateState
    let onSolve: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(state.entries) { entry in
                    HStack(spacing: 10) {
                        if let icon = entry.icon {
                            Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(entry.name) is blocked").font(.headline)
                            Text(entry.reason).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }

            HStack {
                Button("Solve to Unlock…", action: onSolve)
                Spacer()
                Button("OK", action: onDismiss)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
