import SwiftUI
import UniformTypeIdentifiers

enum MoreRoute: String, Hashable {
    case quiz, quizRun, sheets, yield, tools, settings, apprentice, cutTest, gp, valueCuts
}

struct MoreView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Practice") {
                    NavigationLink(value: MoreRoute.quiz) { Label("Quiz", systemImage: "questionmark.circle") }
                    NavigationLink(value: MoreRoute.apprentice) { Label("Apprentice mode", systemImage: "graduationcap") }
                }
                Section("Planning") {
                    NavigationLink(value: MoreRoute.sheets) { Label("Cut sheets", systemImage: "doc.text") }
                    NavigationLink(value: MoreRoute.yield) { Label("Yield calculator", systemImage: "scalemass") }
                    NavigationLink(value: MoreRoute.gp) { Label("GP calculator", systemImage: "percent") }
                }
                Section("Reference") {
                    NavigationLink(value: MoreRoute.valueCuts) { Label("Value cuts", systemImage: "star.circle") }
                    NavigationLink(value: MoreRoute.tools) { Label("Knives & tools", systemImage: "wrench.and.screwdriver") }
                }
                Section {
                    NavigationLink(value: MoreRoute.settings) { Label("Settings & backup", systemImage: "gearshape") }
                }
            }
            .navigationTitle("More")
            .navigationDestination(for: MoreRoute.self) { r in
                switch r {
                case .quiz: QuizHomeView()
                case .quizRun: QuizView(animalId: nil, count: 10)
                case .sheets: CutSheetListView()
                case .yield: YieldCalculatorView()
                case .tools: ToolsGuideView()
                case .settings: SettingsView()
                case .apprentice: ApprenticeHomeView()
                case .cutTest: CuttingTestView(test: LaunchArgs.has("-demo")
                    ? CuttingTest.demo(content: content, settings: settings)
                    : CuttingTest.new(content: content, settings: settings))
                case .gp: GPCalculatorView()
                case .valueCuts: ValueCutsView()
                }
            }
            .navigationDestination(for: CuttingTest.self) { CuttingTestView(test: $0) }
            .navigationDestination(for: ValueCut.self) { ValueCutDetailView(cut: $0) }
            .navigationDestination(for: PartRoute.self) { PartDetailView(route: $0) }
            .navigationDestination(for: Animal.self) { AnimalViewerView(animal: $0) }
            .onAppear {
                if path.isEmpty, let r = LaunchArgs.value("-more").flatMap(MoreRoute.init(rawValue:)) {
                    path.append(r)
                    if r == .valueCuts, let id = LaunchArgs.value("-valueCut"),
                       let c = ValueCutsFile.shared.cuts.first(where: { $0.id == id }) { path.append(c) }
                }
            }
        }
    }
}

// MARK: - Cut sheets

struct CutSheetListView: View {
    @EnvironmentObject var sheets: CutSheetStore
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var editing: CutSheet?

    var body: some View {
        List {
            Section {
                Menu {
                    ForEach(content.animals) { a in
                        Button("\(a.icon) \(a.name)") {
                            editing = sheets.newSheet(animal: a, standard: settings.standard)
                        }
                    }
                } label: {
                    Label("New cut sheet", systemImage: "plus.circle.fill").foregroundStyle(Theme.accent)
                }
            } footer: {
                Text("Plan how an animal or side gets cut — steaks, roasts, grind — and share it with your butcher or keep it as a record.")
            }
            if !sheets.sheets.isEmpty {
                Section("Saved") {
                    ForEach(sheets.sheets) { s in
                        Button {
                            editing = s
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(content.animal(s.animalId)?.icon ?? "") \(s.title)").foregroundStyle(.primary)
                                Text("\(s.standard.flag) \(s.created.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { idx in idx.map { sheets.sheets[$0] }.forEach(sheets.delete) }
                }
            }
        }
        .navigationTitle("Cut sheets")
        .sheet(item: $editing) { s in
            if let a = content.animal(s.animalId) {
                CutSheetEditor(sheet: s, animal: a)
            }
        }
    }
}

struct CutSheetEditor: View {
    @State var sheet: CutSheet
    let animal: Animal
    @EnvironmentObject var sheets: CutSheetStore
    @Environment(\.dismiss) var dismiss

    private var map: CutMap { animal.map(id: sheet.mapId) ?? animal.map(for: sheet.standard) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sheet") {
                    TextField("Title", text: $sheet.title)
                    TextField("Hanging weight (optional)", text: $sheet.hangingWeight)
                    Picker("Ground packages", selection: $sheet.groundPackage) {
                        ForEach(CutSheetOptions.groundPackage, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Ground fat", selection: $sheet.groundFat) {
                        ForEach(CutSheetOptions.groundFat, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Wrap", selection: $sheet.wrap) {
                        ForEach(CutSheetOptions.wrap, id: \.self) { Text($0).tag($0) }
                    }
                }
                ForEach($sheet.entries) { $entry in
                    if let part = map.part(entry.partId) {
                        Section {
                            Picker("Process as", selection: $entry.processing) {
                                ForEach(Processing.allCases) { Text($0.rawValue).tag($0) }
                            }
                            if entry.processing == .steaks {
                                Picker("Thickness", selection: $entry.thickness) {
                                    ForEach(CutSheetOptions.thickness, id: \.self) { Text($0).tag($0) }
                                }
                                Stepper("Per package: \(entry.perPackage)", value: $entry.perPackage, in: 1...8)
                            }
                            if entry.processing == .roasts {
                                Picker("Roast size", selection: $entry.roastSize) {
                                    ForEach(CutSheetOptions.roastSize, id: \.self) { Text($0).tag($0) }
                                }
                            }
                            if entry.processing != .skip && entry.processing != .ground && entry.processing != .sausage {
                                Toggle("Boneless", isOn: $entry.boneless)
                            }
                            if entry.processing != .skip && entry.processing != .ground {
                                DisclosureGroup("Specific cuts (\(entry.keepCuts.count))") {
                                    ForEach(part.retail) { r in
                                        Toggle(r.name, isOn: Binding(
                                            get: { entry.keepCuts.contains(r.name) },
                                            set: { on in
                                                if on { entry.keepCuts.append(r.name) } else { entry.keepCuts.removeAll { $0 == r.name } }
                                            }))
                                    }
                                }
                            }
                            TextField("Notes", text: $entry.notes)
                        } header: {
                            HStack {
                                ColorDot(color: Palette.color(forPartIndex: map.index(of: part.id)), size: 9)
                                Text(part.name(sheet.standard))
                            }
                        }
                    }
                }
                Section("Notes") {
                    TextField("Anything else for the butcher", text: $sheet.notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section {
                    ShareLink(item: CutSheetStore.text(for: sheet, animal: animal)) {
                        Label("Share as text", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("\(animal.icon) Cut sheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { sheets.upsert(sheet); dismiss() }
                }
            }
        }
    }
}

// MARK: - Yield calculator

struct YieldCalculatorView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var animalId = "beef"
    @State private var weightText = ""
    @State private var lows: [Double] = []
    @State private var highs: [Double] = []
    @State private var priceText = ""

    private var animal: Animal? { content.animal(animalId) ?? content.animals.first }
    private var unit: String { settings.weightUnit.rawValue }

    var body: some View {
        Form {
            Section {
                Picker("Animal", selection: $animalId) {
                    ForEach(content.animals) { Text("\($0.icon) \($0.name)").tag($0.id) }
                }
                HStack {
                    TextField(animal?.yieldInfo.start ?? "Weight", text: $weightText)
                        .keyboardType(.decimalPad)
                    Picker("", selection: $settings.weightUnit) {
                        ForEach(WeightUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 110)
                }
            } header: {
                Text("Start with \(animal?.yieldInfo.start.lowercased() ?? "weight")")
            }

            if let a = animal, lows.count == a.yieldInfo.stages.count {
                let w = Double(weightText.replacingOccurrences(of: ",", with: ".")) ?? 0
                ForEach(Array(a.yieldInfo.stages.enumerated()), id: \.offset) { i, stage in
                    Section {
                        let r = range(upTo: i, weight: w)
                        HStack {
                            Text("Estimate")
                            Spacer()
                            Text(w > 0 ? "\(fmt(r.0))–\(fmt(r.1)) \(unit)" : "—").font(.headline.monospacedDigit())
                        }
                        HStack {
                            Text("Low \(Int(lows[i]))%").font(.caption).frame(width: 70, alignment: .leading)
                            Slider(value: $lows[i], in: 20...95, step: 1)
                        }
                        HStack {
                            Text("High \(Int(highs[i]))%").font(.caption).frame(width: 70, alignment: .leading)
                            Slider(value: $highs[i], in: 20...95, step: 1)
                        }
                        Text(stage.note).font(.caption).foregroundStyle(.secondary)
                    } header: {
                        Text(stage.label)
                    }
                }
                Section {
                    TextField("Total price paid (optional)", text: $priceText).keyboardType(.decimalPad)
                    let price = Double(priceText.replacingOccurrences(of: ",", with: ".")) ?? 0
                    let total = range(upTo: a.yieldInfo.stages.count - 1, weight: w)
                    if price > 0 && total.0 > 0 {
                        HStack {
                            Text("Cost per \(unit) of meat")
                            Spacer()
                            Text("$\(fmt(price / total.1, digits: 2))–$\(fmt(price / total.0, digits: 2))").font(.headline.monospacedDigit())
                        }
                    }
                } header: {
                    Text("Cost")
                } footer: {
                    Text("Typical ranges only — breed, finish, fat trim, bone-in vs boneless and shot damage all change real yields. Adjust the sliders to match your experience.")
                }
            }
        }
        .navigationTitle("Yield calculator")
        .onAppear {
            resetRanges()
            if weightText.isEmpty, let w = LaunchArgs.value("-weight") { weightText = w }
        }
        .onChange(of: animalId) { _ in resetRanges() }
    }

    private func resetRanges() {
        guard let a = animal else { return }
        lows = a.yieldInfo.stages.map { $0.pct[0] }
        highs = a.yieldInfo.stages.map { $0.pct.count > 1 ? $0.pct[1] : $0.pct[0] }
    }

    private func range(upTo i: Int, weight: Double) -> (Double, Double) {
        var lo = weight, hi = weight
        for k in 0...max(0, i) where k < lows.count {
            lo *= min(lows[k], highs[k]) / 100
            hi *= max(lows[k], highs[k]) / 100
        }
        return (lo, hi)
    }

    private func fmt(_ v: Double, digits: Int = 0) -> String {
        String(format: "%.\(digits)f", v)
    }
}

// MARK: - Tools guide

struct ToolsGuideView: View {
    @EnvironmentObject var content: ContentStore
    var body: some View {
        let tools = content.tools.tools
        let categories = tools.reduce(into: [String]()) { if !$0.contains($1.category) { $0.append($1.category) } }
        List {
            ForEach(categories, id: \.self) { cat in
                Section(cat) {
                    ForEach(tools.filter { $0.category == cat }) { t in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(t.use).font(.subheadline)
                                if !t.care.isEmpty {
                                    Label(t.care, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(t.name, systemImage: t.icon).font(.body.weight(.medium))
                                Text(t.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Sharpening & honing") {
                ForEach(content.tools.sharpening, id: \.self) { tip in
                    Label(tip, systemImage: "checkmark").font(.subheadline)
                }
            }
        }
        .navigationTitle("Knives & tools")
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore
    @EnvironmentObject var sheets: CutSheetStore
    @State private var backupURL: URL?
    @State private var working = false
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Picker("Cut names", selection: $settings.standard) {
                    ForEach(CutStandard.allCases) { Text("\($0.flag) \($0.label)").tag($0) }
                }
                Picker("3D look", selection: $settings.look) {
                    ForEach(ModelLook.allCases) { Text($0.label).tag($0) }
                }
                Picker("Temperature", selection: $settings.tempUnit) {
                    ForEach(TempUnit.allCases) { Text($0.symbol).tag($0) }
                }
                Picker("Weight", selection: $settings.weightUnit) {
                    ForEach(WeightUnit.allCases) { Text($0.rawValue).tag($0) }
                }
            } header: {
                Text("Preferences")
            } footer: {
                Text("Canada and the US share primal lines with different names (e.g. hip vs round). The UK uses different lines, so its 3D map changes too.")
            }

            Section {
                LabeledContent("Photos & videos", value: "\(media.items.count)")
                LabeledContent("Cut sheets", value: "\(sheets.sheets.count)")
                Button {
                    working = true
                    DispatchQueue.global(qos: .userInitiated).async {
                        let data = sheets.encoded()
                        let result = Result { try media.makeBackup(cutSheets: data) }
                        DispatchQueue.main.async {
                            working = false
                            switch result {
                            case .success(let url): backupURL = url
                            case .failure(let e): message = "Backup failed: \(e.localizedDescription)"
                            }
                        }
                    }
                } label: {
                    HStack {
                        Label("Create backup file", systemImage: "externaldrive.badge.plus")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working)
                if let backupURL {
                    ShareLink(item: backupURL) {
                        Label("Save or share \(backupURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    importing = true
                } label: {
                    Label("Restore from backup", systemImage: "arrow.down.doc")
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Your media stays on this phone. A backup bundles every photo, video, note and cut sheet into one file you can save to Files, iCloud Drive or a computer. Large videos make big backups. Media is also visible in the Files app under On My iPhone › Butcher Board.")
            }

            Section("About") {
                Text("Butcher Board is a learning aid. 3D models are stylized, and cut lines are approximate. Always follow your instructor, workplace procedures and local food safety rules.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Settings & backup")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .item]) { result in
            switch result {
            case .success(let url):
                do {
                    let r = try media.restore(from: url)
                    if let d = r.cutSheets { sheets.merge(from: d) }
                    message = "Restored \(r.added) item(s)."
                } catch {
                    message = "Couldn't read that backup: \(error.localizedDescription)"
                }
            case .failure(let e):
                message = e.localizedDescription
            }
        }
        .alert("Backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }
}
