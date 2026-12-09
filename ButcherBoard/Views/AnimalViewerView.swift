import SwiftUI

struct AnimalViewerView: View {
    let animal: Animal
    var startQuiz = false

    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore

    @State private var selected: String?
    @State private var xray = false
    @State private var bones = false
    @State private var fat = false
    @State private var explode: Double = 0
    @State private var showExplode = false
    @State private var breakdownIndex: Int?
    @State private var resetToken = 0
    @State private var toast: String?
    @State private var showInfo = false
    @State private var quiz: TapQuiz?
    @State private var flash: String?
    @State private var flashGood = true

    private var map: CutMap { animal.map(for: settings.standard) }

    private var internalParts: Set<String> {
        Set(animal.shapes.filter { $0.isInternal ?? false }.compactMap { map.slots[$0.slot] })
    }

    private var sceneState: SceneState {
        var st = SceneState(animalId: animal.id, mapId: map.id)
        st.selected = selected
        st.xray = xray
        st.bones = bones
        st.fat = fat
        st.explode = explode
        st.resetToken = resetToken
        st.flash = flash
        st.flashGood = flashGood
        if let i = breakdownIndex, i < map.breakdown.count {
            var past = Set<String>()
            for k in 0..<i { past.formUnion(map.breakdown[k].remove) }
            st.removedPast = past
            st.removedNow = Set(map.breakdown[i].remove)
            st.highlighted = Set(map.breakdown[i].highlight)
        }
        if let q = quiz, let t = q.revealTarget { st.highlighted = [t] }
        return st
    }

    var body: some View {
        ZStack {
            AnimalSceneView(animal: animal, map: map, state: sceneState) { result in
                handleTap(result)
            }
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 8) {
                controls
                if showExplode {
                    HStack {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Slider(value: $explode, in: 0...1)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal)
                }
                Spacer()
                if let toast {
                    Text(toast)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.opacity)
                }
                bottomPanel
            }
        }
        .navigationTitle(animal.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showInfo = true } label: { Image(systemName: "info.circle") }
                StandardMenu()
            }
        }
        .sheet(isPresented: $showInfo) { AnimalInfoSheet(animal: animal, map: map) }
        .onChange(of: settings.standard) { _ in
            selected = nil
            breakdownIndex = nil
            quiz = nil
        }
        .onAppear {
            if startQuiz && quiz == nil { beginQuiz() }
            if let pid = LaunchArgs.value("-selectPart") { selected = pid }
            if LaunchArgs.has("-xray") { xray = true }
            if LaunchArgs.has("-bones") { bones = true }
            if LaunchArgs.has("-fat") { fat = true }
            if LaunchArgs.has("-explode") { showExplode = true; explode = 0.7 }
            if let b = LaunchArgs.value("-breakdown"), let i = Int(b) { breakdownIndex = i }
        }
        .animation(.easeInOut(duration: 0.2), value: toast)
        .animation(.easeInOut(duration: 0.2), value: showExplode)
    }

    // MARK: Controls

    private var controls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PillToggle(title: "X-ray", icon: "eye", isOn: xray) { xray.toggle() }
                PillToggle(title: "Bones", icon: "figure.stand", isOn: bones) { bones.toggle() }
                PillToggle(title: "Fat cap", icon: "square.3.layers.3d.top.filled", isOn: fat) { fat.toggle() }
                PillToggle(title: "Explode", icon: "arrow.up.left.and.arrow.down.right", isOn: showExplode) {
                    showExplode.toggle()
                    if !showExplode { explode = 0 } else if explode == 0 { explode = 0.6 }
                }
                PillToggle(title: "Breakdown", icon: "list.number", isOn: breakdownIndex != nil) {
                    quiz = nil
                    breakdownIndex = breakdownIndex == nil ? 0 : nil
                    selected = nil
                }
                PillToggle(title: "Quiz", icon: "questionmark.circle", isOn: quiz != nil) {
                    if quiz == nil { beginQuiz() } else { quiz = nil }
                }
                PillToggle(title: "Reset", icon: "arrow.counterclockwise", isOn: false) {
                    resetToken += 1
                    explode = 0
                    showExplode = false
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var bottomPanel: some View {
        Group {
            if let q = quiz {
                quizPanel(q)
            } else if let i = breakdownIndex {
                breakdownPanel(i)
            } else if let pid = selected, let part = map.part(pid) {
                selectedPanel(part)
            } else {
                idlePanel
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var idlePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tap a section, or pick a cut:")
                .font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(map.parts.enumerated()), id: \.element.id) { i, p in
                        Button {
                            select(p.id)
                        } label: {
                            HStack(spacing: 5) {
                                ColorDot(color: Palette.color(forPartIndex: i), size: 10)
                                Text(p.name(settings.standard)).font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.systemBackground).opacity(0.8), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func selectedPanel(_ part: Part) -> some View {
        let idx = map.index(of: part.id)
        let count = media.count(animal: animal.id, map: map.id, part: part.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                ColorDot(color: Palette.color(forPartIndex: idx), size: 14)
                Text(part.name(settings.standard)).font(.title3.weight(.bold))
                Spacer()
                Button { selected = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            }
            TendernessView(value: part.tenderness)
            Text(part.location).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(part.methods, id: \.self) { MethodChip(method: $0) } }
                }
                NavigationLink(value: PartRoute(animalId: animal.id, mapId: map.id, partId: part.id)) {
                    HStack(spacing: 4) {
                        if count > 0 { Label("\(count)", systemImage: "photo").labelStyle(.titleAndIcon) }
                        Text("Details")
                        Image(systemName: "chevron.right")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
                }
            }
        }
    }

    private func breakdownPanel(_ i: Int) -> some View {
        let steps = map.breakdown
        let step = steps[min(i, steps.count - 1)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Step \(i + 1) of \(steps.count)").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Button("Exit") { breakdownIndex = nil }.font(.caption.weight(.semibold))
            }
            Text(step.title).font(.headline)
            Text(step.detail).font(.footnote).fixedSize(horizontal: false, vertical: true)
            if !step.remove.isEmpty {
                Text("Coming off: " + step.remove.compactMap { map.part($0)?.name(settings.standard) }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    breakdownIndex = max(0, i - 1)
                } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(i == 0)
                Spacer()
                if i < steps.count - 1 {
                    Button {
                        breakdownIndex = i + 1
                    } label: { Label("Next", systemImage: "chevron.right").labelStyle(TrailingIconLabelStyle()) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Done") { breakdownIndex = nil }.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func quizPanel(_ q: TapQuiz) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quiz • \(min(q.round + 1, q.targets.count)) of \(q.targets.count)")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Text("Score \(q.score)").font(.caption.weight(.semibold))
                Button("End") { quiz = nil }.font(.caption.weight(.semibold))
            }
            if q.finished {
                Text("Done! \(q.score) / \(q.targets.count)").font(.title3.weight(.bold))
                Button("Play again") { beginQuiz() }.buttonStyle(.borderedProminent)
            } else if let t = map.part(q.currentTarget) {
                Text("Tap the \(t.name(settings.standard))").font(.title3.weight(.bold))
                if internalParts.contains(t.id) {
                    Text("Hint: it's inside — X-ray is on.").font(.caption).foregroundStyle(.secondary)
                }
                if let msg = q.message {
                    Text(msg).font(.footnote).foregroundStyle(q.lastCorrect ? Color.green : Color.red)
                }
            }
        }
    }

    // MARK: Actions

    private func select(_ id: String) {
        selected = (selected == id) ? nil : id
    }

    private func handleTap(_ result: TapResult?) {
        guard let result else {
            if quiz == nil { selected = nil }
            return
        }
        guard let pid = result.partId else {
            showToast(Self.unmappedText(result.slot))
            return
        }
        if var q = quiz {
            guard !q.finished, !q.locked else { return }
            let target = q.currentTarget
            q.locked = true
            if pid == target {
                q.score += 1
                q.lastCorrect = true
                q.message = "Correct!"
                flashGood = true
                flash = pid
            } else {
                q.lastCorrect = false
                q.message = "That's the \(map.part(pid)?.name(settings.standard) ?? "wrong part"). Here's the right one."
                flashGood = false
                flash = pid
                q.revealTarget = target
            }
            quiz = q
            DispatchQueue.main.asyncAfter(deadline: .now() + (q.lastCorrect ? 0.9 : 1.8)) {
                advanceQuiz()
            }
            return
        }
        select(pid)
    }

    private func beginQuiz() {
        breakdownIndex = nil
        selected = nil
        let ids = map.parts.map(\.id).shuffled()
        quiz = TapQuiz(targets: Array(ids.prefix(8)))
        syncQuizXray()
    }

    private func advanceQuiz() {
        guard var q = quiz else { return }
        flash = nil
        q.revealTarget = nil
        q.message = nil
        q.locked = false
        q.round += 1
        if q.round >= q.targets.count {
            q.finished = true
            if q.score > settings.quizBest { settings.quizBest = q.score }
        }
        quiz = q
        syncQuizXray()
    }

    private func syncQuizXray() {
        guard let q = quiz, !q.finished else { return }
        xray = internalParts.contains(q.currentTarget)
    }

    private func showToast(_ text: String) {
        toast = text
        let current = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if toast == current { toast = nil }
        }
    }

    static func unmappedText(_ slot: String) -> String {
        switch slot {
        case "foreleg_lower", "hindleg_lower", "hoof", "foot": return "Lower leg & hoof — removed at slaughter, not a retail cut."
        case "head": return "Head — removed at slaughter."
        case "horn", "antler": return slot == "horn" ? "Horns — not meat." : "Antlers — not meat."
        case "tail": return "Tail — usually removed at slaughter."
        case "comb": return "Comb & wattles — removed with the head."
        default: return "Not a retail cut."
        }
    }
}

struct TapQuiz {
    var targets: [String]
    var round = 0
    var score = 0
    var message: String?
    var lastCorrect = true
    var locked = false
    var finished = false
    var revealTarget: String?
    var currentTarget: String { targets[min(round, targets.count - 1)] }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

struct AnimalInfoSheet: View {
    let animal: Animal
    let map: CutMap
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { Text(animal.summary) }
                Section("Cut names: \(settings.standard.label)") { Text(map.note) }
                Section("Safe cooking temperature") {
                    Text("Health Canada minimum: \(settings.tempUnit.format(animal.safeTempC))")
                    if animal.id != "chicken" && animal.id != "deer" {
                        Text("Ground \(animal.name.lowercased()): \(settings.tempUnit.format(71))")
                    }
                }
                Section("How to use the 3D view") {
                    Label("Drag to spin 360°, pinch to zoom, two fingers to pan.", systemImage: "hand.draw")
                    Label("Tap a section to select it; tap Details for everything about it.", systemImage: "hand.tap")
                    Label("X-ray reveals internal muscles like the tenderloin.", systemImage: "eye")
                    Label("Bones shows the skeleton landmarks used to make cuts.", systemImage: "figure.stand")
                    Label("Explode spreads the cuts apart so you can see where they separate.", systemImage: "arrow.up.left.and.arrow.down.right")
                    Label("Breakdown walks through the cutting order step by step.", systemImage: "list.number")
                }
            }
            .navigationTitle("\(animal.icon) \(animal.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
