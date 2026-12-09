import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ForEach(content.animals) { a in
                        let m = a.map(for: settings.standard)
                        Section {
                            NavigationLink(value: a) {
                                Label("Open 3D view", systemImage: "cube.transparent")
                                    .foregroundStyle(Theme.accent)
                            }
                            ForEach(Array(m.parts.enumerated()), id: \.element.id) { i, p in
                                NavigationLink(value: PartRoute(animalId: a.id, mapId: m.id, partId: p.id)) {
                                    PartRow(part: p, color: Palette.color(forPartIndex: i), standard: settings.standard,
                                            mediaCount: media.count(animal: a.id, map: m.id, part: p.id))
                                }
                            }
                        } header: {
                            Text("\(a.icon) \(a.name)")
                        }
                    }
                } else {
                    let hits = content.search(query, standard: settings.standard)
                    if hits.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(hits) { h in
                        NavigationLink(value: h.route) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.retailName ?? h.partName).font(.body.weight(.medium))
                                Text("\(h.animalIcon) \(h.animalName) › \(h.partName)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if !h.matched.isEmpty {
                                    Text(h.matched).font(.caption2).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search cuts, e.g. picanha, brisket, topside")
            .navigationTitle("Cuts")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { StandardMenu() } }
            .navigationDestination(for: PartRoute.self) { PartDetailView(route: $0) }
            .navigationDestination(for: Animal.self) { AnimalViewerView(animal: $0) }
        }
    }
}

struct PartRow: View {
    let part: Part
    let color: UIColor
    let standard: CutStandard
    var mediaCount = 0

    var body: some View {
        HStack(spacing: 10) {
            ColorDot(color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(part.name(standard))
                Text(part.retail.prefix(3).map(\.name).joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if mediaCount > 0 {
                Label("\(mediaCount)", systemImage: "photo").font(.caption2).foregroundStyle(.secondary)
            }
            TendernessView(value: part.tenderness, compact: true)
        }
    }
}
