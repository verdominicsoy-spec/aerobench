import SwiftUI

/// What each solver is good for and how far to trust it, with the numbers
/// from the validation runs (docs/DECISIONS.md has the details).
struct AccuracyHelpView: View {
    private struct Solver: Identifiable {
        let name: String
        let speed: String
        let goodFor: String
        let trust: String
        let misses: String
        var id: String { name }
    }

    private let solvers = [
        Solver(name: "Quick viscous (NeuralFoil)", speed: "seconds",
               goodFor: "Choosing a section: its polar, drag and where the flow turns turbulent.",
               trust: "One section against the UIUC tunnel (171 runs on 52 sections, Re 150,000 to 520,000): lift a median 4.8% off, over half within 5%; drag a median 8% off, 84% within 15%. NACA 0012 at Re 6 million: lift 4.5%, drag 2.6%. The most cambered sections (S1223) read 8–13% high. Rows it is unsure of are marked.",
               misses: "The other elements. Each section is run alone."),
        Solver(name: "Live estimate", speed: "the panel method under 50 ms while dragging, NeuralFoil's lift and drag about 30 ms later; the optimiser runs a few hundred in a minute",
               goodFor: "Every element together: how the load splits, Cl and Cd against wing angle, element angles in the optimiser, and spotting a flap about to separate.",
               trust: "On the main-and-flap wing, lift within about 2% of RANS and drag about 10% high until the flap nears separation. Flags the flap within 2° of its stall angle.",
               misses: "Gap size barely changes its answer, so gaps and overlaps need RANS. Not checked on slats. Past separation its numbers mean nothing. Close to the ground its lift can read up to 47% low (Zerihan's front wing in ground effect), so it only ranks wings there: check the finalists with RANS."),
        Solver(name: "RANS CFD (SU2)", speed: "about 1½ min on the Quick mesh, several on Medium",
               goodFor: "The real slot flow, separation and gap effects. The last check here before STAR-CCM+.",
               trust: "NACA 0012 at Re 6 million: lift within 2% of Ladson's wind tunnel data, drag 5–15% high up to 10°. 30P30N three-element wing: within 2% up to 16°; near Cl max the transition model keeps climbing (6% high at 21°), so check a slatted wing there fully turbulent, which finds the stall within 1%. NLR 7301 main and flap: lift within 3%, drag within 8%. Quick mesh within 0.3% of Medium. As on the car (span, endplates and ground): Zerihan's front wing in ground effect within 3% of the balance from h/c 0.45 down to 0.13, separation within 0.03 chord of his oil flow at every height, and it finds the main-element stall STAR-CCM+ found on frontwing#1. Lift at FS Reynolds numbers within about 4% of the tunnel.",
               misses: "As on the car means one section at the angle the span and endplates leave it: no tip vortex on the section, no car around it. In free air Zerihan's wing reads 10% low (about 4 points of that are his tunnel's walls). Closer to the ground than 0.13 chords it reads 5–10% low: the tip vortex stops rolling up there and the model still counts its downwash. Drag reads 5–34% high where a laminar bubble sits, and the app shows that band. Runs that do not settle are shown as not converged, never as results. Flows with no steady answer show their mean, labelled unsteady."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("How far to trust each solver")
                    .font(.system(size: 15, weight: .semibold))
                Text("AeroBench is a quick sanity check before you spend hours in STAR-CCM+. Use the fast solvers to narrow things down and RANS to check the few designs worth a proper run.")
                    .foregroundStyle(.white.opacity(0.6))
                ForEach(solvers) { s in
                    SnellSection(s.name) {
                        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                            row("Speed", s.speed)
                            row("Good for", s.goodFor)
                            row("Trust", s.trust)
                            row("Misses", s.misses)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                PublishedSection()
                UIUCSection()
                Text("RANS runs as on the car when 3D is on; everything else is 2D. A 3D wing makes less lift than its section, so a 2D number will be above STAR-CCM+ on the full car.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(20)
            .frame(maxWidth: 680, alignment: .leading)
        }
        .frame(minWidth: 420, minHeight: 360)
    }

    private func row(_ label: String, _ text: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.white.opacity(0.6))
                .gridColumnAlignment(.trailing)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
