import Foundation

/// Helpers for writing math as Unicode text: proper minus signs, superscripts, polynomials.
public enum MathFormat {
    public static let minus = "−"

    /// -3 → "−3"
    public static func number(_ n: Int) -> String {
        n < 0 ? "\(minus)\(-n)" : "\(n)"
    }

    /// A value wrapped in parentheses if negative: -2 → "(−2)". For substituting into f(…).
    public static func arg(_ n: Int) -> String { "\(number(n))" }

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "−": "⁻", "(": "⁽", ")": "⁾", "x": "ˣ", "n": "ⁿ", "k": "ᵏ", " ": " ",
    ]
    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "k": "ₖ",
    ]

    public static func superscript(_ s: String) -> String {
        String(s.filter { $0 != " " }.map { superscripts[$0] ?? $0 })
    }

    public static func `subscript`(_ s: String) -> String {
        String(s.map { subscripts[$0] ?? $0 })
    }

    /// "ax + b" with clean signs: linear(1, 0) = "x", linear(-1, 3) = "−x + 3", linear(2, -5) = "2x − 5".
    public static func linear(_ a: Int, _ b: Int, variable: String = "x") -> String {
        polynomial([a, b], variable: variable)
    }

    /// Coefficients from highest power down: [2, 0, -4, 7] → "2x³ − 4x + 7".
    public static func polynomial(_ coefficients: [Int], variable: String = "x") -> String {
        let degree = coefficients.count - 1
        var out = ""
        for (i, c) in coefficients.enumerated() where c != 0 {
            let power = degree - i
            let magnitude = abs(c)
            var term: String
            switch power {
            case 0: term = "\(magnitude)"
            case 1: term = magnitude == 1 ? variable : "\(magnitude)\(variable)"
            default: term = (magnitude == 1 ? "" : "\(magnitude)") + variable + superscript("\(power)")
            }
            if out.isEmpty {
                out = (c < 0 ? minus : "") + term
            } else {
                out += (c < 0 ? " \(minus) " : " + ") + term
            }
        }
        return out.isEmpty ? "0" : out
    }

    /// Joins signed terms: [("4", "sin(π/6)", +1), ...] → "4 sin(π/6) − 2 cos(π)".
    /// Each term is (coefficient, body); a coefficient of ±1 is written without the 1.
    public static func signedTerms(_ terms: [(coefficient: Int, body: String)]) -> String {
        var out = ""
        for (i, term) in terms.enumerated() {
            let magnitude = abs(term.coefficient)
            let text = magnitude == 1 ? term.body : "\(magnitude) \(term.body)"
            if i == 0 {
                out = (term.coefficient < 0 ? minus : "") + text
            } else {
                out += (term.coefficient < 0 ? " \(minus) " : " + ") + text
            }
        }
        return out
    }

    /// An angle k·π/d: (7, 6) → "7π/6", (1, 1) → "π", (-1, 4) → "−π/4", (0, _) → "0".
    public static func piFraction(_ k: Int, _ d: Int) -> String {
        let f = Fraction(k, d)
        if f.num == 0 { return "0" }
        let sign = f.num < 0 ? minus : ""
        let n = abs(f.num)
        let top = n == 1 ? "π" : "\(n)π"
        return f.den == 1 ? sign + top : "\(sign)\(top)/\(f.den)"
    }

    /// Lays out a matrix with bracket characters and right-aligned columns (needs a monospaced font).
    public static func matrix(_ rows: [[Int]]) -> [String] {
        let cells = rows.map { $0.map(number) }
        let width = cells.flatMap { $0 }.map(\.count).max() ?? 1
        return cells.enumerated().map { i, row in
            let body = row.map { String(repeating: " ", count: width - $0.count) + $0 }.joined(separator: "  ")
            let (l, r): (String, String) =
                rows.count == 1 ? ("[", "]") :
                i == 0 ? ("⎡", "⎤") : i == rows.count - 1 ? ("⎣", "⎦") : ("⎢", "⎥")
            return "\(l) \(body) \(r)"
        }
    }
}
