import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PartDetailView: View {
    let route: PartRoute
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore

    var body: some View {
        if let ref = content.part(route) {
            PartDetailContent(animal: ref.animal, map: ref.map, part: ref.part)
        } else {
            ContentUnavailableView("Cut not found", systemImage: "questionmark")
        }
    }
}

private struct PartDetailContent: View {
    let animal: Animal
    let map: CutMap
    let part: Part
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var media: MediaStore

    @State private var openMedia: MediaItem?

    private var std: CutStandard {
        map.standardList.contains(settings.standard) ? settings.standard : (map.standardList.first ?? settings.standard)
    }
    private var route: PartRoute { PartRoute(animalId: animal.id, mapId: map.id, partId: part.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AnimalSceneView(animal: animal, map: map,
                                state: SceneState(animalId: animal.id, mapId: map.id, selected: part.id,
                                                  xray: isInternal)) { _ in }
                    .frame(height: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 18))

                header

                InfoBlock(title: "Where it is", icon: "mappin.and.ellipse", text: part.location)
                InfoBlock(title: "How it separates", icon: "scissors", text: part.separation)
                InfoBlock(title: "Bones & landmarks", icon: "figure.stand", text: part.bones)
                InfoBlock(title: "Best uses", icon: "fork.knife", text: part.uses)
                if let tip = part.tip, !tip.isEmpty {
                    InfoBlock(title: "Cutter's tip", icon: "lightbulb", text: tip)
                }

                retailSection
                MediaSection(route: route, retailOptions: part.retail.map(\.name), openMedia: $openMedia)
                equivalentsSection
                if !map.note.isEmpty {
                    Text(map.note).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(part.name(std))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $openMedia) { item in MediaViewer(item: item) }
    }

    private var isInternal: Bool {
        animal.shapes.contains { ($0.isInternal ?? false) && map.slots[$0.slot] == part.id }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                ColorDot(color: Palette.color(forPartIndex: map.index(of: part.id)), size: 14)
                Text(part.name(std)).font(.title2.weight(.bold))
            }
            Text("\(animal.icon) \(animal.name) • \(std.flag) \(std.label)")
                .font(.subheadline).foregroundStyle(.secondary)
            let others = map.standardList.filter { $0 != std && part.name($0) != part.name(std) }
            if !others.isEmpty {
                Text(others.map { "\($0.flag) \($0.label): \(part.name($0))" }.joined(separator: "   "))
                    .font(.subheadline)
            }
            if !map.standardList.contains(settings.standard) {
                Text("Shown with \(std.label) names — this animal's \(settings.standard.label) chart uses different lines.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TendernessView(value: part.tenderness)
            MethodChips(methods: part.methods)
        }
    }

    private var retailSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Retail cuts").font(.headline)
            ForEach(part.retail) { r in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(r.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        if let m = r.method, !m.isEmpty {
                            Label(m, systemImage: methodIcon(m)).font(.caption).foregroundStyle(Theme.accent)
                        }
                    }
                    if !r.aka.isEmpty {
                        Text("Also: " + r.aka.joined(separator: " • ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if let n = r.note, !n.isEmpty {
                        Text(n).font(.caption)
                    }
                    let c = media.items(animal: animal.id, map: map.id, part: part.id).filter { $0.retailCut == r.name }.count
                    if c > 0 {
                        Label("\(c) of your photos/videos", systemImage: "photo").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder private var equivalentsSection: some View {
        let eq = content.equivalents(of: part, in: animal, standard: settings.standard)
        if !eq.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Same area on other animals").font(.headline)
                FlowLayout(spacing: 8) {
                    ForEach(eq) { ref in
                        NavigationLink(value: ref.route) {
                            Text("\(ref.animal.icon) \(ref.name(preferring: settings.standard))")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Photos & videos attached to one cut, plus add buttons.
struct MediaSection: View {
    let route: PartRoute
    let retailOptions: [String]
    @Binding var openMedia: MediaItem?
    @EnvironmentObject var media: MediaStore

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var tag: String = ""
    @State private var showCamera = false
    @State private var importing = false

    var body: some View {
        let items = media.items(animal: route.animalId, map: route.mapId, part: route.partId)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("My photos & videos").font(.headline)
                Spacer()
                if importing { ProgressView() }
            }
            if !retailOptions.isEmpty {
                Picker("Tag new media with", selection: $tag) {
                    Text("Whole cut (no tag)").tag("")
                    ForEach(retailOptions, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 20, matching: .any(of: [.images, .videos])) {
                    Label("Library", systemImage: "photo.on.rectangle.angled")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    showCamera = true
                } label: {
                    Label("Camera", systemImage: "camera").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!CameraPicker.isAvailable)
            }
            if items.isEmpty {
                Text("No photos yet. Add your own pictures or videos of this cut to build a personal reference.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        Button { openMedia = item } label: {
                            MediaThumb(item: item)
                                .overlay(alignment: .topTrailing) {
                                    if item.retailCut != nil {
                                        Image(systemName: "tag.fill").font(.caption2).padding(4)
                                            .background(.ultraThinMaterial, in: Circle()).padding(4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let err = media.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
        }
        .onChange(of: pickerItems) { newItems in
            guard !newItems.isEmpty else { return }
            importItems(newItems)
            pickerItems = []
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { result in
                showCamera = false
                switch result {
                case .photo(let data): media.addPhoto(data: data, route: route, retailCut: tag.isEmpty ? nil : tag, note: "")
                case .video(let url): media.addVideo(fileURL: url, route: route, retailCut: tag.isEmpty ? nil : tag, note: "")
                case .cancelled: break
                }
            }
            .ignoresSafeArea()
        }
    }

    private func importItems(_ items: [PhotosPickerItem]) {
        importing = true
        let retail = tag.isEmpty ? nil : tag
        Task {
            for item in items {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                if isVideo {
                    if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                        await MainActor.run { media.addVideo(fileURL: movie.url, route: route, retailCut: retail, note: "") }
                        try? FileManager.default.removeItem(at: movie.url)
                    }
                } else if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run { media.addPhoto(data: data, route: route, retailCut: retail, note: "") }
                }
            }
            await MainActor.run { importing = false }
        }
    }
}
