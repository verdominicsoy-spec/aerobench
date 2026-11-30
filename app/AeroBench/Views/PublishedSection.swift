import SwiftUI

/// The accuracy window's comparison with published multi-element wind-tunnel data: each point
/// the tunnel measured, the live estimate and RANS on the same geometry, and how far each is off.
/// The numbers come from docs/validation/published (quick.py and rans_runs.py, then compare.py);
/// rerun those and update `points` and `rans` here when a solver changes.
struct PublishedSection: View {
    struct Point: Identifiable {
        var id: String { "\(name) \(alpha) \(quantity)" }
        let name: String
        let alpha: String
        let quantity: String  // "Cl" or "Cd"
        let tunnel: Double
        let estimate: Double
        let rans: Double?
        var note: String? = nil
    }

    /// RANS here: SU2 on the quick mesh, as in docs/validation/published/README.md
    static let rans = "SST-LM (the default), quick mesh"

    static let points: [Point] = [
        Point(name: "NLR 7301, gap 2.6%", alpha: "13.1°", quantity: "Cl", tunnel: 3.141, estimate: 3.158, rans: 3.221),
        Point(name: "NLR 7301, gap 1.3%", alpha: "6.0°", quantity: "Cl", tunnel: 2.416, estimate: 2.352, rans: 2.424),
        Point(name: "30P30N", alpha: "8.1°", quantity: "Cl", tunnel: 3.135, estimate: 3.150, rans: 3.162),
        Point(name: "30P30N", alpha: "16.2°", quantity: "Cl", tunnel: 3.976, estimate: 3.999, rans: 4.056),
        Point(name: "30P30N", alpha: "21.3°", quantity: "Cl", tunnel: 4.278, estimate: 4.505, rans: 4.518, note: "about Cl max; SST-LM misses the stall, fully turbulent SST reads 4.249"),
        Point(name: "30P30N", alpha: "23.3°", quantity: "Cl", tunnel: 4.170, estimate: 4.690, rans: nil, note: "past Cl max; the estimate flags it separating, SST-LM does not converge"),
        Point(name: "NLR 7301, gap 2.6%", alpha: "13.1°", quantity: "Cd", tunnel: 0.0445, estimate: 0.0459, rans: 0.0410),
        Point(name: "NLR 7301, gap 1.3%", alpha: "6.0°", quantity: "Cd", tunnel: 0.0229, estimate: 0.0287, rans: 0.0236),
    ]

    var body: some View {
        SnellSection("Against published multi-element data",
                     footer: "NLR 7301 main and flap (van den Berg and Oskam, NLR MP 79034 U, AGARD AR-138 case A2, Re 2.5 million) and the 30P30N three-element wing (NASA Langley LTPT, Re 9 million; Klausmeyer and Lin, NASA TM-112858), each on its published geometry. RANS: \(Self.rans). Both tunnels ran at Mach 0.2, about 2% more lift than these incompressible solvers can show.") {
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("Case").gridColumnAlignment(.leading)
                    Text("Angle")
                    Text("")
                    Text("Tunnel")
                    Text("Estimate")
                    Text("RANS")
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                ForEach(Self.points) { p in
                    GridRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            if let note = p.note { Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)) }
                        }
                        .gridColumnAlignment(.leading)
                        Text(p.alpha)
                        Text(p.quantity).foregroundStyle(.white.opacity(0.6))
                        Text(value(p.tunnel, p.quantity))
                        off(p.estimate, p)
                        if let r = p.rans { off(r, p) } else { Text("—").foregroundStyle(.white.opacity(0.5)) }
                    }
                }
            }
            .font(.system(size: 14).monospacedDigit())
        }
    }

    private func value(_ v: Double, _ quantity: String) -> String {
        quantity == "Cd" ? String(format: "%.4f", v) : String(format: "%.3f", v)
    }

    /// The value and how far it is from the tunnel; beyond 5% (lift) or 15% (drag) it reads in clay
    private func off(_ v: Double, _ p: Point) -> some View {
        let e = v / p.tunnel - 1
        let limit = p.quantity == "Cd" ? 0.15 : 0.05
        return VStack(alignment: .trailing, spacing: 0) {
            Text(value(v, p.quantity))
            Text(String(format: "%+.1f%%", e * 100)).font(.system(size: 12))
                .foregroundStyle(abs(e) > limit ? Snell.C.clayInk : .white.opacity(0.5))
        }
    }
}
