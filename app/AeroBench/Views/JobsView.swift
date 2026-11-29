import AeroBenchKit
import AppKit
import SwiftUI

struct JobsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        let jobs = app.jobs
        if jobs.jobs.isEmpty {
            SnellEmptyState(title: "No jobs yet", line: "Every engine run from every tool lands here.") {
                Button("Ping engine") { app.runPing() }.buttonStyle(SnellButtonStyle())
            }
            .snellRegion()
        } else {
            HSplitView {
                List(jobs.jobs, selection: Binding(get: { jobs.selected?.id }, set: { jobs.selectedID = $0 })) { job in
                    JobRow(job: job)
                        .contextMenu {
                            Button("Reveal in Finder") { jobs.revealInFinder(job) }
                            Button("Copy Log") { jobs.copyLog(job) }
                            Button("Run Again") { jobs.runAgain(job) }
                            if !job.status.isFinished {
                                Divider()
                                Button("Cancel Job") { jobs.cancel(job) }.disabled(job.cancelRequested)
                            }
                        }
                }
                .scrollContentBackground(.hidden)
                .snellRegion()
                .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)

                Group {
                    if let job = jobs.selected { JobDetailView(job: job) }
                }
                .snellRegion()
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct JobStatusIcon: View {
    let status: JobStatus

    var body: some View {
        switch status {
        case .queued: Image(systemName: "clock").foregroundStyle(Snell.C.inkSecondary)
        case .running: Image(systemName: "play.circle").foregroundStyle(Snell.C.sageInk)
        case .succeeded: Image(systemName: "checkmark.circle").foregroundStyle(Snell.C.sageInk)
        case .failed: Image(systemName: "xmark.octagon").foregroundStyle(Snell.C.critical)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(Snell.C.inkSecondary)
        }
    }
}

struct JobRow: View {
    let job: JobItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                JobStatusIcon(status: job.status)
                Text(job.title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(job.created, format: .dateTime.day().month().hour().minute().second())
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Snell.C.inkTertiary)
            }
            if job.status == .running {
                ProgressView(value: job.progress, total: 100)
            }
            if let line = subtitle {
                Text(line).font(.system(size: 12)).foregroundStyle(Snell.C.inkSecondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String? {
        switch job.status {
        case .running: job.cancelRequested ? "cancelling…" : job.progressMessage
        case .failed, .cancelled: job.message
        default: nil
        }
    }
}

struct JobDetailView: View {
    @Environment(AppState.self) private var app
    let job: JobItem
    private static let previewLimit = 20_000

    var body: some View {
        VStack(alignment: .leading, spacing: Snell.Space.s4) {
            HStack(alignment: .firstTextBaseline, spacing: Snell.Space.s2) {
                JobStatusIcon(status: job.status)
                Text(job.title).font(.system(size: 20, weight: .semibold))
                Text(job.status.rawValue).font(.system(size: 14)).foregroundStyle(Snell.C.inkSecondary)
                Spacer()
                if !job.status.isFinished {
                    Button("Cancel job") { app.jobs.cancel(job) }
                        .buttonStyle(SnellButtonStyle())
                        .disabled(job.cancelRequested)
                }
                Button("Run again") { app.jobs.runAgain(job) }.buttonStyle(SnellButtonStyle())
                Button("Reveal in Finder") { app.jobs.revealInFinder(job) }.buttonStyle(SnellButtonStyle())
            }
            Text("\(job.command)  \(job.id)").font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Snell.C.inkTertiary).textSelection(.enabled)

            if job.status == .running || job.status == .succeeded {
                ProgressView(value: job.progress, total: 100) {
                    Text(job.progressMessage.isEmpty ? " " : job.progressMessage).font(.system(size: 12))
                }
            }

            if job.status == .failed, let message = job.message {
                Label(message, systemImage: "xmark.octagon").foregroundStyle(Snell.C.critical)
                if let detail = job.detail { inset(detail, maxHeight: 120) }
            }

            if let result = job.resultText {
                HStack(spacing: Snell.Space.s2) {
                    Text("result.json").font(.system(size: 14, weight: .semibold))
                    if result.count > Self.previewLimit {
                        Text("first \(Self.previewLimit / 1000) kB of \(result.utf8.count / 1000) kB")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.inkTertiary)
                    }
                    Spacer()
                    Button("Open") { NSWorkspace.shared.open(job.workdir.appendingPathComponent(JobFolder.resultFile)) }
                        .buttonStyle(SnellButtonStyle(kind: .plain))
                }
                // One Text can't lay out a large file (it draws blank), so show the start.
                inset(result.count > Self.previewLimit ? String(result.prefix(Self.previewLimit)) + "\n…" : result, maxHeight: 160)
            }

            LogView(lines: job.log)
        }
        .padding(Snell.Space.s3)
    }

    /// Monospaced text in the pane's inset tint, scrolling past `maxHeight`
    private func inset(_ text: String, maxHeight: CGFloat) -> some View {
        ScrollView {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Snell.Space.s3)
        }
        .frame(maxHeight: maxHeight)
        .background(RoundedRectangle(cornerRadius: Snell.Radius.md, style: .continuous).fill(Snell.C.inset))
    }
}

/// A job's log on the console: machine output, one console per screen.
struct LogView: View {
    let lines: [LogLine]

    var body: some View {
        SnellConsole {
            VStack(alignment: .leading, spacing: 8) {
                SnellConsoleMeta(text: "Log, \(lines.count) \(lines.count == 1 ? "line" : "lines")")
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(lines) { line in
                                Text(line.level == "saved" ? line.text : "[\(line.level)] \(line.text)")
                                    .foregroundStyle(color(for: line))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(line.id)
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: lines.count) {
                        if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func color(for line: LogLine) -> Color {
        switch line.level {
        case "error", "stderr": Snell.C.critical
        case "warning": Snell.C.clayInk
        case "saved": Snell.C.sage
        default: Snell.C.ink
        }
    }
}

extension JobItem {
    /// The command in words, for the jobs list.
    var title: String {
        switch command {
        case "airfoil-fetch": "Download airfoil library"
        case "airfoil-index": "Index airfoil library"
        case "airfoil-import": "Import airfoils"
        case "airfoil-delete": "Delete airfoils"
        case "airfoil-polars": "Library polars"
        case "wing-polar": "Element polar"
        case "wing-estimate": "Estimate"
        case "wing-rans": "RANS CFD"
        case "wing-sweep": "RANS angle sweep"
        case "wing-optimise": "Optimise"
        case "wing-shortlist": "Find sections"
        case "wing-starter": "Set up from scratch"
        case "su2-install": "Install SU2"
        case "lapsim": "Lap Sim"
        case "tessellate": "Open CAD"
        case "cad-check": "Check geometry"
        case "cad-repair": "Repair geometry"
        case "flow-demo": "Flow demo sweep"
        case "flow-detect": "Detect flow layout"
        case "flow-preview": "Flow preview"
        case "flow-reconstruct": "Reconstruct flow"
        case "flow-iso": "Isosurface"
        case "flow-object": "Flow object"
        case "flow-object-step": "Export body (STEP)"
        case "flow-export": "Export flow"
        case "ping": "Ping engine"
        case "dummy": "Dummy job"
        default: command
        }
    }
}
