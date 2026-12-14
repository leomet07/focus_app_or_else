import AppBlockerCore
import AppKit
import Observation
import SwiftUI

/// Hosts the "solve a problem" window for unlocking, ending a focus session early, or practice.
@MainActor
final class ChallengeWindowController: NSObject, NSWindowDelegate {
    enum Purpose: Equatable {
        /// `relaunch`: open the apps again after unlocking (when the unlock came from the gate panel).
        case unlock(appIDs: Set<String>, relaunch: Bool)
        case endFocusSession
        /// Apply settings changes that weaken blocking.
        case applySettings
        case quit
        case practice
    }

    var onFinished: ((Purpose) -> Void)?

    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func present(_ purpose: Purpose) {
        window?.close()

        let session = ChallengeSession(purpose: purpose, model: model) { [weak self] in
            self?.onFinished?(purpose)
            if purpose != .practice { self?.window?.close() }
        }
        let host = NSHostingView(rootView: ChallengeView(session: session) { [weak self] in self?.window?.close() })

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        window.title = session.title
        window.contentView = host
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.center()
        self.window = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window { window = nil }
    }
}

/// UI state for one challenge window, wrapping the pure `ChallengeEngine`.
@Observable @MainActor
final class ChallengeSession {
    enum Feedback: Equatable {
        case correct(seconds: Int, remaining: Int)
        case incorrect(answer: String)
        case unreadable(String)
    }

    let purpose: ChallengeWindowController.Purpose
    private(set) var engine: ChallengeEngine?
    /// Set when the challenge can't be offered at all (daily cap reached).
    private(set) var refusal: String?
    var input = ""
    private(set) var feedback: Feedback?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let onSuccess: () -> Void

    // MARK: Emergency skip
    // Looks disabled for the first 60 s. Twenty quick clicks skip right away (e.g. an urgent message mid-call);
    // after 60 s a single click works.
    @ObservationIgnored private var skip = EmergencySkip(openedAt: .now)

    var offersEmergencySkip: Bool {
        if case .unlock = purpose { return true }
        return false
    }

    func isSkipUnlocked(at now: Date) -> Bool {
        skip.isUnlocked(at: now)
    }

    func tapEmergencySkip(now: Date = .now) {
        guard offersEmergencySkip, skip.tap(at: now) else { return }
        model.recordEmergencySkip(now: now)
        onSuccess()
    }

    init(purpose: ChallengeWindowController.Purpose, model: AppModel, onSuccess: @escaping () -> Void) {
        self.purpose = purpose
        self.model = model
        self.onSuccess = onSuccess
        if case .unlock = purpose { refusal = model.unlockRefusal() }
        if refusal == nil { engine = Self.makeEngine(purpose: purpose, policy: model.config.unlock, registry: model.registry) }
        if engine == nil && refusal == nil { refusal = "No problems are available for this subject." }
    }

    private static func makeEngine(purpose: ChallengeWindowController.Purpose, policy: UnlockPolicy, registry: ProblemRegistry) -> ChallengeEngine? {
        var policy = policy
        if purpose == .practice { policy.problemsRequired = 1 }
        return ChallengeEngine(registry: registry, policy: policy, now: .now)
    }

    var title: String {
        switch purpose {
        case let .unlock(ids, _):
            let names = ids.map(model.name(of:)).sorted()
            return "Unlock \(ListFormatter.localizedString(byJoining: names)) for \(model.config.unlock.unlockMinutes) min"
        case .endFocusSession: return "End Focus Session Early"
        case .applySettings: return "Apply Settings Changes"
        case .quit: return "Quit App Blocker"
        case .practice: return "Practice Problem"
        }
    }

    func submit(now: Date = .now) {
        guard var engine else { return }
        let (outcome, attempt) = engine.submit(input, now: now)
        self.engine = engine
        if let attempt { model.record(attempt) }

        switch outcome {
        case let .correct(finished):
            input = ""
            let seconds = Int((attempt?.seconds ?? 0).rounded())
            if finished {
                if purpose == .practice {
                    // Practice never ends: show the time and deal a fresh problem.
                    self.engine = Self.makeEngine(purpose: purpose, policy: model.config.unlock, registry: model.registry)
                    feedback = .correct(seconds: seconds, remaining: 0)
                }
                onSuccess()
            } else {
                feedback = .correct(seconds: seconds, remaining: engine.required - engine.solved)
            }
        case let .incorrect(answer):
            input = ""
            feedback = .incorrect(answer: answer)
        case let .unreadable(message):
            feedback = .unreadable(message)
        case .coolingDown:
            break
        }
    }
}

struct ChallengeView: View {
    @Bindable var session: ChallengeSession
    let onCancel: () -> Void
    @FocusState private var answerFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let refusal = session.refusal {
                Label(refusal, systemImage: "hand.raised").font(.title3)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        emergencySkip(now: context.date)
                        Spacer()
                        Button("OK", action: onCancel).keyboardShortcut(.defaultAction)
                    }
                }
            } else if let engine = session.engine {
                problemBody(engine)
            }
        }
        .padding(24)
        .frame(width: 520)
        .frame(minHeight: 340)
        .onAppear { answerFocused = true }
    }

    @ViewBuilder
    private func problemBody(_ engine: ChallengeEngine) -> some View {
        let problem = engine.current
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let coolingDown = engine.isCoolingDown(at: context.date)
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text(problem.prompt).font(.title3.weight(.medium))
                    Spacer()
                    if engine.required > 1 {
                        Text("\(min(engine.solved + 1, engine.required)) of \(engine.required)")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(problem.math.enumerated()), id: \.offset) { _, line in
                        Text(line).font(mathFont(for: problem))
                    }
                }
                .padding(.vertical, 6)
                .opacity(coolingDown ? 0.25 : 1)
                .blur(radius: coolingDown ? 6 : 0)

                HStack(spacing: 10) {
                    TextField("Answer", text: $session.input)
                        .textFieldStyle(.roundedBorder)
                        .font(.title2.monospacedDigit())
                        .frame(width: 180)
                        .focused($answerFocused)
                        .disabled(coolingDown)
                        .onSubmit { session.submit() }
                    Button("Submit") { session.submit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(coolingDown || session.input.trimmingCharacters(in: .whitespaces).isEmpty)
                    Text(problem.instructions).font(.callout).foregroundStyle(.secondary)
                }

                feedbackView(coolingDown: coolingDown, until: engine.cooldownUntil, now: context.date)

                Spacer(minLength: 0)
                HStack {
                    if session.offersEmergencySkip {
                        emergencySkip(now: context.date)
                    } else {
                        Text(problem.difficulty.displayName)
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button(session.purpose == .practice ? "Done" : "Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    /// Deliberately easy to overlook: tiny, faint, plain text. It's always clickable (so twenty quick
    /// clicks can register) but looks disabled until 60 s have passed.
    @ViewBuilder
    private func emergencySkip(now: Date) -> some View {
        if session.offersEmergencySkip {
            let unlocked = session.isSkipUnlocked(at: now)
            Button("Emergency skip") { session.tapEmergencySkip() }
                .buttonStyle(.plain)
                .font(.caption2)
                .foregroundStyle(unlocked ? .secondary : .quaternary)
                .focusable(false)
                .accessibilityHint(unlocked ? "Unlocks without solving" : "Click twenty times quickly to unlock without solving")
        }
    }

    private func mathFont(for problem: Problem) -> Font {
        // Matrices need a monospaced font for their columns to line up.
        let isMatrix = problem.math.contains { $0.contains("⎡") || $0.contains("[") }
        return isMatrix ? .system(size: 24, design: .monospaced) : .system(size: 28, design: .serif)
    }

    @ViewBuilder
    private func feedbackView(coolingDown: Bool, until: Date?, now: Date) -> some View {
        if coolingDown, let until {
            let remaining = Int(until.timeIntervalSince(now).rounded(.up))
            Label {
                if case let .incorrect(answer) = session.feedback {
                    Text("Not quite. The answer was \(answer). Next problem in \(remaining) s.")
                } else {
                    Text("Next problem in \(remaining) s.")
                }
            } icon: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        } else {
            switch session.feedback {
            case let .correct(seconds, remaining):
                Label(
                    remaining > 0 ? "Correct (\(seconds) s). \(remaining) more to go." : "Correct (\(seconds) s).",
                    systemImage: "checkmark.circle.fill"
                ).foregroundStyle(.green)
            case let .incorrect(answer):
                Label("Not quite. The answer was \(answer). Try this one.", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            case let .unreadable(message):
                Label(message, systemImage: "questionmark.circle").foregroundStyle(.orange)
            case nil:
                Text(" ").font(.callout) // keep layout stable
            }
        }
    }
}
