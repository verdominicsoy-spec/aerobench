import XCTest
import simd
@testable import AeroBenchKit

/// Reference numbers from the engine's wing/panel.py on the same points.
final class PanelSolverTests: XCTestCase {
    private func naca(_ code: String) -> Airfoil { Airfoil.naca4(code)! }

    func testARulesBoxIsTypedAsItsSizeAndWhereItSits() {
        var b = RulesBox(minX: 0.1, minY: -0.05, maxX: 0.6, maxY: 0.25)
        XCTAssertEqual(b.length, 0.5, accuracy: 1e-12)
        XCTAssertEqual(b.height, 0.3, accuracy: 1e-12)
        b.length = 0.7  // the front edge stays
        XCTAssertEqual(b.minX, 0.1); XCTAssertEqual(b.maxX, 0.8, accuracy: 1e-12)
        b.height = 0.2  // the bottom edge stays
        XCTAssertEqual(b.minY, -0.05); XCTAssertEqual(b.maxY, 0.15, accuracy: 1e-12)
        b.frontX = 0  // moving an edge carries the box, its size kept
        XCTAssertEqual(b.maxX, 0.7, accuracy: 1e-12); XCTAssertEqual(b.length, 0.7, accuracy: 1e-12)
        b.bottomY = 0.1
        XCTAssertEqual(b.maxY, 0.3, accuracy: 1e-12); XCTAssertEqual(b.height, 0.2, accuracy: 1e-12)
        b.length = -1  // never inside out
        XCTAssertEqual(b.length, 0)
    }

    func testSwitchingRulesBoxesKeepsEachOne() throws {
        var w = Wing()
        w.rulesBox = RulesBox(minX: 0, minY: 0, maxX: 0.5, maxY: 0.3)
        XCTAssertEqual(w.rulesFor, .rear)
        w.switchRules(to: .front)
        XCTAssertEqual(w.rulesFor, .front)
        XCTAssertEqual(w.rulesBox, Wing.defaultRulesBox(.front))  // a front box not set before starts from the default
        w.rulesBox?.maxX = 0.7
        w.switchRules(to: .rear)
        XCTAssertEqual(w.rulesBox, RulesBox(minX: 0, minY: 0, maxX: 0.5, maxY: 0.3))
        w.switchRules(to: .front)
        XCTAssertEqual(w.rulesBox?.maxX, 0.7)
        w.switchRules(to: .front)  // already front: nothing changes
        XCTAssertEqual(w.rulesBox?.maxX, 0.7)
        let back = try JSONDecoder().decode(Wing.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back, w)
    }

    func testSingleSectionsMatchTheEngine() throws {
        let s0012 = try XCTUnwrap(PanelSolver(elements: [naca("0012").coords]))
        XCTAssertEqual(s0012.solve(alphaDeg: 5).clTotal, 0.6032020226, accuracy: 1e-6)
        XCTAssertEqual(s0012.solve(alphaDeg: 0).clTotal, 0, accuracy: 1e-9)
        let r = try XCTUnwrap(PanelSolver(elements: [naca("2412").coords])).solve(alphaDeg: 0)
        XCTAssertEqual(r.clTotal, 0.2597964066, accuracy: 1e-6)
        XCTAssertEqual(r.cmTotal, -0.0555730252, accuracy: 1e-6)
    }

    func testABluntTrailingEdgeHasNoSpeedSpike() throws {
        // naca4's 0012 has a 0.25% chord base: left open its end nodes read Cp -23.6 at 5 degrees.
        let r = try XCTUnwrap(PanelSolver(elements: [naca("0012").coords])).solve(alphaDeg: 5)
        XCTAssertGreaterThan(r.cp[0][0], 0.4)
        XCTAssertGreaterThan(r.cp[0].last!, 0.4)
    }

    private func twoElement(inverted: Bool) -> Wing {
        Wing(elements: [
            WingElement(airfoil: naca("4412"), chord: 1.0, angle: 0, leadingEdge: .zero, inverted: inverted),
            WingElement(airfoil: naca("4412"), chord: 0.35, angle: 20, leadingEdge: SIMD2(0.97, inverted ? 0.05 : -0.05), inverted: inverted),
        ], alpha: inverted ? -4 : 4)
    }

    func testTwoElementsMatchTheEngineUprightAndInverted() throws {
        for inverted in [false, true] {
            let wing = twoElement(inverted: inverted)
            let solver = try XCTUnwrap(PanelSolver(elements: wing.elements.map { $0.placed() }, refChord: wing.refChord))
            let r = solver.solve(alphaDeg: wing.alpha)
            let sign = inverted ? -1.0 : 1.0
            XCTAssertEqual(r.cl[0], sign * 1.8282154342, accuracy: 1e-6)
            XCTAssertEqual(r.cl[1], sign * 0.3518084095, accuracy: 1e-6)
            if !inverted { XCTAssertEqual(r.cmTotal, -0.4092349172, accuracy: 1e-6) }
        }
    }

    func testElementsOnTopOfEachOtherAreRejected() {
        let c = naca("0012").coords
        XCTAssertNil(PanelSolver(elements: [c, c]))
        XCTAssertNil(PanelSolver(elements: [Array(c.prefix(4))]))
    }

    // MARK: Lift prescribed per element (the live flow matched to the estimate)

    private func mainAndFlap() throws -> PanelSolver {
        let main = WingElement(airfoil: naca("6412"), chord: 0.3, angle: 3)
        let flap = WingElement(airfoil: naca("4412"), chord: 0.12, angle: 20, leadingEdge: main.trailingEdge + SIMD2(-0.01, 0.015))
        return try XCTUnwrap(PanelSolver(elements: [main.placed(), flap.placed()]))
    }

    func testTargetsEqualToKuttaLiftChangeNothing() throws {
        let s = try XCTUnwrap(PanelSolver(elements: [naca("4412").coords]))
        let k = s.solve(alphaDeg: 5), m = s.solve(alphaDeg: 5, targetCl: k.cl)
        XCTAssertTrue(m.liftMatched)
        XCTAssertFalse(k.liftMatched)
        XCTAssertEqual(m.cl[0], k.cl[0], accuracy: 1e-6)
        for (a, b) in zip(k.cp[0][10..<150], m.cp[0][10..<150]) { XCTAssertEqual(a, b, accuracy: 1e-4) }
    }

    func testEachElementReachesItsTargetLift() throws {
        let s = try mainAndFlap()
        let k = s.solve(alphaDeg: 0)
        let target = k.cl.map { 0.8 * $0 }
        let m = s.solve(alphaDeg: 0, targetCl: target)
        XCTAssertTrue(m.liftMatched)
        for (a, t) in zip(m.cl, target) { XCTAssertEqual(a, t, accuracy: 0.02 * abs(t)) }
        // Still no flow through the surface: at each panel middle the velocity runs along the panel.
        let v = VortexPanels(m)
        for e in m.elements {
            for j in stride(from: 5, to: e.count - 6, by: 7) {
                let d = simd_normalize(e[j + 1] - e[j]), n = SIMD2(d.y, -d.x)
                let mid = 0.5 * (e[j] + e[j + 1]) + 1e-4 * n
                XCTAssertLessThan(abs(simd_dot(v.velocity(at: mid), n)), 0.05)
            }
        }
    }

    /// Targets far from the Kutta lift (as the estimate gives a loaded flap):
    /// each element still lands within 1% (three proportional passes left a flap 20% off in the app).
    func testFarTargetsAreReachedToo() throws {
        let s = try mainAndFlap()
        let k = s.solve(alphaDeg: 0)
        for f in [(0.75, 0.2), (1.3, 0.5), (0.9, -0.3)] {
            let target = [f.0 * k.cl[0], f.1 * k.cl[1]]
            let m = s.solve(alphaDeg: 0, targetCl: target)
            XCTAssertTrue(m.liftMatched, "\(f)")
            for (a, t) in zip(m.cl, target) { XCTAssertEqual(a, t, accuracy: 0.01 * abs(t), "\(f): \(m.cl) for \(target)") }
        }
    }

    /// The panel method's own (Kutta) lift stays at hand when matched, for the
    /// views that show the inviscid split.
    func testTheMatchedSolutionKeepsTheInviscidLift() throws {
        let s = try mainAndFlap()
        let k = s.solve(alphaDeg: 0), m = s.solve(alphaDeg: 0, targetCl: k.cl.map { 0.8 * $0 })
        XCTAssertEqual(k.inviscidCl, k.cl)
        XCTAssertEqual(m.inviscidCl, k.cl)
        XCTAssertEqual(m.inviscidCm, k.cm)
        XCTAssertNotEqual(m.cl, k.cl)
    }

    /// The live preview of a wing, as Wing Lab draws it, in free air and over the ground.
    func testTheLivePreviewTakesTheTargetsInFreeAirAndOverTheGround() throws {
        var w = twoElement(inverted: true)
        let free = try XCTUnwrap(w.livePreview(liftTargets: nil))
        let direct = try XCTUnwrap(PanelSolver(elements: w.elements.map { $0.placed() }, refChord: w.refChord)).solve(alphaDeg: w.alpha)
        XCTAssertEqual(free.cl, direct.cl)
        let matched = try XCTUnwrap(w.livePreview(liftTargets: free.cl.map { 0.8 * $0 }))
        XCTAssertTrue(matched.liftMatched)
        XCTAssertEqual(matched.clTotal, 0.8 * free.clTotal, accuracy: 0.01 * abs(free.clTotal))
        w.rideHeight = 0.1
        let ground = try XCTUnwrap(w.livePreview(liftTargets: nil))
        XCTAssertFalse(ground.liftMatched)
        XCTAssertNotNil(ground.ground)
        let g = try XCTUnwrap(w.inGroundEffect)
        let image = try XCTUnwrap(PanelSolver(elements: g.elements, refChord: w.refChord, ground: g.ground)).solve(alphaDeg: 0)
        XCTAssertEqual(ground.cl, image.groundCorrected(free: free).cl)  // the share RANS holds
        let groundMatched = try XCTUnwrap(w.livePreview(liftTargets: free.cl))
        XCTAssertTrue(groundMatched.liftMatched)
        XCTAssertEqual(groundMatched.clTotal, free.clTotal, accuracy: 0.01 * abs(free.clTotal))
    }

    func testANearZeroLiftElementKeepsItsCirculation() throws {
        let s = try mainAndFlap()
        let k = s.solve(alphaDeg: 0)
        let m = s.solve(alphaDeg: 0, targetCl: [k.cl[0], 0.001])
        XCTAssertTrue(m.cl.allSatisfy(\.isFinite) && m.cp.joined().allSatisfy(\.isFinite))
        XCTAssertEqual(m.cl[1], k.cl[1], accuracy: 0.02)
    }

    func testMismatchedTargetsGiveTheKuttaSolution() throws {
        let s = try mainAndFlap()
        let k = s.solve(alphaDeg: 0)
        for bad in [[k.cl[0]], [k.cl[0], .nan]] {
            let m = s.solve(alphaDeg: 0, targetCl: bad)
            XCTAssertFalse(m.liftMatched)
            XCTAssertEqual(m.cl, k.cl)
        }
    }

    func testTargetsWorkOverTheGround() throws {
        let main = WingElement(airfoil: naca("6412"), chord: 0.3, angle: 3, inverted: true)
        let flap = WingElement(airfoil: naca("4412"), chord: 0.12, angle: 20, leadingEdge: main.trailingEdge + SIMD2(-0.01, -0.015), inverted: true)
        var w = Wing(elements: [main, flap])
        w.rideHeight = 0.06
        let g = try XCTUnwrap(w.inGroundEffect)
        let s = try XCTUnwrap(PanelSolver(elements: g.elements, refChord: w.refChord, ground: g.ground))
        let k = s.solve(alphaDeg: 0)
        let target = k.cl.map { 0.7 * $0 }
        let m = s.solve(alphaDeg: 0, targetCl: target)
        XCTAssertTrue(m.liftMatched)
        for (a, t) in zip(m.cl, target) { XCTAssertEqual(a, t, accuracy: 0.02 * abs(t)) }
    }

    func testTheMatchedSolveIsQuick() throws {
        // Five elements of 161 nodes, as a big wing in the app.
        var els: [WingElement] = [WingElement(airfoil: naca("6412"), chord: 0.3, angle: 3)]
        for i in 1..<5 {
            els.append(WingElement(airfoil: naca("4412"), chord: 0.1, angle: 3 + 10 * Double(i),
                                   leadingEdge: els[i - 1].trailingEdge + SIMD2(-0.008, 0.012)))
        }
        let pts = els.map { $0.placed() }
        XCTAssertEqual(pts.map(\.count).reduce(0, +), 805)
        let s = try XCTUnwrap(PanelSolver(elements: pts))
        let k = s.solve(alphaDeg: 0)
        let start = Date()
        let m = s.solve(alphaDeg: 0, targetCl: k.cl.map { 0.8 * $0 })
        let ms = Date().timeIntervalSince(start) * 1000
        print("matched solve, 805 nodes: \(Int(ms)) ms")
        XCTAssertTrue(m.liftMatched)
        XCTAssertLessThan(ms, 500)  // a debug build; under 15 ms in release
    }

    private func estimate(_ alpha: Double, _ cls: [Double]) -> WingEstimate {
        let el = { (cl: Double) in
            WingEstimate.Element(cl: cl, cd: 0.01, cm: 0, clOwn: cl, cdOwn: 0.01, clInviscidOwn: cl, effectiveAngle: 0, upwash: 0,
                                 transitionSuction: 0.5, transitionPressure: 0.5, confidence: 1, trusted: true, heldBelowStall: false,
                                 stallAngle: nil, pastStall: nil, deflection: nil)
        }
        return WingEstimate(refChord: 1, rows: [WingEstimate.Row(alpha: alpha, cl: cls.reduce(0, +), cd: 0.02, trusted: true,
                                                                 separating: nil, why: nil, elements: cls.map(el))], re: [1e6])
    }

    func testLiftTargetsNeedTheSameWingTheRowAndElementCount() {
        var wing = twoElement(inverted: false)
        wing.elements.append(WingElement(airfoil: naca("4412"), chord: 0.2, angle: 35, leadingEdge: SIMD2(1.3, 0.2)))
        let e = estimate(wing.alpha + 0.4, [1.5, 0.4, 0.2])
        XCTAssertEqual(e.liftTargets(madeFor: wing, wing: wing), [1.5, 0.4, 0.2])
        XCTAssertNil(e.liftTargets(madeFor: nil, wing: wing))
        var moved = wing
        moved.elements[1].leadingEdge.x += 0.001
        XCTAssertNil(e.liftTargets(madeFor: wing, wing: moved))  // the estimate is of the wing before the drag
        XCTAssertNil(estimate(wing.alpha + 3, [1.5, 0.4, 0.2]).liftTargets(madeFor: wing, wing: wing))
        XCTAssertNil(estimate(wing.alpha, [1.5, 0.4]).liftTargets(madeFor: wing, wing: wing))
    }

    /// The live field cannot draw a separated element: the row says so, or an element's
    /// own drag is past an attached one's (0.15; the 50° main in the app drew 0.36 unflagged).
    func testTheLiveFieldKnowsWhatItCannotShow() {
        var row = estimate(0, [1.5, 0.4]).rows[0]
        XCTAssertFalse(row.liveFieldCannotShow)
        row.elements[1].cdOwn = 0.36
        XCTAssertTrue(row.liveFieldCannotShow)
        row.elements[1].cdOwn = 0.01
        row.separating = true
        XCTAssertTrue(row.liveFieldCannotShow)
    }

    func testChartCpLeavesOutTheTrailingEdgeOnlyWhenMatched() throws {
        let s = try XCTUnwrap(PanelSolver(elements: [naca("4412").coords]))
        let k = s.solve(alphaDeg: 4), m = s.solve(alphaDeg: 4, targetCl: [0.9 * k.cl[0]])
        XCTAssertEqual(k.chartCp(element: 0, chord: 1), k.cp[0].map { Optional($0) })
        let chart = m.chartCp(element: 0, chord: 1), pts = m.elements[0]
        let te = 0.5 * (pts[0] + pts[pts.count - 1])
        for (p, c) in zip(pts, chart) {
            if simd_distance(p, te) < 0.05 { XCTAssertNil(c) } else { XCTAssertNotNil(c) }
        }
        XCTAssertTrue(chart.contains { $0 == nil })
    }

    func testFastEnoughToDrag() throws {
        let wing = Wing(elements: [
            WingElement(airfoil: naca("4412"), chord: 1.0),
            WingElement(airfoil: naca("4412"), chord: 0.4, angle: 20, leadingEdge: SIMD2(0.95, 0.06)),
            WingElement(airfoil: naca("4412"), chord: 0.25, angle: 40, leadingEdge: SIMD2(1.3, 0.2)),
        ])
        let start = Date()
        let solver = try XCTUnwrap(PanelSolver(elements: wing.elements.map { $0.placed() }, refChord: wing.refChord))
        _ = solver.solve(alphaDeg: 0)
        // Debug builds are several times slower than the app's release build.
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }
}

final class WingGeometryTests: XCTestCase {
    private let section = Airfoil.naca4("4412")!

    func testPlacedStaysCounterClockwiseEitherWayUp() {
        for inverted in [false, true] {
            let pts = WingElement(airfoil: section, chord: 0.3, angle: 10, leadingEdge: SIMD2(1, 2), inverted: inverted).placed()
            var area = 0.0
            for i in 0..<(pts.count - 1) { area += pts[i].x * pts[i + 1].y - pts[i + 1].x * pts[i].y }
            XCTAssertGreaterThan(area, 0)
            XCTAssertEqual(pts[(pts.count - 1) / 2], SIMD2(1, 2))  // the leading edge stays put
        }
    }

    func testAngleOfAttackMeansMoreLoadEitherWayUp() {
        let up = WingElement(airfoil: section, chord: 1, angle: 10, inverted: false)
        let down = WingElement(airfoil: section, chord: 1, angle: 10, inverted: true)
        XCTAssertLessThan(up.trailingEdge.y, 0)    // trailing edge down: more lift
        XCTAssertGreaterThan(down.trailingEdge.y, 0)  // trailing edge up: more downforce
    }

    private func wing() -> Wing {
        Wing(elements: [
            WingElement(airfoil: section, chord: 1.0, angle: 0, inverted: false),
            WingElement(airfoil: section, chord: 0.35, angle: 20, leadingEdge: SIMD2(0.95, -0.06), inverted: false),
        ])
    }

    func testTypingAGapOrOverlapMovesTheFlap() throws {
        var w = wing()
        w.setGap(0.012, of: 1)
        XCTAssertEqual(try XCTUnwrap(w.gap(of: 1)), 0.012, accuracy: 1e-6)
        w.setOverlap(0.03, of: 1)
        XCTAssertEqual(try XCTUnwrap(w.overlap(of: 1)), 0.03, accuracy: 1e-9)
        XCTAssertNil(w.gap(of: 0))
    }

    /// A flap added at Wing Lab's default spot sat 1.8 mm off the main, inside
    /// the 5 mm minimum: moved away from the main's pressure side, it clears it.
    func testANewFlapIsMovedClearOfTheMinimumGap() throws {
        let main = WingElement(airfoil: Airfoil.naca4("6412")!, chord: 0.3, angle: 3)
        let te = main.trailingEdge
        let start = te + SIMD2(-0.05 * 0.3, 0.03 * 0.3)  // WingLabModel.add's spot, inverted
        var w = Wing(elements: [main, WingElement(airfoil: Airfoil.naca4("4412")!, chord: 0.135, angle: 18, leadingEdge: start)])
        XCTAssertLessThan(Wing.distance(w.elements[0].placed(), w.elements[1].placed()), w.minGap)  // the bug's start
        w.clearMinGap(of: 1)
        let d = Wing.distance(w.elements[0].placed(), w.elements[1].placed())
        XCTAssertGreaterThanOrEqual(d, w.minGap)
        XCTAssertLessThan(d, w.minGap + 0.001)  // just clear, not far off
        XCTAssertEqual(w.elements[1].leadingEdge.x, start.x)  // straight up, away from the main
        XCTAssertGreaterThan(w.elements[1].leadingEdge.y, start.y)
        XCTAssertTrue(w.issues.isEmpty, "\(w.issues)")
        let before = w
        w.clearMinGap(of: 1)
        XCTAssertEqual(w, before)  // already clear: left alone
    }

    func testIssues() {
        var w = wing()
        w.setGap(0.012, of: 1)
        XCTAssertTrue(w.issues.isEmpty, "\(w.issues)")
        w.minGap = 0.02
        XCTAssertEqual(w.issues.map(\.kind), [.tooClose])
        w.elements[1].leadingEdge = SIMD2(0.5, 0.0)  // inside the main element
        XCTAssertEqual(w.issues.map(\.kind), [.intersects])
        w = wing()
        w.setGap(0.012, of: 1)
        w.rulesBox = RulesBox(minX: -0.1, minY: -0.5, maxX: 1.1, maxY: 0.5)  // the flap reaches x = 1.28
        XCTAssertEqual(w.issues, [WingIssue(kind: .outsideRules, elements: [1])])
    }

    /// A clearance per side of the rules box: the wing must stay that far
    /// inside each edge, flagged apart from reaching outside the box itself.
    func testRulesBoxClearance() throws {
        var w = wing()
        w.setGap(0.012, of: 1)
        let pts = w.elements.flatMap { $0.placed() }
        let top = pts.map(\.y).max()!, right = pts.map(\.x).max()!
        w.rulesBox = RulesBox(minX: -0.1, minY: -0.5, maxX: right + 0.01, maxY: top + 0.01)
        XCTAssertTrue(w.issues.isEmpty, "\(w.issues)")
        w.rulesClearance.top = 0.02  // 20 mm off the top edge: the highest element now reaches into it
        let issues = w.issues
        XCTAssertFalse(issues.isEmpty)
        XCTAssertTrue(issues.allSatisfy { $0.kind == .outsideRules && $0.clearanceOnly })
        XCTAssertTrue(issues[0].message.contains("clearance"), issues[0].message)
        XCTAssertEqual(w.clearedRulesBox?.maxY ?? 0, top - 0.01, accuracy: 1e-12)
        XCTAssertEqual(w.clearedRulesBox?.minY, -0.5)
        w.rulesClearance = RulesClearance(front: 0, rear: 0.02, bottom: 0, top: 0)
        XCTAssertEqual(w.clearedRulesBox?.maxX ?? 0, right - 0.01, accuracy: 1e-12)
        XCTAssertFalse(w.issues.isEmpty)
        let back = try JSONDecoder().decode(Wing.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(back.rulesClearance, w.rulesClearance)
        // Older saves have none.
        let old = try JSONDecoder().decode(Wing.self, from: Data(#"{"elements":[]}"#.utf8))
        XCTAssertEqual(old.rulesClearance, RulesClearance())
    }

    func testExportAndLapSim() {
        var w = wing()
        w.span = 1.2
        w.factor3D = 0.8
        XCTAssertTrue(w.datFile(of: 0).hasPrefix("NACA 4412 (Main, mm, wing frame)\n1000.1665 1.2489\n"), w.datFile(of: 0))
        XCTAssertEqual(w.csvFile().split(separator: "\n").count, 1 + 2 * section.coords.count)
        let (cla, cda) = w.carContribution(cl: 2.0, cd: 0.05)
        XCTAssertEqual(cla, -2.0 * 1.2 * 1.35 * 0.8, accuracy: 1e-12)  // an upright wing's lift is negative downforce
        XCTAssertEqual(cda, 0.05 * 1.2 * 1.35 * 0.8, accuracy: 1e-12)
        XCTAssertEqual(w.carContribution(cl: -2.0, cd: 0.05).cla, 2.0 * 1.2 * 1.35 * 0.8, accuracy: 1e-12)
    }

    func testWingRoundTrips() throws {
        let w = wing()
        let data = try JSONEncoder().encode(w)
        XCTAssertEqual(try JSONDecoder().decode(Wing.self, from: data), w)
        let old = try JSONDecoder().decode(Wing.self, from: Data(#"{"elements": []}"#.utf8))
        XCTAssertEqual(old.span, 1.0)
    }
}

final class WingPolarTests: XCTestCase {
    func testDecodesTheEngineResult() throws {
        let file = #"""
        {"data": {"re": 500000.0, "n_crit": 9.0, "inverted": true, "rows": [
          {"alpha": 2.0, "cl": -0.6, "cd": 0.008, "cm": 0.1, "transition_suction": 0.4, "transition_pressure": 1.0, "confidence": 0.97, "trusted": true},
          {"alpha": 4.0, "cl": -0.8, "cd": 0.010, "cm": 0.1, "transition_suction": 0.2, "transition_pressure": 1.0, "confidence": 0.6, "trusted": false}]}}
        """#
        let polar = try WingPolar.decode(resultFile: Data(file.utf8))
        XCTAssertEqual(polar.rows.count, 2)
        XCTAssertEqual(polar.rows[1].trusted, false)
        XCTAssertEqual(polar.rows[0].liftToDrag, 75, accuracy: 1e-9)
        XCTAssertEqual(polar.row(near: 3.4)?.alpha, 4)
        XCTAssertNil(polar.row(near: 20))
        XCTAssertEqual(Wing(speed: 20).reynolds(chord: 0.3), 1.225 * 20 * 0.3 / 1.81e-5, accuracy: 1e-6)
    }
}

final class WingRansResultTests: XCTestCase {
    /// The last run is kept with the project by its job folder; a deleted folder shows nothing.
    func testTheLastRunReopensWithTheProject() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: project) }
        XCTAssertNil(WingRansResult.loadRun(project: project))
        let job = ProjectStore.jobsURL(for: project).appendingPathComponent("20261106-120000-abcd")
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        try Data("""
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "quick", "transition": [], "model": "sa",
          "model_name": "SA", "iterations": 10, "converged": true, "residual_drop": 3, "cl": 1.5, "cd": 0.1, "cm": 0,
          "elements": [], "surface": []}}
        """.utf8).write(to: job.appendingPathComponent("result.json"))
        try WingRansResult.saveRun(folder: job, project: project)
        let saved = try XCTUnwrap(WingRansResult.loadRun(project: project))
        XCTAssertEqual(saved.result.cl, 1.5)
        XCTAssertEqual(saved.folder.lastPathComponent, job.lastPathComponent)
        try FileManager.default.removeItem(at: job)
        XCTAssertNil(WingRansResult.loadRun(project: project))
    }

    func testDecodesTheEngineResult() throws {
        let file = #"""
        {"data": {"re": 1000000.0, "mesh": {"file": "wing.su2", "cells": 70000, "triangles": 33000, "quads": 37000,
          "first_cell_height_m": 3.1e-05, "layer_thickness_m": 0.015, "layers": 31, "min_gap_m": 0.0388,
          "surface_nodes": [530, 419], "min_quality": 0.02, "bad_cells": 0},
         "mesh_level": "medium", "transition": [[0.3, 0.6], [0.1, 0.4]], "model": "sst-lm",
         "model_name": "SST with Langtry-Menter transition", "iterations": 1800, "converged": false,
         "residual_drop": 3.2, "cl_change": 0.001, "cd_change": 0.0001, "reason": "residual fell 3.2 orders, needs 4.0",
         "cl": 2.1, "cd": 0.031, "cm": -0.4, "elements": [{"marker": "wall_0", "cl": 1.7, "cd": 0.02, "cmz": -0.3},
          {"marker": "wall_1", "cl": 0.4, "cd": 0.011, "cmz": -0.1}],
         "surface": [{"x": [0, 0.5, 1], "y": [0, 0.05, 0], "cp": [1, -1, 0.2]}], "field": "flow.vtu",
         "cfl": 10.0, "attempts": [{"cfl": 25.0, "outcome": "diverged at iteration 60"}, {"cfl": 10.0, "outcome": "finished"}]}}
        """#
        let r = try WingRansResult.decode(resultFile: Data(file.utf8))
        XCTAssertFalse(r.converged)
        XCTAssertEqual(r.elements.map(\.marker), ["wall_0", "wall_1"])
        XCTAssertEqual(r.mesh.layers, 31)
        XCTAssertEqual(r.attempts?.first?.outcome, "diverged at iteration 60")
        XCTAssertEqual(r.liftToDrag, 2.1 / 0.031, accuracy: 1e-9)
        XCTAssertNil(r.frameTurn)  // older runs: the wing's own frame
    }

    /// Over a ground the engine meshes the wing turned by minus its angle: the
    /// run's surface and field map back to the wing, and a run only matches
    /// the wing it was of.
    func testTheRunsFrameMapsBackToTheWing() throws {
        let turn = 10.0, a = -turn * .pi / 180
        // A wing-frame square element and the same square as the engine turned it.
        let square: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(0.2, 0), SIMD2(0.2, 0.05), SIMD2(0, 0.05)]
        let turned = square.map { SIMD2($0.x * cos(a) - $0.y * sin(a), $0.x * sin(a) + $0.y * cos(a)) }  // by frame_turn
        let xs = turned.map { String($0.x) }.joined(separator: ","), ys = turned.map { String($0.y) }.joined(separator: ",")
        let file = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "quick", "transition": [], "model": "sa",
          "model_name": "SA", "iterations": 10, "converged": true, "residual_drop": 3, "cl": 1, "cd": 0.1, "cm": 0,
          "elements": [], "surface": [{"x": [\(xs)], "y": [\(ys)], "cp": [0, 0, 0, 0]}], "alpha": 10, "frame_turn": -10}}
        """
        let r = try WingRansResult.decode(resultFile: Data(file.utf8))
        XCTAssertEqual(r.frameTurn, -10)
        let back = r.toWing(turned[1])
        XCTAssertEqual(back.x, 0.2, accuracy: 1e-12)
        XCTAssertEqual(back.y, 0, accuracy: 1e-12)
        XCTAssertEqual(r.toRun(back).y, turned[1].y, accuracy: 1e-12)
        XCTAssertTrue(r.matches([square]))
        XCTAssertFalse(r.matches([square.map { $0 + SIMD2(0.005, 0) }]))  // the element moved 5 mm since
        XCTAssertFalse(r.matches([square, square]))  // an element added since
    }

    func testARunSettledOnAverageSaysSo() throws {
        let base = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "quick", "transition": [], "model": "sst",
          "model_name": "SST", "iterations": 4000, "converged": true, AVERAGED"residual_drop": 3, "cl": 1, "cd": 0.1,
          "cm": 0, "elements": [], "surface": []}}
        """
        let averaged = try WingRansResult.decode(resultFile: Data(base.replacingOccurrences(of: "AVERAGED", with: #""averaged": true, "#).utf8))
        XCTAssertEqual(averaged.averaged, true)
        let older = try WingRansResult.decode(resultFile: Data(base.replacingOccurrences(of: "AVERAGED", with: "").utf8))
        XCTAssertNil(older.averaged)  // results from before the averaged verdict still open
    }

    /// rans_version 3: separation regions, the turbulence at the wing, and the run as on the car.
    func testARunSaysWhereItSeparatesAndHowItSitsOnTheCar() throws {
        let base = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "sst",
          "model_name": "SST", "iterations": 4000, "converged": true, "residual_drop": 6, "cl": -1.4, "cd": 0.05,
          "cm": 0, "elements": [], "surface": []EXTRA}}
        """
        let extra = #""separated": true, "separation": "Main separates on its upper (pressure) surface from the leading edge to 91% of its chord (RANS).", "regions": [{"element": 0, "surface": "upper", "loaded": "pressure", "kind": "leading-edge stall", "start": 0.009, "end": 0.908}, {"element": 3, "surface": "lower", "loaded": "suction", "kind": "trailing-edge separation", "start": 0.86, "end": 1.0}], "tu_at_wing": 0.0098, "rans_version": 3, "finite": {"alpha_effective": 9.6, "induced_angle": 9.6, "aspect_ratio_effective": 2.03, "ground_factor": 1.0, "solves": 3, "converged": true, "cd_induced": 0.02, "span": 1.0, "endplate": 0.2, "two_d": {"cl": -2.33, "cd": 0.034, "separated": true, "separation": "Flap 3 ...", "converged": true}}"#
        let r = try WingRansResult.decode(resultFile: Data(base.replacingOccurrences(of: "EXTRA", with: ", " + extra).utf8))
        XCTAssertEqual(r.separated, true)
        XCTAssertEqual(r.regions?.map(\.kind), ["leading-edge stall", "trailing-edge separation"])
        XCTAssertEqual(r.regionLines(), ["Main, upper (pressure) surface: leading-edge stall, 1% to 91% of chord",
                                         "Flap 3, lower (suction) surface: trailing-edge separation, 86% to the trailing edge"])
        XCTAssertEqual(r.finite?.alphaEffective, 9.6)
        XCTAssertEqual(r.finite?.twoD?.cl, -2.33)
        XCTAssertFalse(r.beforeTurbulenceFix)
        let older = try WingRansResult.decode(resultFile: Data(base.replacingOccurrences(of: "EXTRA", with: "").utf8))
        XCTAssertNil(older.regions)
        XCTAssertNil(older.finite)
        XCTAssertTrue(older.beforeTurbulenceFix)  // made before the turbulence reached the wing
    }

    /// The vortex lattice's run on the car: where the endplates end, and a stall cliff when no angle settles.
    func testARunOnAStallCliffSaysSo() throws {
        let json = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "sst",
          "model_name": "SST", "iterations": 4000, "converged": true, "residual_drop": 6, "cl": -3.2, "cd": 0.05,
          "cm": 0, "elements": [], "surface": [], "finite": {"alpha_effective": 8.5, "induced_angle": 15.95,
          "aspect_ratio_effective": 1.58, "ground_factor": 0.59, "solves": 6, "converged": false, "cd_induced": 0.02,
          "span": 0.5245, "endplate": 0.315, "endplate_bottom": 0.035, "model": "vortex lattice", "stopped": null,
          "cliff": {"low": 8.5, "high": 8.7, "cl_low": -3.2, "cl_high": 0.05}}}}
        """
        let f = try XCTUnwrap(try WingRansResult.decode(resultFile: Data(json.utf8)).finite)
        XCTAssertEqual(f.endplateBottom, 0.035)
        XCTAssertEqual(f.cliff, .init(low: 8.5, high: 8.7, clLow: -3.2, clHigh: 0.05))
    }

    /// The endplates' gap to the ground goes with the span and endplate height, only over a ground.
    func testFiniteParamsCarryTheEndplateGapOverAGround() throws {
        var w = Wing(span: 0.5245, endplateHeight: 0.315)
        XCTAssertEqual(w.finiteParams(endplate: 0.315), ["span": 0.5245, "endplate": 0.315])
        w.endplateGap = 0.035
        XCTAssertEqual(w.finiteParams(endplate: 0.315), ["span": 0.5245, "endplate": 0.315])  // free air: no ground
        w.rideHeight = 0.0966
        XCTAssertEqual(w.finiteParams(endplate: 0.315), ["span": 0.5245, "endplate": 0.315, "endplate_bottom": 0.035])
        let old = try JSONDecoder().decode(Wing.self, from: Data(#"{"span": 1.0, "endplateHeight": 0.2}"#.utf8))
        XCTAssertNil(old.endplateGap)
        let again = try JSONDecoder().decode(Wing.self, from: JSONEncoder().encode(w))
        XCTAssertEqual(again.endplateGap, 0.035)
    }

    /// The fully turbulent check beside the transition run, and skin friction on the surface.
    func testARunCarriesItsFullyTurbulentCheckAndSkinFriction() throws {
        let file = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "sst-lm",
          "model_name": "SST-LM", "iterations": 10, "converged": true, "residual_drop": 6, "cl": -2.37, "cd": 0.03,
          "cm": 0, "elements": [], "surface": [{"x": [0, 0.5, 1], "y": [0, 0, 0], "cp": [1, -1, 0], "cf": [0.004, 0.002, -0.001]}],
          "separated": false, "bracket": {"sst": {"cl": -2.21, "cd": 0.035, "converged": true, "separated": true,
          "separation": "Flap 3 separates ...", "regions": []}}, "transition_decides": true}}
        """
        let r = try WingRansResult.decode(resultFile: Data(file.utf8))
        XCTAssertEqual(r.surface[0].cf, [0.004, 0.002, -0.001])
        XCTAssertEqual(r.bracket?.sst.cl, -2.21)
        XCTAssertEqual(r.bracket?.sst.separated, true)
        XCTAssertEqual(r.transitionDecides, true)
    }

    /// A flow with no steady answer: the run says unsteady and gives its mean; the car may use that mean.
    func testAnUnsteadyRunGivesItsMeanAndIsUsable() throws {
        let file = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "sst-lm",
          "model_name": "M", "iterations": 4000, "converged": false, "unsteady": true, "residual_drop": 4.4,
          "reason": "unsteady: ...", "cl": -1.28, "cd": 0.05, "cm": 0, "elements": [], "surface": []}}
        """
        let r = try WingRansResult.decode(resultFile: Data(file.utf8))
        XCTAssertEqual(r.unsteady, true)
        XCTAssertTrue(r.usable)
        var failed = r
        failed.unsteady = nil
        XCTAssertFalse(failed.usable)
    }

    /// RANS drag over a laminar bubble at low Reynolds number reads high (UIUC, ten sections, Re 3e5):
    /// the run says so, with the measured band, and says nothing where that validation does not apply.
    func testDragOverALaminarBubbleAtLowReCarriesItsMeasuredError() throws {
        func run(_ model: String, re: Double, regions: String) throws -> WingRansResult {
            try WingRansResult.decode(resultFile: Data("""
            {"data": {"re": \(re), "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
              "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "\(model)",
              "model_name": "M", "iterations": 10, "converged": true, "residual_drop": 6, "cl": 1.7, "cd": 0.028,
              "cm": 0, "elements": [], "surface": [], "regions": \(regions)}}
            """.utf8))
        }
        let bubble = #"[{"element": 0, "surface": "upper", "loaded": "suction", "kind": "bubble", "start": 0.26, "end": 0.39}]"#
        XCTAssertNotNil(try run("sst-lm", re: 3e5, regions: bubble).dragCaveat)
        XCTAssertTrue(try run("sst-lm", re: 3e5, regions: bubble).dragCaveat!.contains("5–34%"))
        XCTAssertNil(try run("sst-lm", re: 3e5, regions: "[]").dragCaveat)  // no bubble: not what was measured
        XCTAssertNil(try run("sst-lm", re: 6e6, regions: bubble).dragCaveat)  // high Re: NACA 0012 and NLR within 6%
        XCTAssertTrue(try run("sst", re: 3e5, regions: "[]").dragCaveat!.contains("45%"))
    }

    /// The scorecard's known limits, said on a run that falls in one (aeroengine/scorecard.py KNOWN_LIMITS).
    func testARunInAKnownLimitSaysSo() throws {
        func run(cl: Double, re: Double, model: String = "sst-lm", finite: String = "null") throws -> WingRansResult {
            try WingRansResult.decode(resultFile: Data("""
            {"data": {"re": \(re), "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
              "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "\(model)",
              "model_name": "M", "iterations": 10, "converged": true, "residual_drop": 6, "cl": \(cl), "cd": 0.028,
              "cm": 0, "elements": [], "surface": [], "regions": [], "finite": \(finite)}}
            """.utf8))
        }
        // A slat (an element ahead of the main, under half its chord), transition model: near Cl max it overshoots.
        let slatted = try run(cl: -3.5, re: 9e6).limitCaveats(chords: [0.15, 0.6, 0.2], groundHc: nil)
        XCTAssertTrue(slatted.contains { $0.contains("slat") })
        XCTAssertTrue(try run(cl: -3.5, re: 9e6, model: "sst").limitCaveats(chords: [0.15, 0.6, 0.2], groundHc: nil).isEmpty)
        XCTAssertTrue(try run(cl: -3.5, re: 9e6).limitCaveats(chords: [0.6, 0.2], groundHc: nil).isEmpty)
        // One section at low Re near zero lift.
        XCTAssertTrue(try run(cl: 0.4, re: 3e5).limitCaveats(chords: [0.3], groundHc: nil).contains { $0.contains("zero lift") })
        XCTAssertTrue(try run(cl: 1.4, re: 3e5).limitCaveats(chords: [0.3], groundHc: nil).isEmpty)
        // Very close to the ground.
        XCTAssertTrue(try run(cl: -1.7, re: 4.5e5).limitCaveats(chords: [0.22], groundHc: 0.06).contains { $0.contains("ground") })
        XCTAssertTrue(try run(cl: -1.7, re: 4.5e5).limitCaveats(chords: [0.22], groundHc: 0.2).isEmpty)
        // As on the car, two or more elements, aspect ratio under 4, over a ground: reads high.
        let car = #"{"alpha_effective": 3.7, "induced_angle": 3.7, "aspect_ratio_effective": 3.9, "ground_factor": 0.7, "solves": 2, "converged": true, "cd_induced": 0.1, "span": 1.1, "endplate": 0.17}"#
        XCTAssertTrue(try run(cl: -2.2, re: 7.5e5, finite: car).limitCaveats(chords: [0.22, 0.17], groundHc: 0.26, span: 1.1)
            .contains { $0.contains("aspect ratio") })
        XCTAssertFalse(try run(cl: -2.2, re: 7.5e5, finite: car).limitCaveats(chords: [0.15, 0.1], groundHc: 0.26, span: 1.1)
            .contains { $0.contains("aspect ratio") })  // AR 4.4
    }

    /// A run as on the car already holds the 3D lift and induced drag: the car gets it as it is, not scaled again.
    func testARunOnTheCarGoesToTheCarAsItIs() throws {
        var wing = Wing(elements: [WingElement(airfoil: Airfoil.naca4("4412")!, chord: 0.5, angle: 3, leadingEdge: .zero, inverted: true)])
        wing.span = 1.0
        wing.endplateHeight = 0.2
        let file = """
        {"data": {"re": 1e6, "mesh": {"cells": 1, "triangles": 1, "quads": 0, "first_cell_height_m": 1e-5,
          "layer_thickness_m": 0.01, "layers": 1}, "mesh_level": "fine", "transition": [], "model": "sst",
          "model_name": "SST", "iterations": 10, "converged": true, "residual_drop": 6, "cl": -1.2, "cd": 0.09,
          "cm": 0, "elements": [], "surface": [], "finite": {"alpha_effective": 9.6, "induced_angle": 9.6,
          "aspect_ratio_effective": 2.76, "ground_factor": 1.0, "solves": 3, "converged": true, "cd_induced": 0.02,
          "span": 1.0, "endplate": 0.2, "two_d": {"cl": -2.3, "cd": 0.03}}}}
        """
        let r = try WingRansResult.decode(resultFile: Data(file.utf8))
        let c = r.carCoefficients(on: wing)
        let add = wing.carContribution(cl: c.cl, cd: c.cd)
        XCTAssertEqual(add.cla, 1.2 * wing.span * wing.refChord, accuracy: 1e-9)
        XCTAssertEqual(add.cda, 0.09 * wing.span * wing.refChord, accuracy: 1e-9)
        var plain = r
        plain.finite = nil
        XCTAssertEqual(plain.carCoefficients(on: wing).cl, -1.2)  // a 2D run: the factor still applies
    }
}

final class WingStudyTests: XCTestCase {
    /// The engine's optimiser places wings with its own copy of the geometry
    /// rules; these numbers come from it (tests/test_wing_optimise.py's starter wing).
    func testGeometryMatchesTheEngine() {
        let s = Airfoil.naca4("4412")!
        var w = Wing(elements: [
            WingElement(airfoil: s, chord: 0.30, angle: 3, leadingEdge: .zero, inverted: true),
            WingElement(airfoil: s, chord: 0.14, angle: 25, leadingEdge: SIMD2(0.27, 0.025), inverted: true),
        ])
        w.setGap(0.012, of: 1)
        XCTAssertEqual(w.elements[1].leadingEdge.x, 0.26931802154426326, accuracy: 1e-10)
        XCTAssertEqual(w.elements[1].leadingEdge.y, 0.027569751457336252, accuracy: 1e-10)
        XCTAssertEqual(w.overlap(of: 1)!, 0.029608180138330043, accuracy: 1e-10)
    }

    private let export = #"""
    {"study": "s", "objective": "max_cl", "objective_name": "Most downforce (lift, upright)", "direction": "maximize",
     "spec": {"variables": [{"element": 1, "kind": "angle", "low": 15, "high": 60}, {"element": 1, "kind": "gap", "low": 0.003, "high": 0.02}], "objective": "max_cl", "cd_cap": null, "cl_target": null, "sampler": "tpe"},
     "info": null,
     "trials": [
      {"number": 0, "state": "complete", "value": 2.25, "params": {"angle_1": 25.0, "gap_1": 0.012}, "cl": -2.25, "cd": 0.05, "cm": -0.2, "load": 2.25, "element_cl": [-1.35, -0.9], "feasible": true, "converged": true, "reason": null, "placement": [{"angle": 3.0, "leading_edge": [0.0, 0.0]}, {"angle": 25.0, "leading_edge": [0.2693, 0.0276]}], "gaps": [0.012], "overlaps": [0.0296], "seconds": 0.0, "iterations": null, "cells": 1},
      {"number": 1, "state": "complete", "value": 1.7, "params": {"angle_1": 33.8, "gap_1": 0.0152}, "cl": -1.7, "cd": 0.04, "cm": -0.2, "load": 1.7, "element_cl": [-1.02, -0.68], "feasible": true, "converged": true, "reason": null, "placement": [{"angle": 3.0, "leading_edge": [0.0, 0.0]}, {"angle": 33.8, "leading_edge": [0.2693, 0.0270]}], "gaps": [0.0152], "overlaps": [0.0296], "seconds": 0.0, "iterations": null, "cells": 1},
      {"number": 2, "state": "fail", "value": null, "params": {"angle_1": 15.0, "gap_1": 0.0081}, "cl": null, "cd": null, "cm": null, "load": null, "element_cl": null, "feasible": null, "converged": null, "reason": "SU2 diverged at every CFL tried", "placement": null, "gaps": null, "overlaps": null, "seconds": 0.0, "iterations": null, "cells": null},
      {"number": 3, "state": "complete", "value": 2.4, "params": {"angle_1": 29.0, "gap_1": 0.011}, "cl": -2.4, "cd": 0.06, "cm": -0.2, "load": 2.4, "element_cl": [-1.4, -1.0], "feasible": true, "converged": true, "reason": null, "placement": null, "gaps": null, "overlaps": null, "seconds": 0.0, "iterations": null, "cells": 1},
      {"number": 4, "state": "complete", "value": 1.6, "params": {"angle_1": 40.0, "gap_1": 0.018}, "cl": -1.6, "cd": 0.065, "cm": -0.2, "load": 1.6, "element_cl": [-1.0, -0.6], "feasible": true, "converged": true, "reason": null, "placement": null, "gaps": null, "overlaps": null, "seconds": 0.0, "iterations": null, "cells": 1}],
     "best": 3, "complete": 4, "failed": 1, "invalid": 0, "target": 5}
    """#

    func testDecodesTheEngineExport() throws {
        let s = try WingStudy.decode(exportFile: Data(export.utf8))
        XCTAssertEqual(s.trials.count, 5)
        XCTAssertEqual(s.trials[0].params["angle_1"], 25)  // keys kept as the engine wrote them
        XCTAssertEqual(s.spec.variables.map(\.name), ["angle_1", "gap_1"])
        XCTAssertEqual(s.bestTrial?.number, 3)
        XCTAssertEqual(s.trials[2].reason, "SU2 diverged at every CFL tried")
        XCTAssertEqual(s.trials[0].elementCl?.count, 2)
    }

    func testBestSoFarAndParetoFront() throws {
        let s = try WingStudy.decode(exportFile: Data(export.utf8))
        XCTAssertEqual(s.bestSoFar.map { $0.trial }, [0, 1, 3, 4])
        XCTAssertEqual(s.bestSoFar.map { $0.value }, [2.25, 2.25, 2.4, 2.4])
        // Trial 4 is beaten by 0 on both counts; 1 has the least drag, 3 the most downforce.
        XCTAssertEqual(s.paretoFront.map(\.number), [1, 0, 3])
    }

    func testLoadingATrialOntoTheCanvas() throws {
        let s = try WingStudy.decode(exportFile: Data(export.utf8))
        let a = Airfoil.naca4("4412")!
        let w = Wing(elements: [WingElement(airfoil: a, chord: 0.3), WingElement(airfoil: a, chord: 0.14)])
        let loaded = try XCTUnwrap(w.applying(s.trials[1]))
        XCTAssertEqual(loaded.elements[1].angle, 33.8)
        XCTAssertEqual(loaded.elements[1].leadingEdge, SIMD2(0.2693, 0.0270))
        XCTAssertNil(w.applying(s.trials[3]))  // no placement recorded
        XCTAssertNil(Wing(elements: [w.elements[0]]).applying(s.trials[1]))  // different element count
    }
}

final class WingFieldTests: XCTestCase {
    /// 3 x 2 grid over x 0..3, y 0..2, one scalar: bottom row 0, 1, 2; top row NaN, 4, 5.
    private func field() throws -> WingField {
        let json = #"""
        {"nx": 3, "ny": 2, "window": [0, 0, 3, 2], "v_inf": 1.0, "streamlines": [[[0, 0.5], [3, 0.5]]],
         "scalars": [{"key": "cp", "name": "Cp", "min": 0, "max": 5, "range": [0, 5], "colormap": [[0, 0, 0], [1, 1, 1]]}]}
        """#
        var bin = Data()
        for v: Float in [0, 1, 2, .nan, 4, 5] { withUnsafeBytes(of: v.bitPattern.littleEndian) { bin.append(contentsOf: $0) } }
        return try WingField(json: Data(json.utf8), binary: bin)
    }

    func testValuesAndStreamlines() throws {
        let f = try field()
        XCTAssertEqual(f.value("cp", at: SIMD2(1.5, 0.5)), 1)
        XCTAssertEqual(f.value("cp", at: SIMD2(2.5, 1.5)), 5)
        XCTAssertNil(f.value("cp", at: SIMD2(0.5, 1.5)))  // no flow there
        XCTAssertNil(f.value("cp", at: SIMD2(5, 1)))  // outside the window
        XCTAssertNil(f.value("speed", at: SIMD2(1, 1)))
        XCTAssertEqual(f.streamlines, [[SIMD2(0, 0.5), SIMD2(3, 0.5)]])
    }

    func testPixelsAreFlippedAndTransparentWithoutFlow() throws {
        let px = try field().pixels("cp")
        XCTAssertEqual(px.count, 3 * 2 * 4)
        XCTAssertEqual(Array(px[0..<4]), [0, 0, 0, 0])  // top-left is the NaN: transparent
        XCTAssertEqual(Array(px[8..<12]), [255, 255, 255, 255])  // top-right is 5: the top of the range
        XCTAssertEqual(Array(px[12..<16]), [0, 0, 0, 255])  // bottom-left is 0
    }

    func testRejectsAShortBinary() {
        let json = #"{"nx": 3, "ny": 2, "window": [0, 0, 3, 2], "streamlines": [], "scalars": [{"key": "cp", "name": "Cp", "min": 0, "max": 1, "range": [0, 1], "colormap": []}]}"#
        XCTAssertThrowsError(try WingField(json: Data(json.utf8), binary: Data(count: 8)))
    }
}

final class WingSweepTests: XCTestCase {
    func testAngles() {
        XCTAssertEqual(WingSweep.angles(from: -4, to: 4, step: 2), [-4, -2, 0, 2, 4])
        XCTAssertEqual(WingSweep.angles(from: 4, to: -4, step: -2), [-4, -2, 0, 2, 4])
        XCTAssertEqual(WingSweep.angles(from: 0, to: 20, step: 1, limit: 5).count, 5)
        XCTAssertEqual(WingSweep.angles(from: 0, to: 1, step: 0.5), [0, 0.5, 1])
    }

    func testDecodesTheEngineResult() throws {
        let row = #"{"alpha": -2.0, "folder": "a-2", "seconds": 61.5, "re": 450000, "mesh": {"cells": 32322, "triangles": 15443, "quads": 16879, "layers": 20, "first_cell_height_m": 1e-5, "layer_thickness_m": 0.004}, "mesh_level": "quick", "transition": [[0.1, 0.2]], "model": "sa", "model_name": "Spalart-Allmaras", "iterations": 900, "converged": true, "residual_drop": 5.1, "cl": -2.05, "cd": 0.045, "elements": [], "surface": [], "field_view": "field.json"}"#
        let json = #"{"data": {"rows": [\#(row)], "skipped": [4.0], "seconds": 290.2, "time_limit": 300}}"#
        let s = try WingSweep.decode(resultFile: Data(json.utf8))
        XCTAssertEqual(s.rows.count, 1)
        XCTAssertEqual(s.rows[0].alpha, -2)
        XCTAssertEqual(s.rows[0].folder, "a-2")
        XCTAssertEqual(s.rows[0].fieldView, "field.json")
        XCTAssertEqual(s.skipped, [4])
        XCTAssertEqual(s.timeLimit, 300)
    }
}

final class WingEstimateTests: XCTestCase {
    func testDecodesTheEngineResult() throws {
        let el = #"{"cl": -1.4478, "cd": 0.0287, "cm": -0.1, "cl_own": -2.123, "cd_own": 0.042, "cl_inviscid_own": -2.409, "effective_angle": 15.6, "upwash": -12.6, "transition_suction": 0.05, "transition_pressure": 0.6, "confidence": 0.99, "trusted": true, "held_below_stall": true}"#
        let json = #"{"data": {"ref_chord": 0.44, "re": [304000, 142000], "rows": [{"alpha": -2.0, "cl": -2.0, "cd": 0.04, "trusted": true, "elements": [\#(el)]}, {"alpha": 0.0, "cl": -1.87, "cd": 0.039, "trusted": false, "elements": [\#(el)]}]}}"#
        let e = try WingEstimate.decode(resultFile: Data(json.utf8))
        XCTAssertEqual(e.rows.count, 2)
        XCTAssertEqual(e.rows[0].elements[0].heldBelowStall, true)
        XCTAssertEqual(e.rows[0].elements[0].clInviscidOwn, -2.409)
        XCTAssertEqual(e.row(nearest: 0.4)?.alpha, 0)
        XCTAssertEqual(e.refChord, 0.44)
        XCTAssertNil(e.rows[0].elements[0].deflection)
        XCTAssertNil(e.rows[0].why)
    }

    func testDecodesWhyAnElementSeparates() throws {
        let el = #"{"cl": -0.4, "cd": 0.01, "cm": -0.1, "cl_own": -1.2, "cd_own": 0.03, "cl_inviscid_own": -1.5, "effective_angle": 12.3, "upwash": -12.3, "transition_suction": 0.05, "transition_pressure": 0.6, "confidence": 0.99, "trusted": true, "held_below_stall": false, "stall_angle": 15.0, "past_stall": true, "deflection": 45.6}"#
        let json = #"{"data": {"ref_chord": 0.44, "re": [304000], "rows": [{"alpha": 0.0, "cl": -1.9, "cd": 0.04, "trusted": true, "separating": true, "why": "Flap 1 is turned 45.6° past main, more than the 25° RANS has held: it separates", "elements": [\#(el)]}]}}"#
        let row = try XCTUnwrap(WingEstimate.decode(resultFile: Data(json.utf8)).rows.first)
        XCTAssertEqual(row.elements.first?.deflection, 45.6)
        XCTAssertEqual(row.why?.hasPrefix("Flap 1 is turned"), true)
        XCTAssertNil(row.warnings)
    }

    func testDecodesTheEstimatesWarnings() throws {
        let el = #"{"cl": -0.4, "cd": 0.01, "cm": -0.1, "cl_own": -1.2, "cd_own": 0.03, "cl_inviscid_own": -1.5, "effective_angle": 12.3, "upwash": -12.3, "transition_suction": 0.05, "transition_pressure": 0.6, "confidence": 0.99, "trusted": true, "held_below_stall": false}"#
        let json = #"{"data": {"ref_chord": 0.44, "re": [304000], "rows": [{"alpha": 0.0, "cl": -1.9, "cd": 0.04, "trusted": true, "warnings": ["NeuralFoil finds no stall angle for flap 2's section below 25°"], "elements": [\#(el)]}]}}"#
        let row = try XCTUnwrap(WingEstimate.decode(resultFile: Data(json.utf8)).rows.first)
        XCTAssertEqual(row.warnings, ["NeuralFoil finds no stall angle for flap 2's section below 25°"])
    }
}

final class WingStudyCheckTests: XCTestCase {
    func testDecodesChecksAndPicksRANSsBest() throws {
        let json = #"""
        {"study": "s", "objective": "max_cl", "objective_name": "Most downforce", "direction": "maximize",
         "spec": {"variables": [], "objective": "max_cl", "cd_cap": null, "cl_target": null, "sampler": "tpe", "solver": "estimate"},
         "trials": [], "best": null, "complete": 0, "failed": 0, "invalid": 0, "target": 200, "solver": "estimate",
         "checks": [{"number": 4, "estimate_value": 1.95, "cl": -1.80, "cd": 0.05, "load": 1.80, "value": 1.80, "feasible": true, "converged": true, "reason": null},
                    {"number": 9, "estimate_value": 1.94, "cl": -1.90, "cd": 0.04, "load": 1.90, "value": 1.90, "feasible": true, "converged": true, "reason": null},
                    {"number": 2, "estimate_value": 1.93, "converged": false, "reason": "not converged"}]}
        """#
        let s = try WingStudy.decode(exportFile: Data(json.utf8))
        XCTAssertEqual(s.solver, "estimate")
        XCTAssertEqual(s.checks?.count, 3)
        XCTAssertEqual(s.checks?[0].estimateValue, 1.95)
        XCTAssertEqual(s.bestCheck?.number, 9)  // RANS disagrees with the estimate's order
        XCTAssertNil(s.checks?[2].value)
        // Only a design RANS held is confirmed; one it failed or never ran is the estimate's alone.
        XCTAssertTrue(s.isConfirmed(9))
        XCTAssertFalse(s.isConfirmed(2))
        XCTAssertFalse(s.isConfirmed(7))
        var rans = s
        rans.solver = "rans"
        XCTAssertTrue(rans.isConfirmed(7))  // every trial of a RANS study is a RANS result
    }
}

final class LibraryPolarsTests: XCTestCase {
    func testDecodesAndSortsHighestFirst() throws {
        let json = """
        {"re": 300000.0, "n_crit": 9.0, "alphas": [-4, 24], "rows": {
          "naca/0012": {"cl_max": 1.19, "alpha_cl_max": 13, "ld_max": 52.3, "alpha_ld_max": 6, "cl_at_ld_max": 0.71, "cd_min": 0.0078, "trusted": true},
          "naca/4412": {"cl_max": 1.44, "alpha_cl_max": 17, "ld_max": 91.2, "alpha_ld_max": 7, "cl_at_ld_max": 1.2, "cd_min": 0.0085, "trusted": true},
          "naca/6412": {"cl_max": 1.60, "alpha_cl_max": 10, "ld_max": 96.8, "alpha_ld_max": 7, "cl_at_ld_max": 1.42, "cd_min": 0.0099, "trusted": false}}}
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("polars-\(UUID().uuidString).json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let polars = try XCTUnwrap(AirfoilLibrary.Polars.load(url))
        XCTAssertEqual(polars.re, 3e5)
        XCTAssertEqual(polars.rows["naca/4412"]?.alphaClMax, 17)
        XCTAssertEqual(polars.rows["naca/6412"]?.trusted, false)

        let library = ["0012", "2412", "4412", "6412"].compactMap { Airfoil.naca4($0) }
        XCTAssertEqual(library.count, 4)
        XCTAssertEqual(AirfoilLibrary.sorted(library, by: .clMax, polars: polars).map(\.key),
                       ["naca/6412", "naca/4412", "naca/0012", "naca/2412"])  // no polar for 2412: last
        XCTAssertEqual(AirfoilLibrary.sorted(library, by: .name, polars: polars).map(\.key), library.map(\.key))
        XCTAssertEqual(AirfoilLibrary.sorted(library, by: .ldMax, polars: nil).map(\.key), library.map(\.key))
    }
}

final class AirfoilReshapeTests: XCTestCase {
    /// y on the upper and lower surfaces at x, by straight lines between points.
    private func surfaces(_ a: Airfoil, at x: Double) -> (upper: Double, lower: Double) {
        let i = a.coords.indices.min { a.coords[$0].x < a.coords[$1].x }!
        func at(_ s: [SIMD2<Double>]) -> Double {
            let s = s.sorted { $0.x < $1.x }
            let k = s.firstIndex { $0.x >= x }!
            let p = s[k - 1], q = s[k]
            return p.y + (q.y - p.y) * (x - p.x) / (q.x - p.x)
        }
        return (at(Array(a.coords[...i])), at(Array(a.coords[i...])))
    }

    func testCamberAndThicknessAsTheEngineDoes() throws {
        let base = try XCTUnwrap(Airfoil.naca4("0012"))
        XCTAssertEqual(base.reshaped(camber: 0, thickness: 1), base)
        let cambered = base.reshaped(camber: 0.02, thickness: 1)
        let mid = surfaces(cambered, at: 0.5)
        XCTAssertEqual((mid.upper + mid.lower) / 2, 0.02, accuracy: 3e-4)
        XCTAssertEqual(mid.upper - mid.lower, surfaces(base, at: 0.5).upper - surfaces(base, at: 0.5).lower, accuracy: 3e-4)
        let thin = base.reshaped(camber: 0, thickness: 0.75)
        XCTAssertEqual(surfaces(thin, at: 0.3).upper - surfaces(thin, at: 0.3).lower, 0.75 * 0.12, accuracy: 0.002)
        XCTAssertEqual(thin.coords.count, base.coords.count)
        XCTAssertTrue(thin.key.hasPrefix("shaped/"))

        let wing = Wing(elements: [WingElement(airfoil: base, chord: 0.3), WingElement(airfoil: base, chord: 0.14)])
        let trial = WingStudy.Trial(number: 3, state: "complete", value: 1, params: ["camber_1": 0.02, "angle_1": 20],
                                    placement: [.init(angle: 0, leadingEdge: [0, 0]), .init(angle: 20, leadingEdge: [0.28, 0.02])])
        let shaped = try XCTUnwrap(wing.applying(trial))
        XCTAssertEqual(shaped.elements[0].airfoil, base)
        XCTAssertEqual(shaped.elements[1].airfoil, cambered)

        // Loading it again onto the shaped wing, with the study's sections,
        // gives the same wing: shapes never stack.
        let again = try XCTUnwrap(shaped.applying(trial, sections: [base, base]))
        XCTAssertEqual(again.elements[1].airfoil, cambered)
        XCTAssertEqual(again.elements[1].airfoil.name, "NACA 0012 (camber +2.0%, thickness 100%)")
    }

    func testShapedSectionsAreMeasured() throws {
        // measured() reads a section the engine's way: NACA 4412 is 12% thick near 30% chord, 4% camber at 40%.
        let naca4412 = try XCTUnwrap(Airfoil.naca4("4412"))
        var wrong = naca4412
        (wrong.thickness, wrong.camber) = (0.5, 0.5)
        let m = wrong.measured()
        XCTAssertEqual(m.thickness, 0.12, accuracy: 1e-3)
        XCTAssertEqual(m.thicknessX, 0.3, accuracy: 0.03)
        XCTAssertEqual(m.camber, 0.04, accuracy: 1e-4)
        XCTAssertEqual(m.camberX, 0.4, accuracy: 0.01)

        // A reshape of a reshape: the numbers follow the shape, not the sums of the requests.
        let twice = naca4412.reshaped(camber: 0.02, thickness: 1).reshaped(camber: 0, thickness: 0.5)
        XCTAssertEqual(twice.thickness, 0.06, accuracy: 1e-3)
        XCTAssertEqual(twice.camber, twice.measured().camber)
        XCTAssertLessThan(twice.camber, 0.06 - 2e-4)  // the parabola peaks at 50%, the 4412's camber at 40%

        // A study that started on a reshaped wing: its base is not the library section.
        let naca0012 = try XCTUnwrap(Airfoil.naca4("0012"))
        XCTAssertEqual(naca0012.studyBase(recorded: naca0012.coords), naca0012)
        let base = naca0012.studyBase(recorded: naca4412.coords)
        XCTAssertEqual(base.name, "NACA 0012 (study start)")
        XCTAssertEqual(base.camber, 0.04, accuracy: 1e-4)
        XCTAssertEqual(base.reshaped(camber: 0, thickness: 0.5).name, "NACA 0012 (study start) (camber +0.0%, thickness 50%)")

        // Saved wings with the old summed numbers are measured again on load.
        var stale = naca4412.reshaped(camber: 0, thickness: 0.5)
        stale.thickness = 0.12
        let wing = Wing(elements: [WingElement(airfoil: stale, chord: 0.3)])
        let loaded = try JSONDecoder().decode(Wing.self, from: JSONEncoder().encode(wing))
        XCTAssertEqual(loaded.elements[0].airfoil.thickness, 0.06, accuracy: 1e-3)
    }
}

final class FiniteWingTests: XCTestCase {
    func testEstimatedAndTypedFactors() throws {
        let s = try XCTUnwrap(Airfoil.naca4("4412"))
        var w = Wing(elements: [WingElement(airfoil: s, chord: 0.30), WingElement(airfoil: s, chord: 0.14)], span: 1.0, factor3D: 0.8)
        XCTAssertNil(w.finite3D)
        XCTAssertEqual(w.carContribution(cl: -2, cd: 0.04).cla, 2 * 0.44 * 0.8, accuracy: 1e-12)  // as typed, as before
        w.endplateHeight = 0.25
        let f = try XCTUnwrap(w.finite3D)
        XCTAssertEqual(f.aspectRatio, 1 / 0.44, accuracy: 1e-9)
        XCTAssertEqual(f.effectiveAspectRatio, 1 / 0.44 * 1.475, accuracy: 1e-9)
        XCTAssertEqual(w.liftFactor3D, f.effectiveAspectRatio / (f.effectiveAspectRatio + 2), accuracy: 1e-12)
        // The same numbers as the engine's wing/finite.py test.
        let car = w.carContribution(cl: -2, cd: 0.04)
        let cl3 = 2 * w.liftFactor3D
        XCTAssertEqual(car.cla, cl3 * 0.44, accuracy: 1e-12)
        XCTAssertEqual(car.cda, (0.04 + cl3 * cl3 / (Double.pi * f.effectiveAspectRatio)) * 0.44, accuracy: 1e-12)
    }
}

final class GroundEffectTests: XCTestCase {
    /// The image method equals solving the mirrored wing as a real body, as in the engine's test.
    func testImagesAreTheMirroredWing() throws {
        var w = Wing(elements: [WingElement(airfoil: Airfoil.naca4("4412")!, chord: 0.3, angle: 4)])
        let wing = w.elements[0].placed()
        let g = (wing.map(\.y).min() ?? 0) - 0.06
        let mirror = Array(wing.map { SIMD2($0.x, 2 * g - $0.y) }.reversed())
        let pair = try XCTUnwrap(PanelSolver(elements: [wing, mirror], refChord: 0.3)).solve(alphaDeg: 0)
        let image = try XCTUnwrap(PanelSolver(elements: [wing], refChord: 0.3, ground: g)).solve(alphaDeg: 0)
        XCTAssertEqual(image.cl[0], pair.cl[0], accuracy: 1e-6 * abs(pair.cl[0]))

        // Through the wing model: more downforce over the ground, and the line drawn along the flow.
        let free = try XCTUnwrap(PanelSolver(elements: [wing], refChord: 0.3)).solve(alphaDeg: 0).clTotal
        w.rideHeight = 0.06
        let ge = try XCTUnwrap(w.inGroundEffect)
        let near = try XCTUnwrap(PanelSolver(elements: ge.elements, refChord: 0.3, ground: ge.ground)).solve(alphaDeg: 0).clTotal
        XCTAssertLessThan(near, free)
        XCTAssertLessThan(free, 0)
        w.alpha = 3
        let line = try XCTUnwrap(w.groundLine)
        XCTAssertEqual(line.direction.y / line.direction.x, tan(3 * Double.pi / 180), accuracy: 1e-12)
    }
}
