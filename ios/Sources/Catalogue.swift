import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// YouTube Music's catalogue (search, artists, albums, playlists), asked directly from Swift. The engine's hidden web view
// can answer the same questions, but it does everything on one thread, has to start up first, and iOS may end it at any
// moment; it is now only the second way in. Nothing here touches the main thread.

/// A JSON tree that can be walked without unwrapping at every step.
struct J {
    let v: Any?
    init(_ v: Any?) { self.v = v }
    #if canImport(ObjectiveC)                                   // reading the parsed objects as they are; turning each into a Swift dictionary is slow
    private static func dict(_ n: Any?) -> NSDictionary? { n as? NSDictionary }
    #else
    private static func dict(_ n: Any?) -> [String: Any]? { n as? [String: Any] }
    #endif
    subscript(_ k: String) -> J { J(Self.dict(v)?[k]) }
    subscript(_ i: Int) -> J { let a = v as? [Any]; return J(a.flatMap { $0.indices.contains(i) ? $0[i] : nil }) }
    var list: [J] { (v as? [Any])?.map { J($0) } ?? [] }
    var string: String? { v as? String }
    var exists: Bool { v != nil && !(v is NSNull) }
    /// The text of { runs: [{ text }] } or { simpleText }.
    var text: String { self["runs"].exists ? self["runs"].list.compactMap { $0["text"].string }.joined() : self["simpleText"].string ?? "" }
    /// The address of the largest picture.
    var picture: String? { self["thumbnails"].list.last?["url"].string }
    var browseId: String { self["navigationEndpoint"]["browseEndpoint"]["browseId"].string ?? "" }

    private static let skipped: Set<String> = ["menu", "trackingParams", "responseContext", "frameworkUpdates"]       // large, and never needed
    /// Every value stored under `key`, anywhere below, in order.
    func all(_ key: String) -> [J] { var out: [J] = []; Self.walk(v, key, &out); return out }
    private static func walk(_ n: Any?, _ key: String, _ out: inout [J]) {
        if let a = n as? [Any] { for x in a { walk(x, key, &out) } }
        else if let d = dict(n) {
            if let hit = d[key] { out.append(J(hit)) }
            for (k, x) in d {
                guard let k = k as? String, k != key, !(x is String), !(x is NSNumber), !skipped.contains(k) else { continue }
                walk(x, key, &out)
            }
        }
    }
}

enum CatalogueError: LocalizedError {
    case refused(Int), unreadable, notFound
    var errorDescription: String? {
        switch self {
        case .refused(let s): return "YouTube Music answered \(s)"
        case .unreadable: return "YouTube Music's answer could not be read"
        case .notFound: return "This page is not on YouTube Music"
        }
    }
}

final class Catalogue: @unchecked Sendable {
    static let shared = Catalogue()

    /// One HTTP exchange; replaced in tests.
    typealias Exchange = @Sendable (URLRequest, _ attempt: Int) async throws -> (Data, Int)
    private let exchange: Exchange
    private let hedges: [Double]
    private let lock = NSLock()
    private var visitor = newVisitor()
    private var asked = 0

    /// hedges: when to ask again, seconds after the start, while there is no answer yet. A refusal is answered at once by the next try.
    init(hedges: [Double] = [0, 1.5, 3.5, 6, 9], exchange: Exchange? = nil) {
        self.hedges = hedges
        self.exchange = exchange ?? { req, n in try await Lines.shared.send(req, attempt: n) }
    }

    // MARK: asking

    /// A fresh anonymous visitor id, in the shape YouTube's own apps make up: { 1: random id, 5: seconds }.
    static func newVisitor(_ seconds: Int = Int(Date().timeIntervalSince1970)) -> String {
        let abc = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)
        var bytes: [UInt8] = [0x0a, 11]
        for _ in 0..<11 { bytes.append(abc.randomElement()!) }
        bytes.append(0x28)
        var n = seconds
        while n >= 128 { bytes.append(UInt8(n % 128 | 128)); n /= 128 }
        bytes.append(UInt8(n))
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "%3D")
    }

    /// YouTube refuses a visitor who asks a lot, so nobody asks for long.
    private func visitor(for attempt: Int) -> String {
        if attempt > 0 { return Self.newVisitor() }
        return lock.withLock {
            asked += 1
            if asked > 25 { visitor = Self.newVisitor(); asked = 1 }
            return visitor
        }
    }
    private func drop(_ v: String) { lock.withLock { if visitor == v { visitor = Self.newVisitor(); asked = 0 } } }

    private static let hosts = ["music.youtube.com", "www.youtube.com", "youtubei.googleapis.com"]
    private static let version = "1.20250219.01.00"

    private enum Event<T: Sendable>: Sendable { case won(T), lost(Error), clock(Int) }

    /// Asks YouTube, and again through another address, connection and visitor when it refuses or is slow. The first good answer counts.
    func ask<T: Sendable>(_ endpoint: String, _ fields: [String: any Sendable], loc: String, read: @escaping @Sendable (J) throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: Event<T>.self) { group in
            var next = 0, open = 0
            func start() {
                let n = next
                next += 1
                open += 1
                group.addTask {
                    do { return .won(try await self.once(endpoint, fields, loc: loc, attempt: n, read: read)) } catch { return .lost(error) }
                }
                if next < hedges.count {
                    let wait = hedges[next] - hedges[n], k = next
                    group.addTask { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)); return .clock(k) }
                }
            }
            start()
            var last: Error = CatalogueError.unreadable
            while let e = try await group.next() {
                try Task.checkCancellation()
                switch e {
                case .won(let v): group.cancelAll(); return v
                case .clock(let k): if k == next { start() }
                case .lost(let why):
                    open -= 1
                    last = why
                    if case CatalogueError.notFound = why { group.cancelAll(); throw why }
                    if next < hedges.count { start() } else if open == 0 { group.cancelAll(); throw last }
                }
            }
            throw last
        }
    }

    private func once<T>(_ endpoint: String, _ fields: [String: any Sendable], loc: String, attempt n: Int, read: (J) throws -> T) async throws -> T {
        let who = visitor(for: n), host = Self.hosts[n % Self.hosts.count]
        var body: [String: Any] = fields
        body["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": Self.version, "hl": "en", "gl": loc.isEmpty ? "US" : loc, "visitorData": who]]
        var req = URLRequest(url: URL(string: "https://\(host)/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        for (k, v) in ["Content-Type": "application/json", "X-Goog-Visitor-Id": who, "X-Youtube-Client-Name": "67", "X-Youtube-Client-Version": Self.version,
                       "Origin": "https://\(host)", "Referer": "https://\(host)/",
                       "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"] {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, status) = try await exchange(req, n)
        guard status == 200 else {
            drop(who)
            if status == 404 || status == 400 { throw CatalogueError.notFound }
            throw CatalogueError.refused(status)
        }
        guard let tree = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CatalogueError.unreadable }
        return try read(J(tree))
    }

    // MARK: rows

    enum Params {
        static let songs = "EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ==", videos = "EgWKAQIQAWoQEAMQBBAJEAoQBRAREBAQFQ=="
        static let albums = "EgWKAQIYAWoQEAMQBBAJEAoQBRAREBAQFQ==", artists = "EgWKAQIgAWoQEAMQBBAJEAoQBRAREBAQFQ=="
    }

    /// One row of a search, an album or a playlist.
    struct Row: Sendable {
        var type: String
        var track: RawTrack?
        var coll: Coll?
        var artistIds: [String] = []
        var plays = 0.0
        var year = ""
        var pos = 0
    }

    static func explicit(_ badges: J) -> Bool { badges.list.contains { $0["musicInlineBadgeRenderer"]["icon"]["iconType"].string == "MUSIC_EXPLICIT_BADGE" } }
    private static let kinds: Set<String> = ["song", "video", "artist", "album", "single", "ep", "playlist", "episode", "podcast", "profile"]
    static func parts(_ s: String) -> [String] { s.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    /// "3:45" or "1:02:03"
    static func isLength(_ s: String) -> Bool {
        let p = s.split(separator: ":", omittingEmptySubsequences: false)
        return (2...3).contains(p.count) && p.allSatisfy { !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } } && p.last!.count == 2
    }
    static func isYear(_ s: String) -> Bool { s.count == 4 && s.allSatisfy { ("0"..."9").contains($0) } }
    /// "2.1B views" is 2100000000
    static func count(_ s: String) -> Double {
        let w = s.lowercased().split(separator: " ")
        guard let i = w.firstIndex(where: { $0 == "plays" || $0 == "views" || $0 == "play" || $0 == "view" }), i > 0 else { return 0 }
        var n = String(w[i - 1]).replacingOccurrences(of: ",", with: "")
        let by: Double = n.hasSuffix("k") ? 1e3 : n.hasSuffix("m") ? 1e6 : n.hasSuffix("b") ? 1e9 : 1
        if by > 1 { n.removeLast() }
        return (Double(n) ?? 0) * by
    }

    static func row(_ x: J) -> Row? {
        let cols = x["flexColumns"].list.map { $0["musicResponsiveListItemFlexColumnRenderer"]["text"] }
        guard let first = cols.first else { return nil }
        let title = first.text, second = cols.count > 1 ? cols[1] : J(nil), runs = second["runs"].list
        guard !title.isEmpty else { return nil }
        let all = parts(second.text), bid = x.browseId
        let watch = x["overlay"].all("watchEndpoint").first ?? first["runs"][0]["navigationEndpoint"]["watchEndpoint"]
        let video = x["playlistItemData"]["videoId"].string ?? watch["videoId"].string
        let thumb = x["thumbnail"]["musicThumbnailRenderer"]["thumbnail"].picture
        let people = runs.filter { $0.browseId.hasPrefix("UC") }, ids = people.map { $0.browseId }
        let kind = all.first.map { $0.lowercased() }.flatMap { kinds.contains($0) ? $0 : nil } ?? ""
        let rest = kind.isEmpty ? all : Array(all.dropFirst())
        let year = rest.first(where: isYear) ?? "", hot = explicit(x["badges"])
        if bid.hasPrefix("MPREb") {
            let sub = (rest.filter { $0 != year } + (year.isEmpty ? [] : [year])).joined(separator: " · ")
            return Row(type: kind == "single" || kind == "ep" ? kind : "album", coll: Coll(kind: "album", id: bid, title: title, subtitle: sub, thumbnail: thumb, explicit: hot ? true : nil), artistIds: ids, year: year)
        }
        if bid.hasPrefix("UC") { return kind == "artist" ? Row(type: "artist", coll: Coll(kind: "artist", id: bid, title: title, subtitle: "", thumbnail: thumb), artistIds: ids) : nil }
        if bid.hasPrefix("VL") { return Row(type: "playlist", coll: Coll(kind: "playlist", id: String(bid.dropFirst(2)), title: title, subtitle: rest.first ?? "", thumbnail: thumb), artistIds: ids) }
        guard let video, bid.isEmpty, kind != "episode", kind != "podcast" else { return nil }
        let form = watch["watchEndpointMusicSupportedConfigs"]["watchEndpointMusicConfig"]["musicVideoType"].string ?? ""
        if form.contains("PODCAST") || (kind.isEmpty && isDate(rest.first ?? "")) { return nil }
        let named = rest.first { !isLength($0) && count($0) == 0 } ?? ""
        let album = cols.dropFirst().lazy.flatMap { $0["runs"].list }.first { $0.browseId.hasPrefix("MPREb") }
        let fixed = x["fixedColumns"].list.map { $0["musicResponsiveListItemFixedColumnRenderer"]["text"].text }
        let isVideo = form.isEmpty ? kind == "video" : !form.hasSuffix("_ATV")
        let track = RawTrack(videoId: video, title: title,
                             artists: people.isEmpty ? names(named) : people.compactMap { $0["text"].string }, artistIds: ids,
                             album: album?["text"].string, albumId: album?.browseId, video: isVideo ? true : nil, explicit: hot ? true : nil,
                             duration: rest.first(where: isLength) ?? fixed.first(where: isLength), thumbnail: thumb)
        return Row(type: "track", track: track, artistIds: ids, plays: max(cols.count > 2 ? count(cols[2].text) : 0, rest.map(count).max() ?? 0))
    }
    /// "Mar 3, 2024", as podcast episodes have
    private static func isDate(_ s: String) -> Bool {
        let p = s.split(separator: " ")
        return p.count == 3 && p[0].count == 3 && p[1].hasSuffix(",") && isYear(String(p[2]))
    }
    private static func names(_ s: String) -> [String] { s.replacingOccurrences(of: " & ", with: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    static func rows(_ d: J) -> [Row] { d.all("musicResponsiveListItemRenderer").compactMap(row) }

    /// The "Top result" card, in the same shape as a row.
    static func topCard(_ d: J) -> Row? {
        guard let c = d.all("musicCardShelfRenderer").first, let run = c["title"]["runs"].list.first?.v else { return nil }
        func col(_ runs: Any) -> [String: Any] { ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": runs]]] }
        var x: [String: Any] = ["flexColumns": [col([run]), col(c["subtitle"]["runs"].v ?? [Any]())]]
        if J(run)["navigationEndpoint"]["browseEndpoint"].exists { x["navigationEndpoint"] = J(run)["navigationEndpoint"].v }
        x["thumbnail"] = c["thumbnail"].v
        x["badges"] = c["subtitleBadges"].v
        return row(J(x))
    }

    // MARK: search

    private func search(_ q: String, _ params: String? = nil, loc: String) async throws -> (top: Row?, rows: [Row]) {
        var f: [String: any Sendable] = ["query": q]
        if let params { f["params"] = params }
        return try await ask("search", f, loc: loc) { (Self.topCard($0), Self.rows($0)) }
    }

    func suggest(_ q: String, loc: String = "") async throws -> [String] {
        try await ask("music/get_search_suggestions", ["input": q], loc: loc) { d in
            Array(d.all("searchSuggestionRenderer").map { $0["suggestion"].text }.filter { !$0.isEmpty }.prefix(8))
        }
    }

    /// The first page of songs (or music videos) for a text, in YouTube's order.
    func songs(_ q: String, videos: Bool = false, loc: String = "") async throws -> [RawTrack] {
        var seen = Set<String>()
        return try await search(q, videos ? Params.videos : Params.songs, loc: loc).rows.compactMap { $0.track }.filter { seen.insert($0.videoId).inserted }
    }

    func artists(_ name: String, loc: String = "") async throws -> [Coll] {
        Self.unique(try await search(name, Params.artists, loc: loc).rows.filter { $0.type == "artist" }.compactMap { $0.coll }, 15)
    }

    private static func unique(_ c: [Coll], _ n: Int) -> [Coll] { var seen = Set<String>(); return Array(c.filter { seen.insert($0.id).inserted }.prefix(n)) }

    private enum Part: Sendable { case mixed(Row?, [Row]), songs([Row]), videos([Row]), failed(Error), enough }

    /// Everything for the search page. `early` gets the songs and top result as soon as they are known; the result has the
    /// same songs in the same places, with the slower details added.
    func find(_ q: String, videos: Bool, loc: String = "", early: @escaping @Sendable (RawFind) async -> Void = { _ in }) async throws -> RawFind {
        try await withThrowingTaskGroup(of: Part.self) { group in
            func add(_ f: @escaping @Sendable () async throws -> Part) { group.addTask { do { return try await f() } catch { return .failed(error) } } }
            add { let r = try await self.search(q, loc: loc); return .mixed(r.top, r.rows) }
            add { .songs(try await self.search(q, Params.songs, loc: loc).rows) }
            if videos { add { .videos(try await self.search(q, Params.videos, loc: loc).rows) } }
            var left = videos ? 3 : 2, top: Row?, mixed: [Row]?, songs: [Row]?, clips: [Row]?, why: Error = CatalogueError.unreadable, out: RawFind?, waiting = false
            while left > 0, let p = try await group.next() {
                try Task.checkCancellation()
                switch p {
                case .mixed(let t, let r): top = t; mixed = r; left -= 1
                case .songs(let r): songs = r; left -= 1
                case .videos(let r): clips = r; left -= 1
                case .failed(let e): why = e; left -= 1
                case .enough: break
                }
                // usually all three arrive together; a slow one is given a moment and then added afterwards
                let some = !(mixed ?? []).isEmpty || !(songs ?? []).isEmpty
                if left > 0, out == nil, some {
                    if case .enough = p { out = Self.arrange(q, top, mixed ?? [], songs ?? [], clips ?? [], videos: videos, after: nil); await early(out!) }
                    else if !waiting { waiting = true; group.addTask { try? await Task.sleep(nanoseconds: 250_000_000); return .enough } }
                }
            }
            group.cancelAll()
            guard mixed != nil || songs != nil || clips != nil else { throw why }
            var full = Self.arrange(q, top, mixed ?? [], songs ?? [], clips ?? [], videos: videos, after: out)
            let bare = full.songs.filter { $0.duration == nil }.prefix(24).map { $0.videoId }
            if !bare.isEmpty || full.artists.isEmpty {
                let soFar = full, noArtists = full.artists.isEmpty
                await early(soFar)
                async let details = bare.isEmpty ? [:] : try? self.details(Array(bare), loc: loc)
                async let people = noArtists ? try? self.artists(q, loc: loc) : nil
                if let d = await details { full.songs = full.songs.map { d[$0.videoId].map($0.filled) ?? $0 } }
                if let a = await people { full.artists = Array(a.prefix(10)) }
            }
            return full
        }
    }

    /// Length, album and explicit mark for songs whose rows did not say.
    private func details(_ ids: [String], loc: String) async throws -> [String: RawTrack] {
        try await ask("music/get_queue", ["videoIds": ids], loc: loc) { d in
            var out: [String: RawTrack] = [:]
            for v in d.all("playlistPanelVideoRenderer") {
                guard let id = v["videoId"].string else { continue }
                let al = v["longBylineText"]["runs"].list.first { $0.browseId.hasPrefix("MPREb") }, len = v["lengthText"].text
                out[id] = RawTrack(videoId: id, title: nil, artists: nil, artistIds: nil, album: al?["text"].string, albumId: al?.browseId, video: nil,
                                   explicit: Self.explicit(v["badges"]) ? true : nil, duration: len.isEmpty ? nil : len, thumbnail: nil)
            }
            return out
        }
    }

    static func arrange(_ q: String, _ top: Row?, _ mixedRows: [Row], _ songRows: [Row], _ videoRows: [Row], videos: Bool, after shown: RawFind?) -> RawFind {
        var mixed = mixedRows
        if let t = top, t.type == "artist", let c = t.coll {
            for i in mixed.indices where mixed[i].track?.artists?.isEmpty == true { mixed[i].track!.artists = [c.title]; mixed[i].track!.artistIds = [c.id]; mixed[i].artistIds.append(c.id) }
        }
        var order: [String] = [], byId: [String: Row] = [:]
        func add(_ list: [Row]) {
            for (pos, r) in list.filter({ $0.track != nil }).enumerated() {
                let id = r.track!.videoId
                if var had = byId[id] {
                    had.pos = min(had.pos, pos); had.plays = max(had.plays, r.plays); had.track = had.track!.filled(r.track!); byId[id] = had
                } else { var n = r; n.pos = pos; byId[id] = n; order.append(id) }
            }
        }
        add(songRows)
        if let t = top, t.track != nil { add([t]) }
        add(mixed)
        add(Array(videoRows.prefix(10)))
        var list = order.compactMap { byId[$0] }.filter { !($0.track!.artists ?? []).isEmpty }
        if !videos { list = list.filter { $0.track!.video != true || $0.track!.videoId == top?.track?.videoId } }
        let ranked = Ranking.order(q, list, top)
        // a music video is left out when its song is in the list as well
        let songs = ranked.filter { $0.track!.video == true }.isEmpty ? [] : ranked.filter { $0.track!.video != true }.map { Ranking.Name($0.track!) }
        var rows = ranked.filter { r in
            guard r.track!.video == true else { return true }
            let n = Ranking.Name(r.track!)
            return !songs.contains { $0.same(n) }
        }
        if let shown {                                         // what is already on screen stays where it is
            let place = Dictionary(shown.songs.enumerated().map { ($1.videoId, $0) }, uniquingKeysWith: { a, _ in a })
            var kept = Set(rows.map { $0.track!.videoId })
            let first = shown.songs.compactMap { s in kept.remove(s.videoId) == nil ? nil : byId[s.videoId] }
            rows = first + rows.filter { place[$0.track!.videoId] == nil }
        }
        rows = Array(rows.prefix(40))

        let found = ([top].compactMap { $0 } + mixed).compactMap { $0.coll }
        let qw = Ranking.words(q)
        func weight(_ c: Coll) -> Int {
            if c.id == top?.coll?.id { return 3 }
            if rows.first?.artistIds.contains(c.id) == true { return 2 }
            let tw = Ranking.words(c.title)
            return qw.contains { Ranking.best($0, tw) > 0 } ? 1 : 0
        }
        let artists = unique(found.filter { $0.kind == "artist" }, 50).enumerated().map { ($0.offset, weight($0.element), $0.element) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map { $0.2 }
        return RawFind(top: top?.coll, songs: rows.map { $0.track! }, artists: Array(artists.prefix(10)),
                       albums: unique(found.filter { $0.kind == "album" }, 12), playlists: unique(found.filter { $0.kind == "playlist" }, 10))
    }

    // MARK: pages

    private func browse<T: Sendable>(_ id: String, _ params: String? = nil, loc: String, read: @escaping @Sendable (J) throws -> T) async throws -> T {
        var f: [String: any Sendable] = ["browseId": id]
        if let params { f["params"] = params }
        return try await ask("browse", f, loc: loc, read: read)
    }

    struct Release: Sendable { let type: String; let c: Coll }
    struct More: Sendable { let id: String; let params: String? }
    /// What an artist's page says at once, and where the rest of it is.
    struct ArtistFirst: Sendable { var page: PageData; var albums: [Release]; var singles: [Release]; var moreAlbums, moreSingles, moreSongs: More? }

    private static func release(_ x: J) -> Release? {
        guard x.browseId.hasPrefix("MPREb") else { return nil }
        let p = parts(x["subtitle"].text)
        let type = p.map { $0.lowercased() }.first { ["album", "single", "ep"].contains($0) } ?? ""
        return Release(type: type, c: Coll(kind: "album", id: x.browseId, title: x["title"].text, subtitle: p.filter { $0.lowercased() != "album" }.joined(separator: " · "),
                                           thumbnail: x["thumbnailRenderer"]["musicThumbnailRenderer"]["thumbnail"].picture, explicit: explicit(x["subtitleBadges"]) ? true : nil))
    }
    private static func more(_ e: J) -> More? { e["browseId"].string.map { More(id: $0, params: e["params"].string) } }

    static func artistFirst(_ d: J, id: String) throws -> ArtistFirst {
        let head = ["musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer", "musicHeaderRenderer"].map { d["header"][$0] }.first { $0.exists } ?? J(nil)
        let name = head["title"].text
        guard !name.isEmpty else { throw CatalogueError.notFound }
        let thumb = (head["thumbnail"].exists ? head["thumbnail"] : head["foregroundThumbnail"])["musicThumbnailRenderer"]["thumbnail"].picture
        let shelf = d.all("musicShelfRenderer").first
        let tracks = (shelf.map { rows(J($0["contents"].v)) } ?? []).compactMap { $0.track?.filled(artists: [name], ids: [id], thumbnail: thumb) }
        func carousel(_ word: String) -> ([Release], More?) {
            for s in d.all("musicCarouselShelfRenderer") {
                let h = s["header"]["musicCarouselShelfBasicHeaderRenderer"]
                guard h["title"].text.lowercased().hasPrefix(word) else { continue }
                return (s["contents"].all("musicTwoRowItemRenderer").compactMap(release), more(h["moreContentButton"]["buttonRenderer"]["navigationEndpoint"]["browseEndpoint"]))
            }
            return ([], nil)
        }
        let (a, ma) = carousel("albums"), (s, ms) = carousel("singles")
        return ArtistFirst(page: PageData(kind: "artist", title: name, thumbnail: thumb, subtitle: "", meta: "", tracks: tracks, albums: a.map { $0.c }, singles: s.map { $0.c }, radioVideoId: tracks.first?.videoId),
                           albums: a, singles: s, moreAlbums: ma, moreSingles: ms, moreSongs: shelf.flatMap { more($0["bottomEndpoint"]["browseEndpoint"]) })
    }

    func artistFirst(_ id: String, loc: String = "") async throws -> ArtistFirst { try await browse(id, loc: loc) { try Self.artistFirst($0, id: id) } }

    /// The complete lists of albums and singles, handed over each time another part of them arrives.
    func artistRest(_ first: ArtistFirst, id: String, loc: String = "", update: @escaping @Sendable (PageData) async -> Void) async -> PageData {
        enum Got: Sendable { case albums([Release]), singles([Release]), extra([Release], bySong: Bool), none }
        let name = first.page.title ?? ""
        return await withTaskGroup(of: Got.self) { group in
            for (m, isAlbums) in [(first.moreAlbums, true), (first.moreSingles, false)] {
                guard let m else { continue }
                group.addTask {
                    guard let r = try? await self.browse(m.id, m.params, loc: loc, read: { $0.all("musicTwoRowItemRenderer").compactMap(Self.release) }) else { return .none }
                    return isAlbums ? .albums(r) : .singles(r)
                }
            }
            // releases credited to this artist that YouTube leaves off the page
            group.addTask {
                guard let r = try? await self.search(name, Params.albums, loc: loc).rows else { return .none }
                return .extra(r.filter { $0.coll?.kind == "album" && $0.artistIds.contains(id) }.map { r in
                    Release(type: r.type, c: Coll(kind: "album", id: r.coll!.id, title: r.coll!.title, subtitle: [r.type == "album" ? "" : r.type == "ep" ? "EP" : "Single", r.year].filter { !$0.isEmpty }.joined(separator: " · "), thumbnail: r.coll!.thumbnail, explicit: r.coll!.explicit))
                }, bySong: false)
            }
            if let m = first.moreSongs {                       // the full list of top songs names the album of each
                group.addTask {
                    guard let r = try? await self.browse(m.id, m.params, loc: loc, read: { Self.rows($0) }) else { return .none }
                    return .extra(r.compactMap { r in
                        guard let t = r.track, let al = t.albumId, let title = t.album, r.artistIds.first == id else { return nil }
                        let single = Ranking.bare(title) == Ranking.bare(t.title ?? "")
                        return Release(type: single ? "single" : "album", c: Coll(kind: "album", id: al, title: title, subtitle: single ? "Single" : "", thumbnail: t.thumbnail))
                    }, bySong: true)
                }
            }
            var albums = first.albums, singles = first.singles, found: [Release] = [], linked: [Release] = []
            var page = first.page
            for await g in group {
                switch g {
                case .albums(let r): albums = r.count >= albums.count ? r : albums + r
                case .singles(let r): singles = r.count >= singles.count ? r : singles + r
                case .extra(let r, let bySong): if bySong { linked = r } else { found = r }
                case .none: continue
                }
                let now = Self.merge(albums, singles, found, linked)
                if now.0 == page.albums, now.1 == page.singles { continue }
                page.albums = now.0
                page.singles = now.1
                await update(page)
            }
            return page
        }
    }

    static func merge(_ a: [Release], _ s: [Release], _ found: [Release], _ linked: [Release]) -> ([Coll], [Coll]) {
        func plain(_ r: Release) -> String { Ranking.fold(Ranking.withoutBrackets(r.c.title, onlyFeat: true)) }
        func year(_ r: Release) -> Int {
            r.c.subtitle.flatMap { s in s.split(whereSeparator: { !$0.isNumber }).first { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) }.flatMap { Int($0) } } ?? 0
        }
        var known = Set((a + s + found).map(plain))
        let extra = found + linked.filter { known.insert(plain($0)).inserted }
        let ids = Set((a + s).map { $0.c.id }), names = Set((a + s).map { Ranking.fold($0.c.title) + String(year($0)) })
        let late = extra.filter { !ids.contains($0.c.id) && !names.contains(Ranking.fold($0.c.title) + String(year($0))) }
        func tidy(_ list: [Release], _ add: [Release]) -> [Coll] {
            let all = add.isEmpty ? list : (list + add).enumerated().sorted { x, y in
                let p = year(x.element), q = year(y.element)
                return p != q ? p > q : x.offset < y.offset
            }.map { $0.element }
            return unique(all.map { $0.c }, .max)
        }
        return (tidy(a, late.filter { $0.type == "album" }), tidy(s, late.filter { $0.type != "album" }))
    }

    /// Songs like this one. Empty when it is a music video: the engine first looks for its song version then.
    func radio(_ id: String, loc: String = "") async throws -> [RawTrack] {
        try await ask("next", ["videoId": id, "playlistId": "RDAMVM" + id, "params": "wAEB", "isAudioOnly": true, "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"], loc: loc) { d in
            guard let panel = d.all("playlistPanelRenderer").first else { throw CatalogueError.unreadable }
            var seen = Set<String>(), out: [RawTrack] = []
            for c in panel["contents"].list {
                let wrap = c["playlistPanelVideoWrapperRenderer"]
                let main = (wrap.exists ? wrap["primaryRenderer"] : c)["playlistPanelVideoRenderer"]
                let twin = wrap["counterpart"][0]["counterpartRenderer"]["playlistPanelVideoRenderer"]
                let use = [main, twin].first { Self.panelTrack($0)?.video == nil && $0.exists } ?? main       // the song rather than its video, when both are known
                if let t = Self.panelTrack(use), seen.insert(t.videoId).inserted { out.append(t) }
            }
            return out.first?.video == true && out.first?.videoId == id ? [] : out
        }
    }
    private static func panelTrack(_ v: J) -> RawTrack? {
        guard let id = v["videoId"].string, !v["title"].text.isEmpty else { return nil }
        let runs = v["longBylineText"]["runs"].list, people = runs.filter { $0.browseId.hasPrefix("UC") }, al = runs.first { $0.browseId.hasPrefix("MPREb") }
        let form = v["navigationEndpoint"]["watchEndpoint"]["watchEndpointMusicSupportedConfigs"]["watchEndpointMusicConfig"]["musicVideoType"].string ?? ""
        let len = v["lengthText"].text
        return RawTrack(videoId: id, title: v["title"].text, artists: people.isEmpty ? names(parts(v["longBylineText"].text).first ?? "") : people.compactMap { $0["text"].string },
                        artistIds: people.map { $0.browseId }, album: al?["text"].string, albumId: al?.browseId, video: form.isEmpty || form.hasSuffix("_ATV") ? nil : true,
                        explicit: explicit(v["badges"]) ? true : nil, duration: len.isEmpty ? nil : len, thumbnail: v["thumbnail"].picture)
    }

    func album(_ id: String, loc: String = "") async throws -> PageData {
        try await browse(id, loc: loc) { d in
            guard let h = d.all("musicResponsiveHeaderRenderer").first, !h["title"].text.isEmpty else { throw CatalogueError.notFound }
            let title = h["title"].text, thumb = h["thumbnail"]["musicThumbnailRenderer"]["thumbnail"].picture
            let line = h["straplineTextOne"], people = line["runs"].list.filter { $0.browseId.hasPrefix("UC") }
            let names = (people.isEmpty ? [line.text] : people.compactMap { $0["text"].string }).filter { !$0.isEmpty }, ids = people.map { $0.browseId }
            let year = Self.parts(h["subtitle"].text).first(where: Self.isYear)
            let rows = Self.rows(J(d.all("musicShelfRenderer").first?["contents"].v))
            return PageData(kind: "album", title: title, thumbnail: thumb, subtitle: names.joined(separator: ", "),
                            meta: ([year].compactMap { $0 } + Self.parts(h["secondSubtitle"].text)).joined(separator: " · "),
                            tracks: rows.compactMap { $0.track?.filled(artists: names, ids: ids, thumbnail: thumb, album: title, albumId: id) }, albums: nil, singles: nil, radioVideoId: nil)
        }
    }

    func playlist(_ id: String, loc: String = "") async throws -> PageData {
        try await browse(id.hasPrefix("VL") ? id : "VL" + id, loc: loc) { d in
            guard let h = d.all("musicResponsiveHeaderRenderer").first ?? d.all("musicDetailHeaderRenderer").first, !h["title"].text.isEmpty else { throw CatalogueError.notFound }
            let thumb = h["thumbnail"].all("thumbnails").first.flatMap { $0.list.last?["url"].string }
            let shelf = d.all("musicPlaylistShelfRenderer").first ?? d.all("musicShelfRenderer").first
            let tracks = Self.rows(J(shelf?["contents"].v)).compactMap { $0.track?.filled(artists: nil, ids: nil, thumbnail: thumb) }
            guard !tracks.isEmpty else { throw CatalogueError.unreadable }
            let by = h["straplineTextOne"].text
            return PageData(kind: "playlist", title: h["title"].text, thumbnail: thumb, subtitle: by.isEmpty ? h["facepile"]["avatarStackViewModel"]["text"]["content"].string ?? "" : by,
                            meta: Self.parts(h["secondSubtitle"].text).first ?? "", tracks: tracks, albums: nil, singles: nil, radioVideoId: nil)
        }
    }
}

extension RawTrack {
    /// The same song with what `o` knows and it doesn't.
    func filled(_ o: RawTrack) -> RawTrack {
        var t = self
        t.duration = duration ?? o.duration; t.album = album ?? o.album; t.albumId = albumId ?? o.albumId; t.explicit = explicit ?? o.explicit
        return t
    }
    func filled(artists names: [String]?, ids: [String]?, thumbnail pic: String?, album al: String? = nil, albumId alId: String? = nil) -> RawTrack {
        var t = self
        if (artists ?? []).isEmpty, let names { t.artists = names; t.artistIds = ids }
        else if (artistIds ?? []).isEmpty, let ids, !ids.isEmpty, artists == names { t.artistIds = ids }       // named without a link
        t.thumbnail = thumbnail ?? pic; t.album = album ?? al; t.albumId = albumId ?? alId
        return t
    }
}

/// Orders songs by what was typed. YouTube's own order often puts small covers above the famous original, so it is only one
/// signal: the words typed (in the title or the artist), how often a song is played, and whether it is a remix, cover or
/// karaoke version nobody asked for count as well.
enum Ranking {
    /// Lower case, no accents or Arabic vowel marks, one spelling for alef / ya / ta marbuta, words only.
    static func fold(_ s: String) -> String {
        var out = String.UnicodeScalarView(), gap = false
        for u in s.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            let v = u.value
            if (0x300...0x36f).contains(v) || (0x64b...0x65f).contains(v) || v == 0x670 || v == 0x640 || v == 0x27 || v == 0x2019 || v == 0x60 { continue }
            guard u.properties.isAlphabetic || u.properties.numericType != nil else { gap = true; continue }
            if gap, !out.isEmpty { out.append(" ") }
            gap = false
            out.append(v == 0x671 ? "\u{627}" : v == 0x649 ? "\u{64a}" : v == 0x629 ? "\u{647}" : u)
        }
        return String(out)
    }
    static func words(_ s: String) -> [String] { fold(s).split(separator: " ").map(String.init) }
    /// Without "(…)" and "[…]"; or only without "(feat. …)".
    static func withoutBrackets(_ s: String, onlyFeat: Bool = false) -> String {
        s.replacingOccurrences(of: onlyFeat ? "[\\(\\[]feat[^\\)\\]]*[\\)\\]]" : "[\\(\\[][^\\)\\]]*[\\)\\]]", with: " ", options: [.regularExpression, .caseInsensitive])
    }
    static func bare(_ s: String) -> String { fold(withoutBrackets(s)) }

    struct Name {
        let title: String, artists: Set<String>
        init(_ t: RawTrack) { title = bare(t.title ?? ""); artists = Set((t.artists ?? []).map(fold)) }
        func same(_ o: Name) -> Bool { title == o.title && !artists.isDisjoint(with: o.artists) }
    }

    /// How well one typed word fits one word of a title: 1 exact, less for an unfinished word or a typo.
    static func fit(_ q: String, _ w: String) -> Double {
        if q == w { return 1 }
        let a = Array(q.unicodeScalars), b = Array(w.unicodeScalars)
        if a.count >= 2, b.starts(with: a) { return 0.9 }
        let n = min(a.count, b.count), slack = n >= 8 ? 2 : n >= 4 ? 1 : 0
        if slack == 0 || abs(a.count - b.count) > slack { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var next = [i]
            for j in 1...b.count { next.append(min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))) }
            row = next
        }
        return row[b.count] <= slack ? 0.8 : 0
    }
    static func best(_ q: String, _ list: [String]) -> Double { list.reduce(0) { max($0, fit(q, $1)) } }
    private static func arabic(_ s: String) -> Bool { s.unicodeScalars.contains { (0x600...0x6ff).contains($0.value) } }
    private static let variants = ["remix", "cover", "karaoke", "slowed", "sped", "speed", "reverb", "instrumental", "parody", "8d", "nightcore", "tribute", "lofi", "lo fi", "mashup", "reaction", "reacts", "live", "acoustic", "clean", "edit", "edits", "ringtone", "lyric", "lyrics", "piano", "originally performed", "in the style of", "made famous"]

    static func order(_ q: String, _ rows: [Catalogue.Row], _ top: Catalogue.Row?) -> [Catalogue.Row] {
        let qw = words(q), fq = fold(q), lead = top?.track.map { Name($0) }, qArabic = arabic(q)
        func score(_ r: Catalogue.Row) -> Double {
            let t = r.track!, title = t.title ?? "", people = t.artists ?? []
            let tw = words(title), aw = words(people.joined(separator: " ")), bw = words(withoutBrackets(title))
            var cover = qw.map { max(best($0, tw), best($0, aw)) }.reduce(0, +) / Double(max(1, qw.count))
            // "تملي معاك" finds "Tamally Maak": the letters can't be compared, so trust YouTube's order instead
            if qArabic != arabic(title + people.joined()) { cover = max(cover, 0.9 - 0.03 * Double(r.pos)) }
            let left = bw.filter { w in !qw.contains { fit($0, w) > 0 } }.count            // title words nobody typed
            let inTitle = qw.contains { best($0, bw) > 0 }
            var s = 2.4 * cover + 1.5 * log10(1 + r.plays) / 9.5 + 0.6 / (1 + 0.2 * Double(r.pos))
            if inTitle, !bw.isEmpty { s += 0.7 * (1 - Double(left) / Double(bw.count)) }
            let padded = " " + fold(title) + " "
            if let v = variants.first(where: { padded.contains(" " + $0 + " ") }), !fq.contains(v) { s -= 0.6 }
            if t.video == true {
                s -= 0.35
                let len = (t.duration ?? "").split(separator: ":").compactMap { Int($0) }
                if len.count == 3 || (len.count == 2 && len[0] >= 20) { s -= 0.5 }          // hour-long compilations
            }
            if let lead, t.videoId == top!.track!.videoId || lead.same(Name(t)) { s += 0.7 }
            if top?.type == "artist", let id = top?.coll?.id, r.artistIds.contains(id) { s += 0.5 }
            return s
        }
        return rows.enumerated().map { ($0.offset, score($0.element), $0.element) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map { $0.2 }
    }
}

/// The connections to YouTube. One is kept open so a request costs a single round trip; a request that got no answer goes
/// out on a new one, because a connection can be dead without anyone noticing (after the phone slept or changed network).
final class Lines: @unchecked Sendable {
    static let shared = Lines()
    private let lock = NSLock()
    private var main = Lines.make()
    private var used = Date()

    private static func make() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }

    func send(_ req: URLRequest, attempt: Int) async throws -> (Data, Int) {
        #if canImport(Network)
        if attempt == 4, let url = req.url {                    // the last way: our own IPv4 client
            let r = try await v4Request(url: url, method: "POST", headers: req.allHTTPHeaderFields ?? [:], body: req.httpBody, timeout: 12)
            return (r.body, r.status)
        }
        #endif
        let s = attempt == 0 ? lock.withLock { used = Date(); return main } : Self.make()
        defer { if attempt > 0 { s.finishTasksAndInvalidate() } }
        let (d, r) = try await s.data(for: req)
        return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Called at launch and when the app comes back: opens the connection before it is needed.
    func wake() {
        let s: URLSession = lock.withLock {
            if Date().timeIntervalSince(used) > 45 { main.finishTasksAndInvalidate(); main = Self.make() }
            used = Date()
            return main
        }
        Task.detached { _ = try? await s.data(from: URL(string: "https://music.youtube.com/generate_204")!) }
    }
}
