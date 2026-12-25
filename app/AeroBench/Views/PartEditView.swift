import AeroBenchKit
import SwiftUI

/// Edit Part mode's side panel: the tools, the active tool's picks and
/// values, and the feature list.
struct PartEditView: View {
    @Environment(AppState.self) private var app
    @Environment(\.undoManager) private var undo

    private static let tools: [(EditFeature.Kind, String)] = [
        (.point, "smallcircle.filled.circle"), (.spline, "scribble"), (.plane, "square.on.square.dashed"),
        (.extrude, "arrow.up.square"), (.fill, "square.dashed.inset.filled"), (.add, "plus.square.on.square"),
        (.fillet, "roundedbottom.horizontal"), (.chamfer, "triangle"), (.pushpull, "arrow.up.and.down.square"),
        (.deleteface, "eraser"), (.move, "arrow.up.and.down.and.arrow.left.and.right"), (.mirror, "arrow.left.and.right.righttriangle.left.righttriangle.right"),
        (.cut, "scissors"), (.thicken, "square.stack.3d.up"),
    ]

    /// What each tool does, for its tooltip.
    static func explain(_ k: EditFeature.Kind) -> String {
        switch k {
        case .point: "Point: place a point on an edge or face, to build splines and planes from"
        case .spline: "Spline: a curve through points, in the order clicked"
        case .plane: "Plane: a datum plane on a flat face or standard plane, through a point"
        case .extrude: "Extrude: sweep a spline or edge into a surface along a plane's normal"
        case .fill: "Fill: a surface across a loop of edges, tangent to the part where it meets it"
        case .add: "Add: join surfaces that close a volume onto the part as solid"
        case .fillet: "Fillet: round the picked edges"
        case .chamfer: "Chamfer: bevel the picked edges"
        case .pushpull: "Push/Pull: move a flat face in or out"
        case .deleteface: "Delete face: take off holes, fillets, chamfers or bosses and heal the gap, for a cleaner CFD model"
        case .move: "Move: shift the part, and turn it about its own centre"
        case .mirror: "Mirror: reflect the part in a plane, as a joined copy or in its place"
        case .cut: "Cut: slice the part with a plane and keep one side, e.g. a half car for symmetry"
        case .thicken: "Thicken: give a Fill or Extrude surface a thickness and join it to the part, e.g. an endplate"
        }
    }

    var body: some View {
        @Bindable var edit = app.partEdit
        ScrollView {
          VStack(alignment: .leading, spacing: Snell.Space.s4) {
            HStack {
                Text("Editing part").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Stop editing") { app.exitPartEdit() }.buttonStyle(SnellButtonStyle(kind: .plain))
            }
            if let reply = edit.reply, reply.parts.count > 1 {
                SnellRow("Part") {
                    SnellMenu(label: "Part", selection: Binding(get: { edit.file.part ?? "" }, set: { edit.choosePart($0) }),
                              options: (edit.file.part == nil ? [("", "Pick a part")] : []) + reply.parts.map { ($0, $0) })
                }
            }
            if let reply = edit.reply, !reply.partValid {
                HStack {
                    Label("This part is not a valid solid", systemImage: "exclamationmark.triangle").foregroundStyle(Snell.C.clayInk)
                    Button("Repair first") { app.repairBeforeEditing() }.buttonStyle(SnellButtonStyle())
                }
            }
            SnellSection("Tools") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(Self.tools, id: \.0) { kind, icon in
                        Button { edit.tool = edit.tool == kind ? nil : kind } label: {
                            Label(kind.title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(SnellButtonStyle(kind: .plain))
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5).fill(edit.tool == kind ? Snell.C.sageWash : Snell.C.inset))
                        .foregroundStyle(edit.tool == kind ? Snell.C.sageInk : Snell.C.inkSecondary)
                        .help(Self.explain(kind))
                    }
                }
                .font(.system(size: 12))
                .padding(.vertical, Snell.Space.s1)
                if edit.tool == nil {
                    Text("Pick a tool. It tells you what to click; what it can pick lights up under the pointer.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                if edit.tool != nil { ToolPanel() }
            }
            SnellSection("Features") {
                if edit.file.features.isEmpty {
                    Text("No edits yet").foregroundStyle(Snell.C.inkSecondary)
                } else {
                    Text("Click a feature to edit it; press Delete to remove it.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                List(selection: Binding(get: { edit.selectedFeature }, set: { if let id = $0 { edit.edit(id) } })) {
                    ForEach(edit.file.features) { f in
                        FeatureRow(feature: f, status: edit.reply?.features.first { $0.id == f.id })
                            .tag(f.id)
                            .contextMenu {
                                Button("Edit") { edit.edit(f.id) }
                                Button("Remove") { edit.remove(f.id, undo: undo) }
                            }
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120, maxHeight: 280)
                .onDeleteCommand { if let id = edit.selectedFeature { edit.remove(id, undo: undo) } }
            }
            if let status = edit.status { Text(status).font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.clayInk) }
            HStack {
                if edit.busy || edit.saving {
                    ProgressView().controlSize(.small)
                    Text(edit.saving ? "Saving…" : "Rebuilding…").font(.system(size: 12)).foregroundStyle(Snell.C.inkSecondary)
                }
                Spacer()
                Button("Save part…") { app.savePartEdit() }
                    .buttonStyle(SnellButtonStyle(kind: .prominent))
                    .disabled(edit.reply == nil || edit.busy || edit.saving
                              || !(edit.reply?.features.allSatisfy { $0.status == "ok" } ?? false))
            }
          }
          .padding(Snell.Space.s3)
        }
    }
}

private struct FeatureRow: View {
    let feature: EditFeature
    let status: PartEditReply.Status?

    var body: some View {
        HStack {
            Text(PartEditModel.describe(feature))
            Spacer()
            if let s = status, s.status != "ok" {
                Text(s.status == "lost" ? "Reference lost" : s.status.capitalized)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(s.status == "skipped" ? Snell.C.inset : Snell.C.clayWash))
                    .foregroundStyle(s.status == "skipped" ? Snell.C.inkSecondary : Snell.C.clayInk)
                    .help(s.message ?? "")
            }
        }
    }
}

/// What the active tool still needs, its values, and Apply.
private struct ToolPanel: View {
    @Environment(AppState.self) private var app
    @Environment(\.undoManager) private var undo

    var body: some View {
        let edit = app.partEdit
        if let draft = edit.draft {
            Text(need(draft)).font(.system(size: 12)).foregroundStyle(Snell.C.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !draft.refs.isEmpty {
                HStack {
                    Text(picked(draft)).font(.system(size: 12, weight: .medium)).foregroundStyle(Snell.C.sageInk)
                    Spacer()
                    Button("Clear picks") { edit.clearPicks() }.buttonStyle(SnellButtonStyle(kind: .plain)).controlSize(.small)
                }
            }
            if let hint = edit.hint {
                Label(hint, systemImage: "hand.point.up.left").font(.system(size: 12)).foregroundStyle(Snell.C.clayInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch draft.kind {
            case .plane, .extrude, .mirror, .cut:
                HStack {
                    ForEach(["XY", "YZ", "ZX"], id: \.self) { name in
                        Button(name) { edit.usePlane(EditRef(src: "std", kind: "plane", name: name)) }.buttonStyle(SnellButtonStyle()).controlSize(.small)
                    }
                    ForEach(edit.reply?.planes ?? [], id: \.id) { p in
                        if draft.kind != .plane { Button(p.id) { edit.usePlane(EditRef(src: p.id, kind: "plane")) }.buttonStyle(SnellButtonStyle()).controlSize(.small) }
                    }
                }
                if draft.kind == .mirror || draft.kind == .cut {
                    value("Offset along normal", "offset", default: 0)
                        .help("Moves the plane along its normal: e.g. YZ offset to the car's centreline")
                }
                if draft.kind == .mirror { toggle("Keep the original (mirror copy)", "keep", default: true) }
                if draft.kind == .cut { toggle("Keep the other side", "flip", default: false) }
                if draft.kind == .extrude {
                    value("Distance", "distance", default: 10)
                    Toggle("Symmetric", isOn: Binding(get: { (edit.draft?.values["symmetric"] ?? 0) != 0 },
                                                      set: { edit.draft?.values["symmetric"] = $0 ? 1 : 0 }))
                }
            case .fillet: value("Radius", "radius", default: 2)
            case .thicken: value("Thickness", "thickness", default: 2)
            case .move:
                value("Shift x", "dx", default: 0)
                value("Shift y", "dy", default: 0)
                value("Shift z", "dz", default: 0)
                value("Turn about x", "rx", default: 0, unit: "°")
                value("Turn about y", "ry", default: 0, unit: "°")
                value("Turn about z", "rz", default: 0, unit: "°")
            case .chamfer, .pushpull: value("Distance", "distance", default: 2)
            default: EmptyView()
            }
            HStack {
                Button("Cancel") { edit.cancel() }.buttonStyle(SnellButtonStyle(kind: .plain)).keyboardShortcut(.escape, modifiers: [])
                Spacer()
                if !edit.ready(draft) {
                    Text("Needs more picks").font(.system(size: 11)).foregroundStyle(Snell.C.inkTertiary)
                }
                Button("Apply") { edit.apply(undo: undo) }
                    .buttonStyle(SnellButtonStyle())
                    .keyboardShortcut(.return)
                    .disabled(!edit.ready(draft))
            }
        }
    }

    private func toggle(_ label: String, _ key: String, default d: Bool) -> some View {
        let edit = app.partEdit
        return Toggle(label, isOn: Binding(get: { (edit.draft?.values[key] ?? (d ? 1 : 0)) != 0 },
                                           set: { edit.draft?.values[key] = $0 ? 1 : 0 }))
            .onAppear { if edit.draft?.values[key] == nil { edit.draft?.values[key] = d ? 1 : 0 } }
    }

    private func value(_ label: String, _ key: String, default d: Double, unit: String = "mm") -> some View {
        let edit = app.partEdit
        return NumberField(label: label, unit: unit, digits: 3,
                           value: Binding(get: { edit.draft?.values[key] ?? d }, set: { edit.draft?.values[key] = $0 }))
        .onAppear { if edit.draft?.values[key] == nil { edit.draft?.values[key] = d } }
    }

    /// What has been picked so far, counted by kind.
    private func picked(_ d: EditFeature) -> String {
        let names = ["face": "face", "surface": "surface", "edge": "edge", "curve": "spline", "point": "point", "plane": "plane"]
        var counts: [(String, Int)] = []
        for r in d.refs {
            let n = names[r.kind] ?? r.kind
            if let i = counts.firstIndex(where: { $0.0 == n }) { counts[i].1 += 1 } else { counts.append((n, 1)) }
        }
        return "Picked: " + counts.map { "\($0.1) \($0.0)\($0.1 == 1 ? "" : "s")" }.joined(separator: ", ")
    }

    private func need(_ d: EditFeature) -> String {
        switch d.kind {
        case .point: "Click an edge or face of the part"
        case .spline: "Click 2 or more points, in order (\(d.refs.count) so far)"
        case .plane: d.refs.isEmpty ? "Pick a reference plane or click a flat face" : "Click a point for the plane to pass through"
        case .extrude: "Click a spline or edge, and pick a plane to extrude along"
        case .fill: "Click the boundary edges in order (\(d.refs.count) so far); part edges stay tangent to the face you click from"
        case .add: "Click the surfaces that close a volume (\(d.refs.count) so far)"
        case .fillet, .chamfer: "Click the edges (\(d.refs.count) picked)"
        case .pushpull: "Click a flat face"
        case .deleteface: "Click the faces to remove (\(d.refs.count) picked): a hole's wall, a fillet, a boss's faces"
        case .move: "Type the shift (mm) and the turn about the part's centre (°)"
        case .mirror: "Pick a plane, or click a flat face to mirror in"
        case .cut: "Pick a plane, or click a flat face: the part is cut there and the side behind the plane's normal kept"
        case .thicken: "Click the Fill or Extrude surfaces to thicken (\(d.refs.count) picked)"
        }
    }
}
