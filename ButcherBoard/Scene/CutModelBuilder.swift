import SceneKit
import UIKit
import simd

/// Builds a realistic close-up of one retail cut on a butcher block.
/// Layer nodes are named "layer:<name>" so taps can be matched to the legend.
enum CutModelBuilder {
    static let cm: Float = 0.01

    struct Built {
        let scene: SCNScene
        let layerNodes: [String: [SCNNode]]
        let focus: SIMD3<Float>
        let radius: Float
    }

    // MARK: Mesh helper

    struct Mesh {
        var v: [SCNVector3] = []
        var n: [SCNVector3] = []
        var uv: [CGPoint] = []
        var idx: [UInt32] = []

        mutating func vert(_ p: SIMD3<Float>, _ nn: SIMD3<Float>, _ t: CGPoint) -> UInt32 {
            v.append(SCNVector3(p.x, p.y, p.z))
            n.append(SCNVector3(nn.x, nn.y, nn.z))
            uv.append(t)
            return UInt32(v.count - 1)
        }

        /// Adds a triangle facing along `facing`.
        mutating func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32, facing: SIMD3<Float>) {
            let pa = v[Int(a)], pb = v[Int(b)], pc = v[Int(c)]
            let e1 = SIMD3<Float>(pb.x - pa.x, pb.y - pa.y, pb.z - pa.z)
            let e2 = SIMD3<Float>(pc.x - pa.x, pc.y - pa.y, pc.z - pa.z)
            if simd_dot(simd_cross(e1, e2), facing) >= 0 { idx += [a, b, c] } else { idx += [a, c, b] }
        }

        var geometry: SCNGeometry? {
            guard !idx.isEmpty else { return nil }
            return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n),
                                         SCNGeometrySource(textureCoordinates: uv)],
                               elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        }
    }

    // MARK: Materials

    static func material(mat: String, grade: String?, animalId: String, face: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.isDoubleSided = false
        var img: UIImage?
        var scale: Float = 6
        var fallback = UIColor(red: 0.65, green: 0.15, blue: 0.16, alpha: 1)
        var spec: CGFloat = 0.35
        var shine: CGFloat = 0.5
        var nrm: UIImage?
        var bump: CGFloat = 0.6
        switch mat {
        case "fat" where Species.kind(animalId) == "chicken", "skin" where Species.kind(animalId) == "chicken":
            // poultry fat sits under the skin as a thin yellow layer: draw both as smooth skin
            img = TextureLibrary.image("chicken_skin")
            nrm = TextureLibrary.normal("chicken_skin")
            bump = 0.35
            scale = 7
            fallback = UIColor(red: 0.93, green: 0.78, blue: 0.62, alpha: 1)
            spec = 0.3
            shine = 0.45
        case "fat":
            img = TextureLibrary.fat(Species.kind(animalId) == "chicken" ? "pork" : animalId)
            nrm = TextureLibrary.normal(TextureLibrary.fatName(Species.kind(animalId) == "chicken" ? "pork" : animalId))
            bump = 0.45
            scale = 9
            fallback = UIColor(red: 0.95, green: 0.9, blue: 0.78, alpha: 1)
            spec = 0.25
        case "bone":
            // sawn face shows spongy bone and marrow; the sides are the bone's outside
            img = face ? TextureLibrary.boneCut(animalId) : TextureLibrary.boneOuter
            nrm = TextureLibrary.normal(face ? (Species.kind(animalId) == "chicken" ? "bone_cut_chicken" : "bone_cut") : "bone_outer")
            bump = face ? 0.8 : 0.6
            scale = 8
            fallback = UIColor(red: 0.92, green: 0.88, blue: 0.78, alpha: 1)
            spec = face ? 0.22 : 0.12
            shine = face ? 0.4 : 0.2
        case "marrow":
            img = TextureLibrary.fat("lamb")
            scale = 10
            fallback = UIColor(red: 0.82, green: 0.62, blue: 0.42, alpha: 1)
            m.multiply.contents = UIColor(red: 0.95, green: 0.72, blue: 0.5, alpha: 1)
        case "silver":
            img = TextureLibrary.image("silverskin")
            scale = 8
            fallback = UIColor(red: 0.85, green: 0.72, blue: 0.74, alpha: 1)
            spec = 0.55
            shine = 0.7
        case "skin":
            img = Species.kind(animalId) == "chicken" ? TextureLibrary.image("chicken_skin") : TextureLibrary.image("pork_rind")
            scale = 8
            fallback = UIColor(red: 0.93, green: 0.8, blue: 0.7, alpha: 1)
            spec = 0.2
        default:
            img = TextureLibrary.closeup(animalId, grade)
            if !face { m.multiply.contents = UIColor(white: 0.86, alpha: 1) }
        }
        if let img {
            m.diffuse.contents = img
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.diffuse.mipFilter = .linear
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(scale, scale, 1)
            if let nrm {
                m.normal.contents = nrm
                m.normal.wrapS = .repeat
                m.normal.wrapT = .repeat
                m.normal.mipFilter = .linear
                m.normal.contentsTransform = SCNMatrix4MakeScale(scale, scale, 1)
                m.normal.intensity = bump
            }
        } else {
            m.diffuse.contents = fallback
        }
        m.specular.contents = UIColor(white: spec, alpha: 1)
        m.shininess = shine
        return m
    }

    // MARK: Build

    static func build(model: CutModel, modelId: String, form: CutForm, fallbackAnimal: String) -> Built {
        let animalId = CutModel.animal(forModel: modelId, fallback: fallbackAnimal)
        let scene = SCNScene()
        let content = SCNNode()
        var layerNodes: [String: [SCNNode]] = [:]

        func add(_ node: SCNNode, layer: String) {
            node.name = "layer:\(layer)"
            content.addChildNode(node)
            layerNodes[layer, default: []].append(node)
        }

        switch model.kind {
        case "section":
            let T = Float(model.steakT ?? 2.5)
            if form == .roast {
                let L = Float(model.roastL ?? 20)
                let taper = Float(model.taper ?? 1)
                for l in model.layers ?? [] {
                    for node in roastLayer(l, model: model, length: L, taper: taper, animalId: animalId) { add(node, layer: l.name) }
                }
                // a carved steak lying in front of the roast
                let h = Float(model.size?[1] ?? 10)
                for l in model.layers ?? [] {
                    for node in steakLayer(l, model: model, thickness: min(T, 3), animalId: animalId) {
                        node.simdPosition = SIMD3<Float>(Float(model.size?[0] ?? 10) * 0.18 * cm, 0, (h * 0.5 + 4) * cm)
                        node.simdEulerAngles = SIMD3<Float>(0, -0.25, 0)
                        add(node, layer: l.name)
                    }
                }
            } else {
                for l in model.layers ?? [] {
                    for node in steakLayer(l, model: model, thickness: T, animalId: animalId) { add(node, layer: l.name) }
                }
            }
        case "top":
            let T = Float(model.steakT ?? 2)
            for l in model.layers ?? [] {
                for node in topLayer(l, model: model, thickness: T, dome: Float(model.dome ?? 0.3), animalId: animalId) {
                    add(node, layer: l.name)
                }
            }
        case "lathe":
            for (name, node) in latheNodes(model, animalId: animalId) { add(node, layer: name) }
        default:
            for node in pileNodes(model, animalId: animalId) { add(node, layer: model.title) }
        }

        // centre the cut on the block
        let (lo, hi) = content.boundingBox
        let cx = (Float(lo.x) + Float(hi.x)) / 2, cz = (Float(lo.z) + Float(hi.z)) / 2
        content.simdPosition = SIMD3<Float>(-cx, 0, -cz)
        scene.rootNode.addChildNode(content)

        let w: Float = Float(hi.x - lo.x)
        let d: Float = Float(hi.z - lo.z)
        let ht: Float = Float(hi.y - lo.y)
        let diag: Float = sqrt(w * w + d * d + ht * ht)
        let radius: Float = max(0.06, diag / 2)

        // butcher block
        let bwF: Float = max(w, d) * 1.35 + 0.06
        let bdF: Float = max(d * 1.35 + 0.06, bwF * 0.7)
        let bw = CGFloat(bwF), bd = CGFloat(bdF)
        let block = SCNBox(width: bw, height: 0.05, length: bd, chamferRadius: 0.006)
        let wood = SCNMaterial()
        wood.lightingModel = .blinn
        wood.diffuse.contents = TextureLibrary.image("wood") ?? UIColor(red: 0.78, green: 0.6, blue: 0.4, alpha: 1)
        wood.diffuse.wrapS = .repeat
        wood.diffuse.wrapT = .repeat
        wood.diffuse.contentsTransform = SCNMatrix4MakeScale(bwF * 2.5, bdF * 2.5, 1)
        wood.specular.contents = UIColor(white: 0.08, alpha: 1)
        let side = SCNMaterial()
        side.lightingModel = .blinn
        side.diffuse.contents = UIColor(red: 0.55, green: 0.38, blue: 0.22, alpha: 1)
        block.materials = [side, side, side, side, wood, side]
        let blockNode = SCNNode(geometry: block)
        blockNode.position = SCNVector3(0, -0.025 - 0.0005, 0)
        blockNode.name = "block"
        scene.rootNode.addChildNode(blockNode)

        // lights
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.light?.castsShadow = true
        key.light?.shadowMode = .deferred
        key.light?.shadowRadius = 4
        key.light?.shadowSampleCount = 8
        key.light?.shadowColor = UIColor(white: 0, alpha: 0.45)
        key.light?.orthographicScale = CGFloat(radius * 3)
        key.light?.automaticallyAdjustsShadowProjection = true
        key.simdEulerAngles = SIMD3<Float>(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 300
        fill.light?.color = UIColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)
        fill.simdEulerAngles = SIMD3<Float>(-0.5, -2.3, 0)
        scene.rootNode.addChildNode(fill)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light?.type = .ambient
        amb.light?.intensity = 380
        amb.light?.color = UIColor(red: 1, green: 0.96, blue: 0.92, alpha: 1)
        scene.rootNode.addChildNode(amb)

        scene.background.contents = UIColor(red: 0.13, green: 0.11, blue: 0.1, alpha: 1)
        return Built(scene: scene, layerNodes: layerNodes, focus: SIMD3<Float>(0, ht * 0.4, 0), radius: radius)
    }

    // MARK: Section → steak (lying flat, cut face up)

    private static func centre(_ model: CutModel) -> (Float, Float) {
        (Float(model.centre?[0] ?? 0), Float(model.centre?[1] ?? 0))
    }

    static func steakLayer(_ l: CutLayer, model: CutModel, thickness T: Float, animalId: String) -> [SCNNode] {
        let (cx, cy) = centre(model)
        let h = T * cm
        func P(_ i: Int, _ y: Float) -> SIMD3<Float> {
            SIMD3<Float>((Float(l.v[i][0]) - cx) * cm, y, -(Float(l.v[i][1]) - cy) * cm)
        }
        // cut face (top)
        var face = Mesh()
        var map: [Int: UInt32] = [:]
        for i in Set(l.t) {
            let p = P(i, h)
            map[i] = face.vert(p, SIMD3(0, 1, 0), CGPoint(x: CGFloat(p.x), y: CGFloat(p.z)))
        }
        for k in stride(from: 0, to: l.t.count - 2, by: 3) {
            face.tri(map[l.t[k]]!, map[l.t[k + 1]]!, map[l.t[k + 2]]!, facing: SIMD3(0, 1, 0))
        }
        // sides
        var sides = Mesh()
        for ring in l.rings {
            var run: Float = 0
            for k in 0..<ring.count {
                let a = ring[k], b = ring[(k + 1) % ring.count]
                let ax = Float(l.v[a][0]), ay = Float(l.v[a][1]), bx = Float(l.v[b][0]), by = Float(l.v[b][1])
                let dx = bx - ax, dy = by - ay
                let len = max(1e-4, sqrt(dx * dx + dy * dy))
                // material on the left of each ring edge → outward is to the right
                let nrm = SIMD3<Float>(dy / len, 0, dx / len)
                let u0 = CGFloat(run * cm), u1 = CGFloat((run + len) * cm)
                run += len
                let a0 = sides.vert(P(a, 0), nrm, CGPoint(x: u0, y: 0))
                let a1 = sides.vert(P(a, h), nrm, CGPoint(x: u0, y: CGFloat(h)))
                let b0 = sides.vert(P(b, 0), nrm, CGPoint(x: u1, y: 0))
                let b1 = sides.vert(P(b, h), nrm, CGPoint(x: u1, y: CGFloat(h)))
                sides.tri(a0, b0, a1, facing: nrm)
                sides.tri(a1, b0, b1, facing: nrm)
            }
        }
        var out: [SCNNode] = []
        if let g = face.geometry {
            g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: true)]
            let n = SCNNode(geometry: g)
            n.castsShadow = true
            out.append(n)
        }
        if let g = sides.geometry {
            g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: false)]
            out.append(SCNNode(geometry: g))
        }
        return out
    }

    // MARK: Section → roast (standing, cut face toward the viewer)

    static func roastLayer(_ l: CutLayer, model: CutModel, length L: Float, taper: Float, animalId: String) -> [SCNNode] {
        let (cx, _) = centre(model)
        let minY = Float(model.centre?[1] ?? 0) - Float(model.size?[1] ?? 0) / 2
        let back = -L * cm
        func P(_ i: Int, front: Bool) -> SIMD3<Float> {
            let s: Float = front ? 1 : taper
            let x = (Float(l.v[i][0]) - cx) * s, y = (Float(l.v[i][1]) - minY) * s
            return SIMD3<Float>(x * cm, y * cm, front ? 0 : back)
        }
        var face = Mesh(), backFace = Mesh()
        var fm: [Int: UInt32] = [:], bm: [Int: UInt32] = [:]
        for i in Set(l.t) {
            let p = P(i, front: true), q = P(i, front: false)
            fm[i] = face.vert(p, SIMD3(0, 0, 1), CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
            bm[i] = backFace.vert(q, SIMD3(0, 0, -1), CGPoint(x: CGFloat(q.x), y: CGFloat(q.y)))
        }
        for k in stride(from: 0, to: l.t.count - 2, by: 3) {
            face.tri(fm[l.t[k]]!, fm[l.t[k + 1]]!, fm[l.t[k + 2]]!, facing: SIMD3(0, 0, 1))
            backFace.tri(bm[l.t[k]]!, bm[l.t[k + 1]]!, bm[l.t[k + 2]]!, facing: SIMD3(0, 0, -1))
        }
        var sides = Mesh()
        for ring in l.rings {
            for k in 0..<ring.count {
                let a = ring[k], b = ring[(k + 1) % ring.count]
                let dx = Float(l.v[b][0] - l.v[a][0]), dy = Float(l.v[b][1] - l.v[a][1])
                let len = max(1e-4, sqrt(dx * dx + dy * dy))
                let nrm = SIMD3<Float>(dy / len, -dx / len, 0)
                let pa = P(a, front: true), pb = P(b, front: true), qa = P(a, front: false), qb = P(b, front: false)
                // UVs: along the length and around
                let ua = CGFloat(pa.x + pa.y), ub = CGFloat(pb.x + pb.y)
                let a0 = sides.vert(pa, nrm, CGPoint(x: ua, y: 0))
                let b0 = sides.vert(pb, nrm, CGPoint(x: ub, y: 0))
                let a1 = sides.vert(qa, nrm, CGPoint(x: ua, y: CGFloat(-back)))
                let b1 = sides.vert(qb, nrm, CGPoint(x: ub, y: CGFloat(-back)))
                sides.tri(a0, b0, a1, facing: nrm)
                sides.tri(a1, b0, b1, facing: nrm)
            }
        }
        var out: [SCNNode] = []
        for (mesh, isFace) in [(face, true), (backFace, true), (sides, false)] {
            guard let g = mesh.geometry else { continue }
            g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: isFace)]
            let n = SCNNode(geometry: g)
            out.append(n)
        }
        return out
    }

    // MARK: Top view (domed)

    static func topLayer(_ l: CutLayer, model: CutModel, thickness T: Float, dome: Float, animalId: String) -> [SCNNode] {
        let (cx, cy) = centre(model)
        let d = l.d ?? Array(repeating: 1, count: l.v.count)
        func height(_ i: Int) -> Float {
            let dd = Float(i < d.count ? d[i] : 1)
            return T * cm * ((1 - dome) + dome * sqrt(max(0, dd)))
        }
        func P(_ i: Int, _ y: Float) -> SIMD3<Float> {
            SIMD3<Float>((Float(l.v[i][0]) - cx) * cm, y, -(Float(l.v[i][1]) - cy) * cm)
        }
        var top = Mesh()
        var map: [Int: UInt32] = [:]
        // per-vertex normals from the height field
        var nsum: [Int: SIMD3<Float>] = [:]
        for k in stride(from: 0, to: l.t.count - 2, by: 3) {
            let a = P(l.t[k], height(l.t[k])), b = P(l.t[k + 1], height(l.t[k + 1])), c = P(l.t[k + 2], height(l.t[k + 2]))
            var n = simd_cross(b - a, c - a)
            if n.y < 0 { n = -n }
            for i in [l.t[k], l.t[k + 1], l.t[k + 2]] { nsum[i, default: .zero] += n }
        }
        for i in Set(l.t) {
            let p = P(i, height(i))
            let n = simd_length(nsum[i] ?? .zero) > 0 ? simd_normalize(nsum[i]!) : SIMD3<Float>(0, 1, 0)
            map[i] = top.vert(p, n, CGPoint(x: CGFloat(p.x), y: CGFloat(p.z)))
        }
        for k in stride(from: 0, to: l.t.count - 2, by: 3) {
            top.tri(map[l.t[k]]!, map[l.t[k + 1]]!, map[l.t[k + 2]]!, facing: SIMD3(0, 1, 0))
        }
        var sides = Mesh()
        for ring in l.rings {
            var run: Float = 0
            for k in 0..<ring.count {
                let a = ring[k], b = ring[(k + 1) % ring.count]
                let dx = Float(l.v[b][0] - l.v[a][0]), dy = Float(l.v[b][1] - l.v[a][1])
                let len = max(1e-4, sqrt(dx * dx + dy * dy))
                let nrm = SIMD3<Float>(dy / len, 0, dx / len)
                let u0 = CGFloat(run * cm), u1 = CGFloat((run + len) * cm)
                run += len
                let ha = height(a), hb = height(b)
                let a0 = sides.vert(P(a, 0), nrm, CGPoint(x: u0, y: 0))
                let a1 = sides.vert(P(a, ha), nrm, CGPoint(x: u0, y: CGFloat(ha)))
                let b0 = sides.vert(P(b, 0), nrm, CGPoint(x: u1, y: 0))
                let b1 = sides.vert(P(b, hb), nrm, CGPoint(x: u1, y: CGFloat(hb)))
                sides.tri(a0, b0, a1, facing: nrm)
                sides.tri(a1, b0, b1, facing: nrm)
            }
        }
        var out: [SCNNode] = []
        if let g = top.geometry {
            g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: false)]
            out.append(SCNNode(geometry: g))
        }
        if let g = sides.geometry {
            g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: false)]
            out.append(SCNNode(geometry: g))
        }
        return out
    }

    // MARK: Lathe (revolved, with a wedge cut away to show the inside)

    static func latheNodes(_ model: CutModel, animalId: String) -> [(String, SCNNode)] {
        let prof = (model.profile ?? []).map { (z: Float($0[0]), r: Float($0[1])) }
        guard prof.count >= 2 else { return [] }
        // resample the profile smoothly
        var zs: [Float] = [], rs: [Float] = []
        let steps = 48
        let z0 = prof.first!.z, z1 = prof.last!.z
        for s in 0...steps {
            let z = z0 + (z1 - z0) * Float(s) / Float(steps)
            var j = 0
            while j < prof.count - 2 && prof[j + 1].z < z { j += 1 }
            let a = prof[j], b = prof[j + 1]
            let u = b.z > a.z ? max(0, min(1, (z - a.z) / (b.z - a.z))) : 0
            let su = u * u * (3 - 2 * u)
            zs.append(z)
            rs.append(a.r + (b.r - a.r) * su)
        }
        let maxR = rs.max() ?? 1
        let cut = Float(model.cutaway ?? 0.25) * 2 * .pi
        // the removed wedge faces up and toward the viewer
        let start = Float.pi * 0.25 + cut / 2, end = Float.pi * 0.25 - cut / 2 + 2 * .pi
        let zMid = (z0 + z1) / 2
        func P(_ z: Float, _ r: Float, _ th: Float) -> SIMD3<Float> {
            SIMD3<Float>((z - zMid) * cm, (maxR + r * cos(th)) * cm, r * sin(th) * cm)
        }
        var out: [(String, SCNNode)] = []
        let layers = model.lathe ?? []
        for (li, l) in layers.enumerated() {
            let f0 = Float(l.r[0]), f1 = Float(l.r[1])
            var mesh = Mesh()
            // outer surface only for the outermost layer
            if li == 0 || f1 >= 0.999 {
                let na = 40
                var grid: [[UInt32]] = []
                for (k, z) in zs.enumerated() {
                    var row: [UInt32] = []
                    for a in 0...na {
                        let th = start + (end - start) * Float(a) / Float(na)
                        let r = rs[k] * f1
                        let p = P(z, r, th)
                        let nrm = SIMD3<Float>(0, cos(th), sin(th))
                        row.append(mesh.vert(p, nrm, CGPoint(x: CGFloat(p.x), y: CGFloat(th * maxR * cm))))
                    }
                    grid.append(row)
                }
                for k in 0..<(grid.count - 1) {
                    for a in 0..<na {
                        let th = start + (end - start) * (Float(a) + 0.5) / Float(na)
                        let f = SIMD3<Float>(0, cos(th), sin(th))
                        mesh.tri(grid[k][a], grid[k + 1][a], grid[k][a + 1], facing: f)
                        mesh.tri(grid[k][a + 1], grid[k + 1][a], grid[k + 1][a + 1], facing: f)
                    }
                }
            }
            // the two faces of the cut-away wedge
            var faces = Mesh()
            for (th, sign) in [(start, Float(-1)), (end, Float(1))] {
                let nrm = SIMD3<Float>(0, -sin(th), cos(th)) * sign
                var prevIn: UInt32?, prevOut: UInt32?
                for (k, z) in zs.enumerated() {
                    let pi = P(z, rs[k] * f0, th), po = P(z, rs[k] * f1, th)
                    let vi = faces.vert(pi, nrm, CGPoint(x: CGFloat(pi.x), y: CGFloat(rs[k] * f0 * cm)))
                    let vo = faces.vert(po, nrm, CGPoint(x: CGFloat(po.x), y: CGFloat(rs[k] * f1 * cm)))
                    if let a = prevIn, let b = prevOut {
                        faces.tri(a, b, vi, facing: nrm)
                        faces.tri(vi, b, vo, facing: nrm)
                    }
                    prevIn = vi
                    prevOut = vo
                }
            }
            if let g = mesh.geometry {
                g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: false)]
                out.append((l.name, SCNNode(geometry: g)))
            }
            if let g = faces.geometry {
                g.materials = [material(mat: l.mat, grade: l.grade, animalId: animalId, face: true)]
                out.append((l.name, SCNNode(geometry: g)))
            }
        }
        // exposed bone end
        if let tip = model.boneTip, let bone = layers.first(where: { $0.mat == "bone" }) {
            let r0: Float = rs[0] * 0.9
            let r1: Float = maxR * Float(bone.r[1]) * 0.45
            let r: Float = max(0.35, max(r0, r1))
            let cyl = SCNCylinder(radius: CGFloat(r * cm), height: CGFloat(Float(tip) * cm))
            cyl.materials = [material(mat: "bone", grade: nil, animalId: animalId, face: false)]
            let n = SCNNode(geometry: cyl)
            n.simdEulerAngles = SIMD3<Float>(0, 0, .pi / 2)
            n.simdPosition = SIMD3<Float>((z0 - zMid - Float(tip) / 2) * cm, maxR * cm, 0)
            out.append((bone.name, n))
            let knob = SCNSphere(radius: CGFloat(r * 1.5 * cm))
            knob.materials = cyl.materials
            let kn = SCNNode(geometry: knob)
            kn.simdPosition = SIMD3<Float>((z0 - zMid - Float(tip)) * cm, maxR * cm, 0)
            kn.simdScale = SIMD3<Float>(0.8, 1, 1)
            out.append((bone.name, kn))
        }
        return out
    }

    // MARK: Piles

    struct Rng {
        var s: UInt64
        mutating func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float((s >> 33) & 0xFFFFFF) / Float(0xFFFFFF)
        }
        mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
    }

    static func pileNodes(_ model: CutModel, animalId: String) -> [SCNNode] {
        var rng = Rng(s: 0x5EED1234)
        let count = model.count ?? 20
        let size = Float(model.pieceSize ?? 2) * cm
        let kind = model.pile ?? "cubes"
        let meat = material(mat: model.mat ?? "meat", grade: model.grade, animalId: animalId, face: true)
        let fat = material(mat: "fat", grade: nil, animalId: animalId, face: true)
        var out: [SCNNode] = []
        let spread: Float = kind == "ground" ? 0.07 : kind == "bones" ? 0.1 : 0.09
        for i in 0..<count {
            let geo: SCNGeometry
            switch kind {
            case "ground":
                let g = SCNCapsule(capRadius: CGFloat(size * 0.28), height: CGFloat(size * rng.range(1.2, 2.6)))
                g.radialSegmentCount = 8
                g.heightSegmentCount = 1
                geo = g
            case "strips":
                geo = SCNBox(width: CGFloat(size * 6), height: CGFloat(size * 0.8), length: CGFloat(size),
                             chamferRadius: CGFloat(size * 0.2))
            case "bones":
                geo = SCNCapsule(capRadius: CGFloat(size * 0.22), height: CGFloat(size * rng.range(1.2, 2.2)))
            default:
                geo = SCNBox(width: CGFloat(size * rng.range(0.85, 1.2)), height: CGFloat(size * rng.range(0.8, 1.1)),
                             length: CGFloat(size * rng.range(0.85, 1.2)), chamferRadius: CGFloat(size * 0.18))
            }
            let isFat = kind == "ground" ? (i % 5 == 0) : (kind == "cubes" && i % 7 == 0)
            geo.materials = [isFat ? fat : meat]
            let n = SCNNode(geometry: geo)
            // mound: denser and higher in the middle
            let a = rng.range(0, 2 * .pi)
            let rr = spread * sqrt(rng.next())
            let lift: Float = kind == "ground" ? 0.9 : 0.6
            let jitter: Float = rng.next()
            let hgt: Float = (spread - rr) * lift * jitter + size * 0.4
            n.simdPosition = SIMD3<Float>(rr * cos(a), hgt, rr * sin(a))
            n.simdEulerAngles = SIMD3<Float>(rng.range(0, 3), rng.range(0, 3), rng.range(0, 3))
            n.castsShadow = true
            out.append(n)
        }
        return out
    }
}
