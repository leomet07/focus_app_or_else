import Foundation

/// Deterministic RNG (SplitMix64). The same seed always gives the same problem, which makes
/// generators reproducible in tests and lets a problem be regenerated from its seed when debugging.
public struct SeededRNG: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func int(_ range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    /// A random value in `range`, excluding zero.
    public mutating func nonzero(_ range: ClosedRange<Int>) -> Int {
        precondition(range != 0...0)
        while true {
            let v = int(range)
            if v != 0 { return v }
        }
    }

    public mutating func pick<T>(_ items: [T]) -> T {
        items[Int.random(in: 0..<items.count, using: &self)]
    }

    public mutating func bool() -> Bool { Bool.random(using: &self) }

    public mutating func sign() -> Int { bool() ? 1 : -1 }
}
