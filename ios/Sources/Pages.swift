import SwiftUI
import Network

/// Whether the phone has a connection at all, so "you're offline" is only said when it is true.
@MainActor
@Observable
final class Reach {
    static let shared = Reach()
    private(set) var online = true
    @ObservationIgnored private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { @Sendable [weak self] p in
            let up = p.status != .unsatisfied
            Task { @MainActor in if let self, self.online != up { self.online = up } }
        }
        monitor.start(queue: DispatchQueue(label: "pulse.reach"))
    }
}

/// The last things that went wrong while asking YouTube, for Settings → Connection check.
enum Trouble {
    private static let key = "troubleLog"
    static func note(_ what: String, _ e: Error) {
        if e is CancellationError || (e as? URLError)?.code == .cancelled { return }
        let line = "\(Date().formatted(date: .abbreviated, time: .standard)) \(what): \(String(e.localizedDescription.prefix(140)))"
        UserDefaults.standard.set(Array((list + [line]).suffix(12)), forKey: key)
    }
    static var list: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
}

/// Album, playlist and artist pages. A page seen before shows at once from the saved copy; a new one shows what it has as
/// soon as it has it: for an artist the photo and songs first, then the albums as their lists arrive.
@MainActor
final class Pages {
    static let shared = Pages()
    private struct First: Sendable { let page: PageData; let artist: Catalogue.ArtistFirst? }
    private var running: [String: Task<First, Error>] = [:]
    private static let fresh: TimeInterval = 15 * 60

    private static func kind(_ c: Coll) -> String { ["album", "playlist", "artist"].contains(c.kind) ? c.kind : "playlist" }
    private static func key(_ c: Coll) -> String { "\(kind(c)):\(c.id):\(EngineHost.loc())" }

    /// The saved copy, read without waiting so the page's first frame already has it.
    func saved(_ c: Coll) -> PageData? { c.needsLookup || c.kind == "liked" ? nil : Saved.pages.read(Self.key(c), as: PageData.self)?.value }

    private func first(_ c: Coll) async throws -> First {
        let key = Self.key(c)
        if let r = running[key] { return try await r.value }
        let kind = Self.kind(c), id = c.id, loc = EngineHost.loc(), path = "/api/\(kind)/\(EngineHost.enc(c.id))"
        let job = Task { () async throws -> First in
            try await Race.run(after: 5, {
                let cat = Catalogue.shared
                switch kind {
                case "artist": let a = try await cat.artistFirst(id, loc: loc); return First(page: a.page, artist: a)
                case "album": return First(page: try await cat.album(id, loc: loc), artist: nil)
                default: return First(page: try await cat.playlist(id, loc: loc), artist: nil)
                }
            }, else: { First(page: try await EngineHost.shared.get(path), artist: nil) })
        }
        running[key] = job
        defer { running[key] = nil }
        do { return try await job.value } catch { Trouble.note("page \(kind)", error); throw error }
    }

    /// Calls `show` with the page, again each time more of it is known. Throws only when there is nothing to show.
    func open(_ c: Coll, show: @MainActor (PageData) -> Void) async throws {
        let key = Self.key(c), kept: (value: PageData, at: Date)? = Saved.pages.read(key)
        if let kept {
            show(kept.value)
            if Date().timeIntervalSince(kept.at) < Self.fresh { return }
        }
        let f: First
        do { f = try await first(c) } catch { if kept != nil { return }; throw error }
        try Task.checkCancellation()
        guard Self.kind(c) == "artist" else { show(f.page); Saved.pages.write(f.page, for: key); return }

        if var k = kept?.value {                                // the full lists of albums stay up while they are checked again
            k.tracks = f.page.tracks
            show(k)
        } else { show(f.page) }
        var whole = f.page
        if let a = f.artist {
            let updates = AsyncStream<PageData>.makeStream()
            let id = c.id, loc = EngineHost.loc()
            let rest = Task { () -> PageData in
                let p = await Catalogue.shared.artistRest(a, id: id, loc: loc) { updates.continuation.yield($0) }
                updates.continuation.finish()
                return p
            }
            for await p in updates.stream where kept == nil { show(p) }
            whole = await rest.value
        } else if let d: Discography = try? await EngineHost.shared.get("/api/discography/\(EngineHost.enc(c.id))") {
            whole.albums = d.albums
            whole.singles = d.singles
        }
        // a part that failed this time must not shorten what was known
        if let k = kept?.value {
            if (whole.albums?.count ?? 0) < (k.albums?.count ?? 0) { whole.albums = k.albums }
            if (whole.singles?.count ?? 0) < (k.singles?.count ?? 0) { whole.singles = k.singles }
        }
        Saved.pages.write(whole, for: key)
        if !Task.isCancelled { show(whole) }
    }

    /// Only the first part: a page's songs.
    func songs(_ c: Coll) async throws -> PageData {
        if let k: (value: PageData, at: Date) = Saved.pages.read(Self.key(c)), Date().timeIntervalSince(k.at) < 3600 { return k.value }
        return try await first(c).page
    }

    /// Gets a page that is likely to be opened next, quietly.
    func prefetch(_ c: Coll) {
        guard !c.needsLookup, c.kind != "liked", Saved.pages.read(Self.key(c), as: PageData.self) == nil else { return }
        Task { try? await open(c) { _ in } }
    }
}

extension EngineHost {
    /// An engine answer that is also kept between launches: the saved one shows at once, the new one when it is there.
    func kept<T: Codable & Sendable>(_ path: String, freshFor: TimeInterval = 1800, show: @MainActor (T) -> Void) async throws {
        let key = "get:\(path):\(Self.loc())", old: (value: T, at: Date)? = Saved.pages.read(key)
        if let old {
            show(old.value)
            if Date().timeIntervalSince(old.at) < freshFor { return }
        }
        do {
            let new: T = try await get(path)
            Saved.pages.write(new, for: key)
            show(new)
        } catch { if old == nil { throw error } }
    }

    /// Songs by the chosen artists (with songs like theirs) and in the chosen languages, taking turns.
    func mix(artists: [String], langs: [String], limit: Int) async -> [Track] {
        let loc = Self.loc()
        let lists: [[Track]] = await withTaskGroup(of: (Int, [Track]).self) { g in
            for (i, id) in artists.enumerated() {
                g.addTask { @MainActor in
                    guard let p = try? await Pages.shared.songs(Coll(kind: "artist", id: id, title: "", subtitle: nil, thumbnail: nil)) else { return (i, []) }
                    let own = (p.tracks ?? []).compactMap { Track($0) }
                    guard let seed = own.first else { return (i, []) }
                    return (i, own + ((try? await self.radio(seed.id)) ?? []).prefix(15))
                }
            }
            for (i, l) in langs.enumerated() {
                g.addTask { (artists.count + i, ((try? await Catalogue.shared.songs("new \(l) songs", loc: loc)) ?? []).compactMap { Track($0) }) }
            }
            var out = Array(repeating: [Track](), count: artists.count + langs.count)
            for await (i, l) in g { out[i] = l }
            return out
        }
        var seen = Set<String>(), out: [Track] = []
        for i in 0..<(lists.map { $0.count }.max() ?? 0) {
            for l in lists where i < l.count && seen.insert(l[i].id).inserted { out.append(l[i]) }
        }
        return Array(out.prefix(limit))
    }
}
