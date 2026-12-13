import SwiftUI
import SceneKit
import simd

/// The knife lines to show for the current cut (part of SceneState).
struct CutGuide: Equatable {
    /// Changes whenever a new set of lines should be drawn.
    let id: String
    let paths: [[GuidePoint]]
    /// Bump to swing the camera round to the cut again.
    var aimToken = 0
    /// The cut is finished: show the whole line as cut and stop tracking the finger.
    var finished = false
    /// For screenshots: start with this share of the line already cut.
    var demoProgress: Double = 0

    static func == (l: CutGuide, r: CutGuide) -> Bool {
        l.id == r.id && l.aimToken == r.aimToken && l.finished == r.finished
    }
}

/// Inside a primal while cutting: which pieces have been cut free, and which are portioned into steaks.
struct CutPieceLayout: Equatable {
    var pulled: Set<String> = []
    var sliced: Set<String> = []
    /// Move the knife lines with this piece (slicing a piece that has been lifted out).
    var follow: String? = nil
}

enum CutEvent {
    case progress(Double)
    case finished
}

/// Draws the knife line on the model and follows the finger along it.
/// A drag that starts on the line cuts; a drag that starts anywhere else turns the camera as usual.
final class CutTracker: NSObject, UIGestureRecognizerDelegate {
    weak var view: SCNView?
    var onEvent: ((CutEvent) -> Void)?

    private let root = SCNNode()
    private var guide: CutGuide?
    private var dots: [Dot] = []
    private var required = 1
    private var doneCount = 0
    private var size: Float = 1
    private var pan: UIPanGestureRecognizer?
    private let trail = CAShapeLayer()
    private let trailPath = UIBezierPath()
    private var projected: [CGPoint?] = []
    private var lastPoint: CGPoint?
    private var reported = false
    private let tick = UISelectionFeedbackGenerator()

    private struct Dot {
        let point: GuidePoint
        let solid: SCNNode
        let ghost: SCNNode
        var done = false
    }

    private typealias DotGeometry = (pending: SCNGeometry, done: SCNGeometry, ghostPending: SCNGeometry, ghostDone: SCNGeometry)
    private var geo: DotGeometry = CutTracker.makeGeometry(radius: 1)

    func install(on view: SCNView) {
        self.view = view
        let p = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        p.maximumNumberOfTouches = 1
        p.delegate = self
        view.addGestureRecognizer(p)
        pan = p
        trail.strokeColor = UIColor.white.withAlphaComponent(0.9).cgColor
        trail.fillColor = UIColor.clear.cgColor
        trail.lineWidth = 4
        trail.lineCap = .round
        trail.lineJoin = .round
        trail.shadowColor = UIColor.black.cgColor
        trail.shadowOpacity = 0.35
        trail.shadowRadius = 2
        trail.shadowOffset = .zero
        view.layer.addSublayer(trail)
    }

    /// Called when the scene is rebuilt.
    func attach(to scene: SCNScene) {
        root.removeFromParentNode()
        scene.rootNode.addChildNode(root)
        guide = nil
        clear()
    }

    // MARK: State

    func update(_ st: SceneState, built: BuiltScene, pieces: [PieceNode]) {
        size = max(built.size, 0.3)
        let g = st.cut
        if g?.id != guide?.id {
            clear()
            guide = g
            if let g { build(g) }
            if let g, !g.paths.isEmpty { aimSoon(built: built, id: g.id) }
        } else if let g, let old = guide {
            guide = g
            if g.aimToken != old.aimToken { aim(built: built) }
            if g.finished && !old.finished { markAll() }
        }
        root.isHidden = g == nil
        var offset = SIMD3<Float>(repeating: 0)
        if let lay = st.cutPieces, st.breakPart != nil {
            layout(pieces: pieces, lay: lay, look: st.look, scale: max(built.size, 0.6))
            // the lines are drawn on the right side (+z): follow that side's copy of the piece
            if let name = lay.follow,
               let n = pieces.filter({ $0.pieceName == name }).max(by: { $0.basePos.z < $1.basePos.z }) {
                offset = n.simdPosition - n.basePos
            }
        }
        root.simdPosition = offset
    }

    private func clear() {
        root.childNodes.forEach { $0.removeFromParentNode() }
        dots = []
        doneCount = 0
        required = 1
        reported = false
        projected = []
    }

    private func build(_ g: CutGuide) {
        let r = size * 0.0055
        geo = Self.makeGeometry(radius: CGFloat(r))
        var all: [GuidePoint] = []
        for path in g.paths {
            // keep the dots evenly spaced along each line
            let spacing = size * 0.011
            var last: SIMD3<Float>?
            for p in path {
                if let l = last, simd_length(p.pos - l) < spacing { continue }
                all.append(p)
                last = p.pos
            }
        }
        for p in all {
            let solid = SCNNode(geometry: geo.pending)
            solid.simdPosition = p.pos
            let ghost = SCNNode(geometry: geo.ghostPending)
            ghost.simdPosition = p.pos
            ghost.renderingOrder = 60
            root.addChildNode(solid)
            root.addChildNode(ghost)
            dots.append(Dot(point: p, solid: solid, ghost: ghost))
        }
        required = max(1, Int((Double(dots.count) * 0.8).rounded()))
        if g.finished {
            markAll()
        } else if g.demoProgress > 0 {
            let n = min(dots.count, Int(Double(dots.count) * g.demoProgress))
            for i in 0..<n { mark(i) }
        }
    }

    private static func makeGeometry(radius: CGFloat) -> DotGeometry {
        func sphere(_ color: UIColor, ghost: Bool) -> SCNGeometry {
            let s = SCNSphere(radius: radius * (ghost ? 0.8 : 1))
            s.segmentCount = 10
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = color
            if ghost {
                m.transparency = 0.45
                m.readsFromDepthBuffer = false
                m.writesToDepthBuffer = false
            }
            s.materials = [m]
            return s
        }
        let pending = UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1)
        let done = UIColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 1)
        return (sphere(pending, ghost: false), sphere(done, ghost: false), sphere(pending, ghost: true), sphere(done, ghost: true))
    }

    private func mark(_ i: Int) {
        guard i < dots.count, !dots[i].done else { return }
        dots[i].done = true
        dots[i].solid.geometry = geo.done
        dots[i].ghost.geometry = geo.ghostDone
        doneCount += 1
    }

    private func markAll() {
        for i in dots.indices { mark(i) }
    }

    // MARK: Camera

    /// Swing the camera round so the cut line faces the viewer.
    /// Aims after the view's own camera moves (first layout, zooming to a primal) have run.
    private func aimSoon(built: BuiltScene, id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.guide?.id == id else { return }
            self.aim(built: built)
        }
    }

    private func aim(built: BuiltScene) {
        guard let view, let pov = view.pointOfView, !dots.isEmpty else { return }
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        var c = SIMD3<Float>(repeating: 0), n = SIMD3<Float>(repeating: 0)
        for d in dots {
            lo = simd_min(lo, d.point.pos)
            hi = simd_max(hi, d.point.pos)
            c += d.point.pos
            n += d.point.normal
        }
        c /= Float(dots.count)
        c += root.simdPosition
        var dir = simd_length(n) > 1e-4 ? simd_normalize(n) : SIMD3<Float>(0, 0, 1)
        // keep looking from the animal's right side and a little from above
        dir.z = max(dir.z, 0.55)
        dir.y = min(max(dir.y + 0.25, 0.15), 0.8)
        dir = simd_normalize(dir)
        let ext = simd_length(hi - lo)
        // small animals have legs and wings well outside the body length, so stay back by the whole model's size too
        let span = simd_length(built.bboxMax - built.bboxMin)
        var dist = min(max(ext * 1.5 + size * 0.3, size * 0.62, span * 0.5), max(size * 1.5, span))
        // never closer than it takes to fit the cut line, with room round it, in the narrow side of the screen
        if let cam = pov.camera {
            let fov = Float(cam.fieldOfView) * .pi / 180
            let bounds = view.bounds.size
            let aspect = bounds.height > 10 ? Float(bounds.width / bounds.height) : 0.5
            var half = tan(fov / 2)
            if cam.projectionDirection == .vertical { half *= min(aspect, 1) }
            let full = built.bboxMax - built.bboxMin
            let need = max(ext * 1.9, max(full.x, full.z) * 0.75) / (2 * max(half, 0.05))
            dist = max(dist, need)
        }
        // never put the camera inside the animal: when the line is on the far side, back out past the whole body
        do {
            let pad = (built.bboxMax - built.bboxMin) * 0.08
            let blo = built.bboxMin + root.simdPosition - pad, bhi = built.bboxMax + root.simdPosition + pad
            var exit: Float = .greatestFiniteMagnitude
            for k in 0..<3 where abs(dir[k]) > 1e-4 {
                let t = ((dir[k] > 0 ? bhi[k] : blo[k]) - c[k]) / dir[k]
                exit = min(exit, max(t, 0))
            }
            if exit < .greatestFiniteMagnitude {
                let full = built.bboxMax - built.bboxMin
                dist = max(dist, exit + max(full.x, full.z) * 0.35)
            }
        }
        // aim a little low so the line sits above the bottom panel
        let look = c - SIMD3<Float>(0, dist * 0.12, 0)
        if LaunchArgs.has("-cutMode") {
            NSLog("CUTAIM dist=%.3f ext=%.3f size=%.3f c=(%.2f,%.2f,%.2f) dir=(%.2f,%.2f,%.2f) bmin=(%.2f,%.2f,%.2f) bmax=(%.2f,%.2f,%.2f) dots=%d",
                  dist, ext, size, c.x, c.y, c.z, dir.x, dir.y, dir.z,
                  built.bboxMin.x, built.bboxMin.y, built.bboxMin.z, built.bboxMax.x, built.bboxMax.y, built.bboxMax.z, dots.count)
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.6
        pov.simdPosition = look + dir * dist
        pov.simdLook(at: look)
        SCNTransaction.commit()
        view.defaultCameraController.target = SCNVector3(look.x, look.y, look.z)
    }

    // MARK: Pieces inside a primal

    private func layout(pieces: [PieceNode], lay: CutPieceLayout, look: ModelLook, scale: Float) {
        let real = look != .chart
        for n in pieces {
            let pulled = lay.pulled.contains(n.pieceName)
            n.simdPosition = pulled
                ? n.basePos + n.explodeDir * scale * 0.13 + n.layerDir * scale * 0.08 * n.layerDepth
                : n.basePos
            let e: Float = lay.sliced.contains(n.pieceName) ? 0.45 : 0
            for slab in n.slabs {
                slab.node.simdPosition = slab.dir * slab.index * scale * e * 0.012
            }
            // steaks turn their cut face up once they're portioned (same as the spread view)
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
                    let d = simd_dot(t.dir, toward) < 0 ? -t.dir : t.dir
                    t.node.simdOrientation = simd_slerp(still, simd_quatf(from: d, to: toward), k)
                } else {
                    t.node.simdOrientation = lean * turn
                }
            }
        }
    }

    private static func smooth(_ x: Float) -> Float {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    // MARK: Knife

    private var active: Bool {
        guard let g = guide, !g.finished, !dots.isEmpty, !root.isHidden else { return false }
        return true
    }

    private func project(_ p: SIMD3<Float>) -> CGPoint? {
        guard let view else { return nil }
        let w = p + root.simdPosition
        let s = view.projectPoint(SCNVector3(w.x, w.y, w.z))
        guard s.z > 0, s.z < 1 else { return nil }
        return CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard g === pan, active, let view else { return false }
        let p = touch.location(in: view)
        let reach: CGFloat = 40
        return dots.contains { d in
            guard let s = project(d.point.pos) else { return false }
            return hypot(s.x - p.x, s.y - p.y) < reach
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // the camera's drag waits until we know the finger isn't on the knife line
        g === pan && other is UIPanGestureRecognizer && other !== pan
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        guard let view else { return }
        let p = g.location(in: view)
        switch g.state {
        case .began:
            projected = dots.map { project($0.point.pos) }
            trailPath.removeAllPoints()
            trailPath.move(to: p)
            trail.removeAllAnimations()
            trail.opacity = 1
            lastPoint = p
            tick.prepare()
        case .changed:
            guard active, let last = lastPoint else { return }
            trailPath.addLine(to: p)
            trail.path = trailPath.cgPath
            cut(from: last, to: p)
            lastPoint = p
        default:
            lastPoint = nil
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.5
            trail.opacity = 0
            trail.add(fade, forKey: "fade")
        }
    }

    private func cut(from a: CGPoint, to b: CGPoint) {
        let hit: CGFloat = 26
        let before = doneCount
        for i in dots.indices where !dots[i].done {
            guard i < projected.count, let s = projected[i] else { continue }
            if Self.distance(s, a, b) < hit { mark(i) }
        }
        guard doneCount != before else { return }
        if doneCount / 6 != before / 6 { tick.selectionChanged() }
        if doneCount >= required && !reported {
            reported = true
            markAll()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onEvent?(.finished)
        } else {
            onEvent?(.progress(min(1, Double(doneCount) / Double(required))))
        }
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t: CGFloat = 0
        if len2 > 0 { t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) }
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
