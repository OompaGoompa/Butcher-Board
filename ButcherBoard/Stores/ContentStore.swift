import Foundation
import SwiftUI

final class ContentStore: ObservableObject {
    let animals: [Animal]
    let safety: SafetyContent
    let tools: ToolsContent
    let cutModels: [String: CutModel]
    let loadErrors: [String]

    static let animalFiles = ["beef", "veal", "bison", "pork", "lamb", "goat", "deer", "chicken", "turkey"]

    init() {
        var errors: [String] = []
        let decoder = JSONDecoder()
        func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
                errors.append("Missing \(name).json")
                return nil
            }
            do {
                return try decoder.decode(T.self, from: Data(contentsOf: url))
            } catch {
                errors.append("\(name).json: \(error)")
                return nil
            }
        }
        animals = Self.animalFiles.compactMap { load($0, as: Animal.self) }
        Species.register(animals)
        safety = load("safety", as: SafetyContent.self)
            ?? SafetyContent(disclaimer: "", cookingTemps: [], keyTemps: [], storage: [], sections: [], sources: [])
        tools = load("tools", as: ToolsContent.self) ?? ToolsContent(tools: [], sharpening: [])
        cutModels = load("cutmodels", as: CutModelFile.self)?.models ?? [:]
        loadErrors = errors
    }

    func animal(_ id: String) -> Animal? { animals.first { $0.id == id } }

    /// The retail cut with this name in a part (nil for pieces that aren't sold as a cut).
    func retail(_ route: PartRoute, name: String) -> RetailCut? {
        part(route)?.part.retail.first { $0.name == name }
    }

    func part(_ route: PartRoute) -> PartRef? {
        guard let a = animal(route.animalId), let m = a.map(id: route.mapId), let p = m.part(route.partId) else { return nil }
        return PartRef(animal: a, map: m, part: p)
    }

    /// Parts on other animals that play the same role (same group) for the given standard.
    struct PartRef: Identifiable {
        let animal: Animal
        let map: CutMap
        let part: Part
        var id: String { "\(animal.id)/\(map.id)/\(part.id)" }
        var route: PartRoute { PartRoute(animalId: animal.id, mapId: map.id, partId: part.id) }
        func name(preferring s: CutStandard) -> String {
            part.name(map.standardList.contains(s) ? s : (map.standardList.first ?? s))
        }
    }

    func equivalents(of part: Part, in animal: Animal, standard: CutStandard) -> [PartRef] {
        var out: [PartRef] = []
        for other in animals where other.id != animal.id {
            let m = other.map(for: standard)
            for p in m.parts where p.group == part.group {
                out.append(PartRef(animal: other, map: m, part: p))
            }
        }
        return out
    }

    // MARK: Search

    struct SearchHit: Identifiable, Hashable {
        let id: String
        let route: PartRoute
        let animalName: String
        let animalIcon: String
        let partName: String
        let retailName: String?
        let matched: String
    }

    func search(_ query: String, standard: CutStandard) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var hits: [SearchHit] = []
        var seen = Set<String>()
        for a in animals {
            // search the selected standard's map first, then other maps
            let ordered = [a.map(for: standard)] + a.maps.filter { $0.id != a.map(for: standard).id }
            for m in ordered {
                let showStd = m.standardList.contains(standard) ? standard : (m.standardList.first ?? standard)
                for p in m.parts {
                    let route = PartRoute(animalId: a.id, mapId: m.id, partId: p.id)
                    let names = p.allNames
                    if let n = names.first(where: { $0.lowercased().contains(q) }) {
                        let key = "\(a.id)/\(m.id)/\(p.id)"
                        if seen.insert(key).inserted {
                            hits.append(SearchHit(id: key, route: route, animalName: a.name, animalIcon: a.icon,
                                                  partName: p.name(showStd), retailName: nil, matched: n == p.name(showStd) ? "" : n))
                        }
                    }
                    for r in p.retail {
                        let akaHit = r.aka.first { $0.lowercased().contains(q) }
                        if r.name.lowercased().contains(q) || akaHit != nil {
                            let key = "\(a.id)/\(m.id)/\(p.id)/\(r.name)"
                            if seen.insert(key).inserted {
                                hits.append(SearchHit(id: key, route: route, animalName: a.name, animalIcon: a.icon,
                                                      partName: p.name(showStd), retailName: r.name,
                                                      matched: akaHit.map { "aka \($0)" } ?? ""))
                            }
                        }
                    }
                }
            }
        }
        return hits
    }
}

/// Global user settings backed by UserDefaults.
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var standard: CutStandard {
        didSet { defaults.set(standard.rawValue, forKey: "standard") }
    }
    @Published var tempUnit: TempUnit {
        didSet { defaults.set(tempUnit.rawValue, forKey: "tempUnit") }
    }
    @Published var weightUnit: WeightUnit {
        didSet { defaults.set(weightUnit.rawValue, forKey: "weightUnit") }
    }
    @Published var quizBest: Int {
        didSet { defaults.set(quizBest, forKey: "quizBest") }
    }
    @Published var look: ModelLook {
        didSet { defaults.set(look.rawValue, forKey: "look") }
    }

    init() {
        let d = UserDefaults.standard
        standard = CutStandard(rawValue: d.string(forKey: "standard") ?? "") ?? .CA
        tempUnit = TempUnit(rawValue: d.string(forKey: "tempUnit") ?? "") ?? .celsius
        weightUnit = WeightUnit(rawValue: d.string(forKey: "weightUnit") ?? "") ?? .lb
        quizBest = d.integer(forKey: "quizBest")
        look = ModelLook(rawValue: d.string(forKey: "look") ?? "") ?? .real
    }
}
