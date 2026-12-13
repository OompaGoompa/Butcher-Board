import Foundation
import simd

/// A point on a cut line shown on the 3D model, with the outward direction of the surface there.
struct GuidePoint: Hashable {
    var pos: SIMD3<Float>
    var normal: SIMD3<Float>
}

/// One cut in the cut-it-yourself mode: what comes off and where the knife goes.
struct CutStep: Identifiable {
    let id: String
    let title: String
    let detail: String
    /// Part ids (whole animal) or piece names (inside a primal) that come off with this cut.
    let moving: [String]
    /// The knife lines to trace. Empty when the step needs no cut on the model.
    let paths: [[GuidePoint]]
    /// Inside a primal: lines that portion a piece into steaks or chops after it's cut out.
    let slices: [[GuidePoint]]
    /// The pieces stay where they are after the cut (e.g. quartering a side).
    let keep: Bool
}

/// Works out the cut lines for each step from the cut data: the edges where what comes off
/// meets what stays on, drawn on the right side of the animal.
enum CutPlanner {

    // MARK: Whole animal

    static func carcassSteps(animal: Animal, map: CutMap) -> [CutStep] {
        let surfaces = SceneBuilder.surfaces(for: animal)
        let lift = Float(animal.body.length * 0.006)
        var allParts = Set(map.parts.map(\.id))
        allParts.formUnion(map.slots.values)
        var past = Set<String>()
        var steps: [CutStep] = []
        for (i, s) in map.breakdown.enumerated() {
            let keep = s.remove.isEmpty
            let moving = Set(keep ? s.highlight : s.remove).subtracting(past)
            let staying = allParts.subtracting(past).subtracting(moving)
            var paths: [[GuidePoint]] = []
            if moving.isEmpty {
                if s.title.lowercased().contains("split") {
                    paths = [spine(animal: animal, surfaces: surfaces, lift: lift)]
                }
            } else {
                let units = map.regions.map { Unit(owner: $0.part, loft: $0.loft, polys: $0.polys.map(Poly2.from), r0: 0, r1: 1) }
                paths = seams(units: units, moving: moving, staying: staying, surfaces: surfaces, lift: lift, drawR: { _ in 1 })
                if paths.isEmpty, keep, let first = s.highlight.first(where: moving.contains), moving.count >= 2 {
                    // e.g. separating two primals that stay on the carcass: cut between the first and the rest
                    paths = seams(units: units, moving: [first], staying: moving.subtracting([first]), surfaces: surfaces,
                                  lift: lift, drawR: { _ in 1 })
                }
                if paths.isEmpty {
                    paths = attachRings(animal: animal, map: map, moving: moving, surfaces: surfaces, lift: lift)
                }
                if paths.isEmpty {
                    // nothing found next to it: trace round the piece instead
                    paths = seams(units: units, moving: moving, staying: [], surfaces: surfaces, lift: lift,
                                  drawR: { _ in 1 }, outline: true)
                }
            }
            steps.append(CutStep(id: "carcass/\(map.id)/\(i)", title: s.title, detail: s.detail,
                                 moving: map.parts.map(\.id).filter { moving.contains($0) },
                                 paths: paths, slices: [], keep: keep))
            past.formUnion(s.remove)
        }
        return steps
    }

    // MARK: Inside a primal

    static func primalSteps(animal: Animal, map: CutMap, part: Part) -> [CutStep] {
        let surfaces = SceneBuilder.surfaces(for: animal)
        let lift = Float(animal.body.length * 0.005)
        let pieces = part.pieces ?? []
        let names = part.pieceNames
        let units = pieces.map { Unit(owner: $0.name, loft: $0.loft, polys: $0.polys.map(Poly2.from), r0: $0.r.first ?? 0, r1: $0.r.last ?? 1) }
        var steps: [CutStep] = []
        for (k, name) in names.enumerated() {
            let later = Set(names[(k + 1)...])
            let mine = pieces.filter { $0.name == name }
            var paths: [[GuidePoint]] = []
            if !later.isEmpty {
                paths = seams(units: units, moving: [name], staying: later, surfaces: surfaces, lift: lift,
                              drawR: { $0.r1 })
                if paths.isEmpty {
                    // layered pieces with no shared edge: trace round the piece
                    paths = seams(units: units, moving: [name], staying: [], surfaces: surfaces, lift: lift,
                                  drawR: { $0.r1 }, outline: true)
                }
            }
            var slices: [[GuidePoint]] = []
            for p in mine {
                guard let st = p.sliceT, st > 0, let s = surfaces[p.loft] else { continue }
                slices += sliceLines(piece: p, sliceT: st, surface: s, lift: lift)
            }
            let how = part.pieceInfo(name)?.piece.how ?? part.retail.first { $0.name == name }?.note ?? ""
            let kind = mine.first?.kindValue ?? "meat"
            let title: String
            if later.isEmpty {
                title = "Last piece: \(name)"
            } else if kind == "bone" {
                title = "Take off the \(lowerFirst(name))"
            } else {
                title = "Cut out the \(lowerFirst(name))"
            }
            steps.append(CutStep(id: "primal/\(map.id)/\(part.id)/\(k)", title: title, detail: how,
                                 moving: [name], paths: paths, slices: slices, keep: false))
        }
        return steps
    }

    // MARK: Seams between what comes off and what stays

    private struct Unit {
        let owner: String
        let loft: String
        let polys: [[P2]]
        let r0: Double
        let r1: Double
    }

    private static func seams(units: [Unit], moving: Set<String>, staying: Set<String>, surfaces: [String: CutSurface],
                              lift: Float, drawR: (Unit) -> Double, outline: Bool = false) -> [[GuidePoint]] {
        var out: [[GuidePoint]] = []
        let step = 0.011
        let off = 0.006
        for u in units where moving.contains(u.owner) {
            guard let s = surfaces[u.loft] else { continue }
            let wraps = s.wrapsA
            let r = min(1, drawR(u))
            for raw in u.polys where raw.count >= 3 {
                let poly = Poly2.ccw(raw)
                for i in 0..<poly.count {
                    let p = poly[i], q = poly[(i + 1) % poly.count]
                    let d = q - p
                    let len = simd_length(d)
                    if len < 1e-6 || onBorder(p, q, wrapsA: wraps || outline) { continue }
                    let nrm = P2(d.y, -d.x) / len
                    let n = max(2, Int((len / step).rounded(.up)))
                    var run: [GuidePoint] = []
                    for j in 0...n {
                        let sp = p + d * (Double(j) / Double(n))
                        var o = sp + nrm * off
                        if wraps { o.y = o.y - floor(o.y) }
                        var hit = outline
                        if !hit, o.x > 0, o.x < 1, wraps || (o.y > 0 && o.y < 1) {
                            hit = units.contains { v in
                                staying.contains(v.owner) && v.loft == u.loft && v.r0 < u.r1 - 1e-3 && u.r0 < v.r1 - 1e-3
                                    && v.polys.contains { inside($0, o) }
                            }
                        }
                        if hit {
                            run.append(point(s, sp.x, sp.y, r, lift: lift))
                        } else if run.count >= 2 {
                            out.append(run)
                            run = []
                        } else {
                            run = []
                        }
                    }
                    if run.count >= 2 { out.append(run) }
                }
            }
        }
        return out
    }

    private static func onBorder(_ a: P2, _ b: P2, wrapsA: Bool) -> Bool {
        let e = 1e-6
        if abs(a.x - b.x) < e && (abs(a.x) < e || abs(a.x - 1) < e) { return true }
        if !wrapsA && abs(a.y - b.y) < e && (abs(a.y) < e || abs(a.y - 1) < e) { return true }
        return false
    }

    private static func point(_ s: CutSurface, _ t: Double, _ a: Double, _ r: Double, lift: Float) -> GuidePoint {
        let n = s.normal(t, a, max(r, 0.05), side: 1)
        return GuidePoint(pos: s.point(t, a, r, side: 1) + n * lift, normal: n)
    }

    // MARK: Steaks and chops

    private static func sliceLines(piece: Piece, sliceT: Double, surface s: CutSurface, lift: Float) -> [[GuidePoint]] {
        let polys = piece.polys.map(Poly2.from)
        let ts = polys.flatMap { $0 }.map(\.x)
        guard let tmin = ts.min(), let tmax = ts.max() else { return [] }
        let count = max(1, Int(((tmax - tmin) / sliceT).rounded()))
        guard count > 1 else { return [] }
        let r = min(1, piece.r.last ?? 1)
        var out: [[GuidePoint]] = []
        for k in 1..<count {
            let t = tmin + (tmax - tmin) * Double(k) / Double(count)
            var lo = Double.infinity, hi = -Double.infinity
            for poly in polys {
                for i in 0..<poly.count {
                    let a = poly[i], b = poly[(i + 1) % poly.count]
                    if (a.x - t) * (b.x - t) <= 0, abs(b.x - a.x) > 1e-9 {
                        let y = a.y + (b.y - a.y) * (t - a.x) / (b.x - a.x)
                        lo = min(lo, y); hi = max(hi, y)
                    }
                }
            }
            guard hi > lo else { continue }
            let n = max(3, Int(((hi - lo) / 0.02).rounded(.up)))
            out.append((0...n).map { j in point(s, t, lo + (hi - lo) * Double(j) / Double(n), r, lift: lift) })
        }
        return out
    }

    // MARK: Rings where a limb, head or tail joins the body

    private struct Limb {
        let knots: [[Double]]
        let surface: LimbSurface?
        let tube: (a: SIMD3<Double>, b: SIMD3<Double>, ra: Double, rb: Double)?
        var ends: [SIMD3<Double>] {
            if let tube { return [tube.a, tube.b] }
            guard let f = knots.first, let l = knots.last else { return [] }
            return [SIMD3(f[0], f[1], f[2]), SIMD3(l[0], l[1], l[2])]
        }
        var radius: Double {
            if let tube { return max(tube.ra, tube.rb) }
            return knots.map { max($0[3], $0[4]) }.max() ?? 0.05
        }
    }

    private static func attachRings(animal: Animal, map: CutMap, moving: Set<String>, surfaces: [String: CutSurface],
                                    lift: Float) -> [[GuidePoint]] {
        var limbs: [Limb] = []
        var internalLines: [[GuidePoint]] = []
        // Lofts whose regions all come off
        let lofts = Set(map.regions.filter { moving.contains($0.part) }.map(\.loft))
        for name in lofts where name != "torso" {
            guard map.regions.filter({ $0.loft == name }).allSatisfy({ moving.contains($0.part) }),
                  let spec = animal.lofts[name] else { continue }
            let surf = LimbSurface(spec: spec)
            if spec.isInternal {
                // an internal muscle (tenderloin): run the knife along it
                internalLines.append(stride(from: 0.08, through: 0.92, by: 0.02).map { t in
                    let f = surf.frame(t)
                    let n = SIMD3<Float>(Float(f.L.x), Float(f.L.y), Float(f.L.z))
                    return GuidePoint(pos: surf.point(t, 0.25, 1.1, side: 1) + n * lift, normal: n)
                })
            } else {
                limbs.append(Limb(knots: spec.knots, surface: surf, tube: nil))
            }
        }
        // Parts that are only shapes (head, tail, feet, wings)
        let regionParts = Set(map.regions.map(\.part))
        for shape in animal.shapes {
            guard let pid = map.slots[shape.slot], moving.contains(pid), !regionParts.contains(pid) else { continue }
            if shape.kind == "loft", let k = shape.knots, k.count >= 2 {
                limbs.append(Limb(knots: k, surface: LimbSurface(spec: LoftSpec(knots: k, internal: nil)), tube: nil))
            } else if shape.kind == "tube", let a = shape.a, let b = shape.b, a.count >= 3, b.count >= 3 {
                limbs.append(Limb(knots: [], surface: nil,
                                  tube: (SIMD3(a[0], a[1], a[2]), SIMD3(b[0], b[1], b[2]), shape.ra ?? 0.02, shape.rb ?? 0.02)))
            }
        }
        var out = internalLines
        for (i, limb) in limbs.enumerated() {
            let ends = limb.ends
            guard ends.count == 2 else { continue }
            let first = axisDistance(ends[0], body: animal.body) <= axisDistance(ends[1], body: animal.body)
            let attach = first ? ends[0] : ends[1]
            // skip joints between two pieces that both come off (knee, wing joints)
            let joint = limbs.enumerated().contains { j, other in
                j != i && other.ends.contains { simd_length($0 - attach) < max(limb.radius, other.radius) * 1.6 }
            }
            if joint { continue }
            if let s = limb.surface {
                let t = first ? 0.06 : 0.94
                out.append(stride(from: 0.0, through: 1.0, by: 1.0 / 36).map { a in
                    let p = s.point(t, a, 1.08, side: 1)
                    let c = s.point(t, a, 0, side: 1)
                    let n = simd_length(p - c) > 1e-6 ? simd_normalize(p - c) : SIMD3<Float>(0, 1, 0)
                    return GuidePoint(pos: p + n * lift, normal: n)
                })
            } else if let tube = limb.tube {
                let other = first ? tube.b : tube.a
                let axis = simd_normalize(other - attach)
                let centre = attach + axis * 0.15 * simd_length(other - attach)
                let r = (first ? tube.ra : tube.rb) * 1.15
                var u = simd_cross(axis, SIMD3<Double>(0, 0, 1))
                if simd_length(u) < 1e-6 { u = simd_cross(axis, SIMD3<Double>(1, 0, 0)) }
                u = simd_normalize(u)
                let v = simd_cross(axis, u)
                out.append(stride(from: 0.0, through: 1.0, by: 1.0 / 24).map { a in
                    let ang = 2 * Double.pi * a
                    let d = u * cos(ang) + v * sin(ang)
                    let p = centre + d * r
                    let n = SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z))
                    return GuidePoint(pos: SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) + n * lift, normal: n)
                })
            }
        }
        return out
    }

    /// Distance in the side view from a point to the body's centre line.
    private static func axisDistance(_ p: SIMD3<Double>, body: BodySpec) -> Double {
        var best = Double.infinity
        for i in 0...50 {
            let t = Double(i) / 50
            let dx = p.x - body.x(t), dy = p.y - body.sample(t).cy
            best = min(best, dx * dx + dy * dy)
        }
        return best
    }

    private static func spine(animal: Animal, surfaces: [String: CutSurface], lift: Float) -> [GuidePoint] {
        guard let s = surfaces["torso"] else { return [] }
        return stride(from: 0.02, through: 0.98, by: 0.012).map { t in
            let p = s.point(t, 0, 1, side: 1)
            let n = SIMD3<Float>(0, 1, 0)
            return GuidePoint(pos: p + n * lift * 1.5, normal: n)
        }
    }

    /// "Strip loin steak" → "strip loin steak", keeping capitals later on (the T in T-bone).
    private static func lowerFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.lowercased() + s.dropFirst()
    }

    // MARK: Geometry

    /// Point in polygon (any simple polygon).
    static func inside(_ poly: [P2], _ p: P2) -> Bool {
        var c = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { c.toggle() }
            }
            j = i
        }
        return c
    }
}
