import Foundation
import Security
import SwiftUI

// MARK: - Wire models matching sync-server/src/merge.ts

struct SyncTrack: Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let seconds: Int
    var thumbnail: String?
    var album: String?
    var video: Bool?
    var explicit: Bool?
    var artistIds: [String]?
    var artistId: String?                  // the first artist, as the desktop app keeps it
    var albumId: String?

    init(_ t: Track) {
        self.id = t.id
        self.title = t.title
        self.artist = t.artist
        self.seconds = t.seconds
        self.thumbnail = t.thumbnail?.absoluteString
        self.album = t.album
        self.video = t.video
        self.explicit = t.explicit
        self.artistIds = t.artistIds
        self.artistId = t.artistIds?.first
        self.albumId = t.albumId
    }

    func toTrack() -> Track {
        var t = Track(
            id: id,
            title: title,
            artist: artist,
            seconds: seconds,
            thumbnail: thumbnail.flatMap { URL(string: $0) },
            album: album,
            video: video,
            explicit: explicit
        )
        t.artistIds = artistIds ?? (artist.contains(", ") ? nil : artistId.map { [$0] })
        t.albumId = albumId
        return t
    }
}

struct SyncColl: Codable, Equatable {
    let kind: String
    let id: String
    let title: String
    var subtitle: String?
    var thumbnail: String?

    init(_ c: Coll) {
        self.kind = c.kind
        self.id = c.id
        self.title = c.title
        self.subtitle = c.subtitle
        self.thumbnail = c.thumbnail
    }

    func toColl() -> Coll {
        Coll(kind: kind, id: id, title: title, subtitle: subtitle, thumbnail: thumbnail)
    }
}

struct SyncTrackEntry: Codable, Equatable {
    var track: SyncTrack
    var updatedAt: Double
    var deleted: Bool?
}

struct SyncCollEntry: Codable, Equatable {
    var coll: SyncColl
    var updatedAt: Double
    var deleted: Bool?
}

struct SyncPlaylistEntry: Codable, Equatable {
    var id: String
    var name: String
    var tracks: [SyncTrack]
    var updatedAt: Double
    var deleted: Bool?
}

struct SyncHistoryItem: Codable, Equatable {
    var track: SyncTrack
    var playedAt: Double
}

struct SyncPlayEvent: Codable, Equatable {
    var id: String
    var title: String
    var artist: String
    var at: Double
    var secs: Double
}

struct SyncPrefEntry: Codable, Equatable {
    var value: String
    var updatedAt: Double
}

struct SyncDocument: Codable, Equatable {
    var likes: [String: SyncTrackEntry]
    var dislikes: [String: SyncTrackEntry]
    var saved: [String: SyncCollEntry]
    var playlists: [String: SyncPlaylistEntry]
    var history: [SyncHistoryItem]
    var plays: [SyncPlayEvent]
    var playlistUses: [String: Int]
    var preferences: [String: SyncPrefEntry]

    static var empty: SyncDocument {
        SyncDocument(
            likes: [:],
            dislikes: [:],
            saved: [:],
            playlists: [:],
            history: [],
            plays: [],
            playlistUses: [:],
            preferences: [:]
        )
    }
}

// MARK: - API payloads

struct PulseSyncUser: Codable, Equatable {
    let id: String
    let email: String
    var displayName: String
}

private struct AuthResponse: Decodable {
    let token: String
    let refreshToken: String
    let user: PulseSyncUser
}

private struct SyncVersionResponse: Decodable {
    let revision: Int
    let updatedAt: Double
}

private struct SyncStateResponse: Decodable {
    let revision: Int
    let updatedAt: Double
    let state: SyncDocument
}

private struct SyncPushBody: Encodable {
    let state: SyncDocument
}

private struct ErrorResponse: Decodable {
    let error: String?
}

// MARK: - Keychain helper (with UserDefaults fallback for unsigned simulator builds)

private enum TokenVault {
    private static let service = "com.youssef.pulse.sync"

    static func save(_ value: String, key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "pulseSyncFallback_\(key)")
        } else {
            UserDefaults.standard.removeObject(forKey: "pulseSyncFallback_\(key)")
        }
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let str = String(data: data, encoding: .utf8) {
            return str
        }
        return UserDefaults.standard.string(forKey: "pulseSyncFallback_\(key)")
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "pulseSyncFallback_\(key)")
    }
}

// MARK: - Account & Two-Way Sync Store

enum PulseSyncStatus: Equatable {
    case idle
    case syncing
    case synced
    case error(String)
}

enum PulseSyncError: LocalizedError {
    case invalidServerURL
    case serverError(String)
    case unauthorized

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "Enter a valid sync server URL (https://...)"
        case .serverError(let msg): return msg
        case .unauthorized: return "Session expired. Please sign in again."
        }
    }
}

@MainActor
@Observable
final class PulseAccountStore {
    static let syncedPrefKeys = [
        "userName", "theme", "accent", "sponsorBlock",
        "tasteLangs", "tasteArtists", "mixGenres", "homeHide",
    ]

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "pulseSyncServerURL") }
    }
    var user: PulseSyncUser?
    var status: PulseSyncStatus = .idle
    var lastSyncedAt: Date?
    var revision: Int = 0

    var isSignedIn: Bool { user != nil && accessToken != nil }

    private var accessToken: String?
    private var refreshToken: String?
    private weak var library: Library?
    private var pushTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var prefTimestamps: [String: Double] = [:]
    /// Counts local changes, so an answer from the server can't wipe what was changed while it was on its way.
    private var changes = 0
    private var exchanging = false
    /// There are changes the server has not seen, also after a restart: fetching its state first would undo them.
    private var unsent: Bool {
        get { UserDefaults.standard.bool(forKey: "pulseSyncUnsent") }
        set { UserDefaults.standard.set(newValue, forKey: "pulseSyncUnsent") }
    }
    private func noteChange() {
        changes += 1
        unsent = true
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    init() {
        self.serverURL = UserDefaults.standard.string(forKey: "pulseSyncServerURL") ?? ""
        self.accessToken = TokenVault.load(key: "accessToken")
        self.refreshToken = TokenVault.load(key: "refreshToken")
        self.revision = UserDefaults.standard.integer(forKey: "pulseSyncRevision")
        let lastTs = UserDefaults.standard.double(forKey: "pulseSyncLastAt")
        if lastTs > 0 { self.lastSyncedAt = Date(timeIntervalSince1970: lastTs) }
        if let data = UserDefaults.standard.data(forKey: "pulseSyncUser"),
           let u = try? JSONDecoder().decode(PulseSyncUser.self, from: data) {
            self.user = u
        }
        if let ts = UserDefaults.standard.dictionary(forKey: "pulseSyncPrefTs") as? [String: Double] {
            self.prefTimestamps = ts
        }
    }

    func attach(library: Library) {
        self.library = library
        library.onMutation = { [weak self] in
            self?.noteChange()
            self?.schedulePush()
        }
    }

    func markPreferenceChanged(_ key: String) {
        prefTimestamps[key] = Date().timeIntervalSince1970 * 1000
        UserDefaults.standard.set(prefTimestamps, forKey: "pulseSyncPrefTs")
        noteChange()
        schedulePush()
    }

    // MARK: - Connection Check

    func testHealth(urlString: String) async -> Bool {
        guard let url = endpoint(base: urlString, path: "/health") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: - Auth

    func register(serverURL: String, email: String, password: String, displayName: String) async throws {
        let cleaned = cleanBaseURL(serverURL)
        guard let url = endpoint(base: cleaned, path: "/auth/register") else { throw PulseSyncError.invalidServerURL }
        let body: [String: String] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        let auth: AuthResponse = try await requestJSON(url: url, method: "POST", body: body, authorized: false)
        self.serverURL = cleaned
        applyAuth(auth)
        if !auth.user.displayName.isEmpty && (UserDefaults.standard.string(forKey: "userName") ?? "").isEmpty {
            UserDefaults.standard.set(auth.user.displayName, forKey: "userName")
        }
        await syncNow()
    }

    func login(serverURL: String, email: String, password: String) async throws {
        let cleaned = cleanBaseURL(serverURL)
        guard let url = endpoint(base: cleaned, path: "/auth/login") else { throw PulseSyncError.invalidServerURL }
        let body: [String: String] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
        ]
        let auth: AuthResponse = try await requestJSON(url: url, method: "POST", body: body, authorized: false)
        self.serverURL = cleaned
        applyAuth(auth)
        await syncNow()
    }

    func logout() async {
        stopPolling()
        pushTask?.cancel()
        if let rt = refreshToken, let url = endpoint(base: serverURL, path: "/auth/logout") {
            _ = try? await requestRaw(url: url, method: "POST", body: try? JSONEncoder().encode(["refreshToken": rt]), authorized: false)
        }
        accessToken = nil
        refreshToken = nil
        user = nil
        revision = 0
        lastSyncedAt = nil
        status = .idle
        TokenVault.delete(key: "accessToken")
        TokenVault.delete(key: "refreshToken")
        UserDefaults.standard.removeObject(forKey: "pulseSyncUser")
        UserDefaults.standard.removeObject(forKey: "pulseSyncRevision")
        UserDefaults.standard.removeObject(forKey: "pulseSyncLastAt")
    }

    // MARK: - Sync Scheduling & Polling

    func schedulePush() {
        guard isSignedIn else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func startPolling() {
        guard isSignedIn else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            await self?.checkAndPull()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.checkAndPull()
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Lightweight 15s check: only fetches full state when remote revision advanced.
    func checkAndPull() async {
        guard isSignedIn, !exchanging, let url = endpoint(base: serverURL, path: "/sync/version") else { return }
        if unsent { await syncNow(); return }
        do {
            let ver: SyncVersionResponse = try await authorizedRequest(url: url, method: "GET", body: Optional<Int>.none)
            if ver.revision > revision {
                await pullState()
            }
        } catch {
            // Keep quiet on background poll failures; manual Sync surfaces errors.
        }
    }

    func pullState() async {
        guard isSignedIn, !exchanging, let lib = library, let url = endpoint(base: serverURL, path: "/sync/state") else { return }
        if unsent { await syncNow(); return }
        exchanging = true
        defer { exchanging = false }
        status = .syncing
        let before = changes
        do {
            let resp: SyncStateResponse = try await authorizedRequest(url: url, method: "GET", body: Optional<Int>.none)
            if changes == before { applyRemote(resp, to: lib) } else { schedulePush() }      // the push brings both together
            status = .synced
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Push local state to server, merge deterministically in D1, and apply merged result locally.
    func syncNow() async {
        guard isSignedIn, let lib = library, let url = endpoint(base: serverURL, path: "/sync/push") else { return }
        // one exchange at a time: two at once could both renew the sign-in, and the second would be turned away
        if exchanging { schedulePush(); return }
        exchanging = true
        defer { exchanging = false }
        status = .syncing
        let before = changes
        do {
            let doc = lib.exportSyncDocument(preferences: collectPreferences())
            let resp: SyncStateResponse = try await authorizedRequest(url: url, method: "POST", body: SyncPushBody(state: doc))
            if changes == before {
                applyRemote(resp, to: lib)
                unsent = false
            } else { schedulePush() }                          // something changed while this was on its way: send that too
            status = .synced
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func applyAuth(_ auth: AuthResponse) {
        self.accessToken = auth.token
        self.refreshToken = auth.refreshToken
        self.user = auth.user
        TokenVault.save(auth.token, key: "accessToken")
        TokenVault.save(auth.refreshToken, key: "refreshToken")
        if let encoded = try? JSONEncoder().encode(auth.user) {
            UserDefaults.standard.set(encoded, forKey: "pulseSyncUser")
        }
    }

    private func applyRemote(_ resp: SyncStateResponse, to lib: Library) {
        lib.applySyncDocument(resp.state)
        applyPreferences(resp.state.preferences)
        revision = resp.revision
        let now = Date()
        lastSyncedAt = now
        UserDefaults.standard.set(revision, forKey: "pulseSyncRevision")
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "pulseSyncLastAt")
    }

    private func collectPreferences() -> [String: SyncPrefEntry] {
        var out: [String: SyncPrefEntry] = [:]
        let ud = UserDefaults.standard
        let fallbackTs = (lastSyncedAt?.timeIntervalSince1970 ?? 0) * 1000
        for key in Self.syncedPrefKeys {
            guard let obj = ud.object(forKey: key) else { continue }
            let str: String
            if let s = obj as? String { str = s }
            else if let b = obj as? Bool { str = b ? "true" : "false" }
            else if let n = obj as? Int { str = String(n) }
            else { continue }
            out[key] = SyncPrefEntry(value: str, updatedAt: prefTimestamps[key] ?? fallbackTs)
        }
        return out
    }

    private func applyPreferences(_ prefs: [String: SyncPrefEntry]) {
        let ud = UserDefaults.standard
        for (key, entry) in prefs where Self.syncedPrefKeys.contains(key) {
            let localTs = prefTimestamps[key] ?? 0
            if entry.updatedAt < localTs { continue }
            prefTimestamps[key] = entry.updatedAt
            switch key {
            case "theme":
                if let n = Int(entry.value) { ud.set(n, forKey: key) }
            case "sponsorBlock":
                ud.set(entry.value == "true", forKey: key)
            default:
                ud.set(entry.value, forKey: key)
            }
        }
        UserDefaults.standard.set(prefTimestamps, forKey: "pulseSyncPrefTs")
    }

    private func cleanBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "https://" + s
        }
        return s
    }

    private func endpoint(base: String, path: String) -> URL? {
        let cleaned = cleanBaseURL(base)
        guard !cleaned.isEmpty else { return nil }
        return URL(string: cleaned + path)
    }

    private func authorizedRequest<Body: Encodable, Res: Decodable>(url: URL, method: String, body: Body?) async throws -> Res {
        do {
            return try await requestJSON(url: url, method: method, body: body, authorized: true)
        } catch PulseSyncError.unauthorized {
            try await refreshAccessToken()
            return try await requestJSON(url: url, method: method, body: body, authorized: true)
        }
    }

    private func refreshAccessToken() async throws {
        guard let rt = refreshToken, let url = endpoint(base: serverURL, path: "/auth/refresh") else {
            throw PulseSyncError.unauthorized
        }
        let auth: AuthResponse = try await requestJSON(url: url, method: "POST", body: ["refreshToken": rt], authorized: false)
        applyAuth(auth)
    }

    private func requestJSON<Body: Encodable, Res: Decodable>(url: URL, method: String, body: Body?, authorized: Bool) async throws -> Res {
        let encoded = try body.map { try JSONEncoder().encode($0) }
        let (data, statusCode) = try await requestRaw(url: url, method: method, body: encoded, authorized: authorized)
        if statusCode == 401 { throw PulseSyncError.unauthorized }
        if !(200...299).contains(statusCode) {
            let msg = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error ?? "Server returned \(statusCode)"
            throw PulseSyncError.serverError(msg)
        }
        return try JSONDecoder().decode(Res.self, from: data)
    }

    private func requestRaw(url: URL, method: String, body: Data?, authorized: Bool) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authorized, let token = accessToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = body
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, code)
    }
}
