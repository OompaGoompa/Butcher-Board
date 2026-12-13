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
    @State private var flashCut: String?
    @State private var flashGood = true
    @State private var breakPart: String?
    @State private var selectedCut: String?
    @State private var cutSheet: RetailCutRef?
    @State private var closeup: RetailCutRef?
    @State private var debugText = ""
    @State private var cutSession: CutSession?

    private var map: CutMap { animal.map(for: settings.standard) }

    private var internalParts: Set<String> {
        Set(map.regions.filter { animal.lofts[$0.loft]?.isInternal ?? false }.map(\.part))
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
        st.flashCut = flashCut
        st.flashGood = flashGood
        st.breakPart = breakPart
        st.look = settings.look
        if let c = selectedCut, let bp = breakPart, let part = map.part(bp) {
            st.selectedCuts = part.pieceSet(for: c)
        }
        if let i = breakdownIndex, i < map.breakdown.count {
            var past = Set<String>()
            for k in 0..<i { past.formUnion(map.breakdown[k].remove) }
            st.removedPast = past
            st.removedNow = Set(map.breakdown[i].remove)
            st.highlighted = Set(map.breakdown[i].highlight)
        }
        if let q = quiz, let t = q.revealTarget {
            if q.byCut { st.selectedCuts = [t] } else { st.highlighted = [t] }
        }
        if let cs = cutSession {
            st.selected = nil
            st.highlighted = []
            st.removedNow = []
            st.removedPast = []
            st.selectedCuts = []
            st.xray = false
            st.flash = nil
            st.flashCut = nil
            cs.apply(to: &st, internalParts: internalParts)
        }
        return st
    }

    var body: some View {
        ZStack {
            AnimalSceneView(animal: animal, map: map, state: sceneState, onTap: { result in
                handleTap(result)
            }, onDebug: LaunchArgs.has("-debug") ? { debugText = $0 } : nil, onCut: { handleCut($0) })
            .ignoresSafeArea(edges: .bottom)
            if !debugText.isEmpty {
                Text(debugText).font(.system(size: 10, design: .monospaced)).padding(4)
                    .background(.yellow.opacity(0.8)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 120).frame(maxHeight: .infinity, alignment: .top)
            }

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
        .sheet(item: $cutSheet) { ref in RetailCutSheet(ref: ref) }
        .sheet(item: $closeup) { ref in CutCloseupSheet(ref: ref) }
        .onChange(of: settings.standard) { _ in
            selected = nil
            breakdownIndex = nil
            quiz = nil
            exitRetail()
        }
        .onAppear {
            if startQuiz && quiz == nil { beginQuiz() }
            if let l = LaunchArgs.value("-look").flatMap(ModelLook.init(rawValue:)) { settings.look = l }
            if let pid = LaunchArgs.value("-selectPart") { selected = pid }
            if LaunchArgs.has("-xray") { xray = true }
            if LaunchArgs.has("-bones") { bones = true }
            if LaunchArgs.has("-fat") { fat = true }
            if LaunchArgs.has("-explode") { showExplode = true; explode = 0.7 }
            if let b = LaunchArgs.value("-breakdown"), let i = Int(b) { breakdownIndex = i }
            if let rp = LaunchArgs.value("-retail"), map.part(rp)?.hasPieces == true {
                enterRetail(rp)
                if let c = LaunchArgs.value("-cut") {
                    selectedCut = c
                    if LaunchArgs.has("-closeup") {
                        closeup = RetailCutRef(route: PartRoute(animalId: animal.id, mapId: map.id, partId: rp), name: c)
                    }
                }
            }
            if LaunchArgs.has("-showInfo") { showInfo = true }
            if let mode = LaunchArgs.value("-cutMode") {
                startCut(mode == "carcass" ? nil : mode)
                if var cs = cutSession {
                    if let n = LaunchArgs.value("-cutStep").flatMap(Int.init) {
                        for _ in 0..<min(n, cs.steps.count) {
                            if cs.stage != .done { cs.finishCut() }
                            cs.next()
                        }
                    }
                    switch LaunchArgs.value("-cutStage") {
                    case "done": cs.finishCut()
                    case "slicing":
                        cs.finishCut()
                        if cs.canSlice { cs.startSlicing() }
                    default: break
                    }
                    if let d = LaunchArgs.value("-cutProgress").flatMap(Double.init) {
                        cs.demo = d
                        cs.progress = d
                    }
                    cutSession = cs
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toast)
        .animation(.easeInOut(duration: 0.2), value: showExplode)
    }

    // MARK: Controls

    private var controls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Look", selection: $settings.look) {
                        ForEach(ModelLook.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } label: {
                    Label(settings.look.label, systemImage: settings.look.icon)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(.systemBackground).opacity(0.85), in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                if cutSession != nil {
                    PillToggle(title: "Cutting", icon: "scissors", isOn: true) { exitCut() }
                } else {
                if breakPart == nil {
                    PillToggle(title: "X-ray", icon: "eye", isOn: xray) { xray.toggle() }
                    PillToggle(title: "Bones", icon: "figure.stand", isOn: bones) { bones.toggle() }
                    PillToggle(title: "Fat cap", icon: "square.3.layers.3d.top.filled", isOn: fat) { fat.toggle() }
                }
                PillToggle(title: breakPart == nil ? "Explode" : "Spread", icon: "arrow.up.left.and.arrow.down.right", isOn: showExplode) {
                    showExplode.toggle()
                    if !showExplode { explode = 0 } else if explode == 0 { explode = 0.6 }
                }
                PillToggle(title: "Cut it", icon: "scissors", isOn: false) { startCut(breakPart) }
                if breakPart == nil {
                    PillToggle(title: "Breakdown", icon: "list.number", isOn: breakdownIndex != nil) {
                        quiz = nil
                        breakdownIndex = breakdownIndex == nil ? 0 : nil
                        selected = nil
                    }
                }
                PillToggle(title: "Quiz", icon: "questionmark.circle", isOn: quiz != nil) {
                    if quiz == nil { beginQuiz() } else { endQuiz() }
                }
                }
                PillToggle(title: "Reset", icon: "arrow.counterclockwise", isOn: false) {
                    resetToken += 1
                    if breakPart == nil && cutSession == nil {
                        explode = 0
                        showExplode = false
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var bottomPanel: some View {
        Group {
            if cutSession != nil {
                CutPanel(session: Binding(get: { cutSession ?? CutSession(partId: nil, steps: []) },
                                          set: { cutSession = $0 }),
                         animal: animal, map: map,
                         onExit: { exitCut() },
                         onCutPrimal: { startCut($0) })
            } else if let q = quiz {
                quizPanel(q)
            } else if let bp = breakPart, let part = map.part(bp) {
                retailPanel(part)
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
            PartYieldLine(animal: animal, map: map, partId: part.id)
            Text(part.location).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 8) {
                if part.hasPieces {
                    Button {
                        enterRetail(part.id)
                    } label: {
                        Label("Retail cuts", systemImage: "square.split.diagonal.2x2")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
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

    private func retailPanel(_ part: Part) -> some View {
        let names = part.pieceNames
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(part.name(settings.standard)) → retail cuts")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Button("Done") { exitRetail() }.font(.caption.weight(.semibold))
            }
            if let cut = selectedCut {
                RetailCutSummary(animal: animal, map: map, part: part, name: cut, standard: settings.standard)
                PieceYieldLine(animal: animal, map: map, part: part, name: cut)
                HStack {
                    if let i = names.firstIndex(of: cut) {
                        Button { selectedCut = names[(i - 1 + names.count) % names.count] } label: { Image(systemName: "chevron.left") }
                        Text("\(i + 1) of \(names.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Button { selectedCut = names[(i + 1) % names.count] } label: { Image(systemName: "chevron.right") }
                    } else {
                        Button { selectedCut = nil } label: { Label("All pieces", systemImage: "chevron.left") }
                            .font(.subheadline)
                    }
                    Spacer()
                    let isRetail = map.parts.contains { $0.retail.contains { $0.name == cut } }
                    if let r = part.retail.first(where: { $0.name == cut }), r.model != nil {
                        Button {
                            closeup = RetailCutRef(route: PartRoute(animalId: animal.id, mapId: map.id, partId: part.id), name: cut)
                        } label: {
                            Label("Close-up", systemImage: "eye").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    }
                    if isRetail {
                        let n = media.items(animal: animal.id, map: map.id, part: part.id).filter { $0.retailCut == cut }.count
                        Button {
                            cutSheet = RetailCutRef(route: PartRoute(animalId: animal.id, mapId: map.id, partId: part.id), name: cut)
                        } label: {
                            Label(n > 0 ? "Photos (\(n))" : "Photos", systemImage: "photo.on.rectangle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                Text("Tap a piece to learn it, or step through the breakdown in cutting order.")
                    .font(.footnote).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(names, id: \.self) { n in
                            Button { selectedCut = n } label: {
                                HStack(spacing: 5) {
                                    ColorDot(color: SceneBuilder.pieceColor(part, name: n), size: 10)
                                    Text(n).font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.systemBackground).opacity(0.8), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !part.compositeCuts.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("Also:").font(.caption).foregroundStyle(.secondary)
                            ForEach(part.compositeCuts) { r in
                                Button { selectedCut = r.name } label: {
                                    Label(r.name, systemImage: "square.stack.3d.up")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Theme.accent.opacity(0.12), in: Capsule())
                                        .foregroundStyle(Theme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                HStack {
                    Button {
                        selectedCut = names.first
                    } label: {
                        Label("Step through", systemImage: "play.fill").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    Button {
                        startCut(part.id)
                    } label: {
                        Label("Cut it yourself", systemImage: "scissors").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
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
                Text("\(q.byCut ? "Retail-cut quiz" : "Quiz") • \(min(q.round + 1, q.targets.count)) of \(q.targets.count)")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Text("Score \(q.score)").font(.caption.weight(.semibold))
                Button("End") { endQuiz() }.font(.caption.weight(.semibold))
            }
            if q.finished {
                Text("Done! \(q.score) / \(q.targets.count)").font(.title3.weight(.bold))
                Button("Play again") { beginQuiz() }.buttonStyle(.borderedProminent)
            } else {
                Text("Tap the \(targetName(q))").font(.title3.weight(.bold))
                if !q.byCut && internalParts.contains(q.currentTarget) {
                    Text("Hint: it's inside — X-ray is on.").font(.caption).foregroundStyle(.secondary)
                }
                if let msg = q.message {
                    Text(msg).font(.footnote).foregroundStyle(q.lastCorrect ? Color.green : Color.red)
                }
            }
        }
    }

    private func targetName(_ q: TapQuiz) -> String {
        q.byCut ? q.currentTarget : (map.part(q.currentTarget)?.name(settings.standard) ?? q.currentTarget)
    }

    // MARK: Actions

    private func select(_ id: String) {
        selected = (selected == id) ? nil : id
    }

    private func enterRetail(_ partId: String) {
        quiz = nil
        breakdownIndex = nil
        xray = false
        fat = false
        breakPart = partId
        selectedCut = nil
        showExplode = true
        explode = 0.45
    }

    // MARK: Cut it yourself

    /// Starts cutting the whole animal (nil) or one primal into retail cuts.
    private func startCut(_ partId: String?) {
        quiz = nil
        breakdownIndex = nil
        selected = nil
        selectedCut = nil
        flash = nil
        flashCut = nil
        let steps: [CutStep]
        if let pid = partId, let part = map.part(pid), part.hasPieces {
            steps = CutPlanner.primalSteps(animal: animal, map: map, part: part)
            breakPart = pid
            showExplode = false
            explode = 0
        } else {
            steps = CutPlanner.carcassSteps(animal: animal, map: map)
            breakPart = nil
            showExplode = false
            explode = 0
        }
        guard !steps.isEmpty else {
            showToast("Nothing to cut here.")
            return
        }
        withAnimation { cutSession = CutSession(partId: breakPart, steps: steps) }
    }

    private func exitCut() {
        let pid = cutSession?.partId
        withAnimation { cutSession = nil }
        if pid != nil {
            showExplode = true
            explode = 0.45
        } else {
            breakPart = nil
        }
    }

    private func handleCut(_ event: CutEvent) {
        guard cutSession != nil else { return }
        switch event {
        case .progress(let p):
            cutSession?.progress = p
        case .finished:
            withAnimation { cutSession?.finishCut() }
        }
    }

    private func exitRetail() {
        if quiz?.byCut == true { quiz = nil }
        breakPart = nil
        selectedCut = nil
        explode = 0
        showExplode = false
    }

    private func handleTap(_ result: TapResult?) {
        if breakPart != nil {
            guard let name = result?.pieceName else {
                if quiz == nil { selectedCut = nil }
                return
            }
            if quiz != nil { answerQuiz(name) } else { selectedCut = (selectedCut == name) ? nil : name }
            return
        }
        guard let result else {
            if quiz == nil { selected = nil }
            return
        }
        guard let pid = result.partId else {
            showToast(Self.unmappedText(result.slot))
            return
        }
        if quiz != nil {
            answerQuiz(pid)
            return
        }
        select(pid)
    }

    private func answerQuiz(_ answer: String) {
        guard var q = quiz, !q.finished, !q.locked else { return }
        let target = q.currentTarget
        q.locked = true
        if answer == target {
            q.score += 1
            q.lastCorrect = true
            q.message = "Correct!"
        } else {
            q.lastCorrect = false
            let wrong = q.byCut ? answer : (map.part(answer)?.name(settings.standard) ?? "wrong part")
            q.message = "That's the \(wrong). Here's the right one."
            q.revealTarget = target
        }
        flashGood = q.lastCorrect
        if q.byCut { flashCut = answer } else { flash = answer }
        quiz = q
        DispatchQueue.main.asyncAfter(deadline: .now() + (q.lastCorrect ? 0.9 : 1.8)) {
            advanceQuiz()
        }
    }

    private func beginQuiz() {
        breakdownIndex = nil
        selected = nil
        selectedCut = nil
        if let bp = breakPart, let part = map.part(bp) {
            let meat = part.pieceNames.filter { n in part.pieces?.first(where: { $0.name == n })?.isRetail == true }
            quiz = TapQuiz(targets: Array(meat.shuffled().prefix(8)), byCut: true)
        } else {
            let ids = map.parts.map(\.id).shuffled()
            quiz = TapQuiz(targets: Array(ids.prefix(8)))
            syncQuizXray()
        }
    }

    private func endQuiz() {
        quiz = nil
        flash = nil
        flashCut = nil
    }

    private func advanceQuiz() {
        guard var q = quiz else { return }
        flash = nil
        flashCut = nil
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
        guard let q = quiz, !q.finished, !q.byCut else { return }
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
    var byCut = false
    var round = 0
    var score = 0
    var message: String?
    var lastCorrect = true
    var locked = false
    var finished = false
    var revealTarget: String?
    var currentTarget: String { targets.isEmpty ? "" : targets[min(round, targets.count - 1)] }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

struct RetailCutRef: Identifiable, Hashable {
    let route: PartRoute
    let name: String
    var id: String { "\(route.animalId)/\(route.mapId)/\(route.partId)/\(name)" }
}

/// Compact description of one piece inside a primal (used in the viewer panel and detail view).
struct RetailCutSummary: View {
    let animal: Animal
    let map: CutMap
    let part: Part
    let name: String
    let standard: CutStandard
    var compact = true

    var body: some View {
        let info = part.pieceInfo(name)
        let retail = info?.retail ?? map.parts.flatMap(\.retail).first { $0.name == name }
        let kind = info?.piece.kindValue ?? "meat"
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                ColorDot(color: SceneBuilder.pieceColor(part, name: name), size: 12)
                Text(name).font(compact ? .headline : .title3.weight(.bold))
                Spacer()
                if kind != "meat" {
                    Text(kind.capitalized)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
                if let m = retail?.method, !m.isEmpty {
                    Label(m, systemImage: methodIcon(m)).font(.caption).foregroundStyle(Theme.accent)
                }
            }
            if let r = retail, !r.aka.isEmpty {
                Text("Also: " + r.aka.joined(separator: " • ")).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(compact ? 2 : nil)
            }
            if let made = retail?.made {
                Label("Made from: " + made.joined(separator: " + "), systemImage: "square.stack.3d.up")
                    .font(.caption).foregroundStyle(Theme.accent)
                    .lineLimit(compact ? 2 : nil)
            }
            if let how = info?.piece.how, retail?.made == nil {
                Label(how, systemImage: "scissors").font(.footnote).lineLimit(compact ? 3 : nil)
            } else if let note = retail?.note, !note.isEmpty {
                Text(note).font(.footnote).lineLimit(compact ? 3 : nil)
            }
            if retail?.made == nil, let p = info?.piece, let st = p.sliceT {
                let slices = sliceCount(p, st)
                if slices > 1 {
                    Text("Shown as \(slices) \(p.loft == "torso" ? "steaks/chops" : "slices") per side")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func sliceCount(_ p: Piece, _ st: Double) -> Int {
        let ts = p.polys.flatMap { $0 }.map { $0[0] }
        guard let lo = ts.min(), let hi = ts.max() else { return 1 }
        return max(1, Int(((hi - lo) / st).rounded()))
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
                    if animal.kind != "chicken" && animal.id != "deer" {
                        Text("Ground \(animal.name.lowercased()): \(settings.tempUnit.format(71))")
                    }
                }
                YieldOverviewSection(animal: animal, map: map)
                Section("How to use the 3D view") {
                    Label("Drag to spin 360°, pinch to zoom, two fingers to pan.", systemImage: "hand.draw")
                    Label("Tap a primal, then Retail cuts to break it into steaks, roasts, bones and trim.", systemImage: "square.split.diagonal.2x2")
                    Label("Spread pulls the pieces apart; sliced cuts fan out into steaks.", systemImage: "arrow.up.left.and.arrow.down.right")
                    Label("X-ray reveals internal muscles like the tenderloin and the ribs under the belly.", systemImage: "eye")
                    Label("Bones shows the skeleton landmarks used to make cuts.", systemImage: "figure.stand")
                    Label("Breakdown walks through the carcass cutting order step by step.", systemImage: "list.number")
                    Label("Cut it lets you do the breakdown yourself: drag along the yellow line on the model to make each cut. Inside a primal it cuts out the retail cuts and slices steaks.", systemImage: "scissors")
                    Label("Quiz works on the whole animal, or inside a primal for retail cuts.", systemImage: "questionmark.circle")
                }
            }
            .navigationTitle("\(animal.icon) \(animal.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
