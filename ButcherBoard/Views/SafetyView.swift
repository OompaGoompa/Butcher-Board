import SwiftUI

struct SafetyView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let s = content.safety
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(s.keyTemps) { k in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(k.label).font(.caption).foregroundStyle(.secondary)
                                Text(keyTempText(k)).font(.title3.weight(.bold))
                                    .foregroundStyle(k.label == "Danger zone" ? Color.red : Theme.accent)
                                    .minimumScaleFactor(0.7)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Key temperatures")
                } footer: {
                    Picker("Units", selection: $settings.tempUnit) {
                        ForEach(TempUnit.allCases) { Text($0.symbol).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 6)
                }

                Section("Safe internal cooking temperatures") {
                    ForEach(groups(s.cookingTemps), id: \.self) { g in
                        DisclosureGroup(g) {
                            ForEach(s.cookingTemps.filter { $0.group == g }) { t in
                                HStack {
                                    Text(t.food).font(.subheadline)
                                    Spacer()
                                    Text(settings.tempUnit.format(t.c)).font(.subheadline.weight(.semibold).monospacedDigit())
                                }
                            }
                        }
                    }
                    Text("Measure in the thickest part, not touching bone. Check each piece separately.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Fridge & freezer storage") {
                    ForEach(s.storage) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.food).font(.subheadline.weight(.medium))
                            HStack {
                                Label(r.fridge, systemImage: "refrigerator")
                                Spacer()
                                Label(r.freezer, systemImage: "snowflake")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    Text("Fridge times are for safety; freezer times are for quality. Use by the best-before date if sooner.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Rules & practices") {
                    ForEach(s.sections) { sec in
                        NavigationLink {
                            SafetySectionView(section: sec)
                        } label: {
                            Label(sec.title, systemImage: sec.icon)
                        }
                    }
                }

                Section {
                    ForEach(s.sources) { src in
                        if let url = URL(string: src.url) {
                            Link(destination: url) {
                                Label(src.title, systemImage: "link").font(.subheadline)
                            }
                        }
                    }
                } header: {
                    Text("Sources")
                } footer: {
                    Text(s.disclaimer)
                }
            }
            .navigationTitle("Food Safety")
        }
    }

    private func groups(_ temps: [CookTemp]) -> [String] {
        var seen: [String] = []
        for t in temps where !seen.contains(t.group) { seen.append(t.group) }
        return seen
    }

    private func keyTempText(_ k: KeyTemp) -> String {
        if let c2 = k.c2 {
            return "\(settings.tempUnit.format(k.c))–\(settings.tempUnit.format(c2))"
        }
        return "\(k.prefix)\(settings.tempUnit.format(k.c))"
    }
}

struct SafetySectionView: View {
    let section: SafetySection
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(section.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.headline)
                        Text(item.body).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding()
        }
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
