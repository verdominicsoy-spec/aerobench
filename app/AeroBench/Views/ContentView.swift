import AeroBenchKit
import SwiftUI

/// The tools, in working order: design the wing and put it on the car, see
/// what it is worth on a lap, check the CAD, then look at the flow from STAR, with the
/// prism layer sizes for STAR's mesher alongside.
enum Tool: String, CaseIterable, Identifiable {
    case project, wingLab, lapSim, cadViewer, flowField, prismLayer, jobs
    var id: String { rawValue }

    var title: String {
        switch self {
        case .project: "Project"
        case .wingLab: "Wing Lab"
        case .lapSim: "Lap Sim"
        case .cadViewer: "CAD Viewer"
        case .flowField: "Flow Field"
        case .prismLayer: "Prism Layer"
        case .jobs: "Jobs"
        }
    }

    var symbol: String {
        switch self {
        case .project: "folder"
        case .wingLab: "airplane"
        case .lapSim: "flag.checkered"
        case .cadViewer: "cube"
        case .flowField: "wind"
        case .prismLayer: "square.stack.3d.up"
        case .jobs: "list.bullet.rectangle"
        }
    }

    /// Short label under the icon in the dock
    var dockTitle: String {
        switch self {
        case .cadViewer: "CAD"
        case .flowField: "Flow"
        case .prismLayer: "Prism"
        default: title
        }
    }

    /// The dock's tools; the project sits in the header.
    static let docked: [Tool] = [.wingLab, .lapSim, .cadViewer, .flowField, .prismLayer, .jobs]

    /// ⌘1 to ⌘7 in the View menu: the project, then the dock in order.
    var key: KeyEquivalent { KeyEquivalent(Character(String((Tool.allCases.firstIndex(of: self) ?? 0) + 1))) }
}

struct ContentView: View {
    @Environment(AppState.self) private var app
    @Environment(\.undoManager) private var undo
    @State private var takeaway: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SnellRoot {
            VStack(alignment: .leading, spacing: 12) {
                ToolHeader(takeaway: takeaway)
                if app.updatesBehind > 0, !app.updateDismissed {
                    UpdateBanner()
                }
                Group {
                    switch app.tool {
                    case .project:
                        ProjectView()
                    case .wingLab:
                        WingLabView()
                    case .cadViewer:
                        CADViewerView()
                    case .flowField:
                        FlowFieldView()
                    case .lapSim:
                        LapSimView()
                    case .prismLayer:
                        PrismLayerView()
                    case .jobs:
                        JobsView()
                    }
                }
                .id(app.tool)
                .transition(Snell.appear(reduce: reduceMotion))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onPreferenceChange(ToolTakeawayKey.self) { takeaway = $0 }
            }
            .padding(.horizontal, 20)
            .padding(.top, 2)
            .padding(.bottom, 16)
            .ignoresSafeArea(.container, edges: .top)  // the header shares the traffic lights' row
        }
        .foregroundStyle(Snell.C.ink)
        .navigationTitle(windowTitle)
        .task { app.setUpBundledEngineIfNeeded() }
        .onAppear {
            // Edit ▸ Undo walks these models' own histories
            app.wingLab.undoManager = undo
            app.flow.undoManager = undo
        }
        .sheet(isPresented: Binding(get: { app.engineSetup.map { $0.phase != .done } ?? false },
                                    set: { if !$0 { app.engineSetup = nil } })) {
            EngineSetupView()
        }
        .dropDestination(for: URL.self) { urls, _ in
            let models = urls.filter { CADViewerModel.openableExtensions.contains($0.pathExtension.lowercased()) }
            if !models.isEmpty {
                app.tool = .cadViewer
                app.openCAD(models)
                return true
            }
            guard let url = urls.first else { return false }
            let ext = url.pathExtension.lowercased()
            if ["mp4", "mov", "m4v"].contains(ext) {
                app.tool = .flowField
                app.openFlowVideo(url)
                return true
            }
            return false
        }
        .alert(
            app.alert?.title ?? "",
            isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alert = nil } }),
            presenting: app.alert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
    }

    private var windowTitle: String {
        guard let project = app.project else { return "AeroBench" }
        return app.hasUnsavedChanges ? "\(project.manifest.name) — Edited" : project.manifest.name
    }
}


/// A tool's live takeaway for the header, only when it says what the screen doesn't
struct ToolTakeawayKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

/// Snell's header, in the traffic lights' row: the tools as lit-pill tabs, centred (the chosen tab
/// names the screen, so there is no title), the project and Settings on the right; the tool's
/// takeaway (if any) centred under it.
struct ToolHeader: View {
    @Environment(AppState.self) private var app
    var takeaway: String?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 60, height: 1)  // the traffic lights
                ToolActions()
                Spacer(minLength: 8)
                SnellSegmented(options: Tool.docked.map { tool in
                    (tool, tool == .jobs && app.jobs.runningCount > 0 ? "Jobs · \(app.jobs.runningCount)" : tool.dockTitle)
                }, selection: Binding(get: { app.tool }, set: { app.tool = $0 }))
                .fixedSize()
                .layoutPriority(1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tools")
                Spacer(minLength: 8)
                if app.jobs.runningCount > 0 {
                    Text(app.jobs.runningCount == 1 ? "1 job running" : "\(app.jobs.runningCount) jobs running")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Button { app.tool = .project } label: {
                    Label(projectLabel, systemImage: Tool.project.symbol).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(SnellButtonStyle())
                .frame(maxWidth: 160, alignment: .trailing)
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(SnellIconButtonStyle())
            }
            .frame(minHeight: 34)
            if let takeaway {
                Text(takeaway).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var projectLabel: String {
        guard let project = app.project else { return "No project" }
        return app.hasUnsavedChanges ? "\(project.manifest.name), edited" : project.manifest.name
    }
}

/// The current tool's own actions, as round glass buttons in the header row (Snell has no
/// window toolbar)
struct ToolActions: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 6) {
            switch app.tool {
            case .wingLab:
                let lab = app.wingLab
                Button { lab.showLibrary.toggle() } label: { Label("Library", systemImage: "sidebar.left") }
                    .buttonStyle(SnellIconButtonStyle())
                    .help(lab.showLibrary ? "Hide library (⌥⌘L)" : "Show library (⌥⌘L)")
                Menu {
                    Button(lab.pinned == nil ? "Pin This Wing as A" : "Pin This Wing as A Instead") { lab.pinCurrent() }
                        .disabled(lab.wing.elements.isEmpty)
                    Button("Swap A and This Wing") { lab.swapWithPinned() }
                        .disabled(lab.pinned == nil)
                    Button("Clear A") { lab.pinned = nil }
                        .disabled(lab.pinned == nil)
                } label: {
                    Label("Compare", systemImage: lab.pinned == nil ? "pin" : "pin.fill")
                }
                .snellMenuStyle()
                .help("Pin a design as A to compare the wing you edit against it")
                Button { openWindow(id: "accuracy") } label: { Label("Accuracy", systemImage: "questionmark.circle") }
                    .buttonStyle(SnellIconButtonStyle())
                    .help("How far to trust each solver")
                Button { lab.showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                    .buttonStyle(SnellIconButtonStyle())
                    .help(lab.showInspector ? "Hide inspector (⌥⌘I)" : "Show inspector (⌥⌘I)")
            case .project where app.project != nil:
                Button { app.saveProject() } label: { Label("Save", systemImage: "square.and.arrow.down") }
                    .buttonStyle(SnellIconButtonStyle())
                    .disabled(!app.hasUnsavedChanges)
                    .help("Save")
                Button { app.revealProject() } label: { Label("Reveal in Finder", systemImage: "folder") }
                    .buttonStyle(SnellIconButtonStyle())
                    .help("Reveal in Finder")
            default:
                EmptyView()
            }
        }
    }
}

/// The packaged app's one-time engine setup.
struct EngineSetupView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Setting up the engine").font(.system(size: 15, weight: .semibold).bold())
            switch app.engineSetup?.phase {
            case .working(let message):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(message)
                }
                Text("The engine's Python packages (NeuralFoil, gmsh, Optuna and the rest) are installed once into ~/Library/Application Support/AeroBench.")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            case .needsUV:
                Text("AeroBench sets up its engine with uv, which is not installed. Install it with Homebrew (brew install uv) and reopen AeroBench, or let AeroBench install it from astral.sh.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Install uv") { app.installUVAndSetUp() }.buttonStyle(SnellButtonStyle(kind: .prominent))
                    Button("Later") { app.engineSetup = nil }
                }
            case .failed(let why):
                Text("The setup did not finish.").foregroundStyle(Snell.C.critical)
                ScrollView { Text(why).font(.system(size: 12, weight: .medium).monospaced()).textSelection(.enabled) }.frame(maxHeight: 160)
                HStack {
                    Button("Try Again") {
                        if let source = BundledEngine.source() { app.runEngineSetup(source: source, home: BundledEngine.home) }
                    }
                    .buttonStyle(SnellButtonStyle(kind: .prominent))
                    Button("Close") { app.engineSetup = nil }
                }
            case .done, nil:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

/// A newer version on GitHub: update now (AeroBench.command in Terminal) or later.
struct UpdateBanner: View {
    @Environment(AppState.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle").foregroundStyle(Snell.C.sageInk)
            Text(app.updatesBehind == 1 ? "There is an update since this build." : "There are \(app.updatesBehind) updates since this build.")
            Text("Update & Restart pulls it, rebuilds (a minute or two) and reopens; your project is saved first.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            Spacer()
            Button("Later") { app.updateDismissed = true }
                .buttonStyle(SnellButtonStyle(kind: .plain))
            // glass, not prominent: the tool below keeps the screen's one prominent button
            Button("Update & Restart") { app.updateAndRestart() }
                .buttonStyle(SnellButtonStyle())
        }
        .snellPane(padding: 10)
    }
}
