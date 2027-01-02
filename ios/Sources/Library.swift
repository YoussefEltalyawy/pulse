import SwiftUI

struct Playlist: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var tracks: [Track]
}

private struct LibraryData: Codable, Sendable {
    var likes: [Track]
    var history: [Track]
    var playlists: [Playlist]
    var plays: [PlayEvent]
    var dislikes: [Track]
    var saved: [Coll]
    var playlistUses: [String: Int]
    var likeTs: [String: Double]
    var likeDel: [String: Double]
    var dislikeTs: [String: Double]
    var dislikeDel: [String: Double]
    var savedTs: [String: Double]
    var savedDel: [String: Double]
    var playlistTs: [String: Double]
    var playlistDel: [String: Double]
    var historyTs: [String: Double]

    enum CodingKeys: String, CodingKey {
        case likes, history, playlists, plays, dislikes, saved, playlistUses
        case likeTs, likeDel, dislikeTs, dislikeDel, savedTs, savedDel, playlistTs, playlistDel, historyTs
    }
    init(
        likes: [Track], history: [Track], playlists: [Playlist], plays: [PlayEvent],
        dislikes: [Track], saved: [Coll], playlistUses: [String: Int] = [:],
        likeTs: [String: Double] = [:], likeDel: [String: Double] = [:],
        dislikeTs: [String: Double] = [:], dislikeDel: [String: Double] = [:],
        savedTs: [String: Double] = [:], savedDel: [String: Double] = [:],
        playlistTs: [String: Double] = [:], playlistDel: [String: Double] = [:],
        historyTs: [String: Double] = [:]
    ) {
        self.likes = likes
        self.history = history
        self.playlists = playlists
        self.plays = plays
        self.dislikes = dislikes
        self.saved = saved
        self.playlistUses = playlistUses
        self.likeTs = likeTs
        self.likeDel = likeDel
        self.dislikeTs = dislikeTs
        self.dislikeDel = dislikeDel
        self.savedTs = savedTs
        self.savedDel = savedDel
        self.playlistTs = playlistTs
        self.playlistDel = playlistDel
        self.historyTs = historyTs
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        likes = try c.decodeIfPresent([Track].self, forKey: .likes) ?? []
        history = try c.decodeIfPresent([Track].self, forKey: .history) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        plays = try c.decodeIfPresent([PlayEvent].self, forKey: .plays) ?? []
        dislikes = try c.decodeIfPresent([Track].self, forKey: .dislikes) ?? []
        saved = try c.decodeIfPresent([Coll].self, forKey: .saved) ?? []
        playlistUses = try c.decodeIfPresent([String: Int].self, forKey: .playlistUses) ?? [:]
        likeTs = try c.decodeIfPresent([String: Double].self, forKey: .likeTs) ?? [:]
        likeDel = try c.decodeIfPresent([String: Double].self, forKey: .likeDel) ?? [:]
        dislikeTs = try c.decodeIfPresent([String: Double].self, forKey: .dislikeTs) ?? [:]
        dislikeDel = try c.decodeIfPresent([String: Double].self, forKey: .dislikeDel) ?? [:]
        savedTs = try c.decodeIfPresent([String: Double].self, forKey: .savedTs) ?? [:]
        savedDel = try c.decodeIfPresent([String: Double].self, forKey: .savedDel) ?? [:]
        playlistTs = try c.decodeIfPresent([String: Double].self, forKey: .playlistTs) ?? [:]
        playlistDel = try c.decodeIfPresent([String: Double].self, forKey: .playlistDel) ?? [:]
        historyTs = try c.decodeIfPresent([String: Double].self, forKey: .historyTs) ?? [:]
    }
}

/// Likes, listening history and playlists. Kept in one JSON file in the app's private storage.
@MainActor
@Observable
final class Library {
    private(set) var likes: [Track] = []
    private(set) var likedIDs = Set<String>()
    private(set) var history: [Track] = []
    private(set) var playlists: [Playlist] = []
    private(set) var plays: [PlayEvent] = []
    private(set) var dislikes: [Track] = []
    private(set) var dislikedIDs = Set<String>()
    private(set) var saved: [Coll] = []
    private(set) var playlistUses: [String: Int] = [:]

    /// The artists the stats put on top: this week's first, then those of all time.
    func topArtistNames(limit: Int) -> [String] {
        func top(_ list: [PlayEvent]) -> [String] {
            var secs: [String: Double] = [:]
            for p in list {
                let a = p.artist.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? ""
                if !a.isEmpty { secs[a, default: 0] += p.secs }
            }
            return secs.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { $0.key }
        }
        let week = Date().addingTimeInterval(-7 * 86_400)
        var seen = Set<String>()
        return Array((top(plays.filter { $0.at >= week }).prefix(limit) + top(plays)).filter { seen.insert($0).inserted }.prefix(limit))
    }

    @ObservationIgnored var onMutation: (() -> Void)?
    @ObservationIgnored private var likeTs: [String: Double] = [:]
    @ObservationIgnored private var likeDel: [String: Double] = [:]
    @ObservationIgnored private var dislikeTs: [String: Double] = [:]
    @ObservationIgnored private var dislikeDel: [String: Double] = [:]
    @ObservationIgnored private var savedTs: [String: Double] = [:]
    @ObservationIgnored private var savedDel: [String: Double] = [:]
    @ObservationIgnored private var playlistTs: [String: Double] = [:]
    @ObservationIgnored private var playlistDel: [String: Double] = [:]
    @ObservationIgnored private var historyTs: [String: Double] = [:]

    private let file: URL

    private static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
    private static func collKey(_ c: Coll) -> String { "\(c.kind):\(c.id)" }

    /// `file` is only given by tests; the app keeps its library in Application Support.
    private let atOnce: Bool                 // tests read the file straight back

    init(file override: URL? = nil) {
        atOnce = override != nil
        if let o = override {
            file = o
        } else {
            let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            file = (dir ?? FileManager.default.temporaryDirectory).appendingPathComponent("library.json")
        }
        if let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode(LibraryData.self, from: d) {
            likes = l.likes
            history = l.history
            playlists = l.playlists
            plays = l.plays
            dislikes = l.dislikes
            saved = l.saved
            playlistUses = l.playlistUses
            likeTs = l.likeTs
            likeDel = l.likeDel
            dislikeTs = l.dislikeTs
            dislikeDel = l.dislikeDel
            savedTs = l.savedTs
            savedDel = l.savedDel
            playlistTs = l.playlistTs
            playlistDel = l.playlistDel
            historyTs = l.historyTs
        }
        likedIDs = Set(likes.map { $0.id })
        dislikedIDs = Set(dislikes.map { $0.id })
    }

    nonisolated private static let disk = DispatchQueue(label: "pulse.library", qos: .userInitiated)
    nonisolated private static func write(_ d: LibraryData, to f: URL) { if let data = try? JSONEncoder().encode(d) { try? data.write(to: f, options: .atomic) } }

    private func save(notify: Bool = true) {
        likedIDs = Set(likes.map { $0.id })                      // keep the quick lookups in step with the lists
        dislikedIDs = Set(dislikes.map { $0.id })
        let d = LibraryData(
            likes: likes, history: history, playlists: playlists, plays: plays,
            dislikes: dislikes, saved: saved, playlistUses: playlistUses,
            likeTs: likeTs, likeDel: likeDel, dislikeTs: dislikeTs, dislikeDel: dislikeDel,
            savedTs: savedTs, savedDel: savedDel, playlistTs: playlistTs, playlistDel: playlistDel,
            historyTs: historyTs
        )
        // Thousands of plays take a while to write, and this runs each time a song starts: in order, but not while you wait.
        let f = file
        if atOnce { Self.write(d, to: f) } else { Self.disk.async { Self.write(d, to: f) } }
        if notify { onMutation?() }
    }

    func isLiked(_ t: Track) -> Bool { likedIDs.contains(t.id) }
    func isDisliked(_ t: Track) -> Bool { dislikedIDs.contains(t.id) }

    /// "Don't suggest this again". Returns true when the song is marked afterwards.
    @discardableResult
    func toggleDislike(_ t: Track) -> Bool {
        let now: Bool
        let ts = Self.nowMs()
        if isDisliked(t) {
            dislikes.removeAll { $0.id == t.id }
            dislikeDel[t.id] = ts
            now = false
        } else {
            dislikes.insert(t, at: 0)
            if dislikes.count > 300 { dislikes.removeLast(dislikes.count - 300) }
            dislikeTs[t.id] = ts
            dislikeDel.removeValue(forKey: t.id)
            now = true
        }
        save()
        return now
    }

    func isSaved(_ c: Coll) -> Bool { saved.contains { $0.kind == c.kind && $0.id == c.id } }
    /// Saves or removes an album, playlist or artist. Returns true when it is saved afterwards.
    @discardableResult
    func toggleSaved(_ c: Coll) -> Bool {
        let now: Bool
        let ts = Self.nowMs()
        let k = Self.collKey(c)
        if isSaved(c) {
            saved.removeAll { $0.kind == c.kind && $0.id == c.id }
            savedDel[k] = ts
            now = false
        } else {
            saved.insert(c, at: 0)
            savedTs[k] = ts
            savedDel.removeValue(forKey: k)
            now = true
        }
        save()
        return now
    }

    /// Returns true when the song is liked afterwards.
    @discardableResult
    func toggleLike(_ t: Track) -> Bool {
        let now: Bool
        let ts = Self.nowMs()
        if isLiked(t) {
            likes.removeAll { $0.id == t.id }
            likeDel[t.id] = ts
            now = false
        } else {
            likes.insert(t, at: 0)
            likeTs[t.id] = ts
            likeDel.removeValue(forKey: t.id)
            now = true
        }
        save()
        return now
    }

    func addHistory(_ t: Track) {
        history.removeAll { $0.id == t.id }
        history.insert(t, at: 0)
        historyTs[t.id] = Self.nowMs()
        if history.count > 200 { history.removeLast(history.count - 200) }
        save()
    }
    func clearHistory() { history = []; historyTs = [:]; save() }
    func clearPlays() { plays = []; save() }

    /// Called when a song stops playing (finished or skipped) after at least a few seconds.
    func recordPlay(_ t: Track, seconds: Double) {
        plays.append(PlayEvent(id: t.id, title: t.title, artist: t.artist, at: Date(), secs: seconds))
        if plays.count > 5000 { plays.removeFirst(plays.count - 5000) }
        save()
    }

    @discardableResult
    func newPlaylist(_ name: String, with t: Track? = nil) -> Playlist {
        let clean = name.trimmingCharacters(in: .whitespaces)
        let p = Playlist(name: clean.isEmpty ? "New playlist" : clean, tracks: t.map { [$0] } ?? [])
        playlists.insert(p, at: 0)
        playlistTs[p.id.uuidString] = Self.nowMs()
        playlistDel.removeValue(forKey: p.id.uuidString)
        save()
        return p
    }
    /// False when the song was already in the playlist.
    @discardableResult
    func add(_ t: Track, to id: UUID) -> Bool {
        guard let i = playlists.firstIndex(where: { $0.id == id }), !playlists[i].tracks.contains(where: { $0.id == t.id }) else { return false }
        playlists[i].tracks.append(t)
        playlistTs[id.uuidString] = Self.nowMs()
        save()
        return true
    }

    /// Replaces one version of a song everywhere the library references it, preserving positions and
    /// avoiding duplicates when the replacement was already saved separately.
    @discardableResult
    func replaceTrack(_ oldID: String, with replacement: Track) -> Bool {
        var changed = false
        func swap(_ arr: inout [Track]) {
            var seen = Set<String>()
            arr = arr.compactMap { t in
                let next = t.id == oldID ? replacement : t
                if next.id != t.id { changed = true }
                return seen.insert(next.id).inserted ? next : nil
            }
        }
        swap(&likes)
        swap(&history)
        swap(&dislikes)
        for i in playlists.indices { swap(&playlists[i].tracks) }
        if changed { save() }
        return changed
    }

    func remove(_ t: Track, from id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].tracks.removeAll { $0.id == t.id }
        playlistTs[id.uuidString] = Self.nowMs()
        save()
    }
    func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = clean
        playlistTs[id.uuidString] = Self.nowMs()
        save()
    }
    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        playlistDel[id.uuidString] = Self.nowMs()
        save()
    }
    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    /// Keeps a manual playlist order when songs are dragged in edit mode.
    func movePlaylistTracks(_ id: UUID, from offsets: IndexSet, to destination: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].tracks.move(fromOffsets: offsets, toOffset: destination)
        playlistTs[id.uuidString] = Self.nowMs()
        save()
    }

    /// Counts opening or playing a playlist, so Home can surface the ones used most.
    func markPlaylistUsed(_ id: UUID) {
        playlistUses[id.uuidString, default: 0] += 1
        save()
    }

    /// Used playlists ordered by explicit use, then by how often their songs appear in listening stats.
    func frequentPlaylists(limit: Int) -> [Playlist] {
        var songPlays: [String: Int] = [:]
        for play in plays { songPlays[play.id, default: 0] += 1 }
        let order = Dictionary(uniqueKeysWithValues: playlists.enumerated().map { ($0.element.id, $0.offset) })
        func score(_ p: Playlist) -> Int {
            let uses = playlistUses[p.id.uuidString] ?? 0
            let heard = p.tracks.reduce(0) { $0 + (songPlays[$1.id] ?? 0) }
            return uses * 5 + heard                      // opening a playlist is a strong recent-use signal
        }
        return Array(playlists.filter { score($0) > 0 }.sorted {
            let ls = score($0), rs = score($1)
            return ls == rs ? (order[$0.id] ?? 0) < (order[$1.id] ?? 0) : ls > rs
        }.prefix(limit))
    }

    struct ImportResult { var likes = 0, history = 0, playlists = 0, plays = 0, settings = 0 }

    /// Reads a Pulse backup (or a compatible yt-music backup) and merges its likes, history and playlists in. Nothing is replaced.
    func importWebBackup(_ file: Data) throws -> ImportResult {
        guard let root = try JSONSerialization.jsonObject(with: file) as? [String: Any],
              let app = root["app"] as? String,
              app == "pulse" || app == "yt-music",
              let data = root["data"] as? [String: Any] else {
            throw NSError(domain: "import", code: 1, userInfo: [NSLocalizedDescriptionKey: "That isn't a Pulse backup file"])
        }
        // each part is stored as a JSON string inside the file
        func part(_ key: String) -> Any? {
            guard let s = data[key] as? String, let d = s.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: d)
        }
        func tracks(_ any: Any?) -> [Track] {
            guard let arr = any as? [Any], let d = try? JSONSerialization.data(withJSONObject: arr),
                  let raw = try? JSONDecoder().decode([RawTrack].self, from: d) else { return [] }
            return raw.compactMap { Track($0) }
        }
        var out = ImportResult()
        let known = Set(likes.map { $0.id })
        let newLikes = tracks(part("likes")).filter { !known.contains($0.id) }
        likes.append(contentsOf: newLikes)                      // the web app lists newest first, and so do we
        out.likes = newLikes.count
        let seen = Set(history.map { $0.id })
        let newHist = tracks(part("history")).filter { !seen.contains($0.id) }
        history.append(contentsOf: newHist)
        out.history = newHist.count
        if let lib = part("library") as? [String: Any], let pls = lib["playlists"] as? [[String: Any]] {
            for p in pls {
                let name = (p["name"] as? String) ?? "Imported playlist"
                if playlists.contains(where: { $0.name == name }) { continue }
                playlists.append(Playlist(name: name, tracks: tracks(p["tracks"])))
                out.playlists += 1
            }
        }

        // songs marked "not interested", saved albums, playlists and artists, and the Mix genres
        let knownBad = Set(dislikes.map { $0.id })
        dislikes.append(contentsOf: tracks(part("dislikes")).filter { !knownBad.contains($0.id) })
        if let lib = part("library") as? [String: Any], let sv = lib["saved"] as? [[String: Any]],
           let d = try? JSONSerialization.data(withJSONObject: sv), let colls = try? JSONDecoder().decode([Coll].self, from: d) {
            for c in colls where !isSaved(c) && ["album", "playlist", "artist"].contains(c.kind) { saved.append(c) }
        }
        if let gs = part("genres") as? [[String: Any]] {
            let names = gs.compactMap { $0["name"] as? String }
            let cur = (UserDefaults.standard.string(forKey: "mixGenres") ?? "").split(separator: "|").map(String.init)
            let merged = cur + names.filter { !cur.contains($0) && !$0.contains("|") }
            UserDefaults.standard.set(merged.joined(separator: "|"), forKey: "mixGenres")
            out.settings += names.isEmpty ? 0 : 1
        }

        // listening stats: { log: [[epoch seconds, video id, seconds heard]], meta: { id: [title, artists, thumbnail, artist id] } }
        if let stats = part("stats") as? [String: Any], let log = stats["log"] as? [[Any]], let meta = stats["meta"] as? [String: [Any]] {
            let have = Set(plays.map { "\($0.id)|\(Int($0.at.timeIntervalSince1970))" })
            var added: [PlayEvent] = []
            for e in log where e.count >= 3 {
                guard let at = (e[0] as? NSNumber)?.doubleValue, let id = e[1] as? String, let secs = (e[2] as? NSNumber)?.doubleValue else { continue }
                if have.contains("\(id)|\(Int(at))") { continue }
                let m = meta[id] ?? []
                added.append(PlayEvent(id: id, title: (m.first as? String) ?? "", artist: (m.count > 1 ? m[1] as? String : nil) ?? "", at: Date(timeIntervalSince1970: at), secs: secs))
            }
            plays = (plays + added).sorted { $0.at < $1.at }
            if plays.count > 5000 { plays.removeFirst(plays.count - 5000) }
            out.plays = added.count
        }

        // the settings that exist here too: accent colour and non-music skipping
        if let s = part("settings") as? [String: Any] {
            if let a = s["accent"] as? String, a.hasPrefix("#"), a.count == 7 { UserDefaults.standard.set(a, forKey: "accent"); out.settings += 1 }
            if let sb = s["sponsorBlock"] as? Bool { UserDefaults.standard.set(sb, forKey: "sponsorBlock"); out.settings += 1 }
        }
        save()
        return out
    }
}


// MARK: backup file in the web app's format, so the web app can restore it too
extension Library {
    /// Everything the web app's "Back up to a file" holds that this app has too.
    func exportWebBackup() -> Data {
        func webTrack(_ t: Track) -> [String: Any] {
            var d: [String: Any] = ["videoId": t.id, "title": t.title, "duration": clock(Double(t.seconds)),
                                    "artists": t.artist.components(separatedBy: ", ").filter { !$0.isEmpty }]
            if let a = t.album { d["album"] = a }
            if let u = t.thumbnail { d["thumbnail"] = u.absoluteString }
            if t.video == true { d["video"] = true }
            return d
        }
        func json(_ o: Any) -> String {
            guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "[]" }
            return s
        }
        let real = { (l: [Track]) in l.filter { $0.id.count >= 6 }.map(webTrack) }
        let ms = { (d: Date) in Int(d.timeIntervalSince1970 * 1000) }

        var meta: [String: [String]] = [:]
        var log: [[Any]] = []
        for p in plays where p.id.count >= 6 {
            log.append([Int(p.at.timeIntervalSince1970), p.id, Int(p.secs)])
            meta[p.id] = [p.title, p.artist, "", ""]
        }
        let genres: [[String: String]] = (UserDefaults.standard.string(forKey: "mixGenres") ?? "").split(separator: "|").map(String.init).map { name in
            var slug = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            slug = String(slug.prefix(60))
            return ["id": slug.isEmpty ? "genre" : slug, "name": name]
        }
        let playlistsOut: [[String: Any]] = playlists.map { p in
            ["id": "L" + String(p.id.uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased(), "name": p.name, "tracks": real(p.tracks), "at": ms(Date())]
        }
        let savedOut: [[String: Any]] = saved.map { c in
            var d: [String: Any] = ["kind": c.kind, "id": c.id, "title": c.title, "subtitle": c.subtitle ?? "", "at": ms(Date())]
            if let t = c.thumbnail { d["thumbnail"] = t }
            return d
        }
        var settings: [String: Any] = ["sponsorBlock": UserDefaults.standard.bool(forKey: "sponsorBlock")]
        if let a = UserDefaults.standard.string(forKey: "accent"), a.hasPrefix("#") { settings["accent"] = a }

        let data: [String: String] = [
            "likes": json(real(likes)),
            "dislikes": json(real(dislikes)),
            "history": json(real(history)),
            "library": json(["playlists": playlistsOut, "saved": savedOut] as [String: Any]),
            "stats": json(["log": log, "meta": meta] as [String: Any]),
            "genres": json(genres),
            "settings": json(settings),
        ]
        let file: [String: Any] = ["app": "pulse", "version": 1, "at": ISO8601DateFormatter().string(from: Date()), "data": data]
        return (try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted])) ?? Data()
    }
}

// MARK: Two-way Pulse Account Sync
extension Library {
    func exportSyncDocument(preferences: [String: SyncPrefEntry]) -> SyncDocument {
        let now = Self.nowMs()
        var likesOut: [String: SyncTrackEntry] = [:]
        for (idx, t) in likes.enumerated() {
            let ts = likeTs[t.id] ?? (now - Double(idx))
            likesOut[t.id] = SyncTrackEntry(track: SyncTrack(t), updatedAt: ts, deleted: nil)
        }
        for (id, delTs) in likeDel where likesOut[id] == nil {
            let stub = SyncTrack(Track(id: id, title: "", artist: "", seconds: 0))
            likesOut[id] = SyncTrackEntry(track: stub, updatedAt: delTs, deleted: true)
        }

        var dislikesOut: [String: SyncTrackEntry] = [:]
        for (idx, t) in dislikes.enumerated() {
            let ts = dislikeTs[t.id] ?? (now - Double(idx))
            dislikesOut[t.id] = SyncTrackEntry(track: SyncTrack(t), updatedAt: ts, deleted: nil)
        }
        for (id, delTs) in dislikeDel where dislikesOut[id] == nil {
            let stub = SyncTrack(Track(id: id, title: "", artist: "", seconds: 0))
            dislikesOut[id] = SyncTrackEntry(track: stub, updatedAt: delTs, deleted: true)
        }

        var savedOut: [String: SyncCollEntry] = [:]
        for (idx, c) in saved.enumerated() {
            let k = Self.collKey(c)
            let ts = savedTs[k] ?? (now - Double(idx))
            savedOut[k] = SyncCollEntry(coll: SyncColl(c), updatedAt: ts, deleted: nil)
        }
        for (k, delTs) in savedDel where savedOut[k] == nil {
            let parts = k.split(separator: ":", maxSplits: 1).map(String.init)
            let stub = SyncColl(Coll(kind: parts.first ?? "album", id: parts.count > 1 ? parts[1] : k, title: "", subtitle: nil, thumbnail: nil))
            savedOut[k] = SyncCollEntry(coll: stub, updatedAt: delTs, deleted: true)
        }

        var playlistsOut: [String: SyncPlaylistEntry] = [:]
        for (idx, p) in playlists.enumerated() {
            let pid = p.id.uuidString
            let ts = playlistTs[pid] ?? (now - Double(idx))
            playlistsOut[pid] = SyncPlaylistEntry(
                id: pid,
                name: p.name,
                tracks: p.tracks.map(SyncTrack.init),
                updatedAt: ts,
                deleted: nil
            )
        }
        for (pid, delTs) in playlistDel where playlistsOut[pid] == nil {
            playlistsOut[pid] = SyncPlaylistEntry(id: pid, name: "", tracks: [], updatedAt: delTs, deleted: true)
        }

        let historyOut: [SyncHistoryItem] = history.enumerated().map { idx, t in
            SyncHistoryItem(track: SyncTrack(t), playedAt: historyTs[t.id] ?? (now - Double(idx * 1000)))
        }
        let playsOut: [SyncPlayEvent] = plays.map { p in
            SyncPlayEvent(id: p.id, title: p.title, artist: p.artist, at: p.at.timeIntervalSince1970 * 1000, secs: p.secs)
        }

        return SyncDocument(
            likes: likesOut,
            dislikes: dislikesOut,
            saved: savedOut,
            playlists: playlistsOut,
            history: historyOut,
            plays: playsOut,
            playlistUses: playlistUses,
            preferences: preferences
        )
    }

    func applySyncDocument(_ doc: SyncDocument) {
        // Likes
        var activeLikes: [(Track, Double)] = []
        var newLikeTs: [String: Double] = [:]
        var newLikeDel: [String: Double] = [:]
        for (id, entry) in doc.likes {
            if entry.deleted == true {
                newLikeDel[id] = entry.updatedAt
            } else {
                activeLikes.append((entry.track.toTrack(), entry.updatedAt))
                newLikeTs[id] = entry.updatedAt
            }
        }
        likes = activeLikes.sorted { $0.1 > $1.1 }.map { $0.0 }
        likeTs = newLikeTs
        likeDel = newLikeDel

        // Dislikes
        var activeDislikes: [(Track, Double)] = []
        var newDislikeTs: [String: Double] = [:]
        var newDislikeDel: [String: Double] = [:]
        for (id, entry) in doc.dislikes {
            if entry.deleted == true {
                newDislikeDel[id] = entry.updatedAt
            } else {
                activeDislikes.append((entry.track.toTrack(), entry.updatedAt))
                newDislikeTs[id] = entry.updatedAt
            }
        }
        dislikes = Array(activeDislikes.sorted { $0.1 > $1.1 }.map { $0.0 }.prefix(300))
        dislikeTs = newDislikeTs
        dislikeDel = newDislikeDel

        // Saved collections
        var activeSaved: [(Coll, Double)] = []
        var newSavedTs: [String: Double] = [:]
        var newSavedDel: [String: Double] = [:]
        for (k, entry) in doc.saved {
            if entry.deleted == true {
                newSavedDel[k] = entry.updatedAt
            } else {
                activeSaved.append((entry.coll.toColl(), entry.updatedAt))
                newSavedTs[k] = entry.updatedAt
            }
        }
        saved = activeSaved.sorted { $0.1 > $1.1 }.map { $0.0 }
        savedTs = newSavedTs
        savedDel = newSavedDel

        // Playlists
        var activePlaylists: [(Playlist, Double)] = []
        var newPlaylistTs: [String: Double] = [:]
        var newPlaylistDel: [String: Double] = [:]
        for (pid, entry) in doc.playlists {
            if entry.deleted == true {
                newPlaylistDel[pid] = entry.updatedAt
            } else {
                let uuid = UUID(uuidString: entry.id) ?? UUID()
                let pl = Playlist(id: uuid, name: entry.name, tracks: entry.tracks.map { $0.toTrack() })
                activePlaylists.append((pl, entry.updatedAt))
                newPlaylistTs[uuid.uuidString] = entry.updatedAt
            }
        }
        playlists = activePlaylists.sorted { $0.1 > $1.1 }.map { $0.0 }
        playlistTs = newPlaylistTs
        playlistDel = newPlaylistDel

        // History
        let sortedHist = doc.history.sorted { $0.playedAt > $1.playedAt }.prefix(200)
        history = sortedHist.map { $0.track.toTrack() }
        historyTs = Dictionary(uniqueKeysWithValues: sortedHist.map { ($0.track.id, $0.playedAt) })

        // Plays
        let sortedPlays = doc.plays.sorted { $0.at < $1.at }.suffix(5000)
        plays = sortedPlays.map { PlayEvent(id: $0.id, title: $0.title, artist: $0.artist, at: Date(timeIntervalSince1970: $0.at / 1000), secs: $0.secs) }

        // Playlist uses
        for (k, v) in doc.playlistUses {
            playlistUses[k] = max(playlistUses[k] ?? 0, v)
        }

        save(notify: false)
    }
}
