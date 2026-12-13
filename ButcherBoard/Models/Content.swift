import Foundation

// MARK: - Species

/// Look-ups by animal id for the drawing code, which only knows the id. Filled in when content loads.
enum Species {
    private static var animals: [String: Animal] = [:]

    static func register(_ list: [Animal]) {
        for a in list { animals[a.id] = a }
    }

    /// The base animal for textures and anatomy ("veal" -> "beef").
    static func kind(_ id: String) -> String { animals[id]?.base ?? id }
    static func animal(_ id: String) -> Animal? { animals[id] }
    static func tint(_ id: String, _ key: String) -> [Double]? { animals[id]?.tint?[key] }
    static func coat(_ id: String, slot: String?) -> String? {
        guard let s = slot else { return nil }
        return animals[id]?.coats?[s]
    }
    static func color(_ id: String, _ slot: String) -> String? { animals[id]?.colors?[slot] }
    static func coatScale(_ id: String) -> Double? { animals[id]?.coatScale }
}

// MARK: - Standards & units

enum CutStandard: String, CaseIterable, Identifiable, Codable {
    case CA, US, UK
    var id: String { rawValue }
    var label: String {
        switch self {
        case .CA: return "Canada"
        case .US: return "USA"
        case .UK: return "UK"
        }
    }
    var flag: String {
        switch self {
        case .CA: return "🇨🇦"
        case .US: return "🇺🇸"
        case .UK: return "🇬🇧"
        }
    }
}

enum ModelLook: String, CaseIterable, Identifiable {
    case real, live, chart
    var id: String { rawValue }
    var label: String {
        switch self {
        case .real: return "Real meat"
        case .live: return "Live animal"
        case .chart: return "Chart colours"
        }
    }
    var icon: String {
        switch self {
        case .real: return "fork.knife"
        case .live: return "hare"
        case .chart: return "paintpalette"
        }
    }
}

enum TempUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit
    var id: String { rawValue }
    var symbol: String { self == .celsius ? "°C" : "°F" }
    func format(_ c: Double) -> String {
        switch self {
        case .celsius: return "\(Int(c.rounded()))°C"
        case .fahrenheit: return "\(Int((c * 9 / 5 + 32).rounded()))°F"
        }
    }
}

enum WeightUnit: String, CaseIterable, Identifiable {
    case kg, lb
    var id: String { rawValue }
}

// MARK: - Animal content

struct Animal: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let summary: String
    let safeTempC: Double
    let body: BodySpec
    let bones: BoneSpec
    let shapes: [ShapeSpec]
    let lofts: [String: LoftSpec]
    let yieldInfo: YieldSpec
    let maps: [CutMap]
    /// For animals built on another animal's cut map (veal and bison on beef, goat on lamb, turkey on chicken):
    /// that animal's id. Textures and anatomy follow it unless this animal has its own.
    let base: String?
    /// Colour change for this animal's meat and fat textures: [r, g, b gain, r, g, b offset] by texture
    /// ("meat", "white" for white poultry meat, "fat").
    let tint: [String: [Double]]?
    /// Coat texture by shape slot, for slots that don't use the main coat (a goat's brown head).
    let coats: [String: String]?
    /// Colours (hex) for decorative shapes: horns, nose, hooves, feet, beak, comb.
    let colors: [String: String]?
    /// How many times the coat repeats per metre.
    let coatScale: Double?
    /// Extra room around the whole animal when framing the camera (tall birds need more).
    let frame: Double?

    /// The animal whose cut map, textures and anatomy this one follows (itself for the original five).
    var kind: String { base ?? id }

    func map(for standard: CutStandard) -> CutMap {
        maps.first { $0.standards.contains(standard.rawValue) } ?? maps[0]
    }

    func map(id: String) -> CutMap? {
        maps.first { $0.id == id }
    }

    static func == (lhs: Animal, rhs: Animal) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct BodySpec: Codable {
    let xFront: Double
    let xRear: Double
    /// [t, halfWidth, halfHeight, centerY]
    let profile: [[Double]]

    func x(_ t: Double) -> Double { xFront + (xRear - xFront) * t }

    /// Catmull-Rom interpolation of the profile at t (0 = front, 1 = rear).
    func sample(_ t: Double) -> (w: Double, h: Double, cy: Double) {
        let p = profile
        guard p.count >= 2 else { return (0.1, 0.1, 1) }
        let tc = min(max(t, 0), 1)
        var k = 0
        while k < p.count - 2 && tc > p[k + 1][0] { k += 1 }
        let a = p[k], b = p[k + 1]
        let span = b[0] - a[0]
        let f = span > 0 ? (tc - a[0]) / span : 0
        let p0 = p[max(k - 1, 0)], p3 = p[min(k + 2, p.count - 1)]
        func cr(_ i: Int) -> Double {
            let v0 = p0[i], v1 = a[i], v2 = b[i], v3 = p3[i]
            let r = v1 + 0.5 * f * (v2 - v0 + f * (2 * v0 - 5 * v1 + 4 * v2 - v3 + f * (3 * (v1 - v2) + v3 - v0)))
            // keep the curve between neighbours to avoid overshoot
            let lo = min(v1, v2), hi = max(v1, v2)
            return min(max(r, lo - 0.02), hi + 0.02)
        }
        return (max(cr(1), 0.01), max(cr(2), 0.01), cr(3))
    }

    var length: Double { abs(xFront - xRear) }
    var midX: Double { (xFront + xRear) / 2 }
}

struct BoneSpec: Codable {
    let ribT: [Double]
    let ribCount: Int
    let pelvisT: Double
    let scapulaT: Double
}

struct ShapeSpec: Codable {
    let slot: String
    let kind: String
    let c: [Double]?
    let r: [Double]?
    let a: [Double]?
    let b: [Double]?
    let ra: Double?
    let rb: Double?
    let mirror: Bool?
    let isInternal: Bool?
    /// For kind "loft": elliptical sections [x, y, z, halfWidth, halfDepth] along the shape's axis.
    let knots: [[Double]]?

    enum CodingKeys: String, CodingKey {
        case slot, kind, c, r, a, b, ra, rb, mirror, knots
        case isInternal = "internal"
    }

    var center: [Double] {
        if let c { return c }
        if let knots, !knots.isEmpty {
            let n = Double(knots.count)
            return [knots.map { $0[0] }.reduce(0, +) / n, knots.map { $0[1] }.reduce(0, +) / n,
                    knots.map { $0[2] }.reduce(0, +) / n]
        }
        if let a, let b { return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2] }
        return [0, 0, 0]
    }
}

struct LoftSpec: Codable {
    /// [x, y, z, halfWidth (sideways), halfDepth (front-back)] for the right side of the animal
    let knots: [[Double]]
    let `internal`: Bool?
    var isInternal: Bool { `internal` ?? false }
}

struct YieldSpec: Codable {
    let start: String
    let stages: [YieldStage]
}

struct YieldStage: Codable, Hashable {
    let label: String
    let pct: [Double]
    let note: String
}

struct CutMap: Codable, Identifiable {
    let id: String
    let standards: [String]
    let note: String
    let regions: [Region]
    let slots: [String: String]
    let parts: [Part]
    let breakdown: [BreakdownStep]

    func part(_ id: String?) -> Part? {
        guard let id else { return nil }
        return parts.first { $0.id == id }
    }

    func index(of partId: String) -> Int {
        parts.firstIndex { $0.id == partId } ?? 0
    }

    var standardList: [CutStandard] { standards.compactMap { CutStandard(rawValue: $0) } }
}

struct Region: Codable {
    let part: String
    let loft: String
    let polys: [[[Double]]]
    let r: [Double]?
    var r0: Double { r?.first ?? 0 }
    var r1: Double { r?.last ?? 1 }
}

struct Piece: Codable, Hashable {
    let cut: String?
    let label: String?
    let kind: String?
    let loft: String
    let polys: [[[Double]]]
    let r: [Double]
    let sliceT: Double?
    let how: String?
    let tex: String?

    var name: String { cut ?? label ?? "" }
    var kindValue: String { kind ?? "meat" }
    var isRetail: Bool { cut != nil }
}

struct Part: Codable, Identifiable, Hashable {
    let id: String
    let names: [String: String]
    let group: String
    let location: String
    let separation: String
    let bones: String
    let uses: String
    let tenderness: Int
    let methods: [String]
    let retail: [RetailCut]
    let tip: String?
    let pieces: [Piece]?

    var hasPieces: Bool { !(pieces ?? []).isEmpty }

    /// Distinct piece names in cutting order.
    var pieceNames: [String] {
        var seen: [String] = []
        for p in pieces ?? [] where !seen.contains(p.name) { seen.append(p.name) }
        return seen
    }

    /// Piece names to highlight for a retail cut or piece name.
    func pieceSet(for name: String) -> Set<String> {
        if let r = retail.first(where: { $0.name == name }), let made = r.made { return Set(made) }
        return [name]
    }

    /// Retail cuts that are made from several pieces rather than being one piece.
    var compositeCuts: [RetailCut] { retail.filter { $0.made != nil } }

    func pieceInfo(_ name: String) -> (piece: Piece, retail: RetailCut?)? {
        guard let p = (pieces ?? []).first(where: { $0.name == name && $0.how != nil })
                ?? (pieces ?? []).first(where: { $0.name == name }) else { return nil }
        return (p, retail.first { $0.name == name })
    }

    func name(_ s: CutStandard) -> String {
        names[s.rawValue] ?? names.values.sorted().first ?? id
    }

    var allNames: [String] { Array(Set(names.values)).sorted() }
}

struct RetailCut: Codable, Hashable, Identifiable {
    let name: String
    let aka: [String]
    let method: String?
    let note: String?
    /// For cuts made from several pieces (e.g. a T-bone), the pieces it's made from.
    let made: [String]?
    /// Close-up model id (cutmodels.json) and how to show it: steak, roast, rack, whole or pile.
    let model: String?
    let form: String?
    var id: String { name }
}

struct BreakdownStep: Codable, Hashable {
    let title: String
    let detail: String
    let remove: [String]
    let highlight: [String]
}

// MARK: - Safety & tools

struct SafetyContent: Codable {
    let disclaimer: String
    let cookingTemps: [CookTemp]
    let keyTemps: [KeyTemp]
    let storage: [StorageRow]
    let sections: [SafetySection]
    let sources: [SourceLink]
}

struct CookTemp: Codable, Hashable, Identifiable {
    let food: String
    let c: Double
    let group: String
    var id: String { food }
}

struct KeyTemp: Codable, Hashable, Identifiable {
    let label: String
    let c: Double
    let c2: Double?
    let prefix: String
    var id: String { label }
}

struct StorageRow: Codable, Hashable, Identifiable {
    let food: String
    let fridge: String
    let freezer: String
    var id: String { food }
}

struct SafetySection: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let items: [SafetyItem]
}

struct SafetyItem: Codable, Hashable, Identifiable {
    let title: String
    let body: String
    var id: String { title }
}

struct SourceLink: Codable, Hashable, Identifiable {
    let title: String
    let url: String
    var id: String { url }
}

struct ToolsContent: Codable {
    let tools: [ToolItem]
    let sharpening: [String]
}

struct ToolItem: Codable, Hashable, Identifiable {
    let name: String
    let icon: String
    let category: String
    let summary: String
    let use: String
    let care: String
    var id: String { name }
}

// MARK: - Navigation

struct PartRoute: Hashable {
    let animalId: String
    let mapId: String
    let partId: String
}

let cookingMethods = ["Grill", "Pan-sear", "Roast", "Braise", "Stew", "Smoke", "Slow cook", "Grind",
                      "Stir-fry", "Cure", "Sous vide", "Fry", "Marinate", "Poach"]

func methodIcon(_ m: String) -> String {
    switch m {
    case "Grill": return "flame"
    case "Pan-sear": return "frying.pan"
    case "Roast": return "oven"
    case "Braise", "Stew", "Slow cook", "Poach": return "drop"
    case "Smoke": return "smoke"
    case "Grind": return "gearshape.2"
    case "Stir-fry", "Fry": return "frying.pan.fill"
    case "Cure": return "takeoutbag.and.cup.and.straw"
    case "Marinate": return "drop.triangle"
    case "Sous vide": return "thermometer.medium"
    default: return "fork.knife"
    }
}
