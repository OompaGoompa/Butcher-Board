import SwiftUI

// MARK: - Cut-it-yourself session

/// Breaking down the whole animal (partId nil) or one primal into retail cuts, one cut at a time.
struct CutSession {
    enum Stage: String { case cutting, slicing, done }

    let partId: String?
    let steps: [CutStep]
    var index = 0
    var stage: Stage = .cutting
    var progress: Double = 0
    var aimToken = 0
    var demo: Double = 0
    /// Pieces already portioned into steaks or chops.
    var sliced: Set<String> = []

    var finishedAll: Bool { index >= steps.count }
    var step: CutStep? { index < steps.count ? steps[index] : nil }
    var isPrimal: Bool { partId != nil }

    /// The lines to trace right now (nil when there's nothing to cut on the model).
    var currentPaths: [[GuidePoint]] {
        guard let s = step else { return [] }
        return stage == .slicing ? s.slices : s.paths
    }

    var canSlice: Bool {
        guard let s = step else { return false }
        return stage == .done && !s.slices.isEmpty && !s.moving.allSatisfy { sliced.contains($0) }
    }

    mutating func finishCut() {
        guard let s = step else { return }
        if stage == .slicing { sliced.formUnion(s.moving) }
        stage = .done
        progress = 1
    }

    mutating func startSlicing() {
        stage = .slicing
        progress = 0
        demo = 0
    }

    mutating func next() {
        index += 1
        stage = .cutting
        progress = 0
        demo = 0
    }

    mutating func back() {
        guard index > 0 else { return }
        index -= 1
        stage = .cutting
        progress = 0
        demo = 0
        if let s = step { sliced.subtract(s.moving) }
    }

    /// Puts the session into the 3D scene's state.
    func apply(to st: inout SceneState, internalParts: Set<String>) {
        if let pid = partId {
            st.breakPart = pid
            st.selected = nil
            st.xray = false
            st.fat = false
            if finishedAll {
                st.explode = 0.45
                st.cutPieces = nil
                st.cut = nil
                return
            }
            st.explode = 0
            var lay = CutPieceLayout(pulled: Set(steps[..<index].flatMap(\.moving)), sliced: sliced)
            if let s = step, stage != .cutting { lay.pulled.formUnion(s.moving) }
            if let s = step, stage == .slicing { lay.follow = s.moving.first }
            st.cutPieces = lay
            if let s = step { st.selectedCuts = Set(s.moving) }
        } else {
            st.breakPart = nil
            st.selected = nil
            if finishedAll {
                st.explode = 0.3
                st.cut = nil
                return
            }
            st.explode = 0
            st.removedPast = Set(steps[..<index].filter { !$0.keep }.flatMap(\.moving))
            if let s = step {
                st.highlighted = Set(s.moving)
                if stage == .done && !s.keep { st.removedNow = Set(s.moving) }
                if s.moving.contains(where: { internalParts.contains($0) }) { st.xray = true }
            }
        }
        if let s = step, !currentPaths.isEmpty {
            var g = CutGuide(id: "\(s.id)/\(stage == .slicing ? "slice" : "cut")", paths: currentPaths)
            g.aimToken = aimToken
            g.finished = stage == .done
            g.demoProgress = demo
            st.cut = g
        }
    }
}

// MARK: - Panel

struct CutPanel: View {
    @Binding var session: CutSession
    let animal: Animal
    let map: CutMap
    var onExit: () -> Void
    var onCutPrimal: (String) -> Void

    @EnvironmentObject var settings: AppSettings

    private var book: YieldBook? { YieldData.shared.book(animal: animal.id, map: map.id) }
    private var part: Part? { session.partId.flatMap { map.part($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(header, systemImage: "scissors")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Button("Exit") { onExit() }.font(.caption.weight(.semibold))
            }
            if session.finishedAll {
                summary
            } else if let step = session.step {
                stepView(step)
            }
        }
    }

    private var header: String {
        let what = part.map { "Cut the \($0.name(settings.standard).lowercased()) yourself" } ?? "Cut the \(animal.name.lowercased()) yourself"
        if session.finishedAll { return what }
        return "\(what) • \(session.index + 1) of \(session.steps.count)"
    }

    @ViewBuilder private func stepView(_ step: CutStep) -> some View {
        let slicing = session.stage == .slicing
        Text(slicing ? "Portion into \(sliceWord(step)): \(step.slices.count) cuts" : step.title).font(.headline)
        if session.stage == .done {
            doneView(step)
        } else if session.currentPaths.isEmpty {
            if !step.detail.isEmpty {
                Text(step.detail).font(.footnote).fixedSize(horizontal: false, vertical: true).lineLimit(4)
            }
            Text(step.moving.isEmpty ? "Nothing to cut on the model for this step."
                 : session.isPrimal ? "It's free now. Lift it off." : "No knife line on the model for this one.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                backButton
                Spacer()
                if step.moving.isEmpty {
                    nextButton
                } else {
                    Button { withAnimation { session.finishCut() } } label: {
                        Label(session.isPrimal ? "Lift it off" : "Take it off", systemImage: "hand.raised")
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                }
            }
        } else {
            if !slicing && !step.detail.isEmpty {
                Text(step.detail).font(.footnote).fixedSize(horizontal: false, vertical: true).lineLimit(3)
            }
            ProgressView(value: session.progress)
                .tint(session.progress >= 1 ? .green : Theme.accent)
            Text(slicing ? "Drag across each yellow line to cut the \(sliceWord(step))."
                 : "Drag your finger along the yellow line to cut. Drag anywhere else to turn the model.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                backButton
                Button { session.aimToken += 1 } label: { Label("Show cut", systemImage: "scope") }
                    .font(.subheadline)
                Spacer()
                Button { withAnimation { session.finishCut() } } label: { Text("Cut it for me") }
                    .font(.subheadline)
            }
        }
    }

    @ViewBuilder private func doneView(_ step: CutStep) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(yieldRows(step), id: \.self) { row in
                Label(row, systemImage: "scalemass").font(.footnote)
            }
            if session.isPrimal {
                Text("Share of the primal is estimated from the 3D model, not measured.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        HStack {
            backButton
            Spacer()
            if session.canSlice {
                Button { session.startSlicing() } label: {
                    Label("Slice into \(sliceWord(step))", systemImage: "square.split.1x2")
                }
                .buttonStyle(.bordered)
                Button("Skip") { withAnimation { session.next() } }
            } else {
                nextButton
            }
        }
    }

    private var nextButton: some View {
        Button {
            withAnimation { session.next() }
        } label: {
            Label(session.index + 1 < session.steps.count ? "Next cut" : "Finish", systemImage: "chevron.right")
                .labelStyle(TrailingIconLabelStyle())
        }
        .buttonStyle(.borderedProminent).tint(Theme.accent)
    }

    private var backButton: some View {
        Button { withAnimation { session.back() } } label: { Image(systemName: "chevron.left") }
            .disabled(session.index == 0)
    }

    private func sliceWord(_ step: CutStep) -> String {
        let n = step.moving.first?.lowercased() ?? ""
        if n.contains("chop") { return "chops" }
        if n.contains("steak") || n.contains("eye") || n.contains("strip") || n.contains("bone") { return "steaks" }
        return "slices"
    }

    private func yieldRows(_ step: CutStep) -> [String] {
        guard let book else { return step.moving.isEmpty ? [] : ["Cut done."] }
        var rows: [String] = []
        if let part {
            let shares = YieldData.shared.pieceShares(animal: animal, part: part)
            for name in step.moving {
                guard let share = shares[name] else { continue }
                var row = "\(name): about \(YieldBook.pct(share)) of the \(part.name(settings.standard).lowercased())"
                if let p = book.part(part.id)?.pct {
                    row += ", ≈ \(book.weight(pct: p * share / 100, unit: settings.weightUnit))"
                }
                rows.append(row)
            }
        } else {
            for pid in step.moving {
                guard let p = map.part(pid) else { continue }
                if let y = book.part(pid), let line = book.line(y, unit: settings.weightUnit) {
                    rows.append("\(p.name(settings.standard)): \(line)")
                } else if let note = book.part(pid)?.note {
                    rows.append("\(p.name(settings.standard)): \(note)")
                }
            }
        }
        return rows
    }

    // MARK: Summary

    @ViewBuilder private var summary: some View {
        if let part {
            Text("All \(part.pieceNames.count) pieces are off the \(part.name(settings.standard).lowercased()).").font(.headline)
            let shares = YieldData.shared.pieceShares(animal: animal, part: part)
            let primalPct = book?.part(part.id)?.pct
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(part.pieceNames, id: \.self) { name in
                        HStack {
                            ColorDot(color: SceneBuilder.pieceColor(part, name: name), size: 9)
                            Text(name).font(.caption)
                            Spacer()
                            if let s = shares[name] {
                                Text(primalPct.map { "\(YieldBook.pct(s)) · \(book!.weight(pct: $0 * s / 100, unit: settings.weightUnit))" } ?? YieldBook.pct(s))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 130)
            Text("Shares are estimated from the 3D model\(primalPct != nil ? ", weights from a typical \(book!.baseWeight(settings.weightUnit)) \(book!.baseWord)" : "").")
                .font(.caption2).foregroundStyle(.secondary)
            HStack {
                Button("Cut it again") { withAnimation { session = CutSession(partId: session.partId, steps: session.steps) } }
                Spacer()
                Button("Done") { onExit() }.buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        } else {
            Text("The \(animal.name.lowercased()) is broken down into primals.").font(.headline)
            if let book {
                Text("From a typical \(book.baseWeight(settings.weightUnit)) \(book.baseWord):").font(.caption).foregroundStyle(.secondary)
            }
            Text("Pick a primal to cut into retail cuts:").font(.footnote)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(map.parts.enumerated()).filter { $0.element.hasPieces }, id: \.element.id) { i, p in
                        Button { onCutPrimal(p.id) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    ColorDot(color: Palette.color(forPartIndex: i), size: 9)
                                    Text(p.name(settings.standard)).font(.caption.weight(.semibold))
                                }
                                if let pct = book?.part(p.id)?.pct {
                                    Text("\(YieldBook.pct(pct)) · \(book!.weight(pct: pct, unit: settings.weightUnit))")
                                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color(.systemBackground).opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Button("Cut it again") { withAnimation { session = CutSession(partId: nil, steps: session.steps) } }
                Spacer()
                Button("Done") { onExit() }.buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
    }
}

// MARK: - Yield views

/// One line of yield for a primal: "≈ 9% of the carcass · 57 lb".
struct PartYieldLine: View {
    let animal: Animal
    let map: CutMap
    let partId: String
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        if let book = YieldData.shared.book(animal: animal.id, map: map.id), let y = book.part(partId) {
            if let line = book.line(y, unit: settings.weightUnit) {
                Label(line, systemImage: "scalemass").font(.caption.weight(.medium))
            } else if let note = y.note {
                Label(note, systemImage: "scalemass").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

/// Yield of one retail piece inside a primal (share estimated from the model).
struct PieceYieldLine: View {
    let animal: Animal
    let map: CutMap
    let part: Part
    let name: String
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let shares = YieldData.shared.pieceShares(animal: animal, part: part)
        let book = YieldData.shared.book(animal: animal.id, map: map.id)
        // a cut made from several pieces (a T-bone) gets the pieces' total
        let found = part.pieceSet(for: name).compactMap { shares[$0] }
        if !found.isEmpty, case let s = found.reduce(0, +) {
            let w = book?.part(part.id)?.pct.map { book!.weight(pct: $0 * s / 100, unit: settings.weightUnit) }
            Label("About \(YieldBook.pct(s)) of the \(part.name(settings.standard).lowercased())\(w.map { ", ≈ \($0)" } ?? "") (model estimate)",
                  systemImage: "scalemass")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Yield section for a primal's detail page.
struct PartYieldBlock: View {
    let animal: Animal
    let map: CutMap
    let part: Part
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        if let book = YieldData.shared.book(animal: animal.id, map: map.id), let y = book.part(part.id) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Yield", systemImage: "scalemass").font(.headline)
                if let line = book.line(y, unit: settings.weightUnit) {
                    Text(line).font(.subheadline.weight(.semibold))
                }
                if let note = y.note { Text(note).font(.footnote) }
                Text("\(YieldBook.basisLabel(y.basis)). \(book.animal.baseNote)")
                    .font(.caption).foregroundStyle(.secondary)
                if part.hasPieces {
                    let shares = YieldData.shared.pieceShares(animal: animal, part: part)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(part.pieceNames, id: \.self) { name in
                            if let s = shares[name] {
                                HStack {
                                    ColorDot(color: SceneBuilder.pieceColor(part, name: name), size: 8)
                                    Text(name).font(.caption)
                                    Spacer()
                                    Text(y.pct.map { "\(YieldBook.pct(s)) · \(book.weight(pct: $0 * s / 100, unit: settings.weightUnit))" } ?? YieldBook.pct(s))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                    Text("Retail shares are estimated from how much of the primal each piece takes up in the 3D model (bone and fat included).")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let n = book.animal.estimateNote { Text(n).font(.caption2).foregroundStyle(.secondary) }
                ForEach(book.sources) { src in
                    if let url = URL(string: src.url) {
                        Link(src.title, destination: url).font(.caption2)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// Yield of every primal, for the animal info sheet.
struct YieldOverviewSection: View {
    let animal: Animal
    let map: CutMap
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        if let book = YieldData.shared.book(animal: animal.id, map: map.id) {
            Section {
                ForEach(map.parts) { p in
                    if let y = book.part(p.id), let pct = y.pct {
                        HStack {
                            Text(p.name(settings.standard))
                            Spacer()
                            Text("\(YieldBook.pct(pct)) · \(book.weight(pct: pct, unit: settings.weightUnit))")
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(book.sources) { src in
                    if let url = URL(string: src.url) { Link(src.title, destination: url).font(.caption) }
                }
            } header: {
                Text("Yield by primal")
            } footer: {
                Text("Share of the \(book.baseWord). \(book.animal.baseNote) \(book.animal.estimateNote ?? "")Real yields change with breed, finish, trim and bone-in or boneless cutting.")
            }
        }
    }
}
