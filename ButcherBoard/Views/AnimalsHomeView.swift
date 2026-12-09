import SwiftUI

struct AnimalsHomeView: View {
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Pick an animal to explore its cuts in 3D. Drag to spin, pinch to zoom, tap a section to learn about it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(content.animals) { a in
                            NavigationLink(value: a) {
                                AnimalCard(animal: a, standard: settings.standard,
                                           mediaCount: media.items(animal: a.id).count)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)

                    Text("Models are stylized for learning — cut lines show where primals are separated, not exact anatomy.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle("Butcher Board")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { StandardMenu() } }
            .navigationDestination(for: Animal.self) { a in AnimalViewerView(animal: a) }
            .navigationDestination(for: PartRoute.self) { r in PartDetailView(route: r) }
        }
    }
}

struct AnimalCard: View {
    let animal: Animal
    let standard: CutStandard
    let mediaCount: Int

    var body: some View {
        let map = animal.map(for: standard)
        VStack(alignment: .leading, spacing: 8) {
            Text(animal.icon).font(.system(size: 44))
            Text(animal.name).font(.headline)
            Text("\(map.parts.count) cuts • \(standard.label) names")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 3) {
                ForEach(Array(map.parts.prefix(10).enumerated()), id: \.offset) { i, _ in
                    ColorDot(color: Palette.color(forPartIndex: i), size: 9)
                }
            }
            if mediaCount > 0 {
                Label("\(mediaCount)", systemImage: "photo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
    }
}
