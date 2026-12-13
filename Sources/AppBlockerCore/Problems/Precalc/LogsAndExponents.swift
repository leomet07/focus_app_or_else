import Foundation

private func ipow(_ base: Int, _ exp: Int) -> Int {
    precondition(exp >= 0)
    var r = 1
    for _ in 0..<exp { r *= base }
    return r
}

private func approxEqual(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) <= eps * max(1, abs(a), abs(b)) }

// MARK: - log_b(x + s) + log_b(x + s − k) = n

/// Solve log_b(x + s) + log_b(x + s − k) = n.
/// Built backward: with y = x + s, y(y − k) = bⁿ. Pick y = bⁱ and y − k = bⁿ⁻ⁱ with i > n − i.
/// The quadratic's other root is negative (the product of the roots is −bⁿ), so it's extraneous.
public struct LogEquationGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let base, shift, k, n, answer: Int }

    public let id = "precalc.log-equation"
    public let displayName = "Log equations"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...40; case .hard: 30...55 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let base: Int
        switch difficulty {
        case .easy: base = 2
        case .standard: base = rng.pick([2, 2, 3])
        case .hard: base = rng.pick([2, 3, 5])
        }
        let n: Int
        switch base {
        case 2: n = rng.int(difficulty == .easy ? 3...4 : 3...6)
        case 3: n = rng.int(2...4)
        default: n = rng.int(2...3)
        }
        let i = rng.int((n / 2 + 1)...n) // i > n − i
        let y = ipow(base, i)
        let k = y - ipow(base, n - i)
        let shift = difficulty == .easy ? 0 : rng.int(difficulty == .hard ? -6...6 : -3...3)
        return Instance(base: base, shift: shift, k: k, n: n, answer: y - shift)
    }

    public func render(_ t: Instance) -> ProblemBody {
        let log = "log" + MathFormat.subscript("\(t.base)")
        let lhs = "\(log)(\(MathFormat.linear(1, t.shift))) + \(log)(\(MathFormat.linear(1, t.shift - t.k)))"
        return ProblemBody(prompt: "Solve for x.", math: ["\(lhs) = \(t.n)"], answer: .integer(t.answer))
    }

    public func verify(_ t: Instance) -> Bool {
        let x = Double(t.answer), b = Double(t.base)
        let a1 = x + Double(t.shift), a2 = x + Double(t.shift - t.k)
        guard a1 > 0, a2 > 0, t.k > 0 else { return false }
        guard approxEqual(log(a1) / log(b) + log(a2) / log(b), Double(t.n)) else { return false }
        // Uniqueness: y² − k·y − bⁿ = 0 must have exactly one root with both log arguments positive.
        let disc = Double(t.k * t.k) + 4 * pow(b, Double(t.n))
        let roots = [(Double(t.k) + disc.squareRoot()) / 2, (Double(t.k) - disc.squareRoot()) / 2]
        return roots.filter { $0 > 0 && $0 - Double(t.k) > 0 }.count == 1
    }
}

// MARK: - (B^m)^(p x + q) = (B^n)^(r x + s)

/// Solve a^(px + q) = c^(rx + s), where a and c are powers of the same base (e.g. 9 and 27).
/// Rewritten over the common base: m(px + q) = n(rx + s). Built from a chosen integer x.
public struct ExponentialEquationGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let a, c, m, n, p, q, r, s, answer: Int }

    public let id = "precalc.exp-equation"
    public let displayName = "Exponential equations"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...40; case .hard: 30...55 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        // (base, allowed exponents) so the displayed numbers stay recognizable powers.
        let families: [(Int, ClosedRange<Int>)] = difficulty == .hard
            ? [(2, 1...6), (3, 1...4), (5, 1...3)]
            : [(2, 1...5), (3, 1...3)]
        while true {
            let (base, exps) = rng.pick(families)
            let m = rng.int(exps), n = rng.int(exps)
            guard m != n else { continue }
            let coeffRange = difficulty == .easy ? 1...1 : difficulty == .standard ? 1...2 : 1...3
            let p = rng.int(coeffRange), r = rng.int(coeffRange)
            guard m * p != n * r else { continue } // otherwise not uniquely solvable
            let x = rng.int(-3...5)
            let q = rng.int(-4...4)
            // m(px + q) = n(rx + s)  →  s = (m(px + q) − n·r·x) / n
            let lhs = m * (p * x + q)
            guard (lhs - n * r * x) % n == 0 else { continue }
            let s = (lhs - n * r * x) / n
            guard abs(s) <= 9 else { continue }
            return Instance(a: ipow(base, m), c: ipow(base, n), m: m, n: n, p: p, q: q, r: r, s: s, answer: x)
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        let left = "\(t.a)" + MathFormat.superscript(MathFormat.linear(t.p, t.q))
        let right = "\(t.c)" + MathFormat.superscript(MathFormat.linear(t.r, t.s))
        return ProblemBody(prompt: "Solve for x.", math: ["\(left) = \(right)"], answer: .integer(t.answer))
    }

    public func verify(_ t: Instance) -> Bool {
        // Compare logarithms of both sides (forward, no use of m/n).
        let x = Double(t.answer)
        let lhs = Double(t.p * t.answer + t.q) * log(Double(t.a))
        let rhs = Double(t.r * t.answer + t.s) * log(Double(t.c))
        guard approxEqual(lhs, rhs) else { return false }
        // Unique solution: the x-coefficients differ after taking logs.
        return !approxEqual(Double(t.p) * log(Double(t.a)), Double(t.r) * log(Double(t.c))) && x.isFinite
    }
}

// MARK: - Evaluate a sum of logs

/// Evaluate e.g. log₃(81) − log₂(1/8) + 2 ln(e³). Every term is an exact power of its base.
public struct LogEvaluationGenerator: InstanceProblemGenerator {
    public struct Term: Sendable {
        /// 0 means e (natural log).
        let base: Int
        let power: Int
        let coefficient: Int
    }

    public struct Instance: Sendable { let terms: [Term] }

    public let id = "precalc.log-eval"
    public let displayName = "Evaluating logs"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 10...25; case .standard: 15...30; case .hard: 20...40 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let count = difficulty == .easy ? 2 : 3
        var terms: [Term] = []
        var usedBases: Set<Int> = []
        while terms.count < count {
            let base = rng.pick([2, 3, 5, 10, 0])
            guard !usedBases.contains(base) else { continue }
            let maxPower: Int = switch base { case 2: 7; case 3: 5; case 5: 4; case 10: 4; default: 5 }
            let power = rng.int((difficulty == .easy ? 0 : -3)...maxPower)
            guard power != 0, power != 1 else { continue }
            let coefficient = rng.sign() * rng.int(difficulty == .easy ? 1...1 : difficulty == .standard ? 1...2 : 1...3)
            usedBases.insert(base)
            terms.append(Term(base: base, power: power, coefficient: coefficient))
        }
        return Instance(terms: terms)
    }

    private func argument(_ t: Term) -> String {
        if t.base == 0 {
            let e = "e" + MathFormat.superscript("\(abs(t.power))")
            return t.power < 0 ? "1/\(e)" : e
        }
        if t.base == 10, t.power < 0 {
            return "0." + String(repeating: "0", count: -t.power - 1) + "1" // 10⁻² → 0.01
        }
        let magnitude = ipow(t.base, abs(t.power))
        return t.power < 0 ? "1/\(magnitude)" : "\(magnitude)"
    }

    private func function(_ t: Term) -> String {
        switch t.base {
        case 0: "ln"
        case 10: "log"
        default: "log" + MathFormat.subscript("\(t.base)")
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        let expression = MathFormat.signedTerms(t.terms.map { ($0.coefficient, "\(function($0))(\(argument($0)))") })
        let answer = t.terms.reduce(0) { $0 + $1.coefficient * $1.power }
        var prompt = "Evaluate."
        if t.terms.contains(where: { $0.base == 10 }) { prompt += " (log means log₁₀.)" }
        return ProblemBody(prompt: prompt, math: [expression], answer: .integer(answer))
    }

    public func verify(_ t: Instance) -> Bool {
        // Recompute from the *displayed* arguments numerically.
        var total = 0.0
        for term in t.terms {
            let value: Double = term.base == 0 ? exp(Double(term.power)) : pow(Double(term.base), Double(term.power))
            let logBase = term.base == 0 ? 1.0 : log(Double(term.base))
            total += Double(term.coefficient) * log(value) / logBase
        }
        let answer = t.terms.reduce(0) { $0 + $1.coefficient * $1.power }
        return approxEqual(total, Double(answer), 1e-9)
    }
}
