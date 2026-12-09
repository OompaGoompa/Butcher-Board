import SceneKit
import UIKit
import simd

/// A selectable (or decorative) piece of the animal model.
final class PartNode: SCNNode {
    var partId: String?
    var slot: String = ""
    var explodeDir = SIMD3<Float>(0, 0, 0)
    var basePos = SIMD3<Float>(0, 0, 0)
    var isInternalPart = false
    var baseColor: UIColor = .gray

    /// All nodes (self + descendants) that carry geometry.
    var geometryNodes: [SCNNode] {
        var out: [SCNNode] = []
        if geometry != nil { out.append(self) }
        enumerateChildNodes { n, _ in if n.geometry != nil { out.append(n) } }
        return out
    }
}

struct BuiltScene {
    let scene: SCNScene
    let parts: [PartNode]
    let bones: SCNNode
    let fat: SCNNode
    let core: SCNNode
    let center: SIMD3<Float>
    let size: Float
    let colors: [String: UIColor]
    let bboxMin: SIMD3<Float>
    let bboxMax: SIMD3<Float>
}

enum Palette {
    static let colors: [UIColor] = [
        "#D94F4F", "#F2994A", "#F2C94C", "#6FCF97", "#2D9CDB", "#9B51E0",
        "#EB5757", "#27AE60", "#56CCF2", "#BB6BD9", "#E07A5F", "#81B29A",
        "#F4A261", "#3D5A80", "#E9C46A", "#2A9D8F", "#C06C84", "#6C5B7B"
    ].map { UIColor(hex: $0) }

    static let core = UIColor(hex: "#6B1E1E")
    static let fat = UIColor(hex: "#F5E9CC")
    static let bone = UIColor(hex: "#F1EBDD")
    static let unmapped = UIColor(hex: "#A39B92")

    static func decor(_ slot: String) -> UIColor {
        switch slot {
        case "horn", "antler": return UIColor(hex: "#E6D9BC")
        case "comb": return UIColor(hex: "#D23A2F")
        case "hoof": return UIColor(hex: "#3B3027")
        case "head": return UIColor(hex: "#B9A08A")
        case "foot": return UIColor(hex: "#E5B84B")
        default: return unmapped
        }
    }

    static func color(forPartIndex i: Int) -> UIColor { colors[i % colors.count] }
}

extension UIColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, amount))
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }

    func scaled(_ f: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * f, green: g * f, blue: b * f, alpha: a)
    }
}

enum SceneBuilder {

    static func build(animal: Animal, map: CutMap) -> BuiltScene {
        let scene = SCNScene()
        let body = animal.body
        var parts: [PartNode] = []
        var colors: [String: UIColor] = [:]
        for (i, p) in map.parts.enumerated() { colors[p.id] = Palette.color(forPartIndex: i) }

        // Body centre for explode directions
        let midT = 0.5
        let mid = body.sample(midT)
        let center = SIMD3<Float>(Float(body.midX), Float(mid.cy) * 0.85, 0)
        let size = Float(body.length)

        // --- Torso patches
        let gapT = 0.0045, gapA = 0.009
        for region in map.torso {
            for side: Float in [1, -1] {
                var t0 = region.t[0], t1 = region.t[1], a0 = region.a[0], a1 = region.a[1]
                if t0 > 0 { t0 += gapT }
                if t1 < 1 { t1 -= gapT }
                if a0 > 0 { a0 += gapA }
                if a1 < 1 { a1 -= gapA }
                let (geo, centroid) = solidPatch(body: body, t0: t0, t1: t1, a0: a0, a1: a1, side: side)
                let node = PartNode()
                node.geometry = geo
                node.partId = region.part
                node.slot = "torso"
                node.baseColor = colors[region.part] ?? Palette.unmapped
                let tMid = (region.t[0] + region.t[1]) / 2
                let s = body.sample(tMid)
                var dir = centroid - SIMD3<Float>(centroid.x, Float(s.cy), 0)
                dir.x += (centroid.x - center.x) * 0.6
                node.explodeDir = simd_length(dir) > 0.0001 ? simd_normalize(dir) : SIMD3<Float>(0, 1, 0)
                parts.append(node)
            }
        }

        // --- Shapes (head, legs, tail, internal muscles)
        for shape in animal.shapes {
            let sides: [Float] = (shape.mirror ?? false) ? [1, -1] : [1]
            for side in sides {
                let node = PartNode()
                node.slot = shape.slot
                node.isInternalPart = shape.isInternal ?? false
                let pid = map.slots[shape.slot]
                node.partId = pid
                node.baseColor = pid.flatMap { colors[$0] } ?? Palette.decor(shape.slot)
                buildShape(shape, side: side, into: node)
                let c = shape.center
                let cv = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]) * side)
                var dir = cv - center
                if node.isInternalPart { dir.y -= 0.4 }
                node.explodeDir = simd_length(dir) > 0.0001 ? simd_normalize(dir) : SIMD3<Float>(0, -1, 0)
                parts.append(node)
            }
        }

        // --- Materials
        for p in parts {
            for g in p.geometryNodes {
                let count = max(g.geometry?.elements.count ?? 1, 1)
                var mats: [SCNMaterial] = []
                for i in 0..<count {
                    let m = SCNMaterial()
                    m.lightingModel = .blinn
                    m.diffuse.contents = i == 0 ? p.baseColor : cutFaceColor(p.baseColor)
                    m.specular.contents = UIColor(white: i == 0 ? 0.25 : 0.1, alpha: 1)
                    m.shininess = 0.25
                    m.isDoubleSided = true
                    mats.append(m)
                }
                g.geometry?.materials = mats
            }
            p.basePos = p.simdPosition
            scene.rootNode.addChildNode(p)
        }

        // Bounding box of the visible model (for camera framing)
        var bmin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var bmax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in parts where !p.isInternalPart {
            for g in p.geometryNodes {
                let (lo, hi) = g.boundingBox
                let m = g.simdWorldTransform
                for cx in [lo.x, hi.x] { for cy in [lo.y, hi.y] { for cz in [lo.z, hi.z] {
                    let w = m * SIMD4<Float>(Float(cx), Float(cy), Float(cz), 1)
                    bmin = simd_min(bmin, SIMD3<Float>(w.x, w.y, w.z))
                    bmax = simd_max(bmax, SIMD3<Float>(w.x, w.y, w.z))
                } } }
            }
        }
        if bmin.x > bmax.x { bmin = center - 1; bmax = center + 1 }

        // --- Inner core (dark meat showing through seams)
        let core = SCNNode()
        let (coreGeoR, _) = patch(body: body, t0: 0, t1: 1, a0: 0, a1: 1, side: 1, scale: 0.975)
        let (coreGeoL, _) = patch(body: body, t0: 0, t1: 1, a0: 0, a1: 1, side: -1, scale: 0.975)
        for g in [coreGeoR, coreGeoL] {
            let m = SCNMaterial()
            m.lightingModel = .lambert
            m.diffuse.contents = Palette.core
            m.isDoubleSided = true
            g.materials = [m]
            core.addChildNode(SCNNode(geometry: g))
        }
        scene.rootNode.addChildNode(core)

        // --- Fat cap layer
        let fat = SCNNode()
        let (fatR, _) = patch(body: body, t0: 0.03, t1: 0.995, a0: 0, a1: 0.82, side: 1, scale: 1.03)
        let (fatL, _) = patch(body: body, t0: 0.03, t1: 0.995, a0: 0, a1: 0.82, side: -1, scale: 1.03)
        for g in [fatR, fatL] {
            let m = SCNMaterial()
            m.lightingModel = .blinn
            m.diffuse.contents = Palette.fat
            m.transparency = 0.55
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
            g.materials = [m]
            fat.addChildNode(SCNNode(geometry: g))
        }
        fat.isHidden = true
        fat.renderingOrder = 10
        scene.rootNode.addChildNode(fat)

        // --- Skeleton
        let bones = buildBones(animal: animal)
        bones.isHidden = true
        scene.rootNode.addChildNode(bones)

        // --- Shadow disc on the floor
        let shadow = SCNNode(geometry: SCNCylinder(radius: CGFloat(size) * 0.55, height: 0.002))
        let sm = SCNMaterial()
        sm.diffuse.contents = UIColor.black
        sm.transparency = 0.12
        sm.lightingModel = .constant
        shadow.geometry?.materials = [sm]
        shadow.simdPosition = SIMD3<Float>(Float(body.midX), 0.001, 0)
        shadow.simdScale = SIMD3<Float>(1, 1, 0.45)
        scene.rootNode.addChildNode(shadow)

        // --- Lights
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 750
        key.simdEulerAngles = SIMD3<Float>(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 380
        fill.simdEulerAngles = SIMD3<Float>(-0.3, -2.4, 0)
        scene.rootNode.addChildNode(fill)

        return BuiltScene(scene: scene, parts: parts, bones: bones, fat: fat, core: core,
                          center: center, size: size, colors: colors, bboxMin: bmin, bboxMax: bmax)
    }

    // MARK: - Torso geometry

    static func point(_ body: BodySpec, t: Double, a: Double, side: Float, scale: Double) -> SIMD3<Float> {
        let s = body.sample(t)
        let phi = Double.pi * a
        return SIMD3<Float>(Float(body.x(t)),
                            Float(s.cy + s.h * scale * cos(phi)),
                            side * Float(s.w * scale * sin(phi)))
    }

    static func patch(body: BodySpec, t0: Double, t1: Double, a0: Double, a1: Double,
                      side: Float, scale: Double) -> (SCNGeometry, SIMD3<Float>) {
        let nt = max(3, Int(ceil((t1 - t0) * 80)))
        let na = max(3, Int(ceil((a1 - a0) * 32)))
        var verts: [SCNVector3] = []
        var norms: [SCNVector3] = []
        var idx: [UInt32] = []
        var sum = SIMD3<Float>(0, 0, 0)
        let d = 0.002
        for i in 0...nt {
            let t = t0 + (t1 - t0) * Double(i) / Double(nt)
            let s = body.sample(t)
            for j in 0...na {
                let a = a0 + (a1 - a0) * Double(j) / Double(na)
                let p = point(body, t: t, a: a, side: side, scale: scale)
                let pt = point(body, t: min(1, t + d), a: a, side: side, scale: scale) - point(body, t: max(0, t - d), a: a, side: side, scale: scale)
                let pa = point(body, t: t, a: min(1, a + d), side: side, scale: scale) - point(body, t: t, a: max(0, a - d), side: side, scale: scale)
                let radial = SIMD3<Float>(0, p.y - Float(s.cy), p.z)
                var n = simd_cross(pt, pa)
                if simd_length(n) < 1e-7 {
                    n = simd_length(radial) > 1e-6 ? radial : SIMD3<Float>(0, 1, 0)
                }
                n = simd_normalize(n)
                if simd_dot(n, radial) < 0 { n = -n }
                verts.append(SCNVector3(p.x, p.y, p.z))
                norms.append(SCNVector3(n.x, n.y, n.z))
                sum += p
            }
        }
        let row = UInt32(na + 1)
        for i in 0..<nt {
            for j in 0..<na {
                let r0 = UInt32(i) * row + UInt32(j)
                let r1 = r0 + row
                idx += [r0, r1, r0 + 1, r0 + 1, r1, r1 + 1]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        return (geo, sum / Float(verts.count))
    }

    static func cutFaceColor(_ c: UIColor) -> UIColor {
        c.mixed(with: UIColor(hex: "#8E2A2A"), amount: 0.55).scaled(0.9)
    }

    /// A solid wedge: outer skin (element 0) plus cut faces running to the body axis (element 1).
    static func solidPatch(body: BodySpec, t0: Double, t1: Double, a0: Double, a1: Double,
                           side: Float) -> (SCNGeometry, SIMD3<Float>) {
        let nt = max(3, Int(ceil((t1 - t0) * 80)))
        let na = max(3, Int(ceil((a1 - a0) * 32)))
        var verts: [SCNVector3] = []
        var norms: [SCNVector3] = []
        var outer: [UInt32] = []
        var cut: [UInt32] = []
        var sum = SIMD3<Float>(0, 0, 0)
        let d = 0.002
        func P(_ t: Double, _ a: Double) -> SIMD3<Float> { point(body, t: t, a: a, side: side, scale: 1) }
        func axis(_ t: Double) -> SIMD3<Float> { SIMD3<Float>(Float(body.x(t)), Float(body.sample(t).cy), 0) }
        func push(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> UInt32 {
            verts.append(SCNVector3(p.x, p.y, p.z))
            norms.append(SCNVector3(n.x, n.y, n.z))
            return UInt32(verts.count - 1)
        }

        // Outer skin
        for i in 0...nt {
            let t = t0 + (t1 - t0) * Double(i) / Double(nt)
            let cy = Float(body.sample(t).cy)
            for j in 0...na {
                let a = a0 + (a1 - a0) * Double(j) / Double(na)
                let p = P(t, a)
                let pt = P(min(1, t + d), a) - P(max(0, t - d), a)
                let pa = P(t, min(1, a + d)) - P(t, max(0, a - d))
                let radial = SIMD3<Float>(0, p.y - cy, p.z)
                var n = simd_cross(pt, pa)
                if simd_length(n) < 1e-7 { n = simd_length(radial) > 1e-6 ? radial : SIMD3<Float>(0, 1, 0) }
                n = simd_normalize(n)
                if simd_dot(n, radial) < 0 { n = -n }
                _ = push(p, n)
                sum += p
            }
        }
        let row = UInt32(na + 1)
        for i in 0..<nt {
            for j in 0..<na {
                let r0 = UInt32(i) * row + UInt32(j)
                let r1 = r0 + row
                outer += [r0, r1, r0 + 1, r0 + 1, r1, r1 + 1]
            }
        }
        let centroid = sum / Float((nt + 1) * (na + 1))

        // End walls (sector from the axis to the rim) at t0 and t1
        for (t, nx) in [(t0, Float(1)), (t1, Float(-1))] {
            let n = SIMD3<Float>(nx, 0, 0)
            let c = push(axis(t), n)
            var prev: UInt32?
            for j in 0...na {
                let a = a0 + (a1 - a0) * Double(j) / Double(na)
                let v = push(P(t, a), n)
                if let prev { cut += [c, prev, v] }
                prev = v
            }
        }

        // Side walls at a0 and a1 (axis line to the rim line along t)
        for (a, inward) in [(a0, 1.0), (a1, -1.0)] {
            let tm = (t0 + t1) / 2
            let probe = P(tm, min(1, max(0, a + inward * 0.05))) - P(tm, a)
            let e1 = P(t1, a) - P(t0, a)
            let e2 = axis(tm) - P(tm, a)
            var n = simd_cross(e1, e2)
            n = simd_length(n) > 1e-7 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
            if simd_dot(n, probe) > 0 { n = -n }
            var prevA: UInt32?
            var prevR: UInt32?
            for i in 0...nt {
                let t = t0 + (t1 - t0) * Double(i) / Double(nt)
                let va = push(axis(t), n)
                let vr = push(P(t, a), n)
                if let pa = prevA, let pr = prevR { cut += [pa, pr, va, va, pr, vr] }
                prevA = va
                prevR = vr
            }
        }

        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                              elements: [SCNGeometryElement(indices: outer, primitiveType: .triangles),
                                         SCNGeometryElement(indices: cut, primitiveType: .triangles)])
        return (geo, centroid)
    }

    static func cap(body: BodySpec, t: Double, scale: Double) -> SCNGeometry {
        let s = body.sample(t)
        let x = Float(body.x(t))
        let nx: Float = t == 0 ? 1 : -1
        var verts = [SCNVector3(x, Float(s.cy), 0)]
        var norms = [SCNVector3(nx, 0, 0)]
        var idx: [UInt32] = []
        let n = 40
        for k in 0...n {
            let phi = 2 * Double.pi * Double(k) / Double(n)
            verts.append(SCNVector3(x, Float(s.cy + s.h * scale * cos(phi)), Float(s.w * scale * sin(phi))))
            norms.append(SCNVector3(nx, 0, 0))
        }
        for k in 1...n { idx += [0, UInt32(k), UInt32(k + 1)] }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    // MARK: - Shapes

    static func buildShape(_ shape: ShapeSpec, side: Float, into node: PartNode) {
        if shape.kind == "ellipsoid", let c = shape.c, let r = shape.r {
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = 28
            let g = SCNNode(geometry: sphere)
            g.simdScale = SIMD3<Float>(Float(r[0]), Float(r[1]), Float(r[2]))
            node.addChildNode(g)
            node.simdPosition = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]) * side)
        } else if let a = shape.a, let b = shape.b {
            let pa = SIMD3<Float>(Float(a[0]), Float(a[1]), Float(a[2]) * side)
            let pb = SIMD3<Float>(Float(b[0]), Float(b[1]), Float(b[2]) * side)
            let ra = CGFloat(shape.ra ?? 0.05), rb = CGFloat(shape.rb ?? 0.05)
            let mid = (pa + pb) / 2
            node.simdPosition = mid
            node.addChildNode(tube(from: pa - mid, to: pb - mid, ra: ra, rb: rb))
            let ea = SCNNode(geometry: SCNSphere(radius: ra))
            ea.simdPosition = pa - mid
            let eb = SCNNode(geometry: SCNSphere(radius: rb))
            eb.simdPosition = pb - mid
            node.addChildNode(ea)
            node.addChildNode(eb)
        }
    }

    static func tube(from a: SIMD3<Float>, to b: SIMD3<Float>, ra: CGFloat, rb: CGFloat) -> SCNNode {
        let d = b - a
        let len = simd_length(d)
        let cone = SCNCone(topRadius: rb, bottomRadius: ra, height: CGFloat(max(len, 0.0001)))
        cone.radialSegmentCount = 24
        let n = SCNNode(geometry: cone)
        n.simdPosition = (a + b) / 2
        if len > 0.0001 {
            n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(d))
        }
        return n
    }

    // MARK: - Bones

    static func buildBones(animal: Animal) -> SCNNode {
        let root = SCNNode()
        let body = animal.body
        let mat = SCNMaterial()
        mat.lightingModel = .lambert
        mat.diffuse.contents = Palette.bone
        mat.emission.contents = UIColor(white: 0.25, alpha: 1)
        mat.readsFromDepthBuffer = false
        func add(_ n: SCNNode) {
            n.geometry?.materials = [mat]
            n.enumerateChildNodes { c, _ in c.geometry?.materials = [mat] }
            n.renderingOrder = 20
            n.enumerateChildNodes { c, _ in c.renderingOrder = 20 }
            root.addChildNode(n)
        }
        let len = body.length

        // Spine
        let count = 34
        for i in 0..<count {
            let t = 0.02 + 0.95 * Double(i) / Double(count - 1)
            let s = body.sample(t)
            let box = SCNBox(width: CGFloat(len * 0.95 / Double(count) * 0.75), height: CGFloat(s.h * 0.16),
                             length: CGFloat(s.w * 0.22), chamferRadius: 0.005)
            let n = SCNNode(geometry: box)
            n.simdPosition = SIMD3<Float>(Float(body.x(t)), Float(s.cy + s.h * 0.72), 0)
            add(n)
        }

        // Ribs
        let rc = max(animal.bones.ribCount, 2)
        for i in 0..<rc {
            let t = animal.bones.ribT[0] + (animal.bones.ribT[1] - animal.bones.ribT[0]) * Double(i) / Double(rc - 1)
            let s = body.sample(t)
            let thick = CGFloat(max(s.h * 0.03, 0.005))
            for side: Float in [1, -1] {
                var prev: SIMD3<Float>?
                let steps = 10
                for k in 0...steps {
                    let a = 0.1 + 0.68 * Double(k) / Double(steps)
                    let phi = Double.pi * a
                    let p = SIMD3<Float>(Float(body.x(t)), Float(s.cy + s.h * 0.86 * cos(phi)), side * Float(s.w * 0.86 * sin(phi)))
                    if let prev {
                        add(tube(from: prev, to: p, ra: thick, rb: thick))
                    }
                    prev = p
                }
            }
        }

        // Pelvis
        let ps = body.sample(animal.bones.pelvisT)
        let pelvis = SCNNode(geometry: SCNSphere(radius: 1))
        pelvis.simdScale = SIMD3<Float>(Float(len * 0.07), Float(ps.h * 0.3), Float(ps.w * 0.6))
        pelvis.simdPosition = SIMD3<Float>(Float(body.x(animal.bones.pelvisT)), Float(ps.cy + ps.h * 0.3), 0)
        add(pelvis)

        // Shoulder blades
        let ss = body.sample(animal.bones.scapulaT)
        for side: Float in [1, -1] {
            let sc = SCNNode(geometry: SCNSphere(radius: 1))
            sc.simdScale = SIMD3<Float>(Float(len * 0.06), Float(ss.h * 0.42), Float(max(ss.w * 0.05, 0.008)))
            sc.simdPosition = SIMD3<Float>(Float(body.x(animal.bones.scapulaT)), Float(ss.cy + ss.h * 0.2), side * Float(ss.w * 0.78))
            sc.simdEulerAngles = SIMD3<Float>(0, 0, -0.35)
            add(sc)
        }

        // Limb bones + femur/humerus links
        for shape in animal.shapes where shape.kind == "tube" && !(shape.isInternal ?? false) {
            guard shape.slot.contains("leg") || shape.slot.contains("wing") || shape.slot == "drumstick"
                    || shape.slot == "thigh_upper" || shape.slot == "foot",
                  let a = shape.a, let b = shape.b else { continue }
            let r = CGFloat(min(shape.ra ?? 0.05, shape.rb ?? 0.05) * 0.38)
            let sides: [Float] = (shape.mirror ?? false) ? [1, -1] : [1]
            for side in sides {
                let pa = SIMD3<Float>(Float(a[0]), Float(a[1]), Float(a[2]) * side)
                let pb = SIMD3<Float>(Float(b[0]), Float(b[1]), Float(b[2]) * side)
                add(tube(from: pa, to: pb, ra: r, rb: r))
                if shape.slot == "hindleg_upper" || shape.slot == "thigh_upper" {
                    let hip = SIMD3<Float>(Float(body.x(animal.bones.pelvisT)), Float(ps.cy), side * Float(ps.w * 0.55))
                    add(tube(from: hip, to: pa, ra: r * 1.3, rb: r * 1.1))
                }
                if shape.slot == "foreleg_upper" {
                    let sh = SIMD3<Float>(Float(body.x(animal.bones.scapulaT)) + Float(len * 0.03),
                                          Float(ss.cy - ss.h * 0.25), side * Float(ss.w * 0.65))
                    add(tube(from: sh, to: pa, ra: r * 1.2, rb: r))
                }
            }
        }

        // Skull inside the first head shape
        if let head = animal.shapes.first(where: { $0.slot == "head" && $0.kind == "ellipsoid" }),
           let c = head.c, let r = head.r {
            let skull = SCNNode(geometry: SCNSphere(radius: 1))
            skull.simdScale = SIMD3<Float>(Float(r[0] * 0.75), Float(r[1] * 0.7), Float(r[2] * 0.7))
            skull.simdPosition = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]))
            add(skull)
        }
        return root
    }
}
