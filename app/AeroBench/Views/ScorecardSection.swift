import AeroBenchKit
import SwiftUI

/// The accuracy window's scorecard: every published case against the pass rule
/// (aeroengine/scorecard.py), from the stored validation runs. A case passes when every
/// attached angle is within the lift and drag band and, where the tunnel stalls, Cl max and
/// its angle are too. A RANS answer that did not converge never passes.
struct ScorecardSection: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Group {
            if let s = app.scorecard {
                card(s)
            } else {
                SnellSection("Against published data") {
                    Text(app.scorecardNote ?? "Scoring the published cases")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.inkSecondary)
                }
            }
        }
        .task { await app.loadScorecard() }
    }

    private func card(_ s: Scorecard) -> some View {
        SnellSection("Against published data: \(s.passed) of \(s.cases.count) pass",
                     footer: "A case passes when every attached angle is within ±\(pct(s.rule.lift)) lift and ±\(pct(s.rule.drag)) drag of the tunnel and, where the tunnel stalls, Cl max is within ±\(pct(s.rule.clMax)) at an angle within \(String(format: "%.1f", s.rule.stallDeg))°. A RANS answer that did not settle never passes; a flow with no steady answer is scored on its mean. Sections are compared 2D; Zerihan's wing as on the car against his balance. Scored \(s.date.prefix(10)).") {
            VStack(alignment: .leading, spacing: 10) {
                if let note = s.convergenceNote {
                    Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(s.cases) { c in row(c, s.rule) }
                ForEach(s.optimiser ?? []) { o in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(o.pass ? "Pass" : "Outside").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(o.pass ? Snell.C.sageInk : Snell.C.clayInk).frame(width: 54, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Optimiser: \(o.name)").font(.system(size: 14))
                            Text(optimiserLine(o)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !s.limits.isEmpty {
                    Text("Known limits").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                    ForEach(s.limits, id: \.regime) { l in
                        Text("\(l.regime): \(l.what). \(l.evidence)")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func row(_ c: Scorecard.Case, _ rule: Scorecard.Rule) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(c.pass ? "Pass" : "Outside")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(c.pass ? Snell.C.sageInk : Snell.C.clayInk)
                .frame(width: 54, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name).font(.system(size: 14))
                Text(regime(c)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                if let why = c.why {
                    Text(why).font(.system(size: 12)).foregroundStyle(Snell.C.clayInk).fixedSize(horizontal: false, vertical: true)
                } else if let note = c.note {
                    Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                err("lift", c.worstLift, rule.lift)
                err("drag", c.worstDrag, rule.drag)
                if let m = c.clMax, let e = m.err { err("Cl max", e, rule.clMax) }
            }
            .font(.system(size: 12).monospacedDigit())
        }
    }

    private func err(_ what: String, _ e: Double?, _ limit: Double) -> some View {
        Text(e.map { "\(what) " + String(format: "%+.1f%%", $0 * 100) } ?? "\(what) –")
            .foregroundStyle(e.map { abs($0) > limit ? Snell.C.clayInk : .white.opacity(0.7) } ?? .white.opacity(0.4))
    }

    private func regime(_ c: Scorecard.Case) -> String {
        var parts = [c.source]
        if let re = c.regime.re { parts.append(re >= 1e6 ? String(format: "Re %.1f million", re / 1e6) : String(format: "Re %.0f,000", re / 1e3)) }
        if let n = c.regime.elements { parts.append(n == 1 ? "1 element" : "\(n) elements") }
        if let h = c.regime.groundHc { parts.append(String(format: "h/c %.3g", h)) }
        parts.append(c.model)
        return parts.joined(separator: " · ")
    }

    private func optimiserLine(_ o: Scorecard.Optimiser) -> String {
        func d(_ x: Scorecard.Optimiser.Design) -> String {
            String(format: "flap %.1f°", x.flap) + (x.gap.map { String(format: ", gap %.1f mm", $0 * 1000) } ?? "")
                + (x.height.map { String(format: ", ride height %.0f mm", $0 * 1000) } ?? "") + String(format: ", Cl %.3f", x.cl)
        }
        let t = "best of a RANS grid: " + d(o.truth)
        guard let p = o.pick else { return "Design found no design that held in RANS; " + t }
        let short = o.shortfall.map { String(format: "%+.1f%%", -$0 * 100) } ?? "–"
        return "Design's pick: " + d(p) + " (" + short + ") against the " + t
            + (o.ransTrials.map { " · \($0) RANS runs" } ?? "")
    }

    private func pct(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }
}
