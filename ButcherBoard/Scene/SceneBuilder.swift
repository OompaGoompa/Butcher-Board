import SceneKit
import UIKit
import simd

/// A selectable (or decorative) piece of the animal model.
class PartNode: SCNNode {
    var partId: String?
    var slot: String = ""
    var explodeDir = SIMD3<Float>(0, 0, 0)
    var basePos = SIMD3<Float>(0, 0, 0)
    var isInternalPart = false
    var baseColor: UIColor = .gray
    var role: NodeRole = .region
    var kind = "meat"
    /// The first material element is the animal's outside surface (fat cap / rind / hide).
    var outerIsSurface = true
    var texLevel: String?

    /// All nodes (self + descendants) that carry geometry.
    var geometryNodes: [SCNNode] {
        var out: [SCNNode] = []
        if geometry != nil { out.append(self) }
        enumerateChildNodes { n, _ in if n.geometry != nil { out.append(n) } }
        return out
    }
}

/// A retail cut (or bone / fat / trim) inside a primal, shown when the primal is broken down.
final class PieceNode: PartNode {
    var pieceName = ""
    /// Outward direction from the loft's centre line, and how far out the piece sits (0 = centre, 1 = surface).
    var layerDir = SIMD3<Float>(0, 1, 0)
    var layerDepth: Float = 0.5
    /// Slab children for sliced cuts (steaks/chops), with the direction they spread apart.
    var slabs: [(node: SCNNode, dir: SIMD3<Float>, index: Float)] = []
    /// The simple block shape used in the colour chart look.
    var wedgeNode: SCNNode?
    /// The piece as it really comes off the carcass (muscles, fat, bones), used in the realistic looks.
    var realNode: SCNNode?
    /// Another node already shows this piece's real shape (a piece listed twice in the data).
    var realElsewhere = false
    /// Real steaks and chops: each turns about its own centre so its cut face shows, and they shingle out
    /// along the primal like steaks laid out on a platter.
    var tips: [RealCutBuilder.Slab] = []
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
    let surfaces: [String: CutSurface]
    /// Bounds of each primal, computed while everything is visible (hidden nodes report empty bounds).
    let partBounds: [String: (SIMD3<Float>, SIMD3<Float>)]
}

enum Palette {
    static let colors: [UIColor] = [
        "#D94F4F", "#F2994A", "#F2C94C", "#6FCF97", "#2D9CDB", "#9B51E0",
        "#EB5757", "#27AE60", "#56CCF2", "#BB6BD9", "#E07A5F", "#81B29A",
        "#F4A261", "#3D5A80", "#E9C46A", "#2A9D8F", "#C06C84", "#6C5B7B"
    ].map { UIColor(hex: $0) }

    /// Colours for retail cuts inside a primal.
    static let pieces: [UIColor] = [
        "#E4572E", "#F3A712", "#4CB944", "#3F88C5", "#A23B72", "#F18F01",
        "#2EC4B6", "#9C6ADE", "#E71D36", "#7FB069", "#FF9F1C", "#5C80BC"
    ].map { UIColor(hex: $0) }

    static let core = UIColor(hex: "#6B1E1E")
    static let fat = UIColor(hex: "#F5E9CC")
    static let bone = UIColor(hex: "#EEE6D3")
    static let trim = UIColor(hex: "#C9A39A")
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

    static func pieceColor(kind: String, index: Int) -> UIColor {
        switch kind {
        case "bone": return bone
        case "fat": return fat
        case "trim": return trim
        default: return pieces[index % pieces.count]
        }
    }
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

// MARK: - Mesh building

struct MeshAccumulator {
    var verts: [SCNVector3] = []
    var norms: [SCNVector3] = []
    var uvs: [CGPoint] = []
    var outer: [UInt32] = []
    var cut: [UInt32] = []
    /// Band of cut face just under the outer surface (fat cap / skin), drawn with its own material.
    var cap: [UInt32] = []
    var sum = SIMD3<Float>(0, 0, 0)
    var count: Float = 0

    mutating func add(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> UInt32 {
        verts.append(SCNVector3(p.x, p.y, p.z))
        norms.append(SCNVector3(n.x, n.y, n.z))
        // box (tri-planar) projection in metres, picked by the dominant normal axis
        let ax = abs(n.x), ay = abs(n.y), az = abs(n.z)
        let uv: CGPoint
        if ax >= ay && ax >= az {
            uv = CGPoint(x: CGFloat(p.z), y: CGFloat(p.y))
        } else if ay >= az {
            uv = CGPoint(x: CGFloat(p.x), y: CGFloat(p.z))
        } else {
            uv = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        uvs.append(uv)
        return UInt32(verts.count - 1)
    }

    var centroid: SIMD3<Float> { count > 0 ? sum / count : .zero }

    func geometry() -> SCNGeometry? {
        guard !verts.isEmpty else { return nil }
        guard !outer.isEmpty || !cut.isEmpty || !cap.isEmpty else { return nil }
        // element order is fixed (outer, cut, cap) so materials can be chosen by index
        let none: [UInt32] = [0, 0, 0]
        var elements: [SCNGeometryElement] = [
            SCNGeometryElement(indices: outer.isEmpty ? none : outer, primitiveType: .triangles),
            SCNGeometryElement(indices: cut.isEmpty ? none : cut, primitiveType: .triangles)
        ]
        if !cap.isEmpty { elements.append(SCNGeometryElement(indices: cap, primitiveType: .triangles)) }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                     SCNGeometrySource(textureCoordinates: uvs)],
                           elements: elements)
    }
}

enum Solid {
    /// Adds a solid (outer skin + cut faces) for convex polygons in (t, a) between radii r0 and r1.
    static func build(surface: CutSurface, polys: [[P2]], r0 rawR0: Double, r1 rawR1: Double, side: Float,
                      inset: Double, radialGap: Double, capT: Double = 0, into acc: inout MeshAccumulator) {
        let r0 = rawR0 > 0.001 ? rawR0 + radialGap : 0
        let r1 = rawR1 < 0.999 ? rawR1 - radialGap : 1
        guard r1 > r0 else { return }
        // fat cap / skin band on the cut faces, when the piece reaches the outside
        let rc = (capT > 0 && rawR1 >= 0.999 && r1 - capT > r0 + 0.02) ? r1 - capT : r1
        let (nt, na) = surface.resolution
        let dt = 1.0 / Double(nt), da = 1.0 / Double(na)

        for raw in polys {
            let poly = inset > 0 ? Poly2.inset(raw, by: inset, wrapsA: surface.wrapsA) : Poly2.ccw(raw)
            guard poly.count >= 3 else { continue }
            let ts = poly.map { $0.x }, as_ = poly.map { $0.y }
            let tmin = ts.min() ?? 0, tmax = ts.max() ?? 1
            let amin = as_.min() ?? 0, amax = as_.max() ?? 1
            let i0 = max(0, Int(floor(tmin / dt))), i1 = min(nt, Int(ceil(tmax / dt)))
            let j0 = max(0, Int(floor(amin / da))), j1 = min(na, Int(ceil(amax / da)))

            // Skin surfaces (outer, and inner when the piece doesn't reach the centre line)
            if i1 > i0 && j1 > j0 {
                for i in i0..<i1 {
                    for j in j0..<j1 {
                        let frag = Poly2.clip(poly, t0: Double(i) * dt, t1: Double(i + 1) * dt,
                                              a0: Double(j) * da, a1: Double(j + 1) * da)
                        guard frag.count >= 3 else { continue }
                        var idx: [UInt32] = []
                        for q in frag {
                            let p = surface.point(q.x, q.y, r1, side: side)
                            idx.append(acc.add(p, surface.normal(q.x, q.y, r1, side: side)))
                            acc.sum += p
                            acc.count += 1
                        }
                        for k in 1..<(idx.count - 1) { acc.outer += [idx[0], idx[k], idx[k + 1]] }
                        if r0 > 0 {
                            var inner: [UInt32] = []
                            for q in frag {
                                let p = surface.point(q.x, q.y, r0, side: side)
                                inner.append(acc.add(p, surface.normal(q.x, q.y, r0, side: side, inward: true)))
                            }
                            for k in 1..<(inner.count - 1) { acc.cut += [inner[0], inner[k + 1], inner[k]] }
                        }
                    }
                }
            }

            // Walls along each edge, from r0 to r1
            let c = Poly2.centroid(poly)
            let ref = surface.point(c.x, c.y, (r0 + r1) / 2, side: side)
            for e in 0..<poly.count {
                let a = poly[e], b = poly[(e + 1) % poly.count]
                let spanT: Double = abs(b.x - a.x) * Double(nt)
                let spanA: Double = abs(b.y - a.y) * Double(na)
                let steps = max(1, Int(ceil(spanT + spanA)))
                var prevO: SIMD3<Float>?
                var prevI: SIMD3<Float>?
                var prevC: SIMD3<Float>?
                for k in 0...steps {
                    let u = a + (b - a) * (Double(k) / Double(steps))
                    let o = surface.point(u.x, u.y, r1, side: side)
                    let iP = surface.point(u.x, u.y, r0, side: side)
                    let cP = rc < r1 ? surface.point(u.x, u.y, rc, side: side) : o
                    if let po = prevO, let pi = prevI, let pc = prevC {
                        var n = simd_cross(o - po, po - pi)
                        if simd_length(n) < 1e-10 { n = simd_cross(o - po, o - iP) }
                        n = simd_length(n) > 1e-10 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
                        let sumP: SIMD3<Float> = po + o
                        let sumQ: SIMD3<Float> = pi + iP
                        let mid: SIMD3<Float> = (sumP + sumQ) * 0.25
                        if simd_dot(n, mid - ref) < 0 { n = -n }
                        if rc < r1 {
                            let c0 = acc.add(pc, n), c1 = acc.add(cP, n), v2 = acc.add(pi, n), v3 = acc.add(iP, n)
                            acc.cut += [c0, c1, v2, v2, c1, v3]
                            let v0 = acc.add(po, n), v1 = acc.add(o, n), d0 = acc.add(pc, n), d1 = acc.add(cP, n)
                            acc.cap += [v0, v1, d0, d0, v1, d1]
                        } else {
                            let v0 = acc.add(po, n), v1 = acc.add(o, n), v2 = acc.add(pi, n), v3 = acc.add(iP, n)
                            acc.cut += [v0, v1, v2, v2, v1, v3]
                        }
                    }
                    prevO = o
                    prevI = iP
                    prevC = cP
                }
            }
        }
    }
}

// MARK: - Scene

enum SceneBuilder {

    static func surfaces(for animal: Animal) -> [String: CutSurface] {
        var s: [String: CutSurface] = ["torso": TorsoSurface(body: animal.body)]
        for (k, v) in animal.lofts { s[k] = LimbSurface(spec: v) }
        return s
    }

    static func build(animal: Animal, map: CutMap) -> BuiltScene {
        let scene = SCNScene()
        let body = animal.body
        let surf = surfaces(for: animal)
        var parts: [PartNode] = []
        var colors: [String: UIColor] = [:]
        for (i, p) in map.parts.enumerated() { colors[p.id] = Palette.color(forPartIndex: i) }

        let mid = body.sample(0.5)
        let center = SIMD3<Float>(Float(body.midX), Float(mid.cy) * 0.85, 0)
        let size = Float(body.length)

        // --- Primal cuts (regions)
        for region in map.regions {
            guard let s = surf[region.loft] else { continue }
            let internalLoft = (animal.lofts[region.loft]?.isInternal) ?? false
            let flat = region.polys.flatMap { $0 }
            let tMid = flat.map { $0[0] }.reduce(0, +) / Double(max(1, flat.count))
            for side: Float in [1, -1] {
                var acc = MeshAccumulator()
                Solid.build(surface: s, polys: region.polys.map(Poly2.from), r0: region.r0, r1: region.r1, side: side,
                            inset: region.loft == "torso" ? 0.0035 : 0.004, radialGap: 0.012,
                            capT: internalLoft ? 0 : capThickness(animal.id), into: &acc)
                guard let geo = acc.geometry() else { continue }
                let node = PartNode()
                node.geometry = geo
                node.partId = region.part
                node.slot = region.loft
                node.isInternalPart = internalLoft
                node.role = .region
                node.outerIsSurface = region.r1 >= 0.999 && !internalLoft
                node.texLevel = map.part(region.part)?.pieces?.first(where: { $0.loft == region.loft })?.tex ?? "med"
                node.baseColor = colors[region.part] ?? Palette.unmapped
                let c = acc.centroid
                var dir = c - center
                if region.loft == "torso" {
                    let ss = body.sample(tMid)
                    dir = c - SIMD3<Float>(c.x, Float(ss.cy), 0)
                    dir.x += (c.x - center.x) * 0.6
                }
                if internalLoft { dir.y -= 0.4 }
                node.explodeDir = simd_length(dir) > 0.0001 ? simd_normalize(dir) : SIMD3<Float>(0, 1, 0)
                parts.append(node)
            }
        }

        // --- Shapes (head, lower legs, tail, wings, decorations)
        for shape in animal.shapes {
            let sides: [Float] = (shape.mirror ?? false) ? [1, -1] : [1]
            for side in sides {
                let node = PartNode()
                node.slot = shape.slot
                node.role = .shape
                node.isInternalPart = shape.isInternal ?? false
                let pid = map.slots[shape.slot]
                node.partId = pid
                node.baseColor = pid.flatMap { colors[$0] } ?? Palette.decor(shape.slot)
                buildShape(shape, side: side, into: node)
                let c = shape.center
                let cv = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]) * side)
                let dir = cv - center
                node.explodeDir = simd_length(dir) > 0.0001 ? simd_normalize(dir) : SIMD3<Float>(0, -1, 0)
                parts.append(node)
            }
        }

        // --- Materials
        for p in parts {
            applyMaterials(to: p, base: p.baseColor)
            p.basePos = p.simdPosition
            scene.rootNode.addChildNode(p)
        }

        // Bounding box of the visible model (for camera framing)
        let (bmin, bmax) = bounds(of: parts.filter { !$0.isInternalPart }, fallback: center)
        var partBounds: [String: (SIMD3<Float>, SIMD3<Float>)] = [:]
        for pid in Set(parts.compactMap { $0.partId }) {
            partBounds[pid] = bounds(of: parts.filter { $0.partId == pid }, fallback: center)
        }

        // --- Inner core (dark meat showing through seams)
        let core = SCNNode()
        if let ts = surf["torso"] {
            for side: Float in [1, -1] {
                var acc = MeshAccumulator()
                Solid.build(surface: ts, polys: [[P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)]], r0: 0, r1: 0.993, side: side,
                            inset: 0, radialGap: 0, into: &acc)
                if let g = acc.geometry() {
                    let m = SCNMaterial()
                    m.lightingModel = .lambert
                    m.diffuse.contents = Palette.core
                    m.isDoubleSided = true
                    g.materials = [m, m]
                    core.addChildNode(SCNNode(geometry: g))
                }
            }
        }
        scene.rootNode.addChildNode(core)

        // --- Fat cap layer
        let fat = SCNNode()
        for side: Float in [1, -1] {
            let g = shell(body: body, t0: 0.03, t1: 0.995, a0: 0, a1: 0.82, side: side, scale: 1.03)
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
        ambient.light?.intensity = 430
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 760
        key.simdEulerAngles = SIMD3<Float>(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 400
        fill.simdEulerAngles = SIMD3<Float>(-0.3, -2.4, 0)
        scene.rootNode.addChildNode(fill)

        return BuiltScene(scene: scene, parts: parts, bones: bones, fat: fat, core: core,
                          center: center, size: size, colors: colors, bboxMin: bmin, bboxMax: bmax, surfaces: surf,
                          partBounds: partBounds)
    }

    // MARK: Retail pieces

    /// Colour index for each distinct meat/trim piece name in a primal.
    static func pieceColorIndex(_ part: Part) -> [String: Int] {
        var out: [String: Int] = [:]
        var k = 0
        for n in part.pieceNames {
            if let p = part.pieces?.first(where: { $0.name == n }), p.kindValue == "meat" {
                out[n] = k
                k += 1
            }
        }
        return out
    }

    static func pieceColor(_ part: Part, name: String) -> UIColor {
        let kind = part.pieces?.first(where: { $0.name == name })?.kindValue ?? "meat"
        return Palette.pieceColor(kind: kind, index: pieceColorIndex(part)[name] ?? 0)
    }

    /// Builds the retail-cut pieces of one primal (both sides). Returned nodes are not yet added to the scene.
    /// Thickness (in loft radius units) of the fat cap / skin band shown on cut faces.
    static func capThickness(_ animalId: String) -> Double {
        switch Species.kind(animalId) {
        case "beef": return 0.028
        case "pork": return 0.05
        case "lamb": return 0.035
        case "chicken": return 0.02
        default: return 0.012
        }
    }

    static func buildPieces(part: Part, surfaces: [String: CutSurface], primalCenter: SIMD3<Float>, capT: Double = 0,
                            sections: (String) -> PrimalSection? = { _ in nil }, animalId: String = "") -> [PieceNode] {
        let colorIndex = pieceColorIndex(part)
        var out: [PieceNode] = []
        var realDone = Set<String>()
        for piece in part.pieces ?? [] {
            guard let s = surfaces[piece.loft] else { continue }
            for side: Float in [1, -1] {
                let node = PieceNode()
                let wedge = SCNNode()
                wedge.name = "wedge"
                node.addChildNode(wedge)
                node.wedgeNode = wedge
                node.partId = part.id
                node.pieceName = piece.name
                node.kind = piece.kindValue
                node.slot = "piece"
                node.role = .piece
                node.texLevel = piece.tex
                node.outerIsSurface = piece.r[1] >= 0.999 && !((s as? LimbSurface)?.isInternal ?? false)
                let pieceCap = (node.outerIsSurface && piece.kindValue == "meat") ? capT : 0
                node.baseColor = Palette.pieceColor(kind: piece.kindValue, index: colorIndex[piece.name] ?? 0)
                let raw = piece.polys.map(Poly2.from)
                let inset = 0.0028
                var all = SIMD3<Float>(0, 0, 0)
                var n: Float = 0

                if let st = piece.sliceT, st > 0 {
                    let flat = raw.flatMap { $0 }
                    let tmin = flat.map { $0.x }.min() ?? 0
                    let tmax = flat.map { $0.x }.max() ?? 1
                    let count = max(1, Int(((tmax - tmin) / st).rounded()))
                    let pre = raw.map { Poly2.inset($0, by: inset, wrapsA: s.wrapsA) }
                    let g = 0.0016
                    var slabCenters: [SIMD3<Float>] = []
                    var slabNodes: [SCNNode] = []
                    for i in 0..<count {
                        let ts = tmin + (tmax - tmin) * Double(i) / Double(count)
                        let te = tmin + (tmax - tmin) * Double(i + 1) / Double(count)
                        let clipped = pre.map {
                            Poly2.clip($0, t0: i == 0 ? -1 : ts + g, t1: i == count - 1 ? 2 : te - g, a0: -1, a1: 2)
                        }.filter { $0.count >= 3 }
                        var acc = MeshAccumulator()
                        Solid.build(surface: s, polys: clipped, r0: piece.r[0], r1: piece.r[1], side: side,
                                    inset: 0, radialGap: 0.012, capT: pieceCap, into: &acc)
                        guard let geo = acc.geometry() else { continue }
                        let child = SCNNode(geometry: geo)
                        wedge.addChildNode(child)
                        slabNodes.append(child)
                        slabCenters.append(acc.centroid)
                        all += acc.centroid
                        n += 1
                    }
                    if let first = slabCenters.first, let last = slabCenters.last, slabCenters.count > 1 {
                        let along = simd_length(last - first) > 1e-5 ? simd_normalize(last - first) : SIMD3<Float>(1, 0, 0)
                        let midIndex = Float(slabNodes.count - 1) / 2
                        for (i, sn) in slabNodes.enumerated() {
                            node.slabs.append((node: sn, dir: along, index: Float(i) - midIndex))
                        }
                    }
                } else {
                    var acc = MeshAccumulator()
                    Solid.build(surface: s, polys: raw, r0: piece.r[0], r1: piece.r[1], side: side,
                                inset: inset, radialGap: 0.012, capT: pieceCap, into: &acc)
                    guard let geo = acc.geometry() else { continue }
                    wedge.geometry = geo
                    all = acc.centroid
                    n = 1
                }
                guard n > 0 else { continue }
                let flatAll = raw.flatMap { $0 }
                if !flatAll.isEmpty {
                    let mt = flatAll.map { $0.x }.reduce(0, +) / Double(flatAll.count)
                    let ma = flatAll.map { $0.y }.reduce(0, +) / Double(flatAll.count)
                    let axis = s.point(mt, ma, 0, side: side)
                    let outer = s.point(mt, ma, 1, side: side)
                    if simd_length(outer - axis) > 1e-5 { node.layerDir = simd_normalize(outer - axis) }
                }
                node.layerDepth = Float((piece.r[0] + piece.r[1]) / 2)
                let c = all / n
                var dir = c - primalCenter
                if simd_length(dir) < 1e-4 { dir = SIMD3<Float>(0, 0, side) }
                node.explodeDir = simd_normalize(dir)
                applyMaterials(to: node, base: node.baseColor)
                // the real cut, built once per piece and side from the primal's anatomical section
                if let section = sections(piece.loft), section.layers.contains(where: { $0.piece == piece.name }) {
                    let key = "\(piece.name)|\(side)|\(piece.loft)"
                    if realDone.contains(key) {
                        node.realElsewhere = true
                    } else if let real = RealCutBuilder.build(section: section, piece: piece.name, sliceT: piece.sliceT,
                                                              surface: s, side: side, animalId: animalId) {
                        realDone.insert(key)
                        node.addChildNode(real.node)
                        node.realNode = real.node
                        node.tips = real.slabs
                    }
                }
                out.append(node)
            }
        }
        return out
    }

    static func applyMaterials(to p: PartNode, base: UIColor) {
        for g in p.geometryNodes {
            let count = max(g.geometry?.elements.count ?? 1, 1)
            var mats: [SCNMaterial] = []
            for i in 0..<count {
                let m = SCNMaterial()
                m.lightingModel = .blinn
                m.diffuse.contents = i == 0 ? base : cutFaceColor(base)
                m.specular.contents = UIColor(white: i == 0 ? 0.25 : 0.1, alpha: 1)
                m.shininess = 0.25
                m.isDoubleSided = true
                mats.append(m)
            }
            g.geometry?.materials = mats
        }
    }

    static func bounds(of nodes: [PartNode], fallback: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        var bmin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var bmax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in nodes {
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
        if bmin.x > bmax.x { return (fallback - 1, fallback + 1) }
        return (bmin, bmax)
    }

    static func cutFaceColor(_ c: UIColor) -> UIColor {
        c.mixed(with: UIColor(hex: "#8E2A2A"), amount: 0.55).scaled(0.9)
    }

    // MARK: - Simple shell (fat layer)

    static func shell(body: BodySpec, t0: Double, t1: Double, a0: Double, a1: Double,
                      side: Float, scale: Double) -> SCNGeometry {
        let ts = TorsoSurface(body: body)
        let nt = max(3, Int(ceil((t1 - t0) * 80)))
        let na = max(3, Int(ceil((a1 - a0) * 32)))
        var verts: [SCNVector3] = []
        var norms: [SCNVector3] = []
        var idx: [UInt32] = []
        for i in 0...nt {
            let t = t0 + (t1 - t0) * Double(i) / Double(nt)
            for j in 0...na {
                let a = a0 + (a1 - a0) * Double(j) / Double(na)
                let p = ts.point(t, a, scale, side: side)
                let n = ts.normal(t, a, scale, side: side)
                verts.append(SCNVector3(p.x, p.y, p.z))
                norms.append(SCNVector3(n.x, n.y, n.z))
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
        } else if shape.kind == "loft", let knots = shape.knots, knots.count >= 2 {
            let c = shape.center
            let mid = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]) * side)
            node.simdPosition = mid
            if let g = loftGeometry(knots: knots, side: side, offset: mid) {
                node.addChildNode(SCNNode(geometry: g))
            }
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

    /// A closed, smooth tube through elliptical sections (heads, necks, lower legs, horns, tails).
    static func loftGeometry(knots: [[Double]], side: Float, offset: SIMD3<Float>) -> SCNGeometry? {
        let surf = LimbSurface(spec: LoftSpec(knots: knots, internal: nil))
        let nT = max(24, knots.count * 10), nA = 28
        var acc = MeshAccumulator()
        var grid: [[SIMD3<Float>]] = []
        var centres: [SIMD3<Float>] = []
        for i in 0...nT {
            let t = Double(i) / Double(nT)
            centres.append(surf.point(t, 0, 0, side: side))
            grid.append((0...nA).map { j in surf.point(t, Double(j) / Double(nA), 1, side: side) })
        }
        func normal(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let p = grid[i][j]
            let dt = grid[min(i + 1, nT)][j] - grid[max(i - 1, 0)][j]
            let jn = j == nA ? 1 : j + 1, jp = j == 0 ? nA - 1 : j - 1
            let da = grid[i][jn] - grid[i][jp]
            let radial = p - centres[i]
            var n = simd_cross(dt, da)
            if simd_length(n) < 1e-9 {
                n = simd_length(radial) > 1e-9 ? radial : (i == 0 ? centres[0] - centres[1] : centres[nT] - centres[nT - 1])
            }
            n = simd_normalize(n)
            if simd_dot(n, radial) < 0 { n = -n }
            return n
        }
        var idx: [[UInt32]] = []
        for i in 0...nT {
            idx.append((0...nA).map { j in acc.add(grid[i][j] - offset, normal(i, j)) })
        }
        for i in 0..<nT {
            for j in 0..<nA {
                acc.outer += [idx[i][j], idx[i + 1][j], idx[i + 1][j + 1], idx[i][j], idx[i + 1][j + 1], idx[i][j + 1]]
            }
        }
        // end caps
        for (i, inward) in [(0, 1), (nT, nT - 1)] {
            var n = centres[i] - centres[inward]
            n = simd_length(n) > 1e-9 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
            let c = acc.add(centres[i] - offset, n)
            let ring = (0...nA).map { j in acc.add(grid[i][j] - offset, n) }
            for j in 0..<nA { acc.outer += [c, ring[j], ring[j + 1]] }
        }
        return acc.geometry()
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

        // Limb bones along the limb lofts
        for (name, spec) in animal.lofts where !spec.isInternal {
            let limb = LimbSurface(spec: spec)
            let line = limb.centreLine
            let r = CGFloat(limb.minRadius * 0.38)
            for side: Float in [1, -1] {
                let pts = line.map { SIMD3<Float>($0.x, $0.y, $0.z * side) }
                if pts.count > 1 {
                    for i in 1..<pts.count { add(tube(from: pts[i - 1], to: pts[i], ra: r, rb: r)) }
                }
                guard let top = pts.first else { continue }
                if name.contains("hind") || name == "thigh" {
                    let hip = SIMD3<Float>(Float(body.x(animal.bones.pelvisT)), Float(ps.cy), side * Float(ps.w * 0.55))
                    add(tube(from: hip, to: top, ra: r * 1.3, rb: r * 1.1))
                } else if name.contains("fore") {
                    let sh = SIMD3<Float>(Float(body.x(animal.bones.scapulaT)) + Float(len * 0.03),
                                          Float(ss.cy - ss.h * 0.25), side * Float(ss.w * 0.65))
                    add(tube(from: sh, to: top, ra: r * 1.2, rb: r))
                }
            }
        }

        // Lower legs, wings and feet from shapes
        for shape in animal.shapes where shape.kind == "tube" && !(shape.isInternal ?? false) {
            guard shape.slot.contains("leg") || shape.slot.contains("wing") || shape.slot == "foot",
                  let a = shape.a, let b = shape.b else { continue }
            let r = CGFloat(min(shape.ra ?? 0.05, shape.rb ?? 0.05) * 0.38)
            let sides: [Float] = (shape.mirror ?? false) ? [1, -1] : [1]
            for side in sides {
                let pa = SIMD3<Float>(Float(a[0]), Float(a[1]), Float(a[2]) * side)
                let pb = SIMD3<Float>(Float(b[0]), Float(b[1]), Float(b[2]) * side)
                add(tube(from: pa, to: pb, ra: r, rb: r))
            }
        }

        // Leg, wing and foot bones inside loft shapes
        for shape in animal.shapes where shape.kind == "loft" && !(shape.isInternal ?? false) {
            guard shape.slot.contains("leg") || shape.slot.contains("wing") || shape.slot == "foot" || shape.slot == "neck",
                  let knots = shape.knots, knots.count >= 2 else { continue }
            let r = CGFloat((knots.map { min($0[3], $0[4]) }.min() ?? 0.03) * 0.38)
            let sides: [Float] = (shape.mirror ?? false) ? [1, -1] : [1]
            for side in sides {
                for i in 1..<knots.count {
                    let a = knots[i - 1], b = knots[i]
                    add(tube(from: SIMD3<Float>(Float(a[0]), Float(a[1]), Float(a[2]) * side),
                             to: SIMD3<Float>(Float(b[0]), Float(b[1]), Float(b[2]) * side), ra: r, rb: r))
                }
            }
        }

        // Skull inside the first head shape
        if let head = animal.shapes.first(where: { $0.slot == "head" && $0.kind == "loft" }), let k = head.knots, k.count >= 2 {
            let n = min(k.count, 3)
            let part = Array(k.prefix(n))
            let c = SIMD3<Float>(Float(part.map { $0[0] }.reduce(0, +)) / Float(n), Float(part.map { $0[1] }.reduce(0, +)) / Float(n), 0)
            let rw = Float(part.map { $0[3] }.max() ?? 0.1), rd = Float(part.map { $0[4] }.max() ?? 0.1)
            let skull = SCNNode(geometry: SCNSphere(radius: 1))
            skull.simdScale = SIMD3<Float>(rd * 0.9, rd * 0.75, rw * 0.75)
            skull.simdPosition = c
            add(skull)
        } else if let head = animal.shapes.first(where: { $0.slot == "head" && $0.kind == "ellipsoid" }),
           let c = head.c, let r = head.r {
            let skull = SCNNode(geometry: SCNSphere(radius: 1))
            skull.simdScale = SIMD3<Float>(Float(r[0] * 0.75), Float(r[1] * 0.7), Float(r[2] * 0.7))
            skull.simdPosition = SIMD3<Float>(Float(c[0]), Float(c[1]), Float(c[2]))
            add(skull)
        }
        return root
    }
}
