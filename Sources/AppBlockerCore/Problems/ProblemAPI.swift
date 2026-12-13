import Foundation

// MARK: - The generic problem API
//
// To add a subject:
//   1. Write one or more `ProblemGenerator`s. `InstanceProblemGenerator` is the easy path:
//      generate parameters, render them, and add a forward check that tests run over thousands of seeds.
//   2. Group them in a `Subject`.
//   3. Register it: `ProblemRegistry(subjects: [PrecalcSubject(), MySubject()])`.
// Grading is shared (`AnswerGrader`), so a generator only has to say what the answer is.

public enum Difficulty: String, Codable, CaseIterable, Sendable, Identifiable {
    case easy, standard, hard
    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
}

/// What a correct answer looks like. The grader parses what the user typed and compares it to this.
public indirect enum AnswerSpec: Codable, Hashable, Sendable {
    case integer(Int)
    /// Accepts "3/4", "-6/8", "0.75", or a correctly rounded decimal like "0.33" for 1/3.
    case rational(Fraction)
    case decimal(Double, tolerance: Double)
    /// Several values in any order, e.g. "2, -3".
    case set([AnswerSpec])
    case choice(options: [String], correct: Int)

    /// Shown after a wrong answer.
    public var displayString: String {
        switch self {
        case let .integer(n): return MathFormat.number(n)
        case let .rational(f): return f.isInteger ? MathFormat.number(f.num) : "\(MathFormat.number(f.num))/\(f.den)"
        case let .decimal(v, _): return String(format: "%g", v)
        case let .set(items): return items.map(\.displayString).joined(separator: ", ")
        case let .choice(options, correct): return options.indices.contains(correct) ? options[correct] : "?"
        }
    }
}

public struct Problem: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let subjectID: String
    public let generatorID: String
    public let difficulty: Difficulty
    public let seed: UInt64
    /// The question in words, e.g. "Solve for x."
    public let prompt: String
    /// Display lines of math (Unicode), shown large, e.g. ["log₂(x) + log₂(x − 2) = 3"].
    public let math: [String]
    /// How to type the answer, e.g. "Enter an integer."
    public let instructions: String
    public let answer: AnswerSpec

    public init(
        id: UUID = UUID(), subjectID: String, generatorID: String, difficulty: Difficulty, seed: UInt64,
        prompt: String, math: [String], instructions: String, answer: AnswerSpec
    ) {
        self.id = id
        self.subjectID = subjectID
        self.generatorID = generatorID
        self.difficulty = difficulty
        self.seed = seed
        self.prompt = prompt
        self.math = math
        self.instructions = instructions
        self.answer = answer
    }
}

public protocol ProblemGenerator: Sendable {
    /// Stable ID, e.g. "precalc.log-equation". Used for stats and for switching generators off.
    var id: String { get }
    var displayName: String { get }
    /// Rough time to solve in your head. Used to describe generators in Settings.
    func estimatedSeconds(for difficulty: Difficulty) -> ClosedRange<Int>
    func make(difficulty: Difficulty, seed: UInt64, subjectID: String) -> Problem
}

public protocol Subject: Sendable {
    var id: String { get }
    var displayName: String { get }
    var generators: [any ProblemGenerator] { get }
}

// MARK: - Instance-based generators (the recommended way to write one)

/// The rendered, user-facing part of a problem.
public struct ProblemBody: Sendable {
    public var prompt: String
    public var math: [String]
    public var instructions: String
    public var answer: AnswerSpec

    public init(prompt: String, math: [String], instructions: String = "Enter an integer.", answer: AnswerSpec) {
        self.prompt = prompt
        self.math = math
        self.instructions = instructions
        self.answer = answer
    }
}

/// A generator split into three steps:
/// 1. pick parameters (`instance`), usually working backward from a clean answer,
/// 2. turn them into text (`render`),
/// 3. check the answer the slow, obvious way (`verify`). Tests run this over thousands of seeds.
public protocol InstanceProblemGenerator: ProblemGenerator {
    associatedtype Instance: Sendable
    func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance
    func render(_ instance: Instance) -> ProblemBody
    func verify(_ instance: Instance) -> Bool
}

extension InstanceProblemGenerator {
    public func make(difficulty: Difficulty, seed: UInt64, subjectID: String) -> Problem {
        var rng = SeededRNG(seed: seed)
        let body = render(instance(difficulty: difficulty, rng: &rng))
        return Problem(
            subjectID: subjectID, generatorID: id, difficulty: difficulty, seed: seed,
            prompt: body.prompt, math: body.math, instructions: body.instructions, answer: body.answer
        )
    }

    /// For tests: the instance, its rendering, and whether the forward check passed.
    public func makeChecked(difficulty: Difficulty, seed: UInt64) -> (instance: Instance, body: ProblemBody, ok: Bool) {
        var rng = SeededRNG(seed: seed)
        let inst = instance(difficulty: difficulty, rng: &rng)
        return (inst, render(inst), verify(inst))
    }
}

// MARK: - Registry

public struct ProblemRegistry: Sendable {
    public let subjects: [any Subject]

    public init(subjects: [any Subject]) {
        self.subjects = subjects
    }

    public static let standard = ProblemRegistry(subjects: [PrecalcSubject()])

    public func subject(id: String) -> (any Subject)? {
        subjects.first { $0.id == id }
    }

    /// Generators of a subject that aren't switched off. If the user switched all of them off,
    /// all of them are used (so unlocking is never impossible).
    public func activeGenerators(subjectID: String, disabled: Set<String> = []) -> [any ProblemGenerator] {
        guard let subject = subject(id: subjectID) ?? subjects.first else { return [] }
        let enabled = subject.generators.filter { !disabled.contains($0.id) }
        return enabled.isEmpty ? subject.generators : enabled
    }

    /// Picks a generator at random, avoiding the ones in `avoid` (recently used) when possible.
    public func makeProblem(
        subjectID: String, difficulty: Difficulty, disabled: Set<String> = [], avoid: Set<String> = [],
        seed: UInt64 = UInt64.random(in: .min ... .max)
    ) -> Problem? {
        let generators = activeGenerators(subjectID: subjectID, disabled: disabled)
        guard !generators.isEmpty else { return nil }
        let fresh = generators.filter { !avoid.contains($0.id) }
        var rng = SeededRNG(seed: seed)
        let generator = rng.pick(fresh.isEmpty ? generators : fresh)
        let resolvedSubject = subject(id: subjectID)?.id ?? subjects.first?.id ?? subjectID
        return generator.make(difficulty: difficulty, seed: rng.next(), subjectID: resolvedSubject)
    }
}
