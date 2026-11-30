import AeroBenchKit
import SwiftUI

/// The Design card (mockup A): every setting a chip, one Design button, and
/// the finalists RANS checked, of which you pick the final design.
struct DesignCard: View {
    @Environment(AppState.self) private var app
    @State private var more = false

    var body: some View {
        @Bindable var lab = app.wingLab
        let d = lab.design
        let running = lab.designRun.map { !$0.status.isFinished } ?? false
        SnellSection("Design", footer: (app.designFrame.onCar ? "Fills the car's rules box for this end. " : "Fills Wing Lab's rules box. ")
                   + (d.ransMinutes == 0 ? "No RANS: the finalists are the estimate's best, unchecked."
                                         : "The estimate finds the region; RANS searches it and decides: every finalist is a RANS answer that converged and stayed attached.")) {
            HStack(spacing: Snell.Space.s2) {
                chip(lab.wing.rulesFor == .front ? "Front wing" : "Rear wing") {
                    Button("Front wing") { lab.edit("Make Front Wing") { $0.switchRules(to: .front) } }
                    Button("Rear wing") { lab.edit("Make Rear Wing") { $0.switchRules(to: .rear) } }
                }
                chip(d.startFrom == .scratch ? "From scratch" : "From this wing") {
                    Button("From scratch") { lab.design.startFrom = .scratch }
                    Button("From this wing") { lab.design.startFrom = .existing }.disabled(lab.wing.elements.isEmpty)
                }
                chip("\(d.startFrom == .existing ? lab.wing.elements.count : d.elements) elements") {
                    ForEach(2...5, id: \.self) { n in Button("\(n) elements") { lab.design.elements = n } }
                }
                .disabled(d.startFrom == .existing)
                .help(d.startFrom == .existing ? "From this wing: its own elements" : "")
            }
            HStack(spacing: Snell.Space.s2) {
                chip(d.goal.title) {
                    ForEach(WingLabModel.DesignGoal.allCases) { g in
                        Button(g.title) { lab.design.goal = g }.disabled(g == .balance)
                    }
                }
                .help("Hit a balance needs a 3D car: car runs are 2D")
                chip(d.ransMinutes == 0 ? "No RANS" : "RANS \(Self.duration(d.ransMinutes))") {
                    Button("No RANS (estimate only)") { lab.design.refineMinutes = 0 }
                    ForEach([30.0, 60, 120, 240, 480], id: \.self) { m in
                        Button("RANS for \(Self.duration(m))") { lab.design.refineMinutes = m }
                    }
                }
                .help("How long RANS searches around the estimate's best. Longer finds a better wing.")
                Button { more.toggle() } label: { Label("More", systemImage: "slider.horizontal.3") }
                    .popover(isPresented: $more) { moreSettings.padding(Snell.Space.s4).frame(width: 300) }
            }
            if d.goal == .maxClaCdaCap {
                NumberField(label: "Wing CdA at most", unit: "m²",
                            value: Binding(get: { lab.design.cdaCap }, set: { lab.design.cdaCap = max($0, 0.01) }))
            }
            if d.goal == .minCdaClaTarget {
                NumberField(label: "Downforce ClA at least", unit: "m²",
                            value: Binding(get: { lab.design.claTarget ?? 1.0 }, set: { lab.design.claTarget = max($0, 0.01) }))
            }
            if d.goal == .balance {
                NumberField(label: "Rear share", unit: "%", value: Binding(get: { lab.design.rearTarget },
                                                                         set: { lab.design.rearTarget = min(max($0, 0), 100) }))
            }
            HStack {
                Button("Design") { app.runDesign() }
                    .buttonStyle(SnellButtonStyle(kind: .prominent))
                    .disabled(running)
                Text(timeText).font(.system(size: 12)).foregroundStyle(Snell.C.inkSecondary)
            }
            if let job = lab.designRun, !job.status.isFinished || job.status == .failed { JobInlineStatus(job: job) }
            if app.settings.su2Executable == nil {
                Text("No SU2: finalists are the estimate's, unchecked.").font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk)
            }
            if let r = lab.designResult { finalists(r) }
        }
    }

    private var timeText: String {
        let lab = app.wingLab
        let rans = app.settings.su2Executable == nil ? 0 : lab.design.ransMinutes
        let minutes = Double(lab.optimise.trials) * 0.4 / 60 + rans
        return "about " + Self.duration(max(minutes.rounded(), 1)) + (rans > 0 ? ", most of it RANS" : "")
    }

    @ViewBuilder private func finalists(_ r: WingDesignResult) -> some View {
        let lab = app.wingLab
        let car = r.finalists.contains { $0.carCla != nil }
        if r.finalists.isEmpty, r.checked == true {
            HStack {
                Text("RANS found no design that converged and stayed attached near the estimate's best.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Search 1 h More") {
                    lab.design.refineMinutes = lab.design.ransMinutes + 60
                    app.runDesign()
                }
            }
        } else if r.finalists.isEmpty {
            Text("No design held even in the estimate: every trial separated or broke the box. Try more trials (More), fewer elements, or a higher start.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk).fixedSize(horizontal: false, vertical: true)
        }
        if !r.finalists.contains(where: \.held), r.finalists.contains(where: { $0.rans != nil }) {
            HStack {
                Text("None held in RANS: each separated or did not converge.").font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk)
                Spacer()
                Button("Search 1 h More") {
                    lab.design.refineMinutes = lab.design.ransMinutes + 60
                    app.runDesign()
                }
            }
        }
        ForEach(r.finalists) { f in
            let shown = lab.designShown == f.number
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Trial \(f.number)").font(.system(size: 13, weight: .semibold))
                    Text(verdict(f)).font(.system(size: 12, weight: .medium)).foregroundStyle(f.held ? Snell.C.sageInk : Snell.C.inkSecondary)
                    Spacer()
                    if shown {
                        Button("Use This Wing") { app.useFinalist(f) }
                            .help("On the canvas, saved as a new card and put on the car")
                    }
                }
                Text(numbers(f, car: car)).font(.system(size: 12, weight: .medium)).monospacedDigit()
            }
            .padding(Snell.Space.s2)
            .background(RoundedRectangle(cornerRadius: Snell.Radius.sm, style: .continuous).fill(shown ? Snell.C.sageWash : Snell.C.inset))
            .contentShape(Rectangle())
            .onTapGesture { app.showFinalist(f) }
        }
    }

    private func verdict(_ f: WingDesignResult.Finalist) -> String {
        guard let v = f.rans else { return "unconfirmed: estimate only" }
        if f.held { return "held in RANS" }
        if v.separated == true { return "separated" }
        return v.converged == false ? "did not converge" : "did not hold"
    }

    private func numbers(_ f: WingDesignResult.Finalist, car: Bool) -> String {
        func n(_ v: Double?, _ fmt: String) -> String { v.map { String(format: fmt, $0) } ?? "–" }
        var s = "ClA " + n(f.cla, "%.3f") + "   CdA " + n(f.cda, "%.3f") + "   ClA/CdA " + n(f.claCda, "%.1f")
        if car { s += "   car " + n(f.carCla, "%.2f") + " / " + n(f.carCda, "%.2f") }
        if let r = f.rearShare { s += String(format: "   rear %.0f %%", r * 100) }
        return s + " (\(f.from))"
    }

    static func duration(_ minutes: Double) -> String {
        minutes < 60 ? String(format: "%.0f min", minutes)
            : minutes.truncatingRemainder(dividingBy: 60) == 0 ? String(format: "%.0f h", minutes / 60)
            : String(format: "%.1f h", minutes / 60)
    }

    private func chip<Content: View>(_ title: String, @ViewBuilder _ items: () -> Content) -> some View {
        Menu(title, content: items).snellMenuStyle()
    }

    @ViewBuilder private var moreSettings: some View {
        @Bindable var lab = app.wingLab
        VStack(alignment: .leading, spacing: Snell.Space.s3) {
            Text("More").font(.system(size: 16, weight: .semibold))
            Stepper("Trials: \(lab.optimise.trials)", value: $lab.optimise.trials, in: 20...5000, step: 50)
            SnellRow("Sampler") {
                SnellMenu(label: "Sampler", selection: $lab.optimise.sampler, options: [("tpe", "TPE"), ("cmaes", "CMA-ES")])
            }
            NumberField(label: "Thinnest section", unit: "%", value: Binding(get: { lab.design.minThickness },
                                                                              set: { lab.design.minThickness = min(max($0, 2), 30) }))
            Text("RANS uses the mesh and model under Solvers; the speed and ride height are the wing's own. The Optimise section below holds the same study settings.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
