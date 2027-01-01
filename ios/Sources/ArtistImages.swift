import Foundation

/// One photo per artist, kept between launches. YouTube hands out a different picture for the same artist depending on
/// where it is asked (search, charts, the artist's own page), so without this the photo changed while you looked at it.
/// The first photo seen is the one that stays, for a month.
@MainActor
final class ArtistImages {
    static let shared = ArtistImages()

    private struct Saved: Codable { var url: String; var at: Date }
    private struct Store: Codable { var ids: [String: Saved] = [:]; var names: [String: Saved] = [:] }
    private var store = Store()
    private var lookups: [String: Task<URL?, Never>] = [:]
    private var saving = false
    private let file: URL
    private static let keep: TimeInterval = 30 * 86_400

    init(file: URL? = nil) {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        self.file = file ?? base.appendingPathComponent("artist-photos.json")
        if let d = try? Data(contentsOf: self.file), let s = try? JSONDecoder().decode(Store.self, from: d) { store = s }
        let old = Date().addingTimeInterval(-Self.keep)            // replaced between launches only, never while the app is open
        store.ids = store.ids.filter { $0.value.at > old }
        store.names = store.names.filter { $0.value.at > old }
    }

    /// The photo to show for an artist card or page. Anything that is not an artist keeps its own picture.
    func photo(_ c: Coll) -> String? {
        guard c.kind == "artist" else { return c.thumbnail }
        return store.ids[c.id]?.url ?? c.thumbnail
    }

    func remember(_ c: Coll) {
        guard c.kind == "artist", let t = c.thumbnail, !t.isEmpty, store.ids[c.id] == nil else { return }
        store.ids[c.id] = Saved(url: t, at: Date())
        save()
    }
    func remember(_ list: [Coll]) { list.forEach(remember) }

    /// A photo already known for a name (the listening stats only have names).
    func known(name: String) -> URL? { sizedURL(store.names[Self.key(name)]?.url, 400) }

    /// The photo for a name, looked up once.
    func find(name: String, search: @escaping @MainActor (String) async -> [Coll]?) async -> URL? {
        if let u = known(name: name) { return u }
        let key = Self.key(name)
        guard !key.isEmpty else { return nil }
        if let running = lookups[key] { return await running.value }
        let job = Task { @MainActor () -> URL? in
            guard let found = await search(name), let c = Self.match(name, in: found) else { return nil }
            remember(c)
            guard let url = photo(c) else { return nil }
            store.names[key] = Saved(url: url, at: Date())
            save()
            return sizedURL(url, 400)
        }
        lookups[key] = job
        let url = await job.value
        lookups[key] = nil
        return url
    }

    /// The artist with this name. A stranger from the top of the list is worse than no photo.
    static func match(_ name: String, in found: [Coll]) -> Coll? {
        let want = key(name)
        let usable = found.filter { $0.kind == "artist" && $0.thumbnail?.isEmpty == false }
        return usable.first { key($0.title) == want }
            ?? usable.first { let k = key($0.title); return k.count >= 4 && want.count >= 4 && (k.contains(want) || want.contains(k)) }
    }

    private static func key(_ s: String) -> String { SongMatch.normalize(s.folding(options: .diacriticInsensitive, locale: nil)) }

    private func save() {
        guard !saving else { return }                              // several photos at once are written together
        saving = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            saving = false
            writeNow()
        }
    }
    func writeNow() { if let d = try? JSONEncoder().encode(store) { try? d.write(to: file, options: .atomic) } }
}
