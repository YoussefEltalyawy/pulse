import SwiftUI
import WebKit

struct StreamInfo: Decodable {
    let url: String
    let size: Int?
    let bitrate: Int?
    let itag: Int?
    let approxMs: Int?        // how long YouTube says the song is
}
struct RawTrack: Codable, Sendable, Equatable {
    let videoId: String
    let title: String?
    var artists: [String]?
    var artistIds: [String]? = nil
    var album: String?
    var albumId: String? = nil
    let video: Bool?
    var explicit: Bool?
    var duration: String?
    var thumbnail: String?
}
struct RawSection: Decodable { let items: [RawTrack] }

struct SignInInfo: Decodable {
    let url: String
    let code: String
    let expiresIn: Int?
}
struct AccountInfo: Decodable {
    let signedIn: Bool?
    let name: String?
    let handle: String?
    let error: String?
}

/// One shelf of the signed-in account's own YouTube Music home: songs, or albums and playlists.
struct YTShelf: Codable, Sendable {
    let title: String
    let tracks: [RawTrack]
    let colls: [Coll]
    enum CodingKeys: String, CodingKey { case title, kind, items }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(tracks.isEmpty ? "colls" : "tracks", forKey: .kind)
        if tracks.isEmpty { try c.encode(colls, forKey: .items) } else { try c.encode(tracks, forKey: .items) }
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        let kind = try c.decode(String.self, forKey: .kind)
        if kind == "tracks" {
            tracks = try c.decode([RawTrack].self, forKey: .items)
            colls = []
        } else {
            colls = try c.decode([Coll].self, forKey: .items)
            tracks = []
        }
    }
}

#if DEBUG
/// When things happened after launch, for the live check on the build machine (only with -pulse-search).
enum Timeline {
    static let began = Date()
    static let on = ProcessInfo.processInfo.arguments.contains("-pulse-search")
    static func note(_ what: @autoclosure () -> String) { if on { print("PULSE   +\(String(format: "%.2f", Date().timeIntervalSince(began)))s \(what())") } }
}
#endif

/// Serves the bundled engine files on app://host/ and forwards the engine's network calls to the IPv4 client.
@MainActor
final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let root = Bundle.main.url(forResource: "Engine", withExtension: nil) else {
            urlSchemeTask.didFailWithError(URLError(.badURL)); return
        }
        var rel = url.path
        if rel.isEmpty || rel == "/" { rel = "/host.html" }
        let file = root.appendingPathComponent(rel)
        guard let data = try? Data(contentsOf: file) else {
            if let r = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil) { urlSchemeTask.didReceive(r) }
            urlSchemeTask.didFinish(); return
        }
        let type = rel.hasSuffix(".js") ? "text/javascript; charset=utf-8" : rel.hasSuffix(".html") ? "text/html; charset=utf-8" : "application/octet-stream"
        let head = ["Content-Type": type, "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*"]
        if let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: head) { urlSchemeTask.didReceive(r) }
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let o = message.body as? [String: Any], let s = o["url"] as? String, let url = URL(string: s) else {
            replyHandler(nil, "bad request"); return
        }
        let method = ((o["method"] as? String) ?? "GET").uppercased()
        var headers: [String: String] = [:]
        if let h = o["headers"] as? [String: Any] { for (k, v) in h { if let sv = v as? String { headers[k] = sv } } }
        let body = (o["body"] as? String).map { Data($0.utf8) }
        let binary = (o["binary"] as? Bool) ?? false
        let timeout = (o["timeout"] as? NSNumber)?.doubleValue ?? 30
        Task {
            #if DEBUG
            let asked = Date()
            defer { Timeline.note("\(url.host ?? "")\(url.path) took \(String(format: "%.2f", Date().timeIntervalSince(asked)))s") }
            #endif
            do {
                let r = try await Self.pooled(url) ? pooledRequest(url: url, method: method, headers: headers, body: body)
                                                   : v4Request(url: url, method: method, headers: headers, body: body, timeout: timeout)
                let text = binary ? r.body.base64EncodedString() : String(decoding: r.body, as: UTF8.self)
                replyHandler(["status": r.status, "headers": r.headers, "data": text], nil)
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }
}

extension Bridge {
    /// Search, browse and suggestions don't need the fresh IPv4 connection that stream addresses do, so they reuse one
    /// kept-alive, compressed connection: far faster than a new TLS handshake and an uncompressed reply per request.
    nonisolated static func pooled(_ url: URL) -> Bool {
        guard ["www.youtube.com", "music.youtube.com", "youtubei.googleapis.com"].contains(url.host ?? "") else { return false }
        let p = url.path
        return p.hasPrefix("/youtubei/v1/") && !p.contains("/player") && !p.contains("/reel")
    }

    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()
}

/// One request over the shared connection; falls back to the IPv4 client if the connection fails. A refusal (403, 429) is
/// handed to the engine as it is: it asks again as a new visitor at once, which works, while the same question again does not.
func pooledRequest(url: URL, method: String, headers: [String: String], body: Data?) async throws -> V4Response {
    var req = URLRequest(url: url)
    req.httpMethod = method
    for (k, v) in headers where k.lowercased() != "accept-encoding" && k.lowercased() != "connection" { req.setValue(v, forHTTPHeaderField: k) }
    req.httpBody = body
    do {
        let (data, resp) = try await Bridge.session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var head: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            let key = String(describing: k).lowercased()
            if key == "content-encoding" || key == "content-length" || key == "transfer-encoding" { continue }
            head[key] = String(describing: v)
        }
        return V4Response(status: http.statusCode, headers: head, body: data)
    } catch {
        return try await v4Request(url: url, method: method, headers: headers, body: body, timeout: 12)
    }
}

/// The YouTube engine, running in a hidden web view.
@MainActor
@Observable
final class EngineHost: NSObject, WKNavigationDelegate {
    static let shared = EngineHost()
    var status = "Engine: starting…"
    let webView: WKWebView
    private let bridge = Bridge()
    private var loaded = false
    private var loadError: Error?
    private var waiters: [CheckedContinuation<Void, Error>] = []
    private var hostOK = false
    private var reloading: Task<Void, Never>?
    @ObservationIgnored private var radios: [String: (at: Date, job: Task<[Track], Error>)] = [:]

    override init() {
        let cfg = WKWebViewConfiguration()
        let b = bridge
        cfg.setURLSchemeHandler(b, forURLScheme: "app")
        cfg.userContentController.addScriptMessageHandler(b, contentWorld: .page, name: "net")
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: cfg)
        super.init()
        #if DEBUG
        Timeline.note("engine starts")
        #endif
        webView.navigationDelegate = self
        if let u = URL(string: "app://host/host.html") { webView.load(URLRequest(url: u)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in                           // open the YouTube sessions now, so the first search and the first song are quick
            _ = try? await self.call("return await window.host.warm(l)", ["l": Self.loc()])
        }
        #if DEBUG
        Timeline.note("engine page loaded")
        #endif
        loaded = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    private func fail(_ e: Error) {
        if (e as NSError).code == NSURLErrorCancelled { return }       // replaced by a newer load
        loadError = e
        status = "Engine: page failed to load (\(e.localizedDescription))"
        waiters.forEach { $0.resume(throwing: e) }
        waiters = []
    }
    private func waitLoaded() async throws {
        if loaded { return }
        if loadError != nil {                          // a page that failed to load once is loaded again, not given up on for good
            await reload()
            if loaded { return }
            throw loadError ?? URLError(.cannotLoadFromNetwork)
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in waiters.append(c) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { Task { await reload() } }

    /// Loads the engine page again (after iOS ended the web view's process, or when the engine script is missing).
    private func reload() async {
        if let r = reloading { await r.value; return }
        let job = Task { @MainActor in
            loaded = false
            loadError = nil
            hostOK = false
            if let u = URL(string: "app://host/host.html") { webView.load(URLRequest(url: u)) }
            try? await waitLoaded()
        }
        reloading = job
        await job.value
        reloading = nil
    }

    /// True once the engine script has defined window.host (it can be missing for a moment after a load).
    private func hostReady() async -> Bool {
        if hostOK { return true }
        for _ in 0..<40 {
            if let r = try? await webView.callAsyncJavaScript("return typeof window.host", arguments: [:], in: nil, contentWorld: .page),
               (r as? String) == "object" { hostOK = true; return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    fileprivate func call(_ body: String, _ args: [String: Any], retried: Bool = false) async throws -> Data {
        try await waitLoaded()
        if !(await hostReady()) && !retried { await reload(); return try await call(body, args, retried: true) }
        do {
            let r = try await webView.callAsyncJavaScript(body, arguments: args, in: nil, contentWorld: .page)
            guard let s = r as? String else { throw URLError(.cannotParseResponse) }
            status = "Engine: ready"
            return Data(s.utf8)
        } catch {
            let ns = error as NSError
            let msg = (ns.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? error.localizedDescription
            if !retried && (msg.contains("window.host") || ns.code == WKError.webContentProcessTerminated.rawValue) {
                await reload()
                return try await call(body, args, retried: true)
            }
            status = "Engine error: " + String(msg.prefix(160))
            throw NSError(domain: "engine", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    /// The country that catalogue calls follow: none while "Global content" is on (the default).
    nonisolated static func loc() -> String {
        let d = UserDefaults.standard
        if d.object(forKey: "global") == nil || d.bool(forKey: "global") { return "" }
        let c = d.string(forKey: "country") ?? "auto"
        return c == "auto" ? (Locale.current.region?.identifier ?? "") : c
    }
    /// Adds the chosen country to catalogue calls so charts, search and home match it (not lyrics).
    private func withLoc(_ path: String) -> String {
        let l = Self.loc()
        if l.isEmpty || path.hasPrefix("/api/lyrics") || path.contains("loc=") { return path }
        return path + (path.contains("?") ? "&" : "?") + "loc=" + l
    }

    /// Any engine endpoint, decoded into the type you ask for.
    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        let p = withLoc(path)
        // a web view that iOS has put to sleep never answers, so there is a limit
        let data = try await Race.run(within: 30) { try await self.api(p) }
        return try JSONDecoder().decode(T.self, from: data)
    }
    private func api(_ path: String) async throws -> Data { try await call("return await window.host.api(p)", ["p": path]) }
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s }

    /// For text someone typed: "&", "+" and "#" are encoded too, so "R&B" is not cut off at "R".
    nonisolated static func encValue(_ s: String) -> String {
        var ok = CharacterSet.urlQueryAllowed
        ok.remove(charactersIn: "&+=#?")
        return s.addingPercentEncoding(withAllowedCharacters: ok) ?? s
    }

    // MARK: Google account (device-code sign-in)
    func isSignedIn() async -> Bool {
        guard let d = try? await call("return await window.host.signedIn()", [:]) else { return false }
        return String(decoding: d, as: UTF8.self) == "true"
    }
    func beginSignIn() async throws -> SignInInfo {
        let d = try await call("return await window.host.signIn()", [:])
        return try JSONDecoder().decode(SignInInfo.self, from: d)
    }
    /// Waits (possibly minutes) until the code has been approved at google.com/device.
    func finishSignIn() async throws -> AccountInfo {
        let d = try await call("return await window.host.signInDone()", [:])
        return try JSONDecoder().decode(AccountInfo.self, from: d)
    }
    /// What the phone's network looks like to YouTube, as readable text (Settings → About → Connection check).
    func connectionReport() async throws -> String {
        let d = try await call("return await window.host.diagnose()", [:])
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { return "No answer" }
        var lines: [String] = []
        lines.append("IPv4 address: \(o["v4"] as? String ?? "none")")
        lines.append("IPv6 address: \(o["v6"] as? String ?? "none")")
        if let s = o["stream"] as? [String: Any] {
            if let e = s["error"] as? String { lines.append("Test stream failed: \(e)") }
            else { lines.append("Test stream: \(s["client"] as? String ?? "?") for \(s["ip"] as? String ?? "?"), audio check \(s["status"] as? Int ?? 0)") }
        }
        if let c = o["clients"] as? [String], !c.isEmpty { lines.append("Clients:"); lines.append(contentsOf: c.map { "  " + $0 }) }
        if let i = o["info"] as? [String: Any] { lines.append("Session: seen as \(i["remoteHost"] as? String ?? "?"), visitor \(i["visitor"] as? String ?? "?")") }
        lines.append("Own IPv4 client: \(o["v4client"] as? String ?? "?")")
        lines.append("Signed in: \((o["signedIn"] as? Bool) == true ? "yes" : "no")")
        if !Trouble.list.isEmpty { lines.append("Recent trouble:"); lines.append(contentsOf: Trouble.list.reversed().map { "  " + $0 }) }
        return lines.joined(separator: "\n")
    }
    func resetConnection() async -> String {
        guard let d = try? await call("return await window.host.resetConnection()", [:]) else { return "Couldn't reset" }
        return "Connection reset (" + String(decoding: d, as: UTF8.self) + ")"
    }
    func countries() async -> [String] { (try? await get("/api/countries", as: [String].self)) ?? [] }

    func signOut() async { _ = try? await call("return await window.host.signOut()", [:]) }

    func radio(_ id: String) async throws -> [Track] {
        if let r = radios[id], Date().timeIntervalSince(r.at) < 1800, let list = try? await r.job.value { return list }
        let loc = Self.loc()
        let job = Task { () async throws -> [Track] in
            let raw: [RawTrack] = try await Race.run(after: 6, {
                let list = try await Catalogue.shared.radio(id, loc: loc)
                if list.isEmpty { throw CatalogueError.notFound }        // started from a music video: the engine finds its song first
                let songs = list.enumerated().filter { $0.offset == 0 || $0.element.video != true }.map { $0.element }
                return songs.count >= 15 ? songs : list
            }, else: { try await self.get("/api/radio/\(id)?limit=25") })
            return raw.compactMap { Track($0) }
        }
        radios = radios.filter { Date().timeIntervalSince($0.value.at) < 1800 }
        radios[id] = (Date(), job)                     // several shelves start from the same songs
        do { return try await job.value } catch { radios[id] = nil; throw error }
    }
    /// Artists by name.
    func artists(_ name: String) async -> [Coll]? {
        let loc = Self.loc()
        return try? await Race.run(after: 5, { try await Catalogue.shared.artists(name, loc: loc) },
                                   else: { try await self.get("/api/artists/search?q=\(Self.encValue(name))", as: [Coll].self) })
    }
    func suggest(_ q: String) async throws -> [String] { try await Catalogue.shared.suggest(q, loc: Self.loc()) }
    func lyrics(for t: Track) async throws -> Lyrics {
        try await get("/api/lyrics/\(t.id)?title=\(Self.encValue(t.title))&artist=\(Self.encValue(t.artist))&dur=\(t.seconds)")
    }

    private var videosOn: Bool { UserDefaults.standard.object(forKey: "ytVideos") == nil || UserDefaults.standard.bool(forKey: "ytVideos") }

    /// Everything for the search page, best match first. `early` gets the first results before the details are in.
    /// YouTube is asked directly; the engine joins in when that fails or takes long.
    func find(_ q: String, early: @escaping @MainActor (SearchResults) -> Void = { _ in }) async throws -> SearchResults {
        let videos = videosOn, loc = Self.loc()
        do {
            return SearchResults(try await Race.run(after: 12, {
                try await Catalogue.shared.find(q, videos: videos, loc: loc) { raw in await early(SearchResults(raw)) }
            }, else: { try await self.get("/api/find?q=\(Self.encValue(q))&videos=\(videos ? 1 : 0)") }))
        } catch { Trouble.note("search", error); throw error }
    }

    /// YouTube Music songs only (no videos), for looking up one known song.
    func songs(_ q: String) async throws -> [Track] { try await search(q, filter: "songs") }

    func search(_ q: String) async throws -> [Track] {
        func merged(_ query: String) async throws -> [Track] {
            let wantVideos = videosOn
            async let extra = wantVideos ? try? await search(query, filter: "videos") : nil
            let songs = try await search(query, filter: "songs")
            guard let videos = await extra else { return songs }
            var seen = Set(songs.map { $0.id })
            return songs + videos.filter { seen.insert($0.id).inserted }
        }

        // A pasted Spotify-style title often includes "(feat. …)". YouTube can treat that long form as a
        // clean edit and hide the main explicit album version, so explicitly preferring users get one broader retry.
        let alternate = SongQuery(title: q, artist: "").alternateText
        async let second = ExplicitPreference.enabled && alternate != q ? try? await merged(alternate) : nil
        var hits = try await merged(q)
        if let extra = await second {
            var seen = Set(hits.map { $0.id })
            hits.append(contentsOf: extra.filter { seen.insert($0.id).inserted })
        }
        return ExplicitPreference.dedupe(hits)
    }

    private func search(_ q: String, filter: String) async throws -> [Track] {
        let loc = Self.loc()
        let raw: [RawTrack] = try await Race.run(after: 5, { try await Catalogue.shared.songs(q, videos: filter == "videos", loc: loc) },
                                                 else: { try await self.get("/api/search?q=\(Self.encValue(q))&filter=\(filter)&limit=20") })
        return raw.compactMap { Track($0) }
    }

    func quickPicks() async throws -> [Track] {
        let data = try await call("return await window.host.api(p)", ["p": withLoc("/api/home")])
        let secs = try JSONDecoder().decode([RawSection].self, from: data)
        var seen = Set<String>()
        var out: [Track] = []
        for r in secs.flatMap({ $0.items }) where !seen.contains(r.videoId) {
            seen.insert(r.videoId)
            if let t = Track(r) { out.append(t) }
            if out.count >= 14 { break }
        }
        return out
    }

    /// `quick` returns the address without testing it first, for playing at once; ask again with `fresh: 1` if it is refused.
    func stream(_ id: String, fresh: Int = 0, quality: String = "high", quick: Bool = false) async throws -> StreamInfo {
        let data = try await call("return await window.host.stream(id, fresh, q, quick)", ["id": id, "fresh": fresh, "q": quality, "quick": quick])
        return try JSONDecoder().decode(StreamInfo.self, from: data)
    }
}

extension EngineHost {
    /// Stream addresses only work on the network they were issued on.
    func forgetStreams() async { _ = try? await call("return await window.host.forgetStreams()", [:]) }
}

/// Puts the hidden web view in the view tree (a web view that is not on screen can have its timers paused).
struct EngineView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { EngineHost.shared.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
