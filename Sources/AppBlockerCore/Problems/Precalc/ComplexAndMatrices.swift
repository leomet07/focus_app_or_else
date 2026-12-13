import Foundation

// MARK: - Complex numbers

/// Either |z·w|² or the real part of z·w̄, with z = a + bi and w = c + di.
public struct ComplexNumberGenerator: InstanceProblemGenerator {
    public enum Ask: Sendable { case modulusSquaredOfProduct, realPartOfProductWithConjugate, imaginaryPartOfSquare }
    public struct Instance: Sendable { let a, b, c, d: Int; let ask: Ask }

    public let id = "precalc.complex"
    public let displayName = "Complex numbers"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 15...30; case .standard: 20...40; case .hard: 25...50 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        let r = difficulty == .easy ? 1...4 : difficulty == .standard ? 1...6 : 2...9
        let ask: Ask = difficulty == .easy
            ? rng.pick([.realPartOfProductWithConjugate, .imaginaryPartOfSquare])
            : rng.pick([.modulusSquaredOfProduct, .realPartOfProductWithConjugate, .imaginaryPartOfSquare])
        return Instance(
            a: rng.sign() * rng.int(r), b: rng.sign() * rng.int(r),
            c: rng.sign() * rng.int(r), d: rng.sign() * rng.int(r), ask: ask
        )
    }

    private func complex(_ re: Int, _ im: Int) -> String {
        let i = abs(im) == 1 ? "i" : "\(abs(im))i"
        return "\(MathFormat.number(re)) \(im < 0 ? "−" : "+") \(i)"
    }

    private func answer(_ t: Instance) -> Int {
        switch t.ask {
        case .modulusSquaredOfProduct: (t.a * t.a + t.b * t.b) * (t.c * t.c + t.d * t.d)
        case .realPartOfProductWithConjugate: t.a * t.c + t.b * t.d
        case .imaginaryPartOfSquare: 2 * t.a * t.b
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        let z = complex(t.a, t.b), w = complex(t.c, t.d)
        switch t.ask {
        case .modulusSquaredOfProduct:
            return ProblemBody(prompt: "Let z = \(z) and w = \(w). Find |z·w|².", math: ["|(\(z))(\(w))|²"], answer: .integer(answer(t)))
        case .realPartOfProductWithConjugate:
            return ProblemBody(prompt: "Find the real part.", math: ["(\(z))(\(complex(t.c, -t.d)))"], answer: .integer(answer(t)))
        case .imaginaryPartOfSquare:
            return ProblemBody(prompt: "Find the imaginary part (the coefficient of i).", math: ["(\(z))²"], answer: .integer(answer(t)))
        }
    }

    public func verify(_ t: Instance) -> Bool {
        // Multiply out with (re, im) pairs.
        func mul(_ x: (Double, Double), _ y: (Double, Double)) -> (Double, Double) {
            (x.0 * y.0 - x.1 * y.1, x.0 * y.1 + x.1 * y.0)
        }
        let z = (Double(t.a), Double(t.b)), w = (Double(t.c), Double(t.d))
        let v: Double = switch t.ask {
        case .modulusSquaredOfProduct: { let p = mul(z, w); return p.0 * p.0 + p.1 * p.1 }()
        case .realPartOfProductWithConjugate: mul(z, (w.0, -w.1)).0
        case .imaginaryPartOfSquare: mul(z, z).1
        }
        return v == Double(answer(t))
    }
}

// MARK: - Determinants

/// det of a 2×2 (easy) or 3×3 with a few zeros (standard: more zeros, hard: fewer).
public struct DeterminantGenerator: InstanceProblemGenerator {
    public struct Instance: Sendable { let rows: [[Int]] }

    public let id = "precalc.determinant"
    public let displayName = "Determinants"
    public init() {}

    public func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> {
        switch d { case .easy: 10...25; case .standard: 25...50; case .hard: 35...60 }
    }

    public func instance(difficulty: Difficulty, rng: inout SeededRNG) -> Instance {
        if difficulty == .easy {
            return Instance(rows: (0..<2).map { _ in (0..<2).map { _ in rng.int(-9...9) } })
        }
        let zeros = difficulty == .standard ? rng.int(3...4) : rng.int(1...2)
        while true {
            var cells = (0..<9).map { _ in rng.nonzero(-5...5) }
            var zeroPositions: Set<Int> = []
            while zeroPositions.count < zeros { zeroPositions.insert(rng.int(0...8)) }
            for p in zeroPositions { cells[p] = 0 }
            let rows = [Array(cells[0..<3]), Array(cells[3..<6]), Array(cells[6..<9])]
            // Skip matrices with an all-zero row/column (determinant is obviously 0).
            let hasZeroLine = rows.contains { $0.allSatisfy { $0 == 0 } }
                || (0..<3).contains { c in rows.allSatisfy { $0[c] == 0 } }
            if !hasZeroLine { return Instance(rows: rows) }
        }
    }

    static func cofactorDeterminant(_ m: [[Int]]) -> Int {
        if m.count == 2 { return m[0][0] * m[1][1] - m[0][1] * m[1][0] }
        return (0..<m.count).reduce(0) { sum, j in
            let minor = m.dropFirst().map { row in row.enumerated().filter { $0.offset != j }.map(\.element) }
            let sign = j.isMultiple(of: 2) ? 1 : -1
            return sum + sign * m[0][j] * cofactorDeterminant(Array(minor))
        }
    }

    public func render(_ t: Instance) -> ProblemBody {
        ProblemBody(
            prompt: "Find det(A).",
            math: MathFormat.matrix(t.rows).enumerated().map { i, line in
                (i == t.rows.count / 2 ? "A = " : "    ") + line
            },
            answer: .integer(Self.cofactorDeterminant(t.rows))
        )
    }

    public func verify(_ t: Instance) -> Bool {
        // Gaussian elimination with partial pivoting, independent of the cofactor expansion.
        var m = t.rows.map { $0.map(Double.init) }
        let n = m.count
        var det = 1.0
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), m[pivot][col] != 0 else {
                return Self.cofactorDeterminant(t.rows) == 0
            }
            if pivot != col { m.swapAt(pivot, col); det = -det }
            det *= m[col][col]
            for r in (col + 1)..<n {
                let factor = m[r][col] / m[col][col]
                for c in col..<n { m[r][c] -= factor * m[col][c] }
            }
        }
        return abs(det - Double(Self.cofactorDeterminant(t.rows))) < 1e-6
    }
}
