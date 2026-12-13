import Foundation

/// Evaluate a sum like 4 sin(7π/6) + 2 cos(π/3) − tan(3π/4) using exact unit-circle values.
/// Terms are only used when their value is rational (e.g. sin(π/6) = 1/2, tan²(π/3) = 3), and each
/// coefficient is a multiple of the value's denominator, so the answer is an integer.
public struct TrigExactGenerator: InstanceProblemGenerator {
    public enum Function: String, CaseIterable, Sendable {
        case sin, cos, tan, sec, csc, cot

        func value(_ x: Double) -> Double {
            switch self {
            case .sin: Foundation.sin(x)
            case .cos: Foundation.cos(x)
            case .tan: Foundation.tan(x)
            case .sec: 1 / Foundation.cos(x)
            case .csc: 1 / Foundation.sin(x)
            case .cot: Foundation.cos(x) / Foundation.sin(x)
            }
        }
    }

    public struct Term: Sendable {
        let function: Function
        let squared: Bool
        /// Angle = k·π/d.
        let k: Int
        let d: Int
        let coefficient: Int
        let exactValue: Fraction
    }

    public struct Instance: Sendable { let terms: [Term] }

    public let id = "precalc.trig-exact"
    public let displayName = "Exact trig values"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...45; case .hard: 30...60 }
    }

    /// The exact value of the term if it's rational with a small denominator, else nil.
    /// Rejects undefined values (tan(π/2) etc.), which come out as huge or infinite doubles.
    static func exactValue(_ f: Function, squared: Bool, k: Int, d: Int) -> Fraction? {
        let x = Double(k) * .pi / Double(d)
        if [.tan, .sec].contains(f), abs(Foundation.cos(x)) < 1e-9 { return nil }
        if [.csc, .cot].contains(f), abs(Foundation.sin(x)) < 1e-9 { return nil }
        var v = f.value(x)
        if squared { v *= v }
        return Fraction.recognize(v, denominators: [1, 2, 3, 4])
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let functions: [Function] = difficulty == .hard ? Function.allCases : [.sin, .cos, .tan]
        let count = difficulty == .easy ? 2 : 3
        let kRange: (Int) -> ClosedRange<Int> = { d in
            difficulty == .hard ? (-2 * d)...(4 * d - 1) : 1...(2 * d - 1)
        }
        var terms: [Term] = []
        var usedFunctions: Set<Function> = []
        while terms.count < count {
            let f = rng.pick(functions)
            guard !usedFunctions.contains(f) || usedFunctions.count >= functions.count else { continue }
            let d = rng.pick([2, 3, 4, 6])
            let k = rng.int(kRange(d))
            guard k % d != 0 || difficulty == .easy else { continue } // avoid too many plain 0/π
            guard Fraction.gcd(abs(k), d) == 1 || k == 0 else { continue } // keep angles in lowest terms
            let squared = difficulty == .hard && rng.int(0...2) == 0
            guard let value = Self.exactValue(f, squared: squared, k: k, d: d), value.num != 0 else { continue }
            let coefficient = rng.sign() * value.den * rng.int(1...(value.den == 1 ? 3 : 2))
            usedFunctions.insert(f)
            terms.append(Term(function: f, squared: squared, k: k, d: d, coefficient: coefficient, exactValue: value))
        }
        return Instance(terms: terms)
    }

    private func answer(_ t: Instance) -> Int {
        let total = t.terms.reduce(Fraction(0)) { $0 + Fraction($1.coefficient) * $1.exactValue }
        precondition(total.isInteger)
        return total.num
    }

    public func render(_ t: Instance) -> ProblemBody {
        let expression = MathFormat.signedTerms(t.terms.map { term in
            let name = term.function.rawValue + (term.squared ? "²" : "")
            return (term.coefficient, "\(name)(\(MathFormat.piFraction(term.k, term.d)))")
        })
        return ProblemBody(prompt: "Evaluate exactly.", math: [expression], answer: .integer(answer(t)))
    }

    public func verify(_ t: Instance) -> Bool {
        let numeric = t.terms.reduce(0.0) { sum, term in
            var v = term.function.value(Double(term.k) * .pi / Double(term.d))
            if term.squared { v *= v }
            return sum + Double(term.coefficient) * v
        }
        return abs(numeric - Double(answer(t))) < 1e-6
    }
}
