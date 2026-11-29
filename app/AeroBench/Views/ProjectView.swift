import AeroBenchKit
import AppKit
import SwiftUI

struct ProjectView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        if let project = app.project {
            ProjectDetailView(project: project)
        } else {
            WelcomeView()
        }
    }
}

struct WelcomeView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Snell.Space.s4) {
                VStack(alignment: .leading, spacing: Snell.Space.s3) {
                    Text("No project open").font(.system(size: 20, weight: .semibold))
                    Text("A project is a folder: project.json, one subfolder per tool, and jobs/ for every run.")
                        .font(.system(size: 14)).foregroundStyle(Snell.C.inkSecondary)
                    HStack(spacing: Snell.Space.s3) {
                        Button("New project…") { app.newProjectPanel() }.buttonStyle(SnellButtonStyle(kind: .prominent))
                        Button("Open project…") { app.openProjectPanel() }.buttonStyle(SnellButtonStyle())
                    }
                    .padding(.top, Snell.Space.s1)
                }
                if !app.recentProjects.isEmpty {
                    SnellSection("Recent") {
                        ForEach(app.recentProjects, id: \.self) { url in
                            Button { app.open(url) } label: {
                                SnellRow(url.lastPathComponent) {
                                    Text(url.deletingLastPathComponent().path).foregroundStyle(Snell.C.inkSecondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open") { app.open(url) }
                                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                        }
                    }
                }
                SnellSection("Engine checks") { EngineChecksView() }
            }
            .padding(Snell.Space.s6)
        }
        .scrollIndicators(.never)
        .snellRegion()
        .frame(maxWidth: 760)
    }
}

struct ProjectDetailView: View {
    @Environment(AppState.self) private var app
    let project: AppState.OpenProject

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Snell.Space.s4) {
                SnellSection("Project") {
                    SnellRow("Name") {
                        TextField("Name", text: Binding(get: { project.manifest.name },
                                                        set: { value in app.updateManifest { $0.name = value } }))
                            .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    SnellRow("Folder") { Text(project.url.path).textSelection(.enabled) }
                    SnellRow("Created") { Text(project.manifest.created.formatted(date: .abbreviated, time: .shortened)) }
                    SnellRow("Saved") { Text(project.manifest.modified.formatted(date: .abbreviated, time: .shortened)) }
                    VStack(alignment: .leading, spacing: Snell.Space.s2) {
                        Text("Notes").font(.system(size: 14))
                        TextField("Notes", text: Binding(get: { project.manifest.notes },
                                                         set: { value in app.updateManifest { $0.notes = value } }),
                                  prompt: Text("What this project is testing"), axis: .vertical)
                            .textFieldStyle(.plain).lineLimit(3...8)
                            .padding(Snell.Space.s2)
                            .background(RoundedRectangle(cornerRadius: Snell.Radius.sm, style: .continuous).fill(Snell.C.recess))
                    }
                    .padding(.vertical, Snell.Space.s3)
                }
                SnellSection("Engine checks") { EngineChecksView() }
            }
            .padding(Snell.Space.s6)
        }
        .scrollIndicators(.never)
        .snellRegion()
        .frame(maxWidth: 760)
    }
}

/// Ping and dummy-job buttons, the Phase 0 acceptance checks.
struct EngineChecksView: View {
    @Environment(AppState.self) private var app
    @AppStorage("dummy.duration") private var duration = 10
    @AppStorage("dummy.keepMesh") private var keepMesh = false

    var body: some View {
        if !app.settings.engineIsReady {
            Label("Engine not found. Set the engine folder in Settings (⌘,) and run `uv sync` in it.",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(Snell.C.clayInk)
        }
        SnellRow("Ping") {
            if let job = app.pingJob { PingResultView(job: job) }
            Button("Ping engine") { app.runPing() }.buttonStyle(SnellButtonStyle())
        }
        SnellRow("Dummy job") {
            Text("\(duration) s").monospacedDigit()
            Stepper("Duration", value: $duration, in: 1...120).labelsHidden()
            Toggle("Keep mesh", isOn: $keepMesh)
            Button("Run") { app.runDummy(duration: duration, keepMesh: keepMesh) }.buttonStyle(SnellButtonStyle())
        }
        SnellRow("Jobs folder") {
            Text(app.jobsRoot.path).textSelection(.enabled).foregroundStyle(Snell.C.inkSecondary)
        }
    }
}

struct PingResultView: View {
    let job: JobItem

    var body: some View {
        switch job.status {
        case .queued, .running:
            ProgressView().controlSize(.small)
        case .succeeded:
            let data = job.resultData ?? [:]
            Label("pong from Python \(data["python"] as? String ?? "?"), engine \(data["engine_version"] as? String ?? "?")",
                  systemImage: "checkmark.circle")
                .foregroundStyle(Snell.C.sageInk)
        case .failed:
            Label(job.message ?? "failed", systemImage: "xmark.octagon")
                .foregroundStyle(Snell.C.critical)
                .help(job.detail ?? "")
        case .cancelled:
            Label("cancelled", systemImage: "stop.circle")
        }
    }
}
