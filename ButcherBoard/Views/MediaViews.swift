import SwiftUI
import AVKit
import UIKit
import UniformTypeIdentifiers

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    enum Result {
        case photo(Data)
        case video(URL)
        case cancelled
    }

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var onFinish: (Result) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Result) -> Void
        init(onFinish: @escaping (Result) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                onFinish(.video(url))
            } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                onFinish(.photo(data))
            } else {
                onFinish(.cancelled)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(.cancelled)
        }
    }
}

// MARK: - Viewer

struct MediaViewer: View {
    @EnvironmentObject var media: MediaStore
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss

    let item: MediaItem
    @State private var note: String = ""
    @State private var tag: String = ""
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var confirmDelete = false
    @State private var zoom: CGFloat = 1

    private var ref: ContentStore.PartRef? {
        content.part(PartRoute(animalId: item.animalId, mapId: item.mapId, partId: item.partId))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Group {
                        if item.kind == .video {
                            if let player {
                                VideoPlayer(player: player)
                                    .frame(height: 320)
                            } else {
                                ProgressView().frame(height: 320)
                            }
                        } else if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(zoom)
                                .gesture(MagnificationGesture()
                                    .onChanged { zoom = max(1, min($0, 5)) }
                                    .onEnded { _ in withAnimation { zoom = 1 } })
                        } else {
                            ProgressView().frame(height: 320)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    if let ref {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(ref.animal.icon) \(ref.name(preferring: settings.standard))").font(.headline)
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Picker("Retail cut", selection: $tag) {
                            Text("Whole cut (no tag)").tag("")
                            ForEach(ref.part.retail) { Text($0.name).tag($0.name) }
                        }
                        .pickerStyle(.menu)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes").font(.subheadline.weight(.semibold))
                        TextField("What did you learn? Thickness, trim, where you cut…", text: $note, axis: .vertical)
                            .lineLimit(3...8)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        ShareLink(item: media.url(for: item)) { Label("Share", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.bordered)
                        Spacer()
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                            .buttonStyle(.bordered)
                    }
                }
                .padding()
            }
            .navigationTitle(item.kind == .video ? "Video" : "Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save(); dismiss() }
                }
            }
            .confirmationDialog("Delete this \(item.kind == .video ? "video" : "photo")?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    media.delete(item)
                    dismiss()
                }
            }
            .onAppear {
                note = item.note
                tag = item.retailCut ?? ""
                if item.kind == .video {
                    player = AVPlayer(url: media.url(for: item))
                } else {
                    let url = media.url(for: item)
                    Task.detached {
                        let img = MediaStore.downsampledImage(at: url)
                        await MainActor.run { image = img }
                    }
                }
            }
            .onDisappear { player?.pause() }
        }
    }

    private func save() {
        guard media.items.contains(where: { $0.id == item.id }) else { return }
        var updated = item
        updated.note = note
        updated.retailCut = tag.isEmpty ? nil : tag
        if updated != item { media.update(updated) }
    }
}

// MARK: - My Media tab

struct MediaLibraryView: View {
    @EnvironmentObject var media: MediaStore
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @State private var filter: String = "all"
    @State private var openMedia: MediaItem?
    @State private var showChooser = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Animal", selection: $filter) {
                        Text("All").tag("all")
                        ForEach(content.animals) { Text($0.icon).tag($0.id) }
                    }
                    .pickerStyle(.segmented)

                    let groups = grouped()
                    if groups.isEmpty {
                        ContentUnavailableView {
                            Label("No photos or videos yet", systemImage: "photo.on.rectangle")
                        } description: {
                            Text("Open any cut and add pictures or videos from your library or camera. They're saved on this phone, tagged to the cut.")
                        } actions: {
                            Button("Add to a cut") { showChooser = true }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 40)
                    }
                    ForEach(groups, id: \.key) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            NavigationLink(value: group.route) {
                                HStack {
                                    Text(group.title).font(.headline)
                                    Text("\(group.items.count)").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                                ForEach(group.items) { item in
                                    Button { openMedia = item } label: { MediaThumb(item: item) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !media.items.isEmpty {
                        Text("Files are also in the Files app: On My iPhone › Butcher Board › Media. Back up everything from More › Settings & backup.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("My Media")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showChooser = true } label: { Image(systemName: "plus") }
                }
            }
            .navigationDestination(for: PartRoute.self) { PartDetailView(route: $0) }
            .navigationDestination(for: Animal.self) { AnimalViewerView(animal: $0) }
            .sheet(item: $openMedia) { MediaViewer(item: $0) }
            .sheet(isPresented: $showChooser) {
                CutChooser { route in
                    showChooser = false
                    path.append(route)
                }
            }
        }
    }

    struct MediaGroup: Identifiable {
        let key: String
        let title: String
        let route: PartRoute
        let items: [MediaItem]
        var id: String { key }
    }

    private func grouped() -> [MediaGroup] {
        let filtered = media.items.filter { filter == "all" || $0.animalId == filter }
        let dict = Dictionary(grouping: filtered) { "\($0.animalId)/\($0.mapId)/\($0.partId)" }
        return dict.compactMap { key, items in
            guard let first = items.first,
                  let ref = content.part(PartRoute(animalId: first.animalId, mapId: first.mapId, partId: first.partId)) else { return nil }
            return MediaGroup(key: key, title: "\(ref.animal.icon) \(ref.name(preferring: settings.standard))",
                         route: ref.route, items: items.sorted { $0.date > $1.date })
        }
        .sorted { ($0.items.first?.date ?? .distantPast) > ($1.items.first?.date ?? .distantPast) }
    }
}

/// Pick animal + cut (used when adding media from the My Media tab).
struct CutChooser: View {
    var onPick: (PartRoute) -> Void
    @EnvironmentObject var content: ContentStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(content.animals) { a in
                    let m = a.map(for: settings.standard)
                    Section("\(a.icon) \(a.name)") {
                        ForEach(Array(m.parts.enumerated()), id: \.element.id) { i, p in
                            Button {
                                onPick(PartRoute(animalId: a.id, mapId: m.id, partId: p.id))
                            } label: {
                                HStack {
                                    ColorDot(color: Palette.color(forPartIndex: i))
                                    Text(p.name(settings.standard)).foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Choose a cut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
