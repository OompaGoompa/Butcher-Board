import SwiftUI

struct ValueCut: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let aka: [String]
    let animal: String
    let map: String
    let part: String
    let retail: String
    let muscle: String
    let otherwise: String
    let how: [String]
    let why: String
    let cook: String
}

struct ValueCutsFile: Codable {
    let intro: String
    let cuts: [ValueCut]

    static let shared: ValueCutsFile = {
        guard let url = Bundle.main.url(forResource: "valuecuts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let f = try? JSONDecoder().decode(ValueCutsFile.self, from: data) else {
            return ValueCutsFile(intro: "", cuts: [])
        }
        return f
    }()
}

/// Parses a typed number, accepting a comma as the decimal mark.
func parseNumber(_ s: String) -> Double {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
}

func fmtMoney(_ v: Double) -> String {
    v.formatted(.currency(code: Locale.current.currency?.identifier ?? "CAD"))
}

func fmtNum(_ v: Double, _ digits: Int = 2) -> String {
    v.formatted(.number.precision(.fractionLength(0...digits)))
}

struct ValueCutsView: View {
    @EnvironmentObject var content: ContentStore
    private let file = ValueCutsFile.shared

    var body: some View {
        List {
            Section {
                Text(file.intro).font(.subheadline)
            }
            ForEach(["beef", "pork"], id: \.self) { a in
                let cuts = file.cuts.filter { $0.animal == a }
                if !cuts.isEmpty {
                    Section(content.animal(a).map { "\($0.icon) \($0.name)" } ?? a) {
                        ForEach(cuts) { c in
                            NavigationLink(value: c) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.name).font(.body.weight(.semibold))
                                    HStack(spacing: 4) {
                                        Text(c.otherwise).strikethrough(color: .secondary)
                                        Image(systemName: "arrow.right")
                                        Text("sold as its own cut").foregroundStyle(Theme.accent)
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Value cuts")
    }
}

struct ValueCutDetailView: View {
    let cut: ValueCut
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var weightText = ""
    @State private var steakText = ""
    @State private var otherText = ""
    @State private var minutesText = ""
    @State private var wageText = ""

    private var unit: String { settings.weightUnit.rawValue }
    private var animal: Animal? { content.animal(cut.animal) }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(cut.name).font(.title2.weight(.bold))
                    if !cut.aka.isEmpty {
                        Text("Also: " + cut.aka.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Muscle") { Text(cut.muscle).multilineTextAlignment(.trailing) }
                LabeledContent("Usually ends up as") { Text(cut.otherwise).multilineTextAlignment(.trailing) }
                if let a = animal, let part = a.map(id: cut.map)?.parts.first(where: { $0.id == cut.part }) {
                    NavigationLink(value: PartRoute(animalId: a.id, mapId: cut.map, partId: cut.part)) {
                        Label("See it on the \(a.name.lowercased()) \(part.name(settings.standard).lowercased())", systemImage: "cube.transparent")
                    }
                }
            }
            Section("Why it earns more") {
                Text(cut.why).font(.subheadline)
            }
            Section("How to seam it out") {
                ForEach(Array(cut.how.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(Circle().fill(Theme.accent))
                        Text(step).font(.subheadline)
                    }
                }
            }
            Section("Cook it") {
                Label(cut.cook, systemImage: "flame").font(.subheadline)
            }
            Section {
                row("Weight of the cut", $weightText, unit)
                row("Price as \(cut.name.lowercased())", $steakText, "/\(unit)")
                row("Price as \(cut.otherwise.lowercased())", $otherText, "/\(unit)")
                row("Extra time to seam it", $minutesText, "min")
                row("Labour cost", $wageText, "/hour")
                let w = parseNumber(weightText)
                let gain = w * (parseNumber(steakText) - parseNumber(otherText))
                let labour = parseNumber(minutesText) / 60 * parseNumber(wageText)
                if w > 0 && parseNumber(steakText) > 0 {
                    resultRow("Extra sales", fmtMoney(gain))
                    if labour > 0 { resultRow("Less labour", "−" + fmtMoney(labour)) }
                    resultRow("Extra profit", fmtMoney(gain - labour), strong: true)
                }
            } header: {
                Text("What it's worth to you")
            } footer: {
                Text("Use your own shop's prices. The extra profit is the difference between selling the weight as \(cut.name.lowercased()) and selling it as \(cut.otherwise.lowercased()), less the time it takes.")
            }
            .id("calc")
        }
        .onAppear {
            if let id = LaunchArgs.value("-scrollTo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(id, anchor: .top) }
            }
        }
        }
        .navigationTitle(cut.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if LaunchArgs.has("-demo") && weightText.isEmpty {
                weightText = "2.5"; steakText = "17.99"; otherText = "6.99"; minutesText = "5"; wageText = "24"
            }
        }
    }

    private func row(_ label: String, _ text: Binding<String>, _ suffix: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            Text(suffix).foregroundStyle(.secondary).frame(minWidth: 44, alignment: .leading)
        }
    }
}

func resultRow(_ label: String, _ value: String, strong: Bool = false) -> some View {
    HStack {
        Text(label).font(strong ? .headline : .body)
        Spacer()
        Text(value).font((strong ? Font.headline : Font.body).monospacedDigit())
            .foregroundStyle(strong ? Theme.accent : .primary)
    }
}
