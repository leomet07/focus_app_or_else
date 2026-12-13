import Foundation

public enum GradeResult: Equatable, Sendable {
    case correct
    case incorrect
    /// Couldn't parse the input. Not counted as wrong, so a typo doesn't cost a cooldown.
    case unreadable(String)
}

public enum AnswerGrader {
    public static func grade(_ input: String, against spec: AnswerSpec) -> GradeResult {
        let text = normalize(input)
        guard !text.isEmpty else { return .unreadable("Type an answer first.") }

        switch spec {
        case let .integer(n):
            guard let value = parseNumber(text) else { return .unreadable("Enter a number, like 4 or −3.") }
            return value.exact == Fraction(n) ? .correct : .incorrect

        case let .rational(target):
            guard let value = parseNumber(text) else { return .unreadable("Enter a number or fraction, like 3/4.") }
            if value.exact == target { return .correct }
            // Accept a correctly rounded decimal with at least 2 places (e.g. 0.33 for 1/3).
            if value.decimalPlaces >= 2 {
                let halfUlp = 0.5 * pow(10, -Double(value.decimalPlaces)) + 1e-12
                if abs(value.exact.doubleValue - target.doubleValue) <= halfUlp { return .correct }
            }
            return .incorrect

        case let .decimal(target, tolerance):
            guard let value = parseNumber(text) else { return .unreadable("Enter a number.") }
            return abs(value.exact.doubleValue - target) <= tolerance ? .correct : .incorrect

        case let .set(items):
            let parts = splitList(text)
            guard parts.allSatisfy({ parseNumber($0) != nil }) else {
                return .unreadable("Enter numbers separated by commas, like 2, −3.")
            }
            guard parts.count == items.count else { return .incorrect }
            // Each expected item must be matched by a distinct input part.
            var remaining = parts
            for item in items {
                guard let i = remaining.firstIndex(where: { grade($0, against: item) == .correct }) else { return .incorrect }
                remaining.remove(at: i)
            }
            return .correct

        case let .choice(options, correct):
            if let index = choiceIndex(text, optionCount: options.count) {
                return index == correct ? .correct : .incorrect
            }
            if let i = options.firstIndex(where: { normalize($0) == text }) {
                return i == correct ? .correct : .incorrect
            }
            return .unreadable("Enter the letter of your choice.")
        }
    }

    // MARK: - Parsing

    struct ParsedNumber: Equatable {
        var exact: Fraction
        /// Digits after the decimal point in the input (0 for integers and fractions).
        var decimalPlaces: Int
    }

    /// Lowercases, unifies minus signs, removes spaces, and strips a leading "x =" / "answer:".
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        for dash in ["−", "–", "—", "﹣", "－"] { t = t.replacingOccurrences(of: dash, with: "-") }
        t = t.replacingOccurrences(of: "⁄", with: "/").replacingOccurrences(of: "÷", with: "/")
        t = t.filter { !$0.isWhitespace }
        for prefix in ["answer:", "answer=", "ans="] where t.hasPrefix(prefix) {
            t.removeFirst(prefix.count)
        }
        // "x=4", "y=-2"
        if t.count >= 2, let first = t.first, first.isLetter, t.dropFirst().first == "=" {
            t.removeFirst(2)
        }
        return t
    }

    static func parseNumber(_ raw: String) -> ParsedNumber? {
        let s = normalize(raw)
        if let slash = s.firstIndex(of: "/") {
            guard let n = Int(s[..<slash]), let d = Int(s[s.index(after: slash)...]), d != 0 else { return nil }
            return ParsedNumber(exact: Fraction(n, d), decimalPlaces: 0)
        }
        if let n = Int(s) { return ParsedNumber(exact: Fraction(n), decimalPlaces: 0) }
        return parseDecimal(s)
    }

    /// "0.75" → 3/4 exactly, "-.5" → -1/2. At most 9 decimal places.
    private static func parseDecimal(_ s: String) -> ParsedNumber? {
        var body = Substring(s)
        var sign = 1
        if body.first == "-" { sign = -1; body = body.dropFirst() } else if body.first == "+" { body = body.dropFirst() }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let whole = parts[0], frac = parts[1]
        guard !(whole.isEmpty && frac.isEmpty), frac.count <= 9,
              whole.allSatisfy(\.isASCII), whole.allSatisfy(\.isNumber),
              frac.allSatisfy(\.isASCII), frac.allSatisfy(\.isNumber),
              let w = whole.isEmpty ? 0 : Int(whole), let f = frac.isEmpty ? 0 : Int(frac)
        else { return nil }
        var scale = 1
        for _ in 0..<frac.count { scale *= 10 }
        return ParsedNumber(exact: Fraction(sign * (w * scale + f), scale), decimalPlaces: frac.count)
    }

    static func splitList(_ s: String) -> [String] {
        var t = s
        for sep in [";", "or", "and"] { t = t.replacingOccurrences(of: sep, with: ",") }
        return t.split(separator: ",").map { normalize(String($0)) }.filter { !$0.isEmpty }
    }

    private static func choiceIndex(_ s: String, optionCount: Int) -> Int? {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: "()."))
        if t.count == 1, let c = t.unicodeScalars.first, ("a"..."z").contains(Character(c)) {
            let i = Int(c.value) - Int(UnicodeScalar("a").value)
            return i < optionCount ? i : nil
        }
        return nil
    }
}
