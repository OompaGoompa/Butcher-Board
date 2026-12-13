import SwiftUI

// MARK: - Cutting test model

struct CutLine: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var weight: String = ""
    var price: String = ""
}

struct CuttingTest: Codable, Identifiable, Hashable {
    var id = UUID()
    var created = Date()
    var title: String = ""
    var animalId: String
    var mapId: String
    var partId: String
    var unit: String
    var initialWeight: String = ""
    var costPrice: String = ""
    var cuts: [CutLine] = []
    var kebabWeight: String = ""
    var kebabPrice: String = ""
    var minceWeight: String = ""
    var mincePrice: String = ""
    var fatWeight: String = ""
    var boneWeight: String = ""
    var targetGP: String = "30"
    var notes: String = ""

    var initial: Double { parseNumber(initialWeight) }
    var cost: Double { initial * parseNumber(costPrice) }
    var cutsWeight: Double { cuts.reduce(0) { $0 + parseNumber($1.weight) } }
    var kebab: Double { parseNumber(kebabWeight) }
    var mince: Double { parseNumber(minceWeight) }
    var fat: Double { parseNumber(fatWeight) }
    var bone: Double { parseNumber(boneWeight) }
    var saleable: Double { cutsWeight + kebab + mince }
    /// What went missing on the block: moisture, sawdust and scraps that weren't weighed.
    var loss: Double { initial - saleable - fat - bone }
    var sales: Double {
        cuts.reduce(0) { $0 + parseNumber($1.weight) * parseNumber($1.price) }
            + kebab * parseNumber(kebabPrice) + mince * parseNumber(mincePrice)
    }
    var gp: Double { sales - cost }
    var gpPercent: Double { sales > 0 ? gp / sales * 100 : 0 }
    var markup: Double { cost > 0 ? gp / cost * 100 : 0 }
    var yieldPercent: Double { pct(saleable) }
    func pct(_ w: Double) -> Double { initial > 0 ? w / initial * 100 : 0 }
    /// What each unit of saleable meat really cost once trim and bone are paid for.
    var trueCost: Double { saleable > 0 ? cost / saleable : 0 }
    var target: Double { min(max(parseNumber(targetGP), 0), 95) }
    /// Average selling price per unit of saleable meat needed to hit the target GP.
    var neededAverage: Double { saleable > 0 ? cost / (1 - target / 100) / saleable : 0 }
    var averagePrice: Double { saleable > 0 ? sales / saleable : 0 }
}

final class CuttingTestStore: ObservableObject {
    @Published private(set) var tests: [CuttingTest] = []
    private let url: URL

    init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cutting-tests.json")
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let t = try? dec.decode([CuttingTest].self, from: data) { tests = t }
    }

    func upsert(_ t: CuttingTest) {
        if let i = tests.firstIndex(where: { $0.id == t.id }) { tests[i] = t } else { tests.insert(t, at: 0) }
        save()
    }

    func delete(_ t: CuttingTest) {
        tests.removeAll { $0.id == t.id }
        save()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = .prettyPrinted
        if let d = try? enc.encode(tests) { try? d.write(to: url, options: .atomic) }
    }
}

// MARK: - Apprentice home

struct ApprenticeHomeView: View {
    @EnvironmentObject var tests: CuttingTestStore
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        List {
            Section {
                NavigationLink(value: MoreRoute.cutTest) {
                    Label("New cutting test", systemImage: "plus.circle.fill").foregroundStyle(Theme.accent)
                }
                NavigationLink(value: MoreRoute.gp) {
                    Label("GP calculator", systemImage: "percent")
                }
                NavigationLink(value: MoreRoute.valueCuts) {
                    Label("Value cuts", systemImage: "star.circle")
                }
            } footer: {
                Text("A cutting test shows what a primal really makes: weigh it, cut it, weigh every pile (steaks, kebab meat, mince, fat and bone) and see your yield and gross profit.")
            }
            if !tests.tests.isEmpty {
                Section("Your tests") {
                    ForEach(tests.tests) { t in
                        NavigationLink(value: t) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(content.animal(t.animalId)?.icon ?? "") \(t.title)").foregroundStyle(.primary)
                                HStack(spacing: 12) {
                                    Text("Yield \(fmtNum(t.yieldPercent, 1))%")
                                    Text("GP \(fmtNum(t.gpPercent, 1))%")
                                        .foregroundStyle(t.gpPercent >= t.target ? Color.green : Theme.accent)
                                    Text(t.created.formatted(date: .abbreviated, time: .omitted))
                                }
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { idx in idx.map { tests.tests[$0] }.forEach(tests.delete) }
                }
            }
        }
        .navigationTitle("Apprentice")
    }
}

// MARK: - Cutting test editor

struct CuttingTestView: View {
    @State var test: CuttingTest
    @EnvironmentObject var store: CuttingTestStore
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var saved = false

    init(test: CuttingTest) { _test = State(initialValue: test) }

    private var animal: Animal? { content.animal(test.animalId) }
    private var map: CutMap? { animal?.map(id: test.mapId) }
    private var part: Part? { map?.parts.first { $0.id == test.partId } }
    private var u: String { test.unit }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section("What you're cutting") {
                Picker("Animal", selection: $test.animalId) {
                    ForEach(content.animals) { Text("\($0.icon) \($0.name)").tag($0.id) }
                }
                if let m = map {
                    Picker("Primal", selection: $test.partId) {
                        ForEach(m.parts) { Text($0.name(settings.standard)).tag($0.id) }
                    }
                }
                TextField("Name (optional)", text: $test.title)
            }
            Section {
                field("Initial weight", $test.initialWeight, u)
                field("Cost price", $test.costPrice, "/\(u)")
                if test.cost > 0 { resultRow("Cost of the primal", fmtMoney(test.cost)) }
            } header: {
                Text("Before you cut")
            } footer: {
                Text("Weigh the primal as it came in. Cost price is what you paid per \(u).")
            }
            Section {
                ForEach($test.cuts) { $line in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Cut name", text: $line.name).font(.body.weight(.medium))
                        HStack {
                            TextField("Weight", text: $line.weight).keyboardType(.decimalPad)
                            Text(u).foregroundStyle(.secondary)
                            Divider()
                            TextField("Sell price", text: $line.price).keyboardType(.decimalPad)
                            Text("/\(u)").foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { test.cuts.remove(atOffsets: $0) }
                Button { test.cuts.append(CutLine(name: "")) } label: { Label("Add a cut", systemImage: "plus") }
            } header: {
                Text("Cuts")
            } footer: {
                Text("Leave a cut blank or swipe it away if you didn't make it. Sell prices before tax.")
            }
            Section {
                pair("Kebab meat", $test.kebabWeight, $test.kebabPrice)
                pair("Mince / trim", $test.minceWeight, $test.mincePrice)
                field("Fat (waste)", $test.fatWeight, u)
                field("Bone", $test.boneWeight, u)
            } header: {
                Text("Trim")
            } footer: {
                Text("Kebab meat and mince are saleable trim. Fat and bone are weighed but not sold here.")
            }
            if test.initial > 0 {
                Section("Where the weight went") {
                    WeightBar(test: test)
                    pctRow("Cuts", test.cutsWeight)
                    pctRow("Kebab meat", test.kebab)
                    pctRow("Mince / trim", test.mince)
                    pctRow("Fat", test.fat)
                    pctRow("Bone", test.bone)
                    pctRow(test.loss >= 0 ? "Cutting loss" : "Over by", abs(test.loss))
                    if test.loss < 0 {
                        Label("The piles weigh more than the primal. Check your weights.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    resultRow("Saleable yield", "\(fmtNum(test.yieldPercent, 1))%", strong: true)
                }
                .id("weight")
                Section("Money") {
                    resultRow("Sales value", fmtMoney(test.sales))
                    resultRow("Cost", fmtMoney(test.cost))
                    resultRow("Gross profit", fmtMoney(test.gp), strong: true)
                    resultRow("GP", "\(fmtNum(test.gpPercent, 1))%", strong: true)
                    resultRow("Markup on cost", "\(fmtNum(test.markup, 1))%")
                    resultRow("True cost per \(u) sold", fmtMoney(test.trueCost))
                    resultRow("Average sell price per \(u)", fmtMoney(test.averagePrice))
                }
                .id("money")
                Section {
                    field("Target GP", $test.targetGP, "%")
                    resultRow("Average price needed per \(u)", fmtMoney(test.neededAverage))
                    if test.sales > 0 {
                        let ok = test.gpPercent >= test.target
                        Label(ok ? "This test hits your target." : "This test is under your target. Raise prices, cut more steaks, or cut less into mince.",
                              systemImage: ok ? "checkmark.circle.fill" : "arrow.up.circle")
                            .font(.subheadline).foregroundStyle(ok ? Color.green : Theme.accent)
                    }
                } header: {
                    Text("Target")
                } footer: {
                    Text("GP % is gross profit divided by sales. The needed price is what each \(u) of saleable meat has to sell for, on average, to reach the target.")
                }
            }
            Section("Notes") {
                TextField("Notes", text: $test.notes, axis: .vertical).lineLimit(2...6)
            }
        }
        .onAppear {
            if let id = LaunchArgs.value("-scrollTo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(id, anchor: .top) }
            }
        }
        }
        .navigationTitle(test.title.isEmpty ? "Cutting test" : test.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(saved ? "Saved" : "Save") { save() }.disabled(test.initial <= 0)
            }
        }
        .onChange(of: test.animalId) { _, id in
            if let a = content.animal(id) {
                let m = a.map(for: settings.standard)
                test.mapId = m.id
                test.partId = m.parts.first?.id ?? ""
                prefill()
            }
        }
        .onChange(of: test.partId) { _, _ in prefill() }
        .onChange(of: test) { _, _ in saved = false }
        .onDisappear { if test.initial > 0 { save() } }
    }

    private func save() {
        if test.title.isEmpty, let a = animal, let p = part {
            test.title = "\(a.name) \(p.name(settings.standard).lowercased())"
        }
        store.upsert(test)
        saved = true
    }

    /// Fills in the cut names for the chosen primal while nothing has been weighed yet.
    private func prefill() {
        guard test.cuts.allSatisfy({ $0.weight.isEmpty && $0.price.isEmpty }), let p = part else { return }
        test.cuts = p.retail.filter { $0.made == nil }.map { CutLine(name: $0.name) }
    }

    private func field(_ label: String, _ text: Binding<String>, _ suffix: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            Text(suffix).foregroundStyle(.secondary).frame(minWidth: 36, alignment: .leading)
        }
    }

    private func pair(_ label: String, _ w: Binding<String>, _ p: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
            HStack {
                TextField("Weight", text: w).keyboardType(.decimalPad)
                Text(u).foregroundStyle(.secondary)
                Divider()
                TextField("Sell price", text: p).keyboardType(.decimalPad)
                Text("/\(u)").foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
    }

    private func pctRow(_ label: String, _ w: Double) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text("\(fmtNum(w)) \(u)").foregroundStyle(.secondary)
            Text("\(fmtNum(test.pct(w), 1))%").frame(width: 64, alignment: .trailing)
        }
        .font(.subheadline.monospacedDigit())
    }
}

/// A single bar split into the piles the primal was cut into.
struct WeightBar: View {
    let test: CuttingTest

    struct Slice: Identifiable {
        let name: String
        let weight: Double
        let color: Color
        var id: String { name }
    }

    var body: some View {
        let parts: [Slice] = [
            Slice(name: "Cuts", weight: test.cutsWeight, color: Theme.accent),
            Slice(name: "Kebab", weight: test.kebab, color: .orange),
            Slice(name: "Mince", weight: test.mince, color: .pink),
            Slice(name: "Fat", weight: test.fat, color: Color(white: 0.85)),
            Slice(name: "Bone", weight: test.bone, color: Color(white: 0.6)),
            Slice(name: "Loss", weight: max(test.loss, 0), color: Color(white: 0.35))
        ].filter { $0.weight > 0 }
        let total = max(parts.reduce(0) { $0 + $1.weight }, 0.0001)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 1) {
                    ForEach(parts) { p in
                        Rectangle().fill(p.color).frame(width: max(g.size.width * p.weight / total - 1, 1))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 18)
            HStack(spacing: 10) {
                ForEach(parts) { p in
                    HStack(spacing: 4) {
                        Circle().fill(p.color).frame(width: 8, height: 8)
                        Text(p.name)
                    }
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

extension CuttingTest {
    static func new(content: ContentStore, settings: AppSettings) -> CuttingTest {
        let a = content.animal("beef") ?? content.animals[0]
        let m = a.map(for: settings.standard)
        let p = m.parts.first
        var t = CuttingTest(animalId: a.id, mapId: m.id, partId: p?.id ?? "", unit: settings.weightUnit.rawValue)
        t.cuts = (p?.retail ?? []).filter { $0.made == nil }.map { CutLine(name: $0.name) }
        return t
    }

    /// A filled-in example, used for screenshots.
    static func demo(content: ContentStore, settings: AppSettings) -> CuttingTest {
        let a = content.animal("beef") ?? content.animals[0]
        let m = a.map(id: "na") ?? a.map(for: settings.standard)
        var t = CuttingTest(animalId: a.id, mapId: m.id, partId: "sirloin", unit: "lb")
        t.title = "Beef sirloin"
        t.initialWeight = "20"
        t.costPrice = "7.50"
        t.cuts = [
            CutLine(name: "Top sirloin steak", weight: "9.4", price: "16.99"),
            CutLine(name: "Top sirloin cap", weight: "2.1", price: "14.99"),
            CutLine(name: "Tri-tip", weight: "1.8", price: "12.99"),
            CutLine(name: "Bottom sirloin ball tip", weight: "1.4", price: "9.99"),
            CutLine(name: "Bottom sirloin flap", weight: "1.1", price: "11.99")
        ]
        t.kebabWeight = "1.3"; t.kebabPrice = "10.99"
        t.minceWeight = "0.9"; t.mincePrice = "6.99"
        t.fatWeight = "1.4"; t.boneWeight = "0"
        return t
    }
}

// MARK: - GP calculator

struct GPCalculatorView: View {
    @State private var mode = 0
    @State private var costText = ""
    @State private var sellText = ""
    @State private var targetText = "30"
    @State private var taxIncluded = false
    @State private var taxText = "5"

    private var cost: Double { parseNumber(costText) }
    private var tax: Double { taxIncluded ? parseNumber(taxText) : 0 }

    var body: some View {
        Form {
            Picker("", selection: $mode) {
                Text("Find my GP").tag(0)
                Text("Find a price").tag(1)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            Section {
                field("Cost price", $costText)
                if mode == 0 {
                    field(taxIncluded ? "Sell price (incl. tax)" : "Sell price", $sellText)
                } else {
                    field("Target GP", $targetText, suffix: "%")
                }
                Toggle("Sell price includes tax", isOn: $taxIncluded)
                if taxIncluded { field("Tax rate", $taxText, suffix: "%") }
            } footer: {
                Text("Use the same unit for both prices (per kg, per lb or per pack). GP is worked out on the price before tax.")
            }

            if mode == 0 {
                let sellGross = parseNumber(sellText)
                let sell = sellGross / (1 + tax / 100)
                if cost > 0 && sell > 0 {
                    Section("Result") {
                        if taxIncluded { resultRow("Sell price before tax", fmtMoney(sell)) }
                        resultRow("Gross profit", fmtMoney(sell - cost), strong: true)
                        resultRow("GP", "\(fmtNum((sell - cost) / sell * 100, 1))%", strong: true)
                        resultRow("Markup on cost", "\(fmtNum((sell - cost) / cost * 100, 1))%")
                    }
                }
            } else {
                let t = min(max(parseNumber(targetText), 0), 95)
                if cost > 0 {
                    let sell = cost / (1 - t / 100)
                    Section("Result") {
                        resultRow("Sell price before tax", fmtMoney(sell), strong: true)
                        if taxIncluded { resultRow("Sell price with tax", fmtMoney(sell * (1 + tax / 100)), strong: true) }
                        resultRow("Gross profit", fmtMoney(sell - cost))
                        resultRow("Markup on cost", "\(fmtNum((sell - cost) / cost * 100, 1))%")
                    }
                }
            }

            Section {
                ForEach([20.0, 25, 30, 35, 40, 45, 50], id: \.self) { g in
                    HStack {
                        Text("\(Int(g))% GP")
                        Spacer()
                        Text("cost × \(fmtNum(1 / (1 - g / 100), 3))").monospacedDigit()
                        Text("\(fmtNum(g / (100 - g) * 100, 0))% markup").foregroundStyle(.secondary)
                            .frame(width: 110, alignment: .trailing)
                    }
                    .font(.subheadline)
                }
            } header: {
                Text("Quick table")
            } footer: {
                Text("GP and markup are not the same: 30% GP means 30% of the sell price is profit, which is a 43% markup on cost. Dividing cost by (1 − GP) gives the sell price.")
            }
        }
        .navigationTitle("GP calculator")
        .onAppear {
            if LaunchArgs.has("-demo") && costText.isEmpty { costText = "7.50"; sellText = "11.99" }
        }
    }

    private func field(_ label: String, _ text: Binding<String>, suffix: String = "") -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
        }
    }
}
