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
}

struct AnimalSceneView: UIViewRepresentable {
    let animal: Animal
    let map: CutMap
    var state: SceneState
    var onTap: (TapResult?) -> Void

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
        context.coordinator.rebuild(animal: animal, map: map)
        context.coordinator.apply(state, animated: false)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onTap = onTap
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
        private var cameraNode = SCNNode()
        private var needsFit = true
        private var fittedAspect: CGFloat = 0

        func rebuild(animal: Animal, map: CutMap) {
            guard let view else { return }
            let keepCamera = animalId == animal.id ? view.pointOfView?.simdTransform : nil
            let b = SceneBuilder.build(animal: animal, map: map)
            built = b
            animalId = animal.id
            mapId = map.id
            lastState = nil

            let cam = SCNCamera()
            cam.fieldOfView = 45
            cam.zNear = 0.05
            cam.zFar = 50
            cameraNode = SCNNode()
            cameraNode.camera = cam
            b.scene.rootNode.addChildNode(cameraNode)
            view.scene = b.scene
            if let keepCamera {
                cameraNode.simdTransform = keepCamera
                needsFit = false
            } else {
                needsFit = true
                placeCamera(animated: false)
            }
            view.pointOfView = cameraNode
            view.defaultCameraController.interactionMode = .orbitTurntable
            let t = target
            view.defaultCameraController.target = SCNVector3(t.x, t.y, t.z)
            view.defaultCameraController.maximumVerticalAngle = 85
            view.defaultCameraController.minimumVerticalAngle = -20
        }

        /// Re-frame once the view has a real size (and when its shape changes a lot).
        func fitIfNeeded() {
            guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return }
            let aspect = view.bounds.width / view.bounds.height
            if needsFit || (fittedAspect > 0 && abs(aspect - fittedAspect) > 0.3 && (aspect < 1) != (fittedAspect < 1)) {
                needsFit = false
                placeCamera(animated: false)
            }
        }

        private var target: SIMD3<Float> {
            guard let b = built else { return .zero }
            let ext = b.bboxMax - b.bboxMin
            return (b.bboxMin + b.bboxMax) / 2 - SIMD3<Float>(0, ext.y * 0.12, 0)
        }

        func placeCamera(animated: Bool) {
            guard let b = built, let view else { return }
            let ext = b.bboxMax - b.bboxMin
            let size = view.bounds.size
            let aspect = size.height > 10 ? Float(size.width / size.height) : 0.5
            fittedAspect = CGFloat(aspect)
            let cam = cameraNode.camera
            // A 3/4 view: the visible width of the animal is roughly its length.
            let span = max(ext.x, ext.z) * 1.08
            var dist: Float
            if aspect < 1 {
                cam?.projectionDirection = .horizontal
                cam?.fieldOfView = 52
                let half = tan(Float(52.0 / 2 * Double.pi / 180))
                dist = span * 1.15 / (2 * half)
                dist = max(dist, ext.y * 1.4 / (2 * half / aspect))
            } else {
                cam?.projectionDirection = .vertical
                cam?.fieldOfView = 38
                let half = tan(Float(38.0 / 2 * Double.pi / 180))
                dist = max(ext.y * 1.45 / (2 * half), span * 1.15 / (2 * half * aspect))
            }
            let look = target
            // Face the selected cut if there is one (e.g. look from behind for rear cuts).
            var side: Float = 1
            if let sel = lastState?.selected {
                let xs = b.parts.filter { $0.partId == sel }.flatMap { p in
                    p.geometryNodes.map { g -> Float in
                        let (lo, hi) = g.boundingBox
                        let c = g.simdWorldTransform * SIMD4<Float>((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2, 1)
                        return c.x
                    }
                }
                if !xs.isEmpty, xs.reduce(0, +) / Float(xs.count) < look.x - ext.x * 0.12 { side = -1 }
            }
            let dir = simd_normalize(SIMD3<Float>(0.42 * side, 0.30, 0.86))
            let pos = look + dir * dist
            let apply = {
                self.cameraNode.simdPosition = pos
                self.cameraNode.simdLook(at: look)
            }
            if animated {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.5
                view.pointOfView = cameraNode
                apply()
                SCNTransaction.commit()
            } else {
                apply()
            }
            view.defaultCameraController.target = SCNVector3(look.x, look.y, look.z)
        }

        func apply(_ st: SceneState, animated: Bool) {
            guard let b = built else { return }
            if let last = lastState, last.resetToken != st.resetToken {
                placeCamera(animated: true)
            }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated ? 0.45 : 0

            b.core.isHidden = st.xray || st.explode > 0.01 || !st.removedPast.isEmpty || !st.removedNow.isEmpty
            b.fat.isHidden = !st.fat
            b.bones.isHidden = !st.bones

            let hasFocus = st.selected != nil || !st.highlighted.isEmpty
            for node in b.parts {
                let pid = node.partId
                node.isHidden = node.isInternalPart && !st.xray
                let isSel = pid != nil && pid == st.selected
                let isHi = pid.map { st.highlighted.contains($0) || st.removedNow.contains($0) } ?? false
                let isFlash = pid != nil && pid == st.flash

                var color = node.baseColor
                if hasFocus && !isSel && !isHi {
                    color = color.mixed(with: UIColor(white: 0.66, alpha: 1), amount: 0.82)
                }
                var emission = UIColor.black
                if isFlash {
                    color = st.flashGood ? UIColor(hex: "#2ECC71") : UIColor(hex: "#E74C3C")
                    emission = color.scaled(0.5)
                } else if isSel || isHi {
                    emission = node.baseColor.scaled(0.35)
                }
                let seeThrough = st.xray && !node.isInternalPart
                for g in node.geometryNodes {
                    guard let mats = g.geometry?.materials else { continue }
                    for (i, m) in mats.enumerated() {
                        m.diffuse.contents = i == 0 ? color : SceneBuilder.cutFaceColor(color)
                        m.emission.contents = emission
                        m.transparency = seeThrough ? (i == 0 ? 0.16 : 0.06) : 1
                        m.writesToDepthBuffer = !seeThrough
                    }
                }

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
            SCNTransaction.commit()
            lastState = st
        }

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
                if let pn = n as? PartNode, pn.opacity > 0.2, !candidates.contains(where: { $0 === pn }) {
                    candidates.append(pn)
                }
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
