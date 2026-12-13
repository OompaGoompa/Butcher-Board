import Foundation

// MARK: - Yield data (Resources/Data/yields.json, written by tools/yields.py)

struct YieldFile: Codable {
    let sources: [String: SourceLink]
    let animals: [String: AnimalYield]
}

struct AnimalYield: Codable {
    /// "carcass" (share of the carcass weight) or "boneless" (share of the boneless meat).
    let base: String
    /// The typical weight the shares are taken from, in pounds.
    let weightLb: Double
    let baseNote: String
    let sources: [String]
    let maps: [String: [String: PartYield]]
    let estimateNote: String?
}

struct PartYield: Codable, Hashable {
    /// Percent of the base weight, or nil when the part isn't counted on its own.
    let pct: Double?
    /// "source": straight from the source. "split": a combined source figure split by us. "estimate": no source figure.
    let basis: String
    let note: String?
}

/// Yields for one animal and cut map, ready to show.
struct YieldBook {
    let animal: AnimalYield
    let parts: [String: PartYield]
    let sources: [SourceLink]

    var baseWord: String { animal.base == "boneless" ? "boneless meat" : "carcass" }
    var baseKg: Double { animal.weightLb * 0.45359237 }

    func part(_ id: String) -> PartYield? { parts[id] }

    func weight(pct: Double, unit: WeightUnit) -> String {
        let lb = animal.weightLb * pct / 100
        return Self.format(lb: lb, unit: unit)
    }

    static func format(lb: Double, unit: WeightUnit) -> String {
        let v = unit == .kg ? lb * 0.45359237 : lb
        let digits = v < 1 ? 2 : (v < 10 ? 1 : 0)
        return String(format: "%.\(digits)f %@", v, unit.rawValue)
    }

    func baseWeight(_ unit: WeightUnit) -> String { Self.format(lb: animal.weightLb, unit: unit) }

    /// "≈ 9% of the carcass · 57 lb"
    func line(_ y: PartYield, unit: WeightUnit) -> String? {
        guard let p = y.pct else { return nil }
        return "≈ \(Self.pct(p)) of the \(baseWord) · \(weight(pct: p, unit: unit))"
    }

    static func pct(_ p: Double) -> String {
        p < 1 ? String(format: "%.1f%%", p) : "\(Int(p.rounded()))%"
    }

    static func basisLabel(_ basis: String) -> String {
        switch basis {
        case "split": return "Split from a combined figure"
        case "estimate": return "Rough estimate"
        default: return "From the source"
        }
    }
}

final class YieldData {
    static let shared = YieldData()
    let file: YieldFile?

    private init() {
        if let url = Bundle.main.url(forResource: "yields", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            file = try? JSONDecoder().decode(YieldFile.self, from: data)
        } else {
            file = nil
        }
    }

    func book(animal: String, map: String) -> YieldBook? {
        guard let f = file, let a = f.animals[animal], let parts = a.maps[map] else { return nil }
        return YieldBook(animal: a, parts: parts, sources: a.sources.compactMap { f.sources[$0] })
    }

    // MARK: Retail shares (estimated from the model)

    private var shareCache: [String: [String: Double]] = [:]

    /// Each piece's rough share of its primal, by volume in the 3D model (percent, adds up to 100).
    /// Not from a source: it's how much of the primal the piece takes up in the model.
    func pieceShares(animal: Animal, part: Part) -> [String: Double] {
        let key = "\(animal.id)/\(part.id)/\((part.pieces ?? []).count)"
        if let c = shareCache[key] { return c }
        var vol: [String: Double] = [:]
        for p in part.pieces ?? [] {
            vol[p.name, default: 0] += Self.volume(of: p, animal: animal)
        }
        let total = vol.values.reduce(0, +)
        var out: [String: Double] = [:]
        if total > 0 { for (k, v) in vol { out[k] = v / total * 100 } }
        shareCache[key] = out
        return out
    }

    /// Approximate volume (one side) of a piece from its outline on the loft and its depth range.
    static func volume(of piece: Piece, animal: Animal) -> Double {
        let r0 = piece.r.first ?? 0, r1 = piece.r.last ?? 1
        let radial = max(0, r1 * r1 - r0 * r0) / 2
        let polys = piece.polys.map(Poly2.from)
        let n = 24
        var sum = 0.0
        for poly in polys where poly.count >= 3 {
            let ts = poly.map(\.x), as_ = poly.map(\.y)
            guard let t0 = ts.min(), let t1 = ts.max(), let a0 = as_.min(), let a1 = as_.max(), t1 > t0, a1 > a0 else { continue }
            let dt = (t1 - t0) / Double(n), da = (a1 - a0) / Double(n)
            for i in 0..<n {
                let t = t0 + (Double(i) + 0.5) * dt
                let scale = crossSection(loft: piece.loft, t: t, animal: animal)
                for j in 0..<n {
                    let a = a0 + (Double(j) + 0.5) * da
                    if CutPlanner.inside(poly, P2(t, a)) { sum += scale * dt * da }
                }
            }
        }
        return sum * radial
    }

    /// Area scale × length scale of a loft at t, so (t, a) areas convert to volume.
    private static func crossSection(loft: String, t: Double, animal: Animal) -> Double {
        if loft == "torso" {
            let s = animal.body.sample(t)
            return Double.pi * s.w * s.h * animal.body.length
        }
        guard let spec = animal.lofts[loft], spec.knots.count >= 2 else { return 0 }
        var length = 0.0
        for i in 1..<spec.knots.count {
            let a = spec.knots[i - 1], b = spec.knots[i]
            length += sqrt(pow(b[0] - a[0], 2) + pow(b[1] - a[1], 2) + pow(b[2] - a[2], 2))
        }
        let f = LimbSurface(spec: spec).frame(t)
        return 2 * Double.pi * f.rw * f.rd * length
    }
}
