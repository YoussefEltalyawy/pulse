import SwiftUI

/// Songs saved for offline listening: an .m4a file plus a small .json with the song's details, in the app's private storage.
@MainActor
@Observable
final class Downloads {
    private(set) var tracks: [Track] = []
    private(set) var arts: Set<String> = []                       // songs whose cover is saved next to the audio
    private(set) var totalBytes: Int64 = 0
    private let dir: URL
    static weak var current: Downloads?

    init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        var d = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true                           // big files; they can be downloaded again
        try? d.setResourceValues(rv)
        dir = d
        reload()
        Downloads.current = self
        Task { for t in tracks { await fetchArt(t, upgrade: true) } }     // covers for songs saved before this; old 600px copies are upgraded
    }

    func url(for id: String) -> URL? {
        let u = dir.appendingPathComponent("\(id).m4a")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    func has(_ id: String) -> Bool { url(for: id) != nil }

    /// The saved cover, so downloaded songs show their artwork offline.
    func artURL(for id: String) -> URL? { arts.contains(id) ? dir.appendingPathComponent("\(id).jpg") : nil }

    func fetchArt(_ t: Track, upgrade: Bool = false) async {
        guard let u = t.thumbnail else { return }
        if arts.contains(t.id), !(upgrade && lowResArt(t.id)) { return }
        guard let (d, r) = try? await URLSession.shared.data(from: resized(u, 1200)),
              (r as? HTTPURLResponse)?.statusCode == 200, UIImage(data: d) != nil else { return }
        let file = dir.appendingPathComponent("\(t.id).jpg")
        guard (try? d.write(to: file, options: .atomic)) != nil else { return }
        ImageCache.shared.invalidate(file)
        arts.insert(t.id)
    }

    private func lowResArt(_ id: String) -> Bool {
        let file = dir.appendingPathComponent("\(id).jpg")
        guard let data = try? Data(contentsOf: file), let img = UIImage(data: data) else { return true }
        return max(img.size.width * img.scale, img.size.height * img.scale) < 1000
    }

    /// Moves a finished download into place.
    func adopt(_ tmp: URL, track: Track) throws {
        let dest = dir.appendingPathComponent("\(track.id).m4a")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        try JSONEncoder().encode(track).write(to: dir.appendingPathComponent("\(track.id).json"), options: .atomic)
        tracks.removeAll { $0.id == track.id }
        tracks.insert(track, at: 0)
        updateTotalBytes()
        Task { await fetchArt(track) }
    }

    func remove(_ t: Track) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(t.id).m4a"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(t.id).json"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(t.id).jpg"))
        arts.remove(t.id)
        tracks.removeAll { $0.id == t.id }
        updateTotalBytes()
    }

    func size(for id: String) -> Int64 {
        let file = dir.appendingPathComponent("\(id).m4a")
        return Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func updateTotalBytes() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        totalBytes = files.filter { $0.pathExtension == "m4a" }.reduce(0) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var found: [(Date, Track)] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f), let t = try? JSONDecoder().decode(Track.self, from: data), has(t.id) else { continue }
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            found.append((date, t))
        }
        tracks = found.sorted { $0.0 > $1.0 }.map { $0.1 }
        arts = Set(files.filter { $0.pathExtension == "jpg" }.map { $0.deletingPathExtension().lastPathComponent })
        updateTotalBytes()
    }
}
