import SwiftUI
import AVFoundation

extension Track {
    var isLocalFile: Bool { id.hasPrefix("local-") }
}

private struct LocalRecord: Codable {
    let track: Track
    let ext: String
}

/// Audio files imported from the Files app. Pulse copies them into its private storage so they remain playable offline.
@MainActor
@Observable
final class LocalMusic {
    static let shared = LocalMusic()

    private(set) var tracks: [Track] = []
    private let dir: URL

    init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let d = base.appendingPathComponent("LocalMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dir = d
        reload()
    }

    func url(for id: String) -> URL? {
        guard id.hasPrefix("local-"), let record = record(for: id) else { return nil }
        let u = dir.appendingPathComponent("\(key(for: id)).\(record.ext)")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func remove(_ t: Track) {
        guard t.isLocalFile else { return }
        let key = key(for: t.id)
        for file in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.hasPrefix(key + ".") {
            try? FileManager.default.removeItem(at: file)
        }
        tracks.removeAll { $0.id == t.id }
    }

    /// Copies audio files chosen in Files and reads their embedded title, artist, duration and artwork when present.
    @discardableResult
    func importFiles(_ urls: [URL]) async -> Int {
        var added = 0
        for source in urls {
            let accessing = source.startAccessingSecurityScopedResource()
            let uuid = UUID().uuidString.lowercased()
            let ext = source.pathExtension.isEmpty ? "audio" : source.pathExtension.lowercased()
            let dest = dir.appendingPathComponent("\(uuid).\(ext)")
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: source, to: dest)
                if accessing { source.stopAccessingSecurityScopedResource() }

                let asset = AVURLAsset(url: dest)
                let duration = max(1, Int(((try? await asset.load(.duration)) ?? .zero).seconds.rounded()))
                let metadata = (try? await asset.load(.commonMetadata)) ?? []
                func meta(_ id: AVMetadataIdentifier) -> AVMetadataItem? {
                    AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first
                }
                var title = meta(.commonIdentifierTitle)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if title.isEmpty { title = source.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ") }
                let artist = meta(.commonIdentifierArtist)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Local file"
                let album = meta(.commonIdentifierAlbumName)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

                var artwork: URL?
                if let data = meta(.commonIdentifierArtwork)?.dataValue, UIImage(data: data) != nil {
                    let art = dir.appendingPathComponent("\(uuid).jpg")
                    try? data.write(to: art, options: .atomic)
                    artwork = art
                }

                let track = Track(id: "local-\(uuid)", title: title, artist: artist, seconds: duration, thumbnail: artwork, album: album)
                let record = LocalRecord(track: track, ext: ext)
                try JSONEncoder().encode(record).write(to: dir.appendingPathComponent("\(uuid).json"), options: .atomic)
                tracks.removeAll { $0.id == track.id }
                tracks.insert(track, at: 0)
                added += 1
            } catch {
                if accessing { source.stopAccessingSecurityScopedResource() }
                try? FileManager.default.removeItem(at: dest)
            }
        }
        return added
    }

    private func key(for id: String) -> String { String(id.dropFirst("local-".count)) }

    private func record(for id: String) -> LocalRecord? {
        let file = dir.appendingPathComponent("\(key(for: id)).json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(LocalRecord.self, from: data)
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var found: [(Date, Track)] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(LocalRecord.self, from: data) else { continue }
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            found.append((date, record.track))
        }
        tracks = found.sorted { $0.0 > $1.0 }.map { $0.1 }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
