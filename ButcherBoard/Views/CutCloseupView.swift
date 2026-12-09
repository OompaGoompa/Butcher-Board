import SwiftUI
import SceneKit

/// Colour swatch for a layer material in the legend.
func layerSwatch(_ mat: String, grade: String?) -> Color {
    switch mat {
    case "fat": return Color(red: 0.95, green: 0.9, blue: 0.76)
    case "bone": return Color(red: 0.9, green: 0.86, blue: 0.76)
    case "marrow": return Color(red: 0.84, green: 0.62, blue: 0.4)
    case "silver": return Color(red: 0.84, green: 0.72, blue: 0.75)
    case "skin": return Color(red: 0.93, green: 0.8, blue: 0.68)
    default:
        switch grade {
        case "white": return Color(red: 0.93, green: 0.74, blue: 0.68)
        case "dark": return Color(red: 0.75, green: 0.45, blue: 0.4)
        case "hi": return Color(red: 0.78, green: 0.3, blue: 0.3)
        case "lean": return Color(red: 0.55, green: 0.1, blue: 0.13)
        default: return Color(red: 0.68, green: 0.16, blue: 0.19)
        }
    }
}

func layerKindLabel(_ mat: String) -> String {
    switch mat {
    case "fat": return "Fat"
    case "bone": return "Bone"
    case "marrow": return "Marrow"
    case "silver": return "Connective tissue"
    case "skin": return "Skin"
    default: return "Muscle"
    }
}

/// The 3D close-up of one retail cut, with tappable layers.
struct CutCloseup3D: UIViewRepresentable {
    let model: CutModel
    let modelId: String
    let form: CutForm
    let animalId: String
    @Binding var selected: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.13, green: 0.11, blue: 0.1, alpha: 1)
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.autoenablesDefaultLighting = false
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.minimumVerticalAngle = 5
        v.defaultCameraController.maximumVerticalAngle = 88
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        v.addGestureRecognizer(tap)
        context.coordinator.view = v
        context.coordinator.rebuild()
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.builtKey != "\(modelId)/\(form.rawValue)" { c.rebuild() }
        c.applySelection()
    }

    final class Coordinator: NSObject {
        var parent: CutCloseup3D
        weak var view: SCNView?
        var built: CutModelBuilder.Built?
        var builtKey = ""
        var shownSelection: String?? = .none
        var baseTint: [ObjectIdentifier: UIColor] = [:]

        init(_ p: CutCloseup3D) { parent = p }

        func rebuild() {
            guard let v = view else { return }
            let b = CutModelBuilder.build(model: parent.model, modelId: parent.modelId, form: parent.form,
                                          fallbackAnimal: parent.animalId)
            built = b
            builtKey = "\(parent.modelId)/\(parent.form.rawValue)"
            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 34
            cam.camera?.zNear = 0.005
            cam.camera?.zFar = 20
            cam.camera?.wantsHDR = false
            let dist = b.radius / tan(17 * .pi / 180) * 1.12
            let elev: Float = parent.form == .roast ? 0.42 : 0.88
            let az: Float = parent.form == .roast ? 0.38 : 0.12
            let dir = SIMD3<Float>(sin(az) * cos(elev), sin(elev), cos(az) * cos(elev))
            cam.simdPosition = b.focus + dir * dist
            cam.simdLook(at: b.focus)
            b.scene.rootNode.addChildNode(cam)
            v.scene = b.scene
            v.pointOfView = cam
            v.defaultCameraController.target = SCNVector3(b.focus.x, b.focus.y, b.focus.z)
            shownSelection = .none
            baseTint = [:]
            applySelection()
        }

        func applySelection() {
            guard let b = built else { return }
            let sel = parent.selected
            if case .some(let s) = shownSelection, s == sel { return }
            shownSelection = .some(sel)
            for (name, nodes) in b.layerNodes {
                let on = sel == name
                for n in nodes {
                    for m in n.geometry?.materials ?? [] {
                        m.emission.contents = on ? UIColor(red: 0.32, green: 0.2, blue: 0.02, alpha: 1) : UIColor.black
                        // remember each material's own tint (sides are a little darker than the cut face)
                        let key = ObjectIdentifier(m)
                        if baseTint[key] == nil { baseTint[key] = m.multiply.contents as? UIColor ?? UIColor.white }
                        let b0 = baseTint[key] ?? .white
                        m.multiply.contents = (sel != nil && !on) ? b0.scaled(0.55) : b0
                    }
                }
            }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = view else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            var name: String?
            if let h = hits.first {
                var n: SCNNode? = h.node
                while let cur = n {
                    if let nm = cur.name, nm.hasPrefix("layer:") { name = String(nm.dropFirst(6)); break }
                    n = cur.parent
                }
            }
            DispatchQueue.main.async {
                self.parent.selected = (name == nil || name == self.parent.selected) ? nil : name
            }
        }
    }
}

/// A full close-up: the 3D cut plus a legend of its parts.
struct CutCloseupPanel: View {
    let model: CutModel
    let modelId: String
    let animalId: String
    let initialForm: String?
    var height: CGFloat = 360
    @State private var form: CutForm = .steak
    @State private var selected: String?
    @State private var didInit = false

    private var legend: [LegendItem] {
        let order: [String: Int] = ["meat": 0, "fat": 1, "silver": 2, "skin": 3, "bone": 4, "marrow": 5]
        let items = model.legend
        var keyed: [(Int, Int, LegendItem)] = []
        for (i, it) in items.enumerated() { keyed.append((order[it.mat] ?? 9, i, it)) }
        keyed.sort { a, b in a.0 == b.0 ? a.1 < b.1 : a.0 < b.0 }
        return keyed.map { $0.2 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                CutCloseup3D(model: model, modelId: modelId, form: form, animalId: animalId, selected: $selected)
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 2) {
                    if let s = selected {
                        Text(s).font(.caption.weight(.bold))
                    } else {
                        Text(hint).font(.caption2)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.black.opacity(0.45), in: Capsule())
                .padding(8)
            }
            let opts = CutForm.options(for: model)
            if opts.count > 1 {
                Picker("Show as", selection: $form) {
                    ForEach(opts) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            VStack(spacing: 6) {
                ForEach(legend) { l in
                    Button {
                        selected = selected == l.name ? nil : l.name
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(layerSwatch(l.mat, grade: l.grade))
                                .frame(width: 18, height: 18)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.black.opacity(0.15)))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(l.name).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(layerKindLabel(l.mat)).font(.caption2).foregroundStyle(.secondary)
                                }
                                if let n = l.note, !n.isEmpty {
                                    Text(n).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                }
                            }
                        }
                        .padding(10)
                        .background(selected == l.name ? Theme.accent.opacity(0.14) : Theme.card,
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            guard !didInit else { return }
            didInit = true
            form = CutForm(rawValue: LaunchArgs.value("-closeupForm") ?? "") ?? CutForm.initial(initialForm, model: model)
            if let l = LaunchArgs.value("-closeupLayer") { selected = legend.first { $0.name.hasPrefix(l) }?.name }
        }
    }

    private var hint: String {
        switch model.kind {
        case "section": return form == .roast ? "Roast with one steak carved off • tap a part" : "Cut face up • drag to turn • tap a part"
        case "lathe": return "Cut open to show the inside • tap a part"
        case "pile": return "Drag to turn"
        default: return "Drag to turn • tap a part"
        }
    }
}

/// Sheet showing the close-up of a retail cut.
struct CutCloseupSheet: View {
    let ref: RetailCutRef
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss
    @State private var openMedia: MediaItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let r = content.part(ref.route), let cut = r.part.retail.first(where: { $0.name == ref.name }),
                   let mid = cut.model, let model = content.cutModels[mid] {
                    VStack(alignment: .leading, spacing: 14) {
                        CutCloseupPanel(model: model, modelId: mid, animalId: r.animal.id, initialForm: cut.form,
                                        height: 380)
                        RetailCutSummary(animal: r.animal, map: r.map, part: r.part, name: ref.name,
                                         standard: settings.standard, compact: false)
                        Text("From the \(r.name(preferring: settings.standard)) • \(r.animal.icon) \(r.animal.name)")
                            .font(.caption).foregroundStyle(.secondary)
                        MediaSection(route: ref.route, retailOptions: [], openMedia: $openMedia, fixedTag: ref.name)
                    }
                    .padding()
                } else {
                    Text("No close-up for this cut yet.").padding()
                }
            }
            .navigationTitle(ref.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $openMedia) { MediaViewer(item: $0) }
        }
    }
}
