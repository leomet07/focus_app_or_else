import Foundation
import Testing
@testable import AppBlockerCore

@Suite struct GraderTests {
    @Test(arguments: ["4", " 4 ", "x = 4", "x=4", "4.0", "8/2", "+4", "answer: 4"])
    func integerAccepts(_ input: String) {
        #expect(AnswerGrader.grade(input, against: .integer(4)) == .correct)
    }

    @Test(arguments: ["-3", "−3", "– 3", "x = −3", "-6/2"])
    func negativeIntegerAccepts(_ input: String) {
        #expect(AnswerGrader.grade(input, against: .integer(-3)) == .correct)
    }

    @Test func integerRejectsWrongAndFlagsGarbage() {
        #expect(AnswerGrader.grade("5", against: .integer(4)) == .incorrect)
        #expect(AnswerGrader.grade("4.5", against: .integer(4)) == .incorrect)
        if case .unreadable = AnswerGrader.grade("four", against: .integer(4)) {} else { Issue.record("expected unreadable") }
        if case .unreadable = AnswerGrader.grade("  ", against: .integer(4)) {} else { Issue.record("expected unreadable") }
        if case .unreadable = AnswerGrader.grade("1/0", against: .integer(4)) {} else { Issue.record("expected unreadable") }
    }

    @Test func rationals() {
        let threeQuarters = AnswerSpec.rational(Fraction(3, 4))
        for ok in ["3/4", "6/8", "0.75", ".75", "-3/-4"] {
            #expect(AnswerGrader.grade(ok, against: threeQuarters) == .correct, "\(ok)")
        }
        #expect(AnswerGrader.grade("0.7", against: threeQuarters) == .incorrect)
        let third = AnswerSpec.rational(Fraction(1, 3))
        #expect(AnswerGrader.grade("0.33", against: third) == .correct)
        #expect(AnswerGrader.grade("0.333", against: third) == .correct)
        #expect(AnswerGrader.grade("0.3", against: third) == .incorrect) // one place isn't enough
        #expect(AnswerGrader.grade("0.34", against: third) == .incorrect)
    }

    @Test func sets() {
        let spec = AnswerSpec.set([.integer(2), .integer(-3)])
        for ok in ["2, -3", "-3,2", "x = 2 or x = −3", "2; -3", "-3 and 2"] {
            #expect(AnswerGrader.grade(ok, against: spec) == .correct, "\(ok)")
        }
        #expect(AnswerGrader.grade("2", against: spec) == .incorrect)
        #expect(AnswerGrader.grade("2, 3", against: spec) == .incorrect)
        #expect(AnswerGrader.grade("2, -3, 2", against: spec) == .incorrect)
        let doubled = AnswerSpec.set([.integer(2), .integer(2)])
        #expect(AnswerGrader.grade("2, 2", against: doubled) == .correct)
        #expect(AnswerGrader.grade("2, 3", against: doubled) == .incorrect)
    }

    @Test func choiceAndDecimal() {
        let spec = AnswerSpec.choice(options: ["sin", "cos", "tan"], correct: 1)
        #expect(AnswerGrader.grade("b", against: spec) == .correct)
        #expect(AnswerGrader.grade("(B)", against: spec) == .correct)
        #expect(AnswerGrader.grade("cos", against: spec) == .correct)
        #expect(AnswerGrader.grade("a", against: spec) == .incorrect)
        #expect(AnswerGrader.grade("3.14", against: .decimal(.pi, tolerance: 0.01)) == .correct)
        #expect(AnswerGrader.grade("3.2", against: .decimal(.pi, tolerance: 0.01)) == .incorrect)
    }
}

@Suite struct FormatTests {
    @Test func polynomials() {
        #expect(MathFormat.polynomial([1, -4, 2, -7]) == "x³ − 4x² + 2x − 7")
        #expect(MathFormat.polynomial([-1, 0, 0]) == "−x²")
        #expect(MathFormat.polynomial([0, 0]) == "0")
        #expect(MathFormat.linear(1, 0) == "x")
        #expect(MathFormat.linear(-2, 5) == "−2x + 5")
        #expect(MathFormat.linear(0, -5) == "−5")
    }

    @Test func angles() {
        #expect(MathFormat.piFraction(7, 6) == "7π/6")
        #expect(MathFormat.piFraction(2, 2) == "π")
        #expect(MathFormat.piFraction(-1, 4) == "−π/4")
        #expect(MathFormat.piFraction(4, 2) == "2π")
    }

    @Test func scripts() {
        #expect(MathFormat.superscript("2x-1") == "²ˣ⁻¹")
        #expect(MathFormat.subscript("10") == "₁₀")
    }

    @Test func fractions() {
        #expect(Fraction(6, -8) == Fraction(-3, 4))
        #expect(Fraction(1, 2) + Fraction(1, 3) == Fraction(5, 6))
        #expect(Fraction.recognize(0.5) == Fraction(1, 2))
        #expect(Fraction.recognize(3.0.squareRoot()) == nil)
        #expect(Fraction.recognize(4.0 / 3.0) == Fraction(4, 3))
    }
}

@Suite struct PrecalcGeneratorTests {
    static let seedsPerCase = 1500

    /// Runs a generator over many seeds and difficulties: every instance passes its forward check,
    /// the answer is an integer, and the prompt renders without leftover ASCII minus signs or NaN.
    func exercise<G: InstanceProblemGenerator>(_ generator: G) {
        var failures: [String] = []
        for difficulty in Difficulty.allCases {
            for seed in 0..<UInt64(Self.seedsPerCase) {
                let (_, body, ok) = generator.makeChecked(difficulty: difficulty, seed: seed &* 7919 &+ 17)
                let text = ([body.prompt] + body.math).joined(separator: "\n")
                if !ok { failures.append("verify failed: \(difficulty) seed \(seed): \(text)") }
                if case .integer = body.answer {} else { failures.append("non-integer answer: \(text)") }
                if text.contains("nan") || text.contains("inf") { failures.append("bad number: \(text)") }
                if body.math.contains(where: { $0.contains("+ −") || $0.contains("- ") || $0.contains("−−") }) {
                    failures.append("sloppy signs: \(text)")
                }
                if failures.count > 5 { break }
            }
        }
        #expect(failures.isEmpty, "\(generator.id):\n\(failures.prefix(5).joined(separator: "\n"))")
    }

    @Test func logEquation() { exercise(LogEquationGenerator()) }
    @Test func expEquation() { exercise(ExponentialEquationGenerator()) }
    @Test func logEval() { exercise(LogEvaluationGenerator()) }
    @Test func trig() { exercise(TrigExactGenerator()) }
    @Test func composition() { exercise(CompositionGenerator()) }
    @Test func inverse() { exercise(InverseValueGenerator()) }
    @Test func remainder() { exercise(RemainderTheoremGenerator()) }
    @Test func vertex() { exercise(VertexGenerator()) }
    @Test func series() { exercise(SeriesGenerator()) }
    @Test func polyZero() { exercise(PolynomialZeroGenerator()) }
    @Test func complex() { exercise(ComplexNumberGenerator()) }
    @Test func determinant() { exercise(DeterminantGenerator()) }

    @Test func everyGeneratorIsRegisteredWithUniqueID() {
        let ids = PrecalcSubject().generators.map(\.id)
        #expect(ids.count == 12)
        #expect(Set(ids).count == ids.count)
    }

    @Test func sameSeedSameProblem() {
        let a = LogEquationGenerator().make(difficulty: .standard, seed: 42, subjectID: "precalc")
        let b = LogEquationGenerator().make(difficulty: .standard, seed: 42, subjectID: "precalc")
        #expect(a.math == b.math && a.answer == b.answer)
    }

    @Test func knownExamples() {
        // log₂(x) + log₂(x − 2) = 3 → x = 4
        let log = LogEquationGenerator()
        let t = LogEquationGenerator.Instance(base: 2, shift: 0, k: 2, n: 3, answer: 4)
        #expect(log.verify(t))
        #expect(log.render(t).math == ["log₂(x) + log₂(x − 2) = 3"])
        // 9^(x+1) = 27^(x−1) → 2(x+1) = 3(x−1) → x = 5
        let e = ExponentialEquationGenerator.Instance(a: 9, c: 27, m: 2, n: 3, p: 1, q: 1, r: 1, s: -1, answer: 5)
        #expect(ExponentialEquationGenerator().verify(e))
        #expect(ExponentialEquationGenerator().render(e).math == ["9ˣ⁺¹ = 27ˣ⁻¹"])
        // det [[2,-1],[3,4]] = 11
        #expect(DeterminantGenerator.cofactorDeterminant([[2, -1], [3, 4]]) == 11)
        #expect(DeterminantGenerator.cofactorDeterminant([[1, 2, 3], [0, 1, 4], [5, 6, 0]]) == 1)
    }

    /// Prints a sample of every generator so they can be eyeballed: `swift test --filter printSamples`.
    @Test func printSamples() {
        for generator in PrecalcSubject().generators {
            for difficulty in Difficulty.allCases {
                let p = generator.make(difficulty: difficulty, seed: 3, subjectID: "precalc")
                print("[\(generator.id) · \(difficulty)] \(p.prompt)\n    " + p.math.joined(separator: "\n    ") + "\n    → \(p.answer.displayString)")
            }
        }
    }
}

@Suite struct RegistryAndEngineTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func registryRespectsDisabledAndFallsBack() {
        let registry = ProblemRegistry.standard
        let all = registry.activeGenerators(subjectID: "precalc").map(\.id)
        let some = registry.activeGenerators(subjectID: "precalc", disabled: Set(all.dropFirst())).map(\.id)
        #expect(some == [all[0]])
        #expect(registry.activeGenerators(subjectID: "precalc", disabled: Set(all)).count == all.count)
        // Unknown subject falls back to the first registered one.
        #expect(registry.makeProblem(subjectID: "nope", difficulty: .easy)?.subjectID == "precalc")
    }

    @Test func registryAvoidsRecentGenerators() {
        let registry = ProblemRegistry.standard
        let ids = registry.activeGenerators(subjectID: "precalc").map(\.id)
        for seed in 0..<200 as Range<UInt64> {
            let p = registry.makeProblem(subjectID: "precalc", difficulty: .standard, avoid: Set(ids.dropLast()), seed: seed)
            #expect(p?.generatorID == ids.last)
        }
    }

    @Test func engineNeedsRequiredCorrectAnswers() throws {
        var engine = try #require(ChallengeEngine(policy: UnlockPolicy(problemsRequired: 2, cooldownAfterWrongSeconds: 0), now: start, seed: 1))
        let (o1, a1) = engine.submit(engine.current.answer.displayString, now: start.addingTimeInterval(20))
        #expect(o1 == .correct(finished: false))
        #expect(a1?.seconds == 20)
        #expect(a1?.correct == true)
        let (o2, _) = engine.submit(engine.current.answer.displayString, now: start.addingTimeInterval(45))
        #expect(o2 == .correct(finished: true))
        #expect(engine.isFinished)
    }

    @Test func wrongAnswerCostsCooldownAndNewProblem() throws {
        var engine = try #require(ChallengeEngine(policy: UnlockPolicy(cooldownAfterWrongSeconds: 20), now: start, seed: 2))
        let first = engine.current
        let wrong = AnswerSpec.integer(999_999).displayString
        let (outcome, attempt) = engine.submit(wrong, now: start.addingTimeInterval(10))
        #expect(outcome == .incorrect(answer: first.answer.displayString))
        #expect(attempt?.correct == false)
        #expect(engine.current.id != first.id)
        #expect(engine.isCoolingDown(at: start.addingTimeInterval(29)))
        #expect(engine.submit("1", now: start.addingTimeInterval(29)).0 == .coolingDown)
        // Time for the new problem counts from the end of the cooldown.
        let (o, a) = engine.submit(engine.current.answer.displayString, now: start.addingTimeInterval(45))
        #expect(o == .correct(finished: true))
        #expect(a?.seconds == 15)
    }

    @Test func unreadableIsFree() throws {
        var engine = try #require(ChallengeEngine(policy: UnlockPolicy(cooldownAfterWrongSeconds: 20), now: start, seed: 3))
        let before = engine.current.id
        let (outcome, attempt) = engine.submit("hmm", now: start)
        if case .unreadable = outcome {} else { Issue.record("expected unreadable") }
        #expect(attempt == nil)
        #expect(engine.current.id == before)
        #expect(!engine.isCoolingDown(at: start))
    }

    @Test func statsMedian() {
        var log = StatsLog()
        for (s, ok) in [(10.0, true), (30, true), (20, true), (99, false)] {
            log.record(SolveAttempt(date: start, subjectID: "p", generatorID: "g", difficulty: .standard, seconds: s, correct: ok))
        }
        #expect(log.medianSeconds(generatorID: "g") == 20)
        #expect(log.count(generatorID: "g") == (correct: 3, total: 4))
        #expect(log.medianSeconds(generatorID: "other") == nil)
    }
}

@Suite struct EmergencySkipTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func twentyRapidClicksSkipEarly() {
        var skip = EmergencySkip(openedAt: t0)
        #expect(!skip.isUnlocked(at: t0.addingTimeInterval(5)))
        // 19 clicks aren't enough; the 20th, still within 8 s of the first, is.
        for i in 0..<19 { let fired = skip.tap(at: t0.addingTimeInterval(5 + Double(i) * 0.35)); #expect(!fired) }
        do { let fired = skip.tap(at: t0.addingTimeInterval(5 + 19 * 0.35)); #expect(fired) }
    }

    @Test func slowClicksDoNotCount() {
        var skip = EmergencySkip(openedAt: t0)
        for i in 0..<40 { let fired = skip.tap(at: t0.addingTimeInterval(Double(i) * 0.45)); #expect(!fired) } // 20 taps span > 8 s
    }

    @Test func oneClickWorksAfterLock() {
        var skip = EmergencySkip(openedAt: t0)
        do { let fired = skip.tap(at: t0.addingTimeInterval(59)); #expect(!fired) }
        #expect(skip.isUnlocked(at: t0.addingTimeInterval(60)))
        do { let fired = skip.tap(at: t0.addingTimeInterval(61)); #expect(fired) }
    }

    @Test func stateDecodesWithoutSkipsKey() throws {
        let state = try JSONDecoder().decode(RuntimeState.self, from: Data("{}".utf8))
        #expect(state.emergencySkips.isEmpty && state.grants.isEmpty)
    }
}
