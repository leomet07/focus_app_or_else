import Foundation

/// Precalculus: logs and exponentials, trig values, functions, polynomials, sequences, complex numbers, matrices.
/// Each generator aims for 2–3 mental steps and a clean integer answer: 15–60 s in your head,
/// and nothing you can just eyeball.
public struct PrecalcSubject: Subject {
    public let id = "precalc"
    public let displayName = "Precalculus"
    public let generators: [any ProblemGenerator] = [
        LogEquationGenerator(),
        ExponentialEquationGenerator(),
        LogEvaluationGenerator(),
        TrigExactGenerator(),
        CompositionGenerator(),
        InverseValueGenerator(),
        RemainderTheoremGenerator(),
        VertexGenerator(),
        SeriesGenerator(),
        PolynomialZeroGenerator(),
        ComplexNumberGenerator(),
        DeterminantGenerator(),
    ]

    public init() {}
}
