import Foundation

/// Evaluates a polynomial (coefficients high → low) with Horner's rule.
func evaluate(_ coefficients: [Int], at x: Int) -> Int {
    coefficients.reduce(0) { $0 * x + $1 }
}

/// Multiplies polynomials (coefficients high → low).
func multiply(_ p: [Int], _ q: [Int]) -> [Int] {
    var out = Array(repeating: 0, count: p.count + q.count - 1)
    for (i, a) in p.enumerated() {
        for (j, b) in q.enumerated() { out[i + j] += a * b }
    }
    return out
}

// MARK: - Remainder theorem

/// Remainder of p(x) ÷ (x − a). Answer p(a).
public struct RemainderTheoremGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let coefficients: [Int]; let a: Int }

    public let id = "precalc.remainder"
    public let displayName = "Remainder theorem"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...40; case .hard: 30...55 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let degree = difficulty == .hard ? 4 : 3
        let a = rng.sign() * rng.int(difficulty == .easy ? 1...2 : 2...3)
        var coefficients = [rng.sign() * rng.int(1...(difficulty == .easy ? 1 : 3))]
        for _ in 0..<degree {
            coefficients.append(rng.int(-9...9))
        }
        if coefficients.last == 0 { coefficients[degree] = rng.nonzero(-9...9) }
        return Instance(coefficients: coefficients, a: a)
    }

    public func render(_ t: Instance) -> ProblemBody {
        let divisor = MathFormat.linear(1, -t.a)
        return ProblemBody(
            prompt: "Find the remainder when p(x) is divided by (\(divisor)).",
            math: ["p(x) = \(MathFormat.polynomial(t.coefficients))"],
            answer: .integer(evaluate(t.coefficients, at: t.a))
        )
    }

    public func verify(_ t: Instance) -> Bool {
        // Polynomial long division by (x − a), done longhand rather than via evaluation.
        var remainder = t.coefficients.map(Double.init)
        let divisor = [1.0, -Double(t.a)]
        while remainder.count >= divisor.count {
            let factor = remainder[0] / divisor[0]
            for i in 0..<divisor.count { remainder[i] -= factor * divisor[i] }
            remainder.removeFirst()
        }
        return remainder.count == 1 && remainder[0] == Double(evaluate(t.coefficients, at: t.a))
    }
}

// MARK: - Largest / smallest zero

/// Largest (or smallest) real zero of a monic cubic with distinct integer roots.
/// Needs the rational root test plus synthetic division (or a lucky first guess).
public struct PolynomialZeroGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let roots: [Int]; let askLargest: Bool }

    public let id = "precalc.poly-zero"
    public let displayName = "Zeros of a cubic"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 20...40; case .standard: 30...55; case .hard: 40...60 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let range = difficulty == .easy ? -3...3 : difficulty == .standard ? -4...5 : -6...6
        var roots: Set<Int> = []
        while roots.count < 3 {
            let r = rng.int(range)
            // Keep 0 out so the constant term isn't 0 (that gives the factoring away).
            if r != 0 { roots.insert(r) }
        }
        return Instance(roots: roots.sorted(), askLargest: rng.bool())
    }

    func coefficients(_ t: Instance) -> [Int] {
        t.roots.reduce([1]) { multiply($0, [1, -$1]) }
    }

    public func render(_ t: Instance) -> ProblemBody {
        ProblemBody(
            prompt: "Find the \(t.askLargest ? "largest" : "smallest") real zero of p.",
            math: ["p(x) = \(MathFormat.polynomial(coefficients(t)))"],
            answer: .integer(t.askLargest ? t.roots.max()! : t.roots.min()!)
        )
    }

    public func verify(_ t: Instance) -> Bool {
        let c = coefficients(t)
        guard c.count == 4 else { return false }
        // Scan for sign changes to find every real zero numerically; all must be at our integers.
        let p: (Double) -> Double = { x in c.reduce(0.0) { $0 * x + Double($1) } }
        var zeros: [Double] = []
        var x = -50.0
        while x < 50 {
            let next = x + 0.25
            if p(x) == 0 { zeros.append(x) } else if p(x) * p(next) < 0 {
                var (lo, hi) = (x, next)
                for _ in 0..<60 { let mid = (lo + hi) / 2; if p(lo) * p(mid) <= 0 { hi = mid } else { lo = mid } }
                zeros.append((lo + hi) / 2)
            }
            x = next
        }
        let expected = t.askLargest ? Double(t.roots.max()!) : Double(t.roots.min()!)
        let found = t.askLargest ? zeros.max() : zeros.min()
        return zeros.count == 3 && found.map { abs($0 - expected) < 1e-6 } == true
    }
}

// MARK: - Arithmetic / geometric sums

public struct SeriesGenerator: InstanceProblemGenerator {
    public enum Kind: Sendable {
        /// Σ_{k=1}^{n} (a·k + b)
        case arithmetic(a: Int, b: Int, n: Int)
        /// Σ_{k=0}^{n} c·rᵏ
        case geometric(c: Int, r: Int, n: Int)
    }

    public struct Instance: Sendable { let kind: Kind }

    public let id = "precalc.series"
    public let displayName = "Arithmetic & geometric sums"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...40; case .hard: 25...50 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        if difficulty != .easy && rng.int(0...2) == 0 {
            let r = rng.pick(difficulty == .hard ? [2, 3, -2] : [2, 3])
            let n = abs(r) == 3 ? rng.int(3...4) : rng.int(4...(difficulty == .hard ? 7 : 5))
            return Instance(kind: .geometric(c: rng.int(1...3), r: r, n: n))
        }
        let n = rng.int(difficulty == .easy ? 5...8 : difficulty == .standard ? 8...15 : 12...20)
        return Instance(kind: .arithmetic(a: rng.nonzero(-5...6), b: rng.int(-7...7), n: n))
    }

    public func render(_ t: Instance) -> ProblemBody {
        switch t.kind {
        case let .arithmetic(a, b, n):
            let sum = a * n * (n + 1) / 2 + b * n
            return ProblemBody(
                prompt: "Find the sum.",
                math: ["Σ (\(MathFormat.linear(a, b, variable: "k")))   for k = 1, 2, …, \(n)"],
                answer: .integer(sum)
            )
        case let .geometric(c, r, n):
            // c·(rⁿ⁺¹ − 1)/(r − 1)
            var power = 1
            for _ in 0...n { power *= r }
            let sum = c * (power - 1) / (r - 1)
            let rText = r < 0 ? "(\(MathFormat.number(r)))" : "\(r)"
            let term = (c == 1 ? "" : "\(c)·") + rText + "ᵏ"
            return ProblemBody(
                prompt: "Find the sum.",
                math: ["Σ \(term)   for k = 0, 1, …, \(n)"],
                answer: .integer(sum)
            )
        }
    }

    public func verify(_ t: Instance) -> Bool {
        guard case let .integer(answer) = render(t).answer else { return false }
        var total = 0
        switch t.kind {
        case let .arithmetic(a, b, n):
            for k in 1...n { total += a * k + b }
        case let .geometric(c, r, n):
            var p = 1
            for _ in 0...n { total += c * p; p *= r }
        }
        return total == answer
    }
}
