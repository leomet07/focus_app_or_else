import Foundation

/// An exact rational number, always stored reduced with a positive denominator.
public struct Fraction: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let num: Int
    public let den: Int

    public init(_ num: Int, _ den: Int = 1) {
        precondition(den != 0, "zero denominator")
        let g = Fraction.gcd(abs(num), abs(den))
        let sign = den < 0 ? -1 : 1
        self.num = sign * num / max(g, 1)
        self.den = sign * den / max(g, 1)
    }

    private enum CodingKeys: String, CodingKey { case num, den }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let n = try c.decode(Int.self, forKey: .num)
        let d = try c.decode(Int.self, forKey: .den)
        guard d != 0 else {
            throw DecodingError.dataCorruptedError(forKey: .den, in: c, debugDescription: "zero denominator")
        }
        self.init(n, d)
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    public var isInteger: Bool { den == 1 }
    public var doubleValue: Double { Double(num) / Double(den) }

    public var description: String { den == 1 ? "\(num)" : "\(num)/\(den)" }

    public static func + (a: Fraction, b: Fraction) -> Fraction { Fraction(a.num * b.den + b.num * a.den, a.den * b.den) }
    public static func - (a: Fraction, b: Fraction) -> Fraction { Fraction(a.num * b.den - b.num * a.den, a.den * b.den) }
    public static func * (a: Fraction, b: Fraction) -> Fraction { Fraction(a.num * b.num, a.den * b.den) }
    public static func / (a: Fraction, b: Fraction) -> Fraction { Fraction(a.num * b.den, a.den * b.num) }
    public static prefix func - (a: Fraction) -> Fraction { Fraction(-a.num, a.den) }
    public static func < (a: Fraction, b: Fraction) -> Bool { a.num * b.den < b.num * a.den }

    /// The fraction exactly equal to `value` with a denominator in `denominators`, if there is one
    /// (within floating-point noise). Used to turn e.g. sin(π/6) = 0.5 into 1/2.
    public static func recognize(_ value: Double, denominators: [Int] = [1, 2, 3, 4]) -> Fraction? {
        guard value.isFinite, abs(value) < 1e6 else { return nil }
        for d in denominators {
            let scaled = value * Double(d)
            let n = scaled.rounded()
            if abs(scaled - n) < 1e-9 { return Fraction(Int(n), d) }
        }
        return nil
    }
}
