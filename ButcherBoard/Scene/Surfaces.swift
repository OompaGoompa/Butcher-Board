import Foundation
import simd

/// A parametric surface addressed by (t along, a around, r from the centre line).
protocol CutSurface {
    /// Point for the right side (side = 1) or mirrored left side (side = -1).
    func point(_ t: Double, _ a: Double, _ r: Double, side: Float) -> SIMD3<Float>
    /// Grid resolution (t steps, a steps) used to tessellate.
    var resolution: (Int, Int) { get }
    /// Whether a = 0 and a = 1 meet (limbs) — no gaps are cut along that seam.
    var wrapsA: Bool { get }
}

extension CutSurface {
    func normal(_ t: Double, _ a: Double, _ r: Double, side: Float, inward: Bool = false) -> SIMD3<Float> {
        let d = 0.0015
        let pt = point(min(1, t + d), a, r, side: side) - point(max(0, t - d), a, r, side: side)
        let pa = point(t, min(1, a + d), r, side: side) - point(t, max(0, a - d), r, side: side)
        let p = point(t, a, r, side: side)
        let axis = point(t, a, 0, side: side)
        var radial = p - axis
        if simd_length(radial) < 1e-6 { radial = point(t, a, 1, side: side) - axis }
        var n = simd_cross(pt, pa)
        if simd_length(n) < 1e-9 { n = radial }
        if simd_length(n) < 1e-9 { return SIMD3<Float>(0, 1, 0) }
        n = simd_normalize(n)
        if simd_dot(n, radial) < 0 { n = -n }
        return inward ? -n : n
    }
}

/// The torso: one side's half-ellipse cross-sections lofted along x.
struct TorsoSurface: CutSurface {
    let body: BodySpec
    var resolution: (Int, Int) { (96, 40) }
    var wrapsA: Bool { false }

    func point(_ t: Double, _ a: Double, _ r: Double, side: Float) -> SIMD3<Float> {
        let s = body.sample(t)
        let phi = Double.pi * a
        return SIMD3<Float>(Float(body.x(t)),
                            Float(s.cy + s.h * r * cos(phi)),
                            side * Float(s.w * r * sin(phi)))
    }
}

/// A limb or internal muscle: elliptical cross-sections along a polyline of knots.
struct LimbSurface: CutSurface {
    let knots: [[Double]]
    private let cum: [Double]
    let isInternal: Bool

    init(spec: LoftSpec) {
        var k = spec.knots
        if k.count == 1 { k.append(k[0]) }
        var c: [Double] = [0]
        for i in 1..<k.count {
            let a = k[i - 1], b = k[i]
            let d = sqrt(pow(b[0] - a[0], 2) + pow(b[1] - a[1], 2) + pow(b[2] - a[2], 2))
            c.append(c[c.count - 1] + d)
        }
        let total = max(c[c.count - 1], 1e-6)
        knots = k
        isInternal = spec.isInternal
        cum = c.map { $0 / total }
    }

    var resolution: (Int, Int) { isInternal ? (24, 18) : (28, 32) }
    var wrapsA: Bool { true }

    private func centre(_ t: Double) -> (SIMD3<Double>, Double, Double) {
        let tc = min(max(t, 0), 1)
        var i = 0
        while i < knots.count - 2 && tc > cum[i + 1] { i += 1 }
        let span = cum[i + 1] - cum[i]
        let f = span > 0 ? (tc - cum[i]) / span : 0
        let a = knots[i], b = knots[i + 1]
        func lerp(_ k: Int) -> Double { a[k] + (b[k] - a[k]) * f }
        return (SIMD3<Double>(lerp(0), lerp(1), lerp(2)), lerp(3), lerp(4))
    }

    func point(_ t: Double, _ a: Double, _ r: Double, side: Float) -> SIMD3<Float> {
        let (c, rw, rd) = centre(t)
        let e = 0.03
        var T = centre(min(1, t + e)).0 - centre(max(0, t - e)).0
        T = simd_length(T) > 1e-9 ? simd_normalize(T) : SIMD3<Double>(0, -1, 0)
        var L = SIMD3<Double>(0, 0, 1) - T * T.z
        L = simd_length(L) > 1e-9 ? simd_normalize(L) : SIMD3<Double>(1, 0, 0)
        let F = simd_cross(L, T)
        let ang = 2 * Double.pi * a
        let p = c + r * (rd * cos(ang) * F + rw * sin(ang) * L)
        return SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z) * side)
    }

    /// The cross-section frame at t: centre, front (F) and outward (L) directions, outward and front half-sizes.
    /// Directions are for the right side; mirror z for the left.
    func frame(_ t: Double) -> (c: SIMD3<Double>, F: SIMD3<Double>, L: SIMD3<Double>, rw: Double, rd: Double) {
        let (c, rw, rd) = centre(t)
        let e = 0.03
        var T = centre(min(1, t + e)).0 - centre(max(0, t - e)).0
        T = simd_length(T) > 1e-9 ? simd_normalize(T) : SIMD3<Double>(0, -1, 0)
        var L = SIMD3<Double>(0, 0, 1) - T * T.z
        L = simd_length(L) > 1e-9 ? simd_normalize(L) : SIMD3<Double>(1, 0, 0)
        return (c, simd_cross(L, T), L, rw, rd)
    }

    /// Centre-line points for drawing bones.
    var centreLine: [SIMD3<Float>] { knots.map { SIMD3<Float>(Float($0[0]), Float($0[1]), Float($0[2])) } }
    var minRadius: Double { knots.map { min($0[3], $0[4]) }.min() ?? 0.05 }
}

// MARK: - 2D polygon helpers (t, a parameter space)

typealias P2 = SIMD2<Double>

enum Poly2 {
    static func from(_ raw: [[Double]]) -> [P2] { raw.map { P2($0[0], $0[1]) } }

    static func signedArea(_ p: [P2]) -> Double {
        var s = 0.0
        for i in 0..<p.count {
            let a = p[i], b = p[(i + 1) % p.count]
            s += a.x * b.y - b.x * a.y
        }
        return s / 2
    }

    static func ccw(_ p: [P2]) -> [P2] { signedArea(p) < 0 ? p.reversed() : p }

    static func centroid(_ p: [P2]) -> P2 {
        guard !p.isEmpty else { return P2(0, 0) }
        return p.reduce(P2(0, 0), +) / Double(p.count)
    }

    /// Clip polygon to an axis-aligned rectangle (Sutherland–Hodgman).
    static func clip(_ poly: [P2], t0: Double, t1: Double, a0: Double, a1: Double) -> [P2] {
        var pts = poly
        let planes: [(Int, Double, Double)] = [(0, t0, 1), (0, t1, -1), (1, a0, 1), (1, a1, -1)]
        for (k, v, sgn) in planes {
            if pts.isEmpty { return [] }
            var out: [P2] = []
            for i in 0..<pts.count {
                let cur = pts[i], prev = pts[(i + pts.count - 1) % pts.count]
                let ci = (cur[k] - v) * sgn >= -1e-12
                let pi = (prev[k] - v) * sgn >= -1e-12
                if ci {
                    if !pi { out.append(intersect(prev, cur, k, v)) }
                    out.append(cur)
                } else if pi {
                    out.append(intersect(prev, cur, k, v))
                }
            }
            pts = out
        }
        return pts
    }

    private static func intersect(_ p: P2, _ q: P2, _ k: Int, _ v: Double) -> P2 {
        let d = q[k] - p[k]
        let s = abs(d) > 1e-15 ? (v - p[k]) / d : 0
        return p + (q - p) * s
    }

    static func onBorder(_ a: P2, _ b: P2, wrapsA: Bool) -> Bool {
        let e = 1e-6
        if abs(a.x - b.x) < e && (abs(a.x) < e || abs(a.x - 1) < e) { return true }
        if abs(a.y - b.y) < e && (abs(a.y) < e || abs(a.y - 1) < e) { return true }
        _ = wrapsA
        return false
    }

    /// Shrink a convex polygon by `d`, leaving edges on the domain border alone.
    static func inset(_ raw: [P2], by d: Double, wrapsA: Bool) -> [P2] {
        guard d > 0, raw.count >= 3 else { return raw }
        let p = ccw(raw)
        let n = p.count
        var lines: [(P2, P2)] = []   // point, direction
        for i in 0..<n {
            let a = p[i], b = p[(i + 1) % n]
            let dir = b - a
            let len = simd_length(dir)
            if len < 1e-12 { lines.append((a, P2(1, 0))); continue }
            let inward = P2(-dir.y, dir.x) / len
            let off = onBorder(a, b, wrapsA: wrapsA) ? 0 : d
            lines.append((a + inward * off, dir / len))
        }
        var out: [P2] = []
        for i in 0..<n {
            let (p1, d1) = lines[(i + n - 1) % n]
            let (p2, d2) = lines[i]
            let den = d1.x * d2.y - d1.y * d2.x
            if abs(den) < 1e-9 {
                out.append(p2)
            } else {
                let w = p2 - p1
                let s = (w.x * d2.y - w.y * d2.x) / den
                out.append(p1 + d1 * s)
            }
        }
        // Guard against collapse
        if abs(signedArea(out)) < abs(signedArea(p)) * 0.05 { return p }
        return out
    }

    static func contains(_ poly: [P2], _ pt: P2) -> Bool {
        let p = ccw(poly)
        for i in 0..<p.count {
            let a = p[i], b = p[(i + 1) % p.count]
            if (b.x - a.x) * (pt.y - a.y) - (b.y - a.y) * (pt.x - a.x) < -1e-12 { return false }
        }
        return true
    }
}
