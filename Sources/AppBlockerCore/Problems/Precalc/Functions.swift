import Foundation

// MARK: - Composition

/// f(x) = ax + b, g(x) = cx² + d. Evaluate compositions like f(g(−2)) − g(f(1)).
public struct CompositionGenerator: InstanceProblemGenerator {
    public enum Shape: Sendable { case fOfG, difference, triple }
    public struct Instance: Sendable { let a, b, c, d, p, q: Int; let shape: Shape }

    public let id = "precalc.composition"
    public let displayName = "Function composition"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 10...25; case .standard: 20...40; case .hard: 30...55 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let shape: Shape = switch difficulty { case .easy: .fOfG; case .standard: .difference; case .hard: .triple }
        return Instance(
            a: rng.nonzero(-4...4), b: rng.int(-6...6),
            c: difficulty == .easy ? 1 : rng.pick([1, 2, -1]), d: rng.int(-5...5),
            p: rng.int(-3...3), q: rng.int(-3...3), shape: shape
        )
    }

    private func f(_ t: Instance, _ x: Int) -> Int { t.a * x + t.b }
    private func g(_ t: Instance, _ x: Int) -> Int { t.c * x * x + t.d }

    private func value(_ t: Instance) -> Int {
        switch t.shape {
        case .fOfG: f(t, g(t, t.p))
        case .difference: f(t, g(t, t.p)) - g(t, f(t, t.q))
        case .triple: f(t, f(t, g(t, t.p))) - g(t, f(t, t.q))
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        let p = MathFormat.number(t.p), q = MathFormat.number(t.q)
        let ask = switch t.shape {
        case .fOfG: "f(g(\(p)))"
        case .difference: "f(g(\(p))) − g(f(\(q)))"
        case .triple: "f(f(g(\(p)))) − g(f(\(q)))"
        }
        return ProblemBody(
            prompt: "Let f and g be defined as below. Find \(ask).",
            math: ["f(x) = \(MathFormat.linear(t.a, t.b))", "g(x) = \(MathFormat.polynomial([t.c, 0, t.d]))"],
            answer: .integer(value(t))
        )
    }

    public func verify(_ t: Instance) -> Bool {
        // Recompute with closures built from the displayed coefficients.
        let f: (Double) -> Double = { Double(t.a) * $0 + Double(t.b) }
        let g: (Double) -> Double = { Double(t.c) * $0 * $0 + Double(t.d) }
        let p = Double(t.p), q = Double(t.q)
        let v: Double = switch t.shape {
        case .fOfG: f(g(p))
        case .difference: f(g(p)) - g(f(q))
        case .triple: f(f(g(p))) - g(f(q))
        }
        return v == Double(value(t))
    }
}

// MARK: - Inverse of a linear-fractional function

/// f(x) = (ax + b)/(cx + d). Find f⁻¹(y₀). Built from an integer x₀ with f(x₀) = y₀; ad − bc ≠ 0
/// makes f one-to-one, so the answer is unique.
public struct InverseValueGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let a, b, c, d, y, answer: Int }

    public let id = "precalc.inverse-value"
    public let displayName = "Inverse functions"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 25...45; case .hard: 30...60 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        while true {
            let x0 = rng.int(difficulty == .easy ? -3...5 : -6...8)
            let c = difficulty == .easy ? 1 : rng.pick([1, 1, 2, -1])
            let d = rng.nonzero(-6...6)
            let denominator = c * x0 + d
            guard denominator != 0 else { continue }
            // y₀ = 0 would just mean "where is the numerator zero?", which is too easy.
            let y0 = rng.nonzero(difficulty == .hard ? -8...8 : -5...6)
            let a = rng.nonzero(difficulty == .easy ? 1...4 : -5...5)
            let b = y0 * denominator - a * x0
            guard abs(b) <= (difficulty == .hard ? 20 : 12), a * d - b * c != 0, b != 0 else { continue }
            return Instance(a: a, b: b, c: c, d: d, y: y0, answer: x0)
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        ProblemBody(
            prompt: "Find f⁻¹(\(MathFormat.number(t.y))).",
            math: ["f(x) = (\(MathFormat.linear(t.a, t.b))) / (\(MathFormat.linear(t.c, t.d)))"],
            answer: .integer(t.answer)
        )
    }

    public func verify(_ t: Instance) -> Bool {
        let x = Double(t.answer)
        let denominator = Double(t.c) * x + Double(t.d)
        guard denominator != 0, t.a * t.d - t.b * t.c != 0 else { return false }
        return (Double(t.a) * x + Double(t.b)) / denominator == Double(t.y)
    }
}

// MARK: - Vertex

/// Max/min value of ax² + bx + c, built from vertex form a(x − h)² + k.
public struct VertexGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let a, h, k: Int }

    public let id = "precalc.vertex"
    public let displayName = "Max/min of a quadratic"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...35; case .hard: 25...45 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let aMax = switch difficulty { case .easy: 1; case .standard: 3; case .hard: 4 }
        let hMax = difficulty == .hard ? 7 : 5
        return Instance(a: rng.nonzero(-aMax...aMax), h: rng.nonzero(-hMax...hMax), k: rng.int(-15...15))
    }

    public func render(_ t: Instance) -> ProblemBody {
        let b = -2 * t.a * t.h, c = t.a * t.h * t.h + t.k
        let kind = t.a < 0 ? "maximum" : "minimum"
        return ProblemBody(
            prompt: "Find the \(kind) value of f.",
            math: ["f(x) = \(MathFormat.polynomial([t.a, b, c]))"],
            answer: .integer(t.k)
        )
    }

    public func verify(_ t: Instance) -> Bool {
        let a = Double(t.a), b = Double(-2 * t.a * t.h), c = Double(t.a * t.h * t.h + t.k)
        let f: (Double) -> Double = { a * $0 * $0 + b * $0 + c }
        let vertexX = -b / (2 * a)
        let extreme = f(vertexX)
        // Really an extremum of the right kind, and equal to the answer.
        let neighbors = [f(vertexX - 1), f(vertexX + 1)]
        let rightKind = t.a < 0 ? neighbors.allSatisfy { $0 < extreme } : neighbors.allSatisfy { $0 > extreme }
        return rightKind && abs(extreme - Double(t.k)) < 1e-9
    }
}
