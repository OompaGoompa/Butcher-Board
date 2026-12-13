import SwiftUI
import SceneKit
import simd

struct SceneState: Equatable {
    var animalId: String
    var mapId: String
    var selected: String? = nil
    var highlighted: Set<String> = []
    var removedNow: Set<String> = []
    var removedPast: Set<String> = []
    var xray = false
    var bones = false
    var fat = false
    var explode: Double = 0
    var flash: String? = nil
    var flashGood = true
    var resetToken = 0
    /// Primal currently broken down into retail cuts.
    var breakPart: String? = nil
    /// Pieces highlighted inside the broken-down primal.
    var selectedCuts: Set<String> = []
    var flashCut: String? = nil
    var look: ModelLook = .real
    /// Cut-it-yourself: the knife line to trace, and which pieces of a primal are cut free.
    var cut: CutGuide? = nil
    var cutPieces: CutPieceLayout? = nil
}

final class FitSCNView: SCNView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

struct TapResult {
    let partId: String?
    let slot: String
    var pieceName: String? = nil
}

struct AnimalSceneView: UIViewRepresentable {
    let animal: Animal
    let map: CutMap
    var state: SceneState
    var onTap: (TapResult?) -> Void
    var onDebug: ((String) -> Void)? = nil
    var onCut: ((CutEvent) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = FitSCNView()
        view.onLayout = { [weak coordinator = context.coordinator] in coordinator?.fitIfNeeded() }
        view.backgroundColor = UIColor { tc in
            tc.userInterfaceStyle == .dark ? UIColor(hex: "#17171A") : UIColor(hex: "#F3EEE8")
        }
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        context.coordinator.onTap = onTap
        context.coordinator.onDebug = onDebug
        context.coordinator.cutter.install(on: view)
        context.coordinator.cutter.onEvent = onCut
        context.coordinator.rebuild(animal: animal, map: map)
        context.coordinator.apply(state, animated: false)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onTap = onTap
        c.onDebug = onDebug
        c.cutter.onEvent = onCut
        if c.animalId != animal.id || c.mapId != map.id {
            c.rebuild(animal: animal, map: map)
            c.apply(state, animated: false)
        } else if c.lastState != state {
            c.apply(state, animated: true)
        }
    }

    final class Coordinator: NSObject {
        weak var view: SCNView?
        var built: BuiltScene?
        var animalId = ""
        var mapId = ""
        var lastState: SceneState?
        var onTap: ((TapResult?) -> Void)?
        var onDebug: ((String) -> Void)?
        let cutter = CutTracker()
        private var map: CutMap?
        private var cameraNode = SCNNode()
        private var needsFit = true
        private var fittedAspect: CGFloat = 0
        private var pieceCache: [String: [PieceNode]] = [:]
        private var focusedPart: String?

        func rebuild(animal: Animal, map: CutMap) {
            guard let view else { return }
            let keepCamera = animalId == animal.id ? view.pointOfView?.simdTransform : nil
            let b = SceneBuilder.build(animal: animal, map: map)
            built = b
            self.map = map
            animalId = animal.id
            mapId = map.id
            lastState = nil
            pieceCache = [:]
            focusedPart = nil

            let cam = SCNCamera()
            cam.fieldOfView = 45
            cam.zNear = 0.02
            cam.zFar = 50
            cameraNode = SCNNode()
            cameraNode.camera = cam
            b.scene.rootNode.addChildNode(cameraNode)
            view.scene = b.scene
            cutter.attach(to: b.scene)
            if let keepCamera {
                cameraNode.simdTransform = keepCamera
                needsFit = false
            } else {
                needsFit = true
                placeCamera(animated: false)
            }
            view.pointOfView = cameraNode
            view.defaultCameraController.interactionMode = .orbitTurntable
            let t = fullTarget
            view.defaultCameraController.target = SCNVector3(t.x, t.y, t.z)
            view.defaultCameraController.maximumVerticalAngle = 85
            view.defaultCameraController.minimumVerticalAngle = -20
        }

        // MARK: Pieces

        private func pieces(for partId: String) -> [PieceNode] {
            if let cached = pieceCache[partId] { return cached }
            guard let b = built, let part = map?.part(partId), part.hasPieces else { return [] }
            let (lo, hi) = b.partBounds[partId] ?? (b.center, b.center)
            let nodes = SceneBuilder.buildPieces(part: part, surfaces: b.surfaces, primalCenter: (lo + hi) / 2,
                                                 capT: SceneBuilder.capThickness(animalId),
                                                 sections: { [animalId, mapId] loft in PrimalSections.section(animal: animalId, map: mapId, part: partId, loft: loft) },
                                                 animalId: animalId)
            for n in nodes {
                n.basePos = n.simdPosition
                n.isHidden = true
                b.scene.rootNode.addChildNode(n)
            }
            pieceCache[partId] = nodes
            return nodes
        }

        // MARK: Camera

        /// Re-frame once the view has a real size (and when its shape changes a lot).
        func fitIfNeeded() {
            guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return }
            let aspect = view.bounds.width / view.bounds.height
            if needsFit || (fittedAspect > 0 && (aspect < 1) != (fittedAspect < 1)) {
                needsFit = false
                if let fp = focusedPart { focus(on: fp, animated: false) } else { placeCamera(animated: false) }
            }
        }

        private var fullTarget: SIMD3<Float> {
            guard let b = built else { return .zero }
            let ext = b.bboxMax - b.bboxMin
            return (b.bboxMin + b.bboxMax) / 2 - SIMD3<Float>(0, ext.y * 0.12, 0)
        }

        private func distance(for ext: SIMD3<Float>, margin: Float) -> Float {
            guard let view else { return 3 }
            let size = view.bounds.size
            let aspect = size.height > 10 ? Float(size.width / size.height) : 0.5
            fittedAspect = CGFloat(aspect)
            let cam = cameraNode.camera
            let span = max(ext.x, ext.z) * margin
            if aspect < 1 {
                cam?.projectionDirection = .horizontal
                cam?.fieldOfView = 52
                let half = tan(Float(26.0 * Double.pi / 180))
                return max(span * 1.15 / (2 * half), ext.y * margin * 1.3 / (2 * half / aspect))
            } else {
                cam?.projectionDirection = .vertical
                cam?.fieldOfView = 38
                let half = tan(Float(19.0 * Double.pi / 180))
                return max(ext.y * margin * 1.35 / (2 * half), span * 1.15 / (2 * half * aspect))
            }
        }

        private func move(to pos: SIMD3<Float>, look: SIMD3<Float>, animated: Bool) {
            guard let view else { return }
            if animated {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.55
            }
            view.pointOfView = cameraNode
            cameraNode.simdPosition = pos
            cameraNode.simdLook(at: look)
            if animated { SCNTransaction.commit() }
            view.defaultCameraController.target = SCNVector3(look.x, look.y, look.z)
        }

        func placeCamera(animated: Bool) {
            guard let b = built else { return }
            let ext = b.bboxMax - b.bboxMin
            let dist = distance(for: ext, margin: 1.08) * Float(Species.animal(animalId)?.frame ?? 1)
            let look = fullTarget
            // Face the selected cut if there is one (look from behind for rear cuts).
            var side: Float = 1
            if let sel = lastState?.selected, let bb = b.partBounds[sel] {
                if (bb.0.x + bb.1.x) / 2 < look.x - ext.x * 0.12 { side = -1 }
            }
            let dir = simd_normalize(SIMD3<Float>(0.42 * side, 0.30, 0.86))
            move(to: look + dir * dist, look: look, animated: animated)
        }

        private func focus(on partId: String, animated: Bool) {
            guard let b = built else { return }
            guard let bb = b.partBounds[partId] else { return }
            let lo = bb.0, hi = bb.1
            let centre = (lo + hi) / 2
            let ext = hi - lo
            let full = b.bboxMax - b.bboxMin
            var dist = distance(for: ext, margin: 2.1)
            dist = max(dist, full.x * 0.38)
            // aim a little below the primal so it sits above the bottom panel
            let look = centre - SIMD3<Float>(0, dist * 0.13, 0)
            // keep viewing from the animal's right side, front or back depending on where the primal is
            let side: Float = look.x < (b.bboxMin.x + b.bboxMax.x) / 2 - full.x * 0.15 ? -1 : 1
            let dir = simd_normalize(SIMD3<Float>(0.45 * side, 0.4, 0.8))
            move(to: look + dir * dist, look: look, animated: animated)
            if let onDebug {
                let pcs = pieceCache[partId] ?? []
                let (plo, phi) = SceneBuilder.bounds(of: pcs, fallback: .zero)
                func f(_ v: SIMD3<Float>) -> String { String(format: "(%.2f,%.2f,%.2f)", v.x, v.y, v.z) }
                let msg = "focus \(partId) lo=\(f(lo)) hi=\(f(hi)) look=\(f(look)) dist=\(String(format: "%.2f", dist)) bounds=\(view?.bounds.size ?? .zero) pieces=\(pcs.count) plo=\(f(plo)) phi=\(f(phi)) cam=\(f(cameraNode.simdPosition))"
                DispatchQueue.main.async { onDebug(msg) }
            }
        }

        // MARK: Apply state

        func apply(_ st: SceneState, animated: Bool) {
            guard let b = built else { return }
            if let last = lastState, last.resetToken != st.resetToken {
                if let bp = st.breakPart { focus(on: bp, animated: true) } else { placeCamera(animated: true) }
            }
            if st.breakPart != focusedPart {
                focusedPart = st.breakPart
                if let bp = st.breakPart {
                    _ = pieces(for: bp)
                    focus(on: bp, animated: lastState != nil)
                } else if lastState != nil {
                    placeCamera(animated: true)
                }
            }

            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated ? 0.45 : 0

            let breaking = st.breakPart != nil
            b.core.isHidden = breaking || st.xray || st.explode > 0.01 || !st.removedPast.isEmpty || !st.removedNow.isEmpty
            if lastState?.look != st.look {
                for g in b.core.childNodes {
                    for m in g.geometry?.materials ?? [] {
                        if st.look == .live, TextureLibrary.hide(animalId) != nil {
                            Painter.applyCoat(m, animalId: animalId, slot: "torso", primitive: false)
                        } else {
                            m.diffuse.contents = Palette.core
                            m.diffuse.contentsTransform = SCNMatrix4Identity
                            m.normal.contents = nil
                            Painter.setShader(m, nil)
                        }
                    }
                }
            }
            b.fat.isHidden = !st.fat || breaking
            b.bones.isHidden = !st.bones

            let hasFocus = st.selected != nil || !st.highlighted.isEmpty
            for node in b.parts {
                let pid = node.partId
                let carcassHidden = st.look == .real && node.role == .shape && !Painter.visibleInCarcass(node, animalId: animalId)

                if let bp = st.breakPart {
                    // Breakdown into retail cuts: hide this primal, ghost the rest
                    if pid == bp {
                        node.isHidden = true
                        continue
                    }
                    node.isHidden = node.isInternalPart || carcassHidden
                    Painter.paint(node, look: st.look, animalId: animalId, style: PaintStyle(dim: true, transparency: 0.18))
                    node.simdPosition = node.basePos
                    node.opacity = 0.18
                    continue
                }

                node.isHidden = (node.isInternalPart && !st.xray) || carcassHidden
                let isSel = pid != nil && pid == st.selected
                let isHi = pid.map { st.highlighted.contains($0) || st.removedNow.contains($0) } ?? false
                let isFlash = pid != nil && pid == st.flash

                var style = PaintStyle()
                style.dim = hasFocus && !isSel && !isHi
                style.highlight = isSel || isHi
                if isFlash { style.flash = st.flashGood ? UIColor(hex: "#2ECC71") : UIColor(hex: "#E74C3C") }
                style.transparency = (st.xray && !node.isInternalPart) ? 0.16 : 1
                Painter.paint(node, look: st.look, animalId: animalId, style: style)

                var offset = node.explodeDir * Float(st.explode) * 0.35
                var opacity: CGFloat = 1
                if let pid, st.removedPast.contains(pid) {
                    offset = node.explodeDir * 2.4
                    opacity = 0
                } else if let pid, st.removedNow.contains(pid) {
                    offset = node.explodeDir * 0.5
                }
                node.simdPosition = node.basePos + offset
                node.opacity = opacity
            }

            // Retail pieces
            let scale = max(b.size, 0.6)
            for (pid, nodes) in pieceCache {
                let active = pid == st.breakPart
                for n in nodes {
                    n.isHidden = !active
                    guard active else { continue }
                    let isSel = st.selectedCuts.contains(n.pieceName)
                    var style = PaintStyle()
                    style.highlight = isSel
                    style.dim = !st.selectedCuts.isEmpty && !isSel
                    if st.flashCut == n.pieceName {
                        style.flash = st.flashGood ? UIColor(hex: "#2ECC71") : UIColor(hex: "#E74C3C")
                    }
                    // realistic looks show the piece as it comes off the carcass; the chart keeps the colour blocks
                    let real = st.look != .chart
                    n.wedgeNode?.isHidden = real && (n.realNode != nil || n.realElsewhere)
                    n.realNode?.isHidden = !real
                    Painter.paint(n, look: st.look, animalId: animalId, style: style)
                    let e = Float(st.explode)
                    let spread = n.explodeDir * scale * (0.012 + e * 0.1)
                    let peel = n.layerDir * scale * e * 0.14 * n.layerDepth
                    n.simdPosition = n.basePos + spread + peel
                    n.opacity = 1
                    for slab in n.slabs {
                        slab.node.simdPosition = slab.dir * slab.index * scale * e * 0.012
                    }
                    // real steaks turn their cut face to the viewer and shingle out along the primal
                    let tip = real ? Self.smooth((e - 0.04) / 0.36) : 0
                    let turn = simd_quatf(angle: -1.13 * tip, axis: SIMD3<Float>(0, 1, 0))
                    let lean = simd_quatf(angle: -0.22 * tip, axis: simd_act(turn, SIMD3<Float>(0, 0, 1)))
                    let still = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
                    let toward = simd_normalize(SIMD3<Float>(0.3, 0.42, 0.86))
                    for t in n.tips {
                        let k: Float = t.turns ? tip : 0
                        let step = scale * e * 0.012 * 3.2 + t.width * 0.5 * k
                        t.node.simdPosition = t.centre + t.dir * t.index * step
                        if !t.turns {
                            t.node.simdOrientation = still
                        } else if abs(t.dir.y) > 0.5 {
                            // slices stacked down a leg (shanks): tip each face up towards the viewer
                            let d = simd_dot(t.dir, toward) < 0 ? -t.dir : t.dir
                            t.node.simdOrientation = simd_slerp(still, simd_quatf(from: d, to: toward), k)
                        } else {
                            t.node.simdOrientation = lean * turn
                        }
                    }
                }
            }
            if let bp = st.breakPart, st.look != .chart, let nodes = pieceCache[bp], let bb = b.partBounds[bp] {
                let e = Float(st.explode)
                Self.shelveSteaks(nodes, lo: bb.0, hi: bb.1, tip: Self.smooth((e - 0.04) / 0.36), e: e)
            }
            cutter.update(st, built: b, pieces: st.breakPart.flatMap { pieceCache[$0] } ?? [])
            SCNTransaction.commit()
            lastState = st
        }

        /// Lays every turned steak out on shelves above the primal, one row per cut, so no steak
        /// sits inside another and each cut face is seen whole.
        static func shelveSteaks(_ nodes: [PieceNode], lo: SIMD3<Float>, hi: SIMD3<Float>, tip: Float, e: Float) {
            guard tip > 0.001 else { return }
            let rows: [(PieceNode, [RealCutBuilder.Slab])] = nodes.compactMap { n in
                let ts = n.tips.filter { $0.turns && abs($0.dir.y) <= 0.5 }
                return ts.isEmpty ? nil : (n, ts)
            }
            guard !rows.isEmpty else { return }
            let grow = 1 + max(0, e - 0.45) * 1.2
            let ext = hi - lo
            let centre = (lo + hi) / 2
            // keep each shelf no longer than about twice the primal so it stays in frame
            let maxLen = max(ext.x, ext.z) * 1.9
            var y = hi.y
            var first = true
            for (n, ts) in rows {
                var along = SIMD3<Float>(ts[0].dir.x, 0, ts[0].dir.z)
                along = simd_length(along) > 1e-4 ? simd_normalize(along) : SIMD3<Float>(1, 0, 0)
                if along.x < 0 { along = -along }
                let sorted = ts.sorted { $0.index < $1.index }
                // footprint of a steak once it is turned to face the viewer
                let foot = sorted.map { $0.width * 0.91 + $0.thick * 0.43 }.max() ?? 0.1
                let tall = sorted.map { max($0.height, $0.width * 0.5) }.max() ?? 0.1
                let step = (foot * 1.12 + 0.01) * grow
                let cols = max(1, min(sorted.count, Int(maxLen / step)))
                let lines = (sorted.count + cols - 1) / cols
                let pitch = (tall * 1.08 + 0.01) * grow
                y += (first ? tall * 0.45 : 0) + pitch * 0.5
                first = false
                for line in 0..<lines {
                    let start = line * cols
                    let count = min(cols, sorted.count - start)
                    for j in 0..<count {
                        let t = sorted[start + j]
                        let off = (Float(j) - Float(count - 1) / 2) * step
                        let world = SIMD3<Float>(centre.x, y, centre.z) + along * off
                        let target = world - n.simdPosition
                        t.node.simdPosition = simd_mix(t.node.simdPosition, target, SIMD3<Float>(repeating: tip))
                    }
                    y += pitch
                }
                y -= pitch * 0.5
            }
        }

        static func smooth(_ x: Float) -> Float {
            let c = min(max(x, 0), 1)
            return c * c * (3 - 2 * c)
        }

        // MARK: Taps

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let p = g.location(in: view)
            let hits = view.hitTest(p, options: [
                SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue,
                SCNHitTestOption.ignoreHiddenNodes: true
            ])
            var candidates: [PartNode] = []
            for h in hits {
                var n: SCNNode? = h.node
                while let cur = n, !(cur is PartNode) { n = cur.parent }
                if let pn = n as? PartNode, pn.opacity > 0.3, !candidates.contains(where: { $0 === pn }) {
                    candidates.append(pn)
                }
            }
            if lastState?.breakPart != nil {
                if let piece = candidates.first(where: { $0 is PieceNode }) as? PieceNode {
                    onTap?(TapResult(partId: piece.partId, slot: "piece", pieceName: piece.pieceName))
                } else {
                    onTap?(nil)
                }
                return
            }
            let xray = lastState?.xray ?? false
            let chosen = (xray ? candidates.first(where: { $0.isInternalPart }) : nil) ?? candidates.first
            if let chosen {
                onTap?(TapResult(partId: chosen.partId, slot: chosen.slot))
            } else {
                onTap?(nil)
            }
        }
    }
}
