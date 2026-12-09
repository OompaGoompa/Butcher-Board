import Foundation
import SwiftUI

enum Processing: String, Codable, CaseIterable, Identifiable {
    case steaks = "Steaks / chops"
    case roasts = "Roasts"
    case ground = "Ground / mince"
    case stew = "Stew / cubes"
    case sausage = "Sausage"
    case jerky = "Jerky / strips"
    case whole = "Leave whole"
    case skip = "Don't keep"
    var id: String { rawValue }
}

struct CutSheetEntry: Codable, Identifiable, Hashable {
    var partId: String
    var processing: Processing
    var boneless: Bool = false
    var thickness: String = "1 in / 25 mm"
    var roastSize: String = "2–3 lb / 1–1.5 kg"
    var perPackage: Int = 2
    var keepCuts: [String] = []
    var notes: String = ""
    var id: String { partId }
}

struct CutSheet: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var animalId: String
    var mapId: String
    var standard: CutStandard
    var created = Date()
    var hangingWeight: String = ""
    var groundPackage: String = "1 lb / 454 g"
    var groundFat: String = "Medium (85/15)"
    var wrap: String = "Vacuum sealed"
    var notes: String = ""
    var entries: [CutSheetEntry]
}

enum CutSheetOptions {
    static let thickness = ["½ in / 13 mm", "¾ in / 19 mm", "1 in / 25 mm", "1¼ in / 32 mm", "1½ in / 38 mm", "2 in / 50 mm"]
    static let roastSize = ["1–2 lb / 0.5–1 kg", "2–3 lb / 1–1.5 kg", "3–4 lb / 1.5–2 kg", "4+ lb / 2+ kg"]
    static let groundPackage = ["½ lb / 227 g", "1 lb / 454 g", "2 lb / 907 g", "500 g", "1 kg"]
    static let groundFat = ["Lean (90/10)", "Medium (85/15)", "Regular (80/20)", "Add 10% pork fat", "Add 20% pork fat", "No added fat"]
    static let wrap = ["Vacuum sealed", "Butcher paper", "Plastic + paper"]

    static func defaultProcessing(for part: Part) -> Processing {
        switch part.tenderness {
        case 5: return .steaks
        case 4: return .steaks
        case 3: return .roasts
        default:
            if part.methods.contains("Grind") { return .ground }
            if part.methods.contains("Stew") || part.methods.contains("Braise") { return .stew }
            return .ground
        }
    }
}

final class CutSheetStore: ObservableObject {
    @Published private(set) var sheets: [CutSheet] = []
    private let url: URL

    init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cut-sheets.json")
        if let data = try? Data(contentsOf: url) { sheets = Self.decode(data) ?? [] }
    }

    static func decode(_ data: Data) -> [CutSheet]? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode([CutSheet].self, from: data)
    }

    func encoded() -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = .prettyPrinted
        return try? enc.encode(sheets)
    }

    func newSheet(animal: Animal, standard: CutStandard) -> CutSheet {
        let map = animal.map(for: standard)
        let entries = map.parts.map { CutSheetEntry(partId: $0.id, processing: CutSheetOptions.defaultProcessing(for: $0)) }
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        return CutSheet(title: "\(animal.name) — \(fmt.string(from: Date()))", animalId: animal.id, mapId: map.id,
                        standard: standard, entries: entries)
    }

    func upsert(_ sheet: CutSheet) {
        if let i = sheets.firstIndex(where: { $0.id == sheet.id }) { sheets[i] = sheet } else { sheets.insert(sheet, at: 0) }
        save()
    }

    func delete(_ sheet: CutSheet) {
        sheets.removeAll { $0.id == sheet.id }
        save()
    }

    func merge(from data: Data) {
        guard let incoming = Self.decode(data) else { return }
        let ids = Set(sheets.map(\.id))
        sheets.append(contentsOf: incoming.filter { !ids.contains($0.id) })
        save()
    }

    private func save() {
        if let d = encoded() { try? d.write(to: url, options: .atomic) }
    }

    static func text(for sheet: CutSheet, animal: Animal) -> String {
        guard let map = animal.map(id: sheet.mapId) else { return sheet.title }
        var lines: [String] = []
        lines.append("CUT SHEET — \(sheet.title)")
        lines.append("Animal: \(animal.name)  •  Cut names: \(sheet.standard.label)")
        if !sheet.hangingWeight.isEmpty { lines.append("Hanging weight: \(sheet.hangingWeight)") }
        lines.append("Ground: \(sheet.groundPackage) packages, \(sheet.groundFat)")
        lines.append("Wrap: \(sheet.wrap)")
        lines.append("")
        for e in sheet.entries {
            guard let p = map.part(e.partId) else { continue }
            var line = "• \(p.name(sheet.standard)): \(e.processing.rawValue)"
            switch e.processing {
            case .steaks: line += " — \(e.thickness), \(e.perPackage) per pack"
            case .roasts: line += " — \(e.roastSize)"
            default: break
            }
            if e.processing != .skip && e.processing != .ground && e.processing != .sausage {
                line += e.boneless ? ", boneless" : ", bone-in"
            }
            lines.append(line)
            if !e.keepCuts.isEmpty { lines.append("    Cuts: \(e.keepCuts.joined(separator: ", "))") }
            if !e.notes.isEmpty { lines.append("    Note: \(e.notes)") }
        }
        if !sheet.notes.isEmpty {
            lines.append("")
            lines.append("Notes: \(sheet.notes)")
        }
        lines.append("")
        lines.append("Made with Butcher Board")
        return lines.joined(separator: "\n")
    }
}
