import Foundation

/// One attempt at one problem, kept for stats and difficulty calibration.
public struct SolveAttempt: Codable, Hashable, Sendable {
    public var date: Date
    public var subjectID: String
    public var generatorID: String
    public var difficulty: Difficulty
    /// Seconds from when the problem became answerable (after any cooldown) to submission.
    public var seconds: Double
    public var correct: Bool

    public init(date: Date, subjectID: String, generatorID: String, difficulty: Difficulty, seconds: Double, correct: Bool) {
        self.date = date
        self.subjectID = subjectID
        self.generatorID = generatorID
        self.difficulty = difficulty
        self.seconds = seconds
        self.correct = correct
    }
}

public struct StatsLog: Codable, Equatable, Sendable {
    public static let maxAttempts = 5000
    public var attempts: [SolveAttempt] = []

    public init(attempts: [SolveAttempt] = []) {
        self.attempts = attempts
    }

    public mutating func record(_ attempt: SolveAttempt) {
        attempts.append(attempt)
        if attempts.count > Self.maxAttempts { attempts.removeFirst(attempts.count - Self.maxAttempts) }
    }

    /// Median solve time of correct answers per generator.
    public func medianSeconds(generatorID: String) -> Double? {
        let times = attempts.filter { $0.generatorID == generatorID && $0.correct }.map(\.seconds).sorted()
        guard !times.isEmpty else { return nil }
        let mid = times.count / 2
        return times.count.isMultiple(of: 2) ? (times[mid - 1] + times[mid]) / 2 : times[mid]
    }

    public func count(generatorID: String) -> (correct: Int, total: Int) {
        let mine = attempts.filter { $0.generatorID == generatorID }
        return (mine.filter(\.correct).count, mine.count)
    }
}

/// The rules of a solve-to-unlock session: N correct answers needed, a new problem after every
/// answer, and a cooldown after a wrong one. Pure logic, no UI. Time is passed in so it's testable.
public struct ChallengeEngine: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// `finished` is true once enough problems have been solved.
        case correct(finished: Bool)
        /// The previous problem's answer, shown so you can see what went wrong.
        case incorrect(answer: String)
        case unreadable(String)
        case coolingDown
    }

    public let required: Int
    public private(set) var solved = 0
    public private(set) var current: Problem
    public private(set) var cooldownUntil: Date?
    /// When `current` became answerable.
    private var shownAt: Date

    private let registry: ProblemRegistry
    private let policy: UnlockPolicy
    private var recentGenerators: [String] = []

    /// Returns nil only if the registry has no generators at all.
    public init?(registry: ProblemRegistry = .standard, policy: UnlockPolicy, now: Date, seed: UInt64? = nil) {
        self.registry = registry
        self.policy = policy
        self.required = max(1, policy.problemsRequired)
        guard let first = registry.makeProblem(
            subjectID: policy.subjectID, difficulty: policy.difficulty, disabled: policy.disabledGeneratorIDs,
            seed: seed ?? UInt64.random(in: .min ... .max)
        ) else { return nil }
        current = first
        shownAt = now
        recentGenerators = [first.generatorID]
    }

    public var isFinished: Bool { solved >= required }

    public func isCoolingDown(at now: Date) -> Bool {
        if let until = cooldownUntil { return now < until }
        return false
    }

    /// Grades `input` against the current problem. Returns the outcome and, if the answer was gradable,
    /// the attempt to log.
    public mutating func submit(_ input: String, now: Date) -> (Outcome, SolveAttempt?) {
        guard !isFinished else { return (.correct(finished: true), nil) }
        if isCoolingDown(at: now) { return (.coolingDown, nil) }

        let result = AnswerGrader.grade(input, against: current.answer)
        if case let .unreadable(message) = result { return (.unreadable(message), nil) }

        let correct = result == .correct
        let attempt = SolveAttempt(
            date: now, subjectID: current.subjectID, generatorID: current.generatorID,
            difficulty: current.difficulty, seconds: max(0, now.timeIntervalSince(shownAt)), correct: correct
        )
        let previousAnswer = current.answer.displayString

        if correct {
            solved += 1
            if !isFinished { advance(now: now) }
            return (.correct(finished: isFinished), attempt)
        } else {
            let cooldown = TimeInterval(max(0, policy.cooldownAfterWrongSeconds))
            cooldownUntil = cooldown > 0 ? now.addingTimeInterval(cooldown) : nil
            // A new problem every time: no retrying the same one by guessing.
            advance(now: cooldownUntil ?? now)
            return (.incorrect(answer: previousAnswer), attempt)
        }
    }

    private mutating func advance(now: Date) {
        // Avoid repeating any of the last few generators when there are enough to choose from.
        let avoid = Set(recentGenerators.suffix(3))
        if let next = registry.makeProblem(
            subjectID: policy.subjectID, difficulty: policy.difficulty,
            disabled: policy.disabledGeneratorIDs, avoid: avoid
        ) {
            current = next
            recentGenerators.append(next.generatorID)
        }
        shownAt = now
    }
}

/// The emergency skip on the challenge window: looks disabled for `lockSeconds`, but `rapidTaps` clicks
/// within `rapidWindow` seconds skip immediately. After `lockSeconds`, one click is enough.
public struct EmergencySkip: Sendable {
    public static let lockSeconds: TimeInterval = 60
    public static let rapidTaps = 10
    public static let rapidWindow: TimeInterval = 4

    public let openedAt: Date
    private var taps: [Date] = []

    public init(openedAt: Date) {
        self.openedAt = openedAt
    }

    public func isUnlocked(at now: Date) -> Bool {
        now.timeIntervalSince(openedAt) >= Self.lockSeconds
    }

    /// Registers a click. Returns true if this click triggers the skip.
    public mutating func tap(at now: Date) -> Bool {
        taps = taps.filter { now.timeIntervalSince($0) < Self.rapidWindow } + [now]
        guard isUnlocked(at: now) || taps.count >= Self.rapidTaps else { return false }
        taps.removeAll()
        return true
    }
}
