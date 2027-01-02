import Foundation

/// One photo per artist, kept between launches. YouTube hands out a different picture for the same artist depending on
/// where it is asked (search, charts, the artist's own page), so without this the photo changed while you looked at it.
/// The first photo seen is the one that stays, for a month.
@MainActor
final class ArtistImages {
    static let shared = ArtistImages()

    private struct Saved: Codable { var url: String; var at: Date }
    private struct Store: Codable { var ids: [String: Saved] = [:]; var names: [String: Saved] = [:]; var people: [String: String]? = [:] }        // people: name to artist id
    private var store = Store()
    private var lookups: [String: Task<Coll?, Never>] = [:]
    private var nobody = Set<String>()                          // names YouTube Music answered without a match, until the next launch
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

    /// There is no photo for this name, and that is certain (rather than not asked yet).
    func hasNone(name: String) -> Bool { nobody.contains(Self.key(name)) }

    /// The photo for a name, looked up once.
    func find(name: String, search: @escaping @MainActor (String) async -> [Coll]?) async -> URL? {
        if let u = known(name: name) { return u }
        return await artist(name: name, search: search) == nil ? nil : known(name: name)
    }

    /// The artist with this name, if it was looked up before.
    func knownArtist(_ name: String) -> Coll? {
        let key = Self.key(name)
        guard let id = store.people?[key] else { return nil }
        return Coll(kind: "artist", id: id, title: name, subtitle: nil, thumbnail: store.names[key]?.url)
    }

    /// The artist with this name, looked up once. A search that failed is tried again, and is never taken for "no such artist".
    func artist(name: String, search: @escaping @MainActor (String) async -> [Coll]?) async -> Coll? {
        let key = Self.key(name)
        guard !key.isEmpty, !nobody.contains(key) else { return nil }
        if let id = store.people?[key], let photo = store.names[key]?.url { return Coll(kind: "artist", id: id, title: name, subtitle: nil, thumbnail: photo) }
        if let running = lookups[key] { return await running.value }
        let job = Task { @MainActor () -> Coll? in
            for wait in [0, 1, 3] as [UInt64] {
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                guard let found = await search(name) else { continue }
                guard let c = Self.match(name, in: found), let url = c.thumbnail else { nobody.insert(key); return nil }
                remember(c)
                if store.names[key] == nil { store.names[key] = Saved(url: photo(c) ?? url, at: Date()) }
                store.people = (store.people ?? [:]).merging([key: c.id]) { _, new in new }
                save()
                return c
            }
            return nil
        }
        lookups[key] = job
        let c = await job.value
        lookups[key] = nil
        return c
    }

    /// Gets the photos of your most played artists ready in the background, so the stats open with every face in place.
    func warmUp(_ names: [String], search: @escaping @MainActor (String) async -> [Coll]?) async {
        await withTaskGroup(of: Void.self) { group in
            for n in names { group.addTask { @MainActor in _ = await self.find(name: n, search: search) } }
        }
        ImageCache.shared.prefetch(names.compactMap { known(name: $0).map { resized($0, ArtistImages.px) } }, maxPixels: CGFloat(ArtistImages.px))
    }
    /// The size the stats show photos at; one size everywhere, so each is downloaded once.
    nonisolated static let px = 400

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
