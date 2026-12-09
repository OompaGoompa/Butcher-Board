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
        let view = SCNView()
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
        private var flashTimer: Timer?

        func rebuild(animal: Animal, map: CutMap) {
            guard let view else { return }
            let keepCamera = animalId == animal.id ? view.pointOfView?.simdTransform : nil
            let b = SceneBuilder.build(animal: animal, map: map)
            built = b
            animalId = animal.id
            mapId = map.id
            lastState = nil

            let cam = SCNCamera()
            cam.fieldOfView = 40
            cam.zNear = 0.05
            cam.zFar = 50
            cameraNode = SCNNode()
            cameraNode.camera = cam
            b.scene.rootNode.addChildNode(cameraNode)
            view.scene = b.scene
            if let keepCamera {
                cameraNode.simdTransform = keepCamera
            } else {
                placeCamera(animated: false)
            }
            view.pointOfView = cameraNode
            view.defaultCameraController.interactionMode = .orbitTurntable
            view.defaultCameraController.target = SCNVector3(b.center.x, b.center.y, b.center.z)
            view.defaultCameraController.maximumVerticalAngle = 85
            view.defaultCameraController.minimumVerticalAngle = -20
        }

        func placeCamera(animated: Bool) {
            guard let b = built, let view else { return }
            let dist = b.size * 1.9 + 0.8
            let pos = b.center + SIMD3<Float>(dist * 0.45, dist * 0.32, dist * 0.85)
            let apply = {
                self.cameraNode.simdPosition = pos
                self.cameraNode.simdLook(at: b.center)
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
            view.defaultCameraController.target = SCNVector3(b.center.x, b.center.y, b.center.z)
        }

        func apply(_ st: SceneState, animated: Bool) {
            guard let b = built else { return }
            if let last = lastState, last.resetToken != st.resetToken {
                placeCamera(animated: true)
            }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated ? 0.45 : 0

            b.core.isHidden = st.xray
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
                    color = color.mixed(with: UIColor(white: 0.62, alpha: 1), amount: 0.7)
                }
                var emission = UIColor.black
                if isFlash {
                    color = st.flashGood ? UIColor(hex: "#2ECC71") : UIColor(hex: "#E74C3C")
                    emission = color.scaled(0.5)
                } else if isSel || isHi {
                    emission = node.baseColor.scaled(0.35)
                }
                for g in node.geometryNodes {
                    guard let m = g.geometry?.firstMaterial else { continue }
                    m.diffuse.contents = color
                    m.emission.contents = emission
                    let seeThrough = st.xray && !node.isInternalPart
                    m.transparency = seeThrough ? 0.16 : 1
                    m.writesToDepthBuffer = !seeThrough
                }

                var offset = node.explodeDir * Float(st.explode) * 0.35
                var opacity: CGFloat = 1
                if let pid, st.removedPast.contains(pid) {
                    offset = node.explodeDir * 2.4
                    opacity = 0
                } else if let pid, st.removedNow.contains(pid) {
                    offset = node.explodeDir * 0.9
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
