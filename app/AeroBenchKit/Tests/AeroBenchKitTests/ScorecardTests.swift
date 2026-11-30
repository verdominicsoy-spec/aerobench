import XCTest
@testable import AeroBenchKit

final class ScorecardTests: XCTestCase {
    static let sample = """
    {"data": {"date": "2026-11-30T01:00:00", "rule": {"lift": 0.05, "drag": 0.2, "cl_max": 0.05, "stall_deg": 1.5},
     "passed": 1, "optimiser": [{"key": "A", "name": "NACA 4412 main and flap", "truth": {"flap": 29, "gap": 0.009, "cl": 2.05},
       "pick": {"flap": 29.6, "gap": 0.0106, "cl": 2.08}, "shortfall": -0.015, "pass": true, "rans_trials": 28, "minutes": 61}],
     "limits": [{"regime": "Re under 400,000, a laminar bubble", "what": "drag", "evidence": "E423 +71%"}],
     "cases": [
      {"key": "nlr", "name": "NLR 7301 main and flap, gap 2.6%", "source": "NLR", "regime": {"re": 2510000, "elements": 2, "ground_hc": null},
       "model": "sst-lm, quick mesh", "points": [{"alpha": 13.1, "tunnel_cl": 3.141, "cl": 3.221, "lift_err": 0.0255,
       "tunnel_cd": 0.0445, "cd": 0.041, "drag_err": -0.078, "pass": true}], "cl_max": null, "lift_pass": true,
       "drag_pass": true, "pass": true, "why": null},
      {"key": "30p30n", "name": "30P30N", "source": "NASA", "regime": {"re": 9000000, "elements": 3, "ground_hc": null},
       "model": "sst-lm, quick mesh", "points": [{"alpha": 8.1, "tunnel_cl": 3.135, "cl": 3.162, "lift_err": 0.009,
       "tunnel_cd": null, "cd": null, "drag_err": null, "pass": true}],
       "cl_max": {"tunnel": 4.278, "alpha_tunnel": 21.34, "model": 4.518, "alpha_model": 21.34, "err": 0.056, "pass": false,
                  "why": "RANS does not reach its stall"},
       "lift_pass": true, "drag_pass": null, "pass": false, "why": "RANS does not reach its stall"}]}}
    """

    func testDecodesTheScorecard() throws {
        let s = try Scorecard.decode(resultFile: Data(Self.sample.utf8))
        XCTAssertEqual(s.cases.count, 2)
        XCTAssertEqual(s.passed, 1)
        XCTAssertTrue(s.cases[0].pass)
        XCTAssertEqual(s.cases[0].worstLift ?? 0, 0.0255, accuracy: 1e-9)
        XCTAssertEqual(s.cases[0].worstDrag ?? 0, -0.078, accuracy: 1e-9)
        XCTAssertNil(s.cases[1].worstDrag)
        XCTAssertEqual(s.cases[1].clMax?.pass, false)
        XCTAssertEqual(s.cases[1].why, "RANS does not reach its stall")
        XCTAssertEqual(s.rule.drag, 0.2)
        XCTAssertEqual(s.limits.first?.what, "drag")
        XCTAssertEqual(s.optimiser?.first?.pick?.cl, 2.08)
        XCTAssertEqual(s.optimiser?.first?.pass, true)
        XCTAssertNil(s.convergenceNote)
    }

    func testDecodesTheOldConvergenceRuleNote() throws {
        let json = Self.sample.replacingOccurrences(of: "\"passed\": 1,", with: "\"passed\": 1, \"convergence_note\": \"Not yet run again\",")
        XCTAssertEqual(try Scorecard.decode(resultFile: Data(json.utf8)).convergenceNote, "Not yet run again")
    }
}
