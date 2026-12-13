import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PartDetailView: View {
    let route: PartRoute
    @EnvironmentObject var content: ContentStore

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
    @State private var selectedCut: String?
    @State private var showPieces = true
    @State private var cutSheet: RetailCutRef?
    @State private var closeup: RetailCutRef?

    private var std: CutStandard {
        map.standardList.contains(settings.standard) ? settings.standard : (map.standardList.first ?? settings.standard)
    }
    private var route: PartRoute { PartRoute(animalId: animal.id, mapId: map.id, partId: part.id) }

    private var isInternal: Bool {
        map.regions.contains { $0.part == part.id && (animal.lofts[$0.loft]?.isInternal ?? false) }
    }

    private var sceneState: SceneState {
        var st = SceneState(animalId: animal.id, mapId: map.id)
        st.look = settings.look
        if part.hasPieces && showPieces {
            st.breakPart = part.id
            if let c = selectedCut { st.selectedCuts = part.pieceSet(for: c) }
            st.explode = 0.4
        } else {
            st.selected = part.id
            st.xray = isInternal
        }
        return st
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                AnimalSceneView(animal: animal, map: map, state: sceneState) { r in
                    if let n = r?.pieceName { selectedCut = (selectedCut == n) ? nil : n } else { selectedCut = nil }
                }
                if part.hasPieces {
                    Picker("View", selection: $showPieces) {
                        Text("Retail cuts").tag(true)
                        Text("On the animal").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 230)
                    .padding(8)
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal)
            .padding(.top, 6)

            if let cut = selectedCut, part.hasPieces, showPieces {
                RetailCutSummary(animal: animal, map: map, part: part, name: cut, standard: std)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal)
                    .padding(.top, 8)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    PartYieldBlock(animal: animal, map: map, part: part)

                    if part.hasPieces { breakdownSection }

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
        }
        .navigationTitle(part.name(std))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $openMedia) { item in MediaViewer(item: item) }
        .sheet(item: $cutSheet) { ref in RetailCutSheet(ref: ref) }
        .sheet(item: $closeup) { ref in CutCloseupSheet(ref: ref) }
        .animation(.easeInOut(duration: 0.2), value: selectedCut)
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

    /// Ordered list of everything that comes out of this primal.
    private var breakdownSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How it breaks down").font(.headline)
            Text("In cutting order. Tap a step to highlight it in 3D.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(part.pieceNames.enumerated()), id: \.element) { i, n in
                let info = part.pieceInfo(n)
                Button {
                    showPieces = true
                    selectedCut = (selectedCut == n) ? nil : n
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(width: 22, height: 22)
                            .background(Color(SceneBuilder.pieceColor(part, name: n)).opacity(0.85), in: Circle())
                            .foregroundStyle(.white)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(n).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                if let k = info?.piece.kindValue, k != "meat" {
                                    Text(k.capitalized).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            if let how = info?.piece.how {
                                Text(how).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(selectedCut == n ? Theme.accent.opacity(0.12) : Theme.card, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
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
                    HStack(spacing: 12) {
                        if r.model != nil {
                            Button {
                                closeup = RetailCutRef(route: route, name: r.name)
                            } label: { Label("Close-up", systemImage: "eye") }
                        }
                        if part.pieceNames.contains(r.name) || r.made != nil {
                            Button {
                                showPieces = true
                                selectedCut = r.name
                            } label: { Label("Show in 3D", systemImage: "cube") }
                        }
                        let c = media.items(animal: animal.id, map: map.id, part: part.id).filter { $0.retailCut == r.name }.count
                        Button {
                            cutSheet = RetailCutRef(route: route, name: r.name)
                        } label: { Label(c > 0 ? "Photos (\(c))" : "Add photos", systemImage: "photo") }
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.top, 2)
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

/// One retail cut: what it is, how to cut it, and your photos/videos of it.
struct RetailCutSheet: View {
    let ref: RetailCutRef
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss
    @State private var openMedia: MediaItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let r = content.part(ref.route) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let cut = r.part.retail.first(where: { $0.name == ref.name }), let mid = cut.model,
                           let model = content.cutModels[mid] {
                            CutCloseupPanel(model: model, modelId: mid, animalId: r.animal.id, initialForm: cut.form, height: 300)
                        }
                        RetailCutSummary(animal: r.animal, map: r.map, part: r.part, name: ref.name,
                                         standard: settings.standard, compact: false)
                        Text("From the \(r.name(preferring: settings.standard)) • \(r.animal.icon) \(r.animal.name)")
                            .font(.caption).foregroundStyle(.secondary)
                        MediaSection(route: ref.route, retailOptions: [], openMedia: $openMedia, fixedTag: ref.name)
                    }
                    .padding()
                }
            }
            .navigationTitle(ref.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $openMedia) { MediaViewer(item: $0) }
        }
    }
}

/// Photos & videos attached to one cut, plus add buttons.
struct MediaSection: View {
    let route: PartRoute
    let retailOptions: [String]
    @Binding var openMedia: MediaItem?
    var fixedTag: String? = nil
    @EnvironmentObject var media: MediaStore

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var tag: String = ""
    @State private var showCamera = false
    @State private var importing = false

    private var activeTag: String? { fixedTag ?? (tag.isEmpty ? nil : tag) }

    var body: some View {
        let all = media.items(animal: route.animalId, map: route.mapId, part: route.partId)
        let items = fixedTag == nil ? all : all.filter { $0.retailCut == fixedTag }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(fixedTag == nil ? "My photos & videos" : "My photos & videos of this cut").font(.headline)
                Spacer()
                if importing { ProgressView() }
            }
            if fixedTag == nil && !retailOptions.isEmpty {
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
                Text("No photos yet. Add your own pictures or videos to build a personal reference.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        Button { openMedia = item } label: {
                            MediaThumb(item: item)
                                .overlay(alignment: .topTrailing) {
                                    if item.retailCut != nil && fixedTag == nil {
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
                case .photo(let data): media.addPhoto(data: data, route: route, retailCut: activeTag, note: "")
                case .video(let url): media.addVideo(fileURL: url, route: route, retailCut: activeTag, note: "")
                case .cancelled: break
                }
            }
            .ignoresSafeArea()
        }
    }

    private func importItems(_ items: [PhotosPickerItem]) {
        importing = true
        let retail = activeTag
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
