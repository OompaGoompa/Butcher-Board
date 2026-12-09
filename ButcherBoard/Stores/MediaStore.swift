import Foundation
import SwiftUI
import UIKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct MediaItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case photo, video }
    var id: UUID
    var animalId: String
    var mapId: String
    var partId: String
    var retailCut: String?
    var kind: Kind
    var fileName: String
    var thumbName: String
    var note: String
    var date: Date
}

/// Stores photos & videos in Documents/Media with an index file. The Documents folder is
/// visible in the Files app (On My iPhone › Butcher Board).
final class MediaStore: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    @Published var lastError: String?

    let docs: URL
    let mediaDir: URL
    private let indexURL: URL

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = documents.appendingPathComponent("Media", isDirectory: true)
        docs = documents
        mediaDir = dir
        indexURL = documents.appendingPathComponent("media-index.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    // MARK: Queries

    func items(animal: String, map: String? = nil, part: String? = nil) -> [MediaItem] {
        items.filter { $0.animalId == animal && (map == nil || $0.mapId == map) && (part == nil || $0.partId == part) }
            .sorted { $0.date > $1.date }
    }

    func count(animal: String, map: String, part: String) -> Int {
        items.reduce(0) { $0 + (($1.animalId == animal && $1.mapId == map && $1.partId == part) ? 1 : 0) }
    }

    func url(for item: MediaItem) -> URL { mediaDir.appendingPathComponent(item.fileName) }
    func thumbURL(for item: MediaItem) -> URL { mediaDir.appendingPathComponent(item.thumbName) }

    // MARK: Adding

    func addPhoto(data: Data, route: PartRoute, retailCut: String?, note: String) {
        let id = UUID()
        let ext = Self.imageExtension(for: data)
        let name = "\(id.uuidString).\(ext)"
        let thumb = "\(id.uuidString)_thumb.jpg"
        do {
            try data.write(to: mediaDir.appendingPathComponent(name), options: .atomic)
            if let t = Self.thumbnail(fromImageData: data) {
                try t.write(to: mediaDir.appendingPathComponent(thumb), options: .atomic)
            }
            append(MediaItem(id: id, animalId: route.animalId, mapId: route.mapId, partId: route.partId,
                             retailCut: retailCut, kind: .photo, fileName: name, thumbName: thumb, note: note, date: Date()))
        } catch {
            lastError = "Couldn't save photo: \(error.localizedDescription)"
        }
    }

    func addVideo(fileURL: URL, route: PartRoute, retailCut: String?, note: String) {
        let id = UUID()
        let ext = fileURL.pathExtension.isEmpty ? "mov" : fileURL.pathExtension
        let name = "\(id.uuidString).\(ext)"
        let thumb = "\(id.uuidString)_thumb.jpg"
        let dest = mediaDir.appendingPathComponent(name)
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: fileURL, to: dest)
            if let t = Self.thumbnail(forVideo: dest) {
                try t.write(to: mediaDir.appendingPathComponent(thumb), options: .atomic)
            }
            append(MediaItem(id: id, animalId: route.animalId, mapId: route.mapId, partId: route.partId,
                             retailCut: retailCut, kind: .video, fileName: name, thumbName: thumb, note: note, date: Date()))
        } catch {
            lastError = "Couldn't save video: \(error.localizedDescription)"
        }
    }

    func update(_ item: MediaItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i] = item
        save()
    }

    func delete(_ item: MediaItem) {
        try? FileManager.default.removeItem(at: url(for: item))
        try? FileManager.default.removeItem(at: thumbURL(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    private func append(_ item: MediaItem) {
        items.append(item)
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        items = (try? dec.decode([MediaItem].self, from: data)) ?? []
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = .prettyPrinted
        do {
            try enc.encode(items).write(to: indexURL, options: .atomic)
        } catch {
            lastError = "Couldn't save media index: \(error.localizedDescription)"
        }
    }

    // MARK: Backup

    struct Backup: Codable {
        var version: Int
        var created: Date
        var media: [MediaItem]
        var files: [String: Data]
        var cutSheets: Data?
    }

    /// Writes a single backup file with all media, notes and cut sheets.
    func makeBackup(cutSheets: Data?) throws -> URL {
        var files: [String: Data] = [:]
        for item in items {
            for name in [item.fileName, item.thumbName] {
                if let d = try? Data(contentsOf: mediaDir.appendingPathComponent(name)) { files[name] = d }
            }
        }
        let backup = Backup(version: 1, created: Date(), media: items, files: files, cutSheets: cutSheets)
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        let data = try enc.encode(backup)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ButcherBoard-Backup-\(fmt.string(from: Date())).bbbackup")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Restores a backup. Existing items with the same id are kept; new ones are added.
    /// Returns the cut sheet data contained in the backup (if any) and how many items were added.
    func restore(from url: URL) throws -> (cutSheets: Data?, added: Int) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let backup = try PropertyListDecoder().decode(Backup.self, from: data)
        let existing = Set(items.map(\.id))
        var added = 0
        for item in backup.media where !existing.contains(item.id) {
            for name in [item.fileName, item.thumbName] {
                if let d = backup.files[name] {
                    try d.write(to: mediaDir.appendingPathComponent(name), options: .atomic)
                }
            }
            items.append(item)
            added += 1
        }
        save()
        return (backup.cutSheets, added)
    }

    // MARK: Helpers

    static func imageExtension(for data: Data) -> String {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(src) as String?,
              let ut = UTType(type) else { return "jpg" }
        return ut.preferredFilenameExtension ?? "jpg"
    }

    static func thumbnail(fromImageData data: Data, maxPixel: Int = 400) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }

    static func thumbnail(forVideo url: URL) -> Data? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 400, height: 400)
        guard let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }

    static func downsampledImage(at url: URL, maxPixel: Int = 2400) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Transferable wrapper so PhotosPicker can hand us a video file instead of loading it into memory.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
