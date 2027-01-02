import Foundation

/// A resized Google image address (covers come as =w60-h60… and similar).
func sizedURL(_ s: String?, _ px: Int = 400) -> URL? {
    guard let s = s else { return nil }
    if let u = URL(string: s), u.host?.contains("ytimg.com") == true {
        let parts = u.path.split(separator: "/").map(String.init)
        if let at = parts.firstIndex(where: { $0 == "vi" || $0 == "vi_webp" }), parts.indices.contains(at + 1) {
            let file = px >= 900 ? "maxresdefault" : px >= 480 ? "hq720" : "hqdefault"
            return URL(string: "https://i.ytimg.com/vi/\(parts[at + 1])/\(file).jpg")
        }
    }
    // "-p" is YouTube's own square crop around the face; without it an artist's photo is framed differently at each size
    let crop = s.range(of: "=w\\d+-h\\d+-p(-|$)", options: .regularExpression) != nil ? "-p" : ""
    let sized = s.replacingOccurrences(of: "=w\\d+-h\\d+.*$", with: "=w\(px)-h\(px)\(crop)-l90-rj", options: .regularExpression)
    return URL(string: sized)
}

/// An album, playlist or artist card.
struct Coll: Codable, Identifiable, Hashable {
    let kind: String
    let id: String
    let title: String
    let subtitle: String?
    let thumbnail: String?
    var explicit: Bool? = nil
    var url: URL? { sizedURL(thumbnail, 400) }

    /// An artist's page when only the name is known for certain; CollectionScreen finds the rest.
    static func artist(named name: String, id: String? = nil) -> Coll { Coll(kind: "artist", id: id ?? nameOnly + name, title: name, subtitle: nil, thumbnail: nil) }
    private static let nameOnly = "name:"
    var needsLookup: Bool { id.hasPrefix(Self.nameOnly) }

    // the badge is decoration: an album saved before it was known is still the same album
    static func == (a: Coll, b: Coll) -> Bool { a.kind == b.kind && a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.thumbnail == b.thumbnail }
    func hash(into h: inout Hasher) { h.combine(kind); h.combine(id) }
}

/// What the engine's search page call returns.
struct RawFind: Decodable, Sendable {
    let top: Coll?
    var songs: [RawTrack]
    var artists: [Coll]
    var albums: [Coll]
    var playlists: [Coll]
    var partial: Bool? = nil             // put together without YouTube's search, so worth asking again another time
}

/// Search results ready to show. Explicit versions stand in for clean ones when Settings asks for them.
struct SearchResults {
    var top: Coll?                       // an artist, album or playlist that is the best match; nil when a song is
    var songs: [Track] = []
    var artists: [Coll] = []
    var albums: [Coll] = []
    var playlists: [Coll] = []
    var partial = false                  // YouTube's search didn't answer; good enough to show, not to keep
    var isEmpty: Bool { top == nil && songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty }

    init(_ r: RawFind) {
        top = r.top
        songs = ExplicitPreference.dedupe(r.songs.compactMap { Track($0) })
        artists = r.artists
        albums = ExplicitPreference.albums(r.albums)
        playlists = r.playlists
        partial = r.partial == true
    }
}

/// Every album and single of an artist.
struct Discography: Decodable {
    let albums: [Coll]
    let singles: [Coll]
}

/// An album, playlist or artist page.
struct PageData: Codable, Sendable, Equatable {
    let kind: String?
    let title: String?
    let thumbnail: String?
    let subtitle: String?
    let meta: String?
    var tracks: [RawTrack]?
    var albums: [Coll]?
    var singles: [Coll]?
    let radioVideoId: String?
}

struct MoodItem: Codable, Sendable, Hashable {
    let title: String
    let params: String
}
struct MoodSection: Codable, Sendable, Hashable {
    let section: String
    let items: [MoodItem]
}
struct ExploreData: Codable, Sendable {
    let newReleases: [Coll]
    let moods: [MoodSection]
}
struct GenreData: Decodable {
    let songs: [RawTrack]
    let playlists: [Coll]
}
struct ChartsData: Codable, Sendable {
    let playlists: [Coll]
    let artists: [Coll]
}

struct LyricLine: Decodable {
    let text: String
    let start: Double?
    let end: Double?
}
struct Lyrics: Decodable {
    let lyrics: String?
    let lines: [LyricLine]?
    let source: String?
    let hasTimestamps: Bool?
}

/// One finished or skipped play, for the Analytics tab.
struct PlayEvent: Codable {
    let id: String
    let title: String
    let artist: String
    let at: Date
    let secs: Double
}
