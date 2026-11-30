import Foundation

/// Every published case against the pass rule (aeroengine/scorecard.py): below stall each
/// attached angle within `rule.lift` and `rule.drag`, at stall Cl max within `rule.clMax`
/// and `rule.stallDeg`; a RANS answer that did not converge never passes.
public struct Scorecard: Decodable, Sendable {
    public struct Rule: Decodable, Sendable {
        public let lift: Double
        public let drag: Double
        public let clMax: Double
        public let stallDeg: Double
    }
    public struct Regime: Decodable, Sendable {
        public let re: Double?
        public let elements: Int?
        public let groundHc: Double?
    }
    public struct Point: Decodable, Sendable {
        public let alpha: Double
        public let tunnelCl: Double
        public let cl: Double
        public let liftErr: Double
        public let tunnelCd: Double?
        public let cd: Double?
        public let dragErr: Double?
        public let pass: Bool
    }
    public struct ClMax: Decodable, Sendable {
        public let tunnel: Double
        public let alphaTunnel: Double
        public let model: Double?
        public let alphaModel: Double?
        public let err: Double?
        public let pass: Bool
        public let why: String?
    }
    public struct Case: Decodable, Sendable, Identifiable {
        public let key: String
        public let name: String
        public let source: String
        public let regime: Regime
        public let model: String
        public let points: [Point]
        public let clMax: ClMax?
        public let liftPass: Bool
        public let dragPass: Bool?
        public let pass: Bool
        public let why: String?
        public let note: String?
        public var id: String { key }
        /// The largest lift error by size, signed (nil when no point was scored).
        public var worstLift: Double? { points.map(\.liftErr).max { abs($0) < abs($1) } }
        /// The largest drag error by size, signed (nil when the tunnel measured no drag).
        public var worstDrag: Double? { points.compactMap(\.dragErr).max { abs($0) < abs($1) } }
    }
    public struct Limit: Decodable, Sendable {
        public let regime: String
        public let what: String
        public let evidence: String
    }
    /// The optimiser against the true RANS optimum of a problem (docs/validation/optimiser/acceptance.py).
    public struct Optimiser: Decodable, Sendable, Identifiable {
        public struct Design: Decodable, Sendable {
            public let flap: Double
            public let gap: Double?  // m
            public let height: Double?  // m, the ride height (a problem over a ground)
            public let cl: Double
        }
        public let key: String
        public let name: String
        public let truth: Design
        public let pick: Design?
        public let shortfall: Double?
        public let pass: Bool
        public let ransTrials: Int?
        public let minutes: Double?
        public var id: String { key }
    }
    public let date: String
    public let rule: Rule
    public let cases: [Case]
    public let passed: Int
    public let limits: [Limit]
    public let optimiser: [Optimiser]?
    /// Set while the stored runs were judged by an older convergence rule than the engine's.
    public let convergenceNote: String?

    public static func decode(resultFile data: Data) throws -> Scorecard {
        struct Wrapper: Decodable { let data: Scorecard }
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(Wrapper.self, from: data).data
    }
}
