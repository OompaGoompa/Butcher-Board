import SwiftUI

struct QuizQuestion: Identifiable {
    let id = UUID()
    let prompt: String
    let options: [String]
    let answer: Int
    let explanation: String
}

enum QuizEngine {
    static func make(content: ContentStore, animalId: String?, standard: CutStandard, count: Int) -> [QuizQuestion] {
        let animals = content.animals.filter { animalId == nil || $0.id == animalId }
        var pool: [QuizQuestion] = []
        for a in animals {
            let m = a.map(for: standard)
            let std = m.standardList.contains(standard) ? standard : (m.standardList.first ?? standard)
            let parts = m.parts
            let names = parts.map { $0.name(std) }

            // Which primal does a retail cut come from?
            for p in parts {
                for r in p.retail where parts.count >= 4 {
                    let wrong = names.filter { $0 != p.name(std) }.shuffled().prefix(3)
                    if let q = build(prompt: "\(a.icon) Which part does \"\(r.name)\" come from?",
                                     correct: p.name(std), wrong: Array(wrong),
                                     explain: "\(r.name) is cut from the \(p.name(std)). \(p.location)") {
                        pool.append(q)
                    }
                }
            }

            // Best cooking method
            for p in parts where !p.methods.isEmpty {
                let wrong = cookingMethods.filter { !p.methods.contains($0) }.shuffled().prefix(3)
                if let q = build(prompt: "\(a.icon) Which method suits the \(p.name(std)) best?",
                                 correct: p.methods[0], wrong: Array(wrong),
                                 explain: "\(p.name(std)): \(p.uses)") {
                    pool.append(q)
                }
            }

            // Most tender
            for _ in 0..<3 {
                let pick = Array(parts.shuffled().prefix(4))
                let maxT = pick.map(\.tenderness).max() ?? 0
                let best = pick.filter { $0.tenderness == maxT }
                if pick.count == 4, best.count == 1, let b = best.first {
                    if let q = build(prompt: "\(a.icon) Which of these is the most tender?",
                                     correct: b.name(std), wrong: pick.filter { $0.id != b.id }.map { $0.name(std) },
                                     explain: "\(b.name(std)) is rated \(TendernessView.label(b.tenderness).lowercased()).") {
                        pool.append(q)
                    }
                }
            }

            // Bones / landmarks
            for p in parts where parts.count >= 4 {
                let wrong = parts.filter { $0.id != p.id && $0.bones != p.bones }.shuffled().prefix(3).map(\.bones)
                if wrong.count == 3, let q = build(prompt: "\(a.icon) What bones are in or under the \(p.name(std))?",
                                                   correct: p.bones, wrong: wrong,
                                                   explain: p.separation) {
                    pool.append(q)
                }
            }

            // Regional names (from tagged "aka" names)
            for p in parts {
                for r in p.retail {
                    for tag in ["(UK)", "(US)", "(CA)"] {
                        guard let aka = r.aka.first(where: { $0.hasSuffix(tag) }) else { continue }
                        let answer = aka.replacingOccurrences(of: " " + tag, with: "")
                        let others = allTagged(tag, in: content).filter { $0 != answer }.shuffled().prefix(3)
                        let region = tag == "(UK)" ? "the UK" : (tag == "(US)" ? "the US" : "Canada")
                        if others.count == 3, let q = build(prompt: "\(a.icon) What is \"\(r.name)\" usually called in \(region)?",
                                                            correct: answer, wrong: Array(others),
                                                            explain: "\(r.name) = \(answer) in \(region).") {
                            pool.append(q)
                        }
                    }
                }
            }

            // Part names across standards on a shared chart
            if m.standardList.count > 1 {
                for p in parts {
                    let variants = Set(m.standardList.map { p.name($0) })
                    guard variants.count > 1 else { continue }
                    for s in m.standardList where s != std {
                        let correct = p.name(s)
                        let wrong = parts.map { $0.name(s) }.filter { $0 != correct }.shuffled().prefix(3)
                        if let q = build(prompt: "\(a.icon) The \(std.label) \"\(p.name(std))\" is called what in \(s.label)?",
                                         correct: correct, wrong: Array(wrong), explain: "Same cut, different name.") {
                            pool.append(q)
                        }
                    }
                }
            }
        }

        // Food safety temperatures
        let temps = content.safety.cookingTemps
        let values = Array(Set(temps.map(\.c)))
        for t in temps {
            let wrong = values.filter { $0 != t.c }.shuffled().prefix(3).map { "\(Int($0))°C" }
            if wrong.count == 3, let q = build(prompt: "🌡️ Safe internal temperature: \(t.food)?",
                                               correct: "\(Int(t.c))°C", wrong: Array(wrong),
                                               explain: "Health Canada: \(t.food) — \(Int(t.c))°C.") {
                pool.append(q)
            }
        }
        if animalId != nil {
            // keep a few safety questions but focus on the animal
            let animalQs = pool.filter { !$0.prompt.hasPrefix("🌡️") }
            let safetyQs = pool.filter { $0.prompt.hasPrefix("🌡️") }.shuffled().prefix(max(1, count / 5))
            return Array((animalQs.shuffled().prefix(count - safetyQs.count) + safetyQs).shuffled())
        }
        return Array(pool.shuffled().prefix(count))
    }

    private static func allTagged(_ tag: String, in content: ContentStore) -> [String] {
        var out = Set<String>()
        for a in content.animals {
            for m in a.maps {
                for p in m.parts {
                    for r in p.retail {
                        for aka in r.aka where aka.hasSuffix(tag) {
                            out.insert(aka.replacingOccurrences(of: " " + tag, with: ""))
                        }
                    }
                }
            }
        }
        return Array(out)
    }

    private static func build(prompt: String, correct: String, wrong: [String], explain: String) -> QuizQuestion? {
        let uniqueWrong = Array(Set(wrong.filter { $0 != correct }))
        guard uniqueWrong.count >= 2 else { return nil }
        var options = Array(uniqueWrong.prefix(3)) + [correct]
        options.shuffle()
        guard let idx = options.firstIndex(of: correct) else { return nil }
        return QuizQuestion(prompt: prompt, options: options, answer: idx, explanation: explain)
    }
}

struct QuizHomeView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var animalId: String = "all"
    @State private var count = 10

    var body: some View {
        List {
            Section {
                Picker("Animal", selection: $animalId) {
                    Text("All animals").tag("all")
                    ForEach(content.animals) { Text("\($0.icon) \($0.name)").tag($0.id) }
                }
                Stepper("Questions: \(count)", value: $count, in: 5...30, step: 5)
                NavigationLink {
                    QuizView(animalId: animalId == "all" ? nil : animalId, count: count)
                } label: {
                    Label("Start multiple-choice quiz", systemImage: "play.fill").foregroundStyle(Theme.accent)
                }
            } header: {
                Text("Multiple choice")
            } footer: {
                Text("Questions use \(settings.standard.label) cut names: retail cuts, cooking methods, bones, regional names and safe temperatures.")
            }

            Section {
                ForEach(content.animals) { a in
                    NavigationLink {
                        AnimalViewerView(animal: a, startQuiz: true)
                    } label: {
                        Text("\(a.icon) Find the cuts on a \(a.name.lowercased())")
                    }
                }
            } header: {
                Text("3D: tap the right cut")
            } footer: {
                Text("Best 3D score: \(settings.quizBest)")
            }
        }
        .navigationTitle("Quiz")
    }
}

struct QuizView: View {
    let animalId: String?
    let count: Int
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var questions: [QuizQuestion] = []
    @State private var loaded = false
    @State private var index = 0
    @State private var chosen: Int?
    @State private var score = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if questions.isEmpty {
                ContentUnavailableView("No questions", systemImage: "questionmark")
            } else if index >= questions.count {
                Spacer()
                VStack(spacing: 12) {
                    Text("\(score) / \(questions.count)").font(.system(size: 54, weight: .bold))
                    Text(score == questions.count ? "Perfect!" : score * 10 >= questions.count * 7 ? "Nice work." : "Keep practicing.")
                        .font(.title3)
                    Button("Try again") {
                        generate()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                let q = questions[index]
                ProgressView(value: Double(index), total: Double(questions.count))
                Text("Question \(index + 1) of \(questions.count) • Score \(score)")
                    .font(.caption).foregroundStyle(.secondary)
                Text(q.prompt).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, opt in
                    Button {
                        guard chosen == nil else { return }
                        chosen = i
                        if i == q.answer { score += 1 }
                    } label: {
                        HStack {
                            Text(opt).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if let c = chosen {
                                if i == q.answer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                else if i == c { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(background(for: i, q: q), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                if chosen != nil {
                    Text(q.explanation).font(.footnote).foregroundStyle(.secondary)
                    Button(index == questions.count - 1 ? "Finish" : "Next") {
                        chosen = nil
                        index += 1
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            }
        }
        .padding()
        .navigationTitle("Quiz")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loaded { generate() } }
    }

    private func generate() {
        questions = QuizEngine.make(content: content, animalId: animalId, standard: settings.standard, count: count)
        index = 0
        score = 0
        chosen = nil
        loaded = true
    }

    private func background(for i: Int, q: QuizQuestion) -> Color {
        guard let c = chosen else { return Theme.card }
        if i == q.answer { return Color.green.opacity(0.18) }
        if i == c { return Color.red.opacity(0.18) }
        return Theme.card
    }
}
