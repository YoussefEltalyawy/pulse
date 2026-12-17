import SwiftUI

struct Track: Identifiable, Equatable, Hashable, Codable {
    let id: String            // YouTube video id
    let title: String
    let artist: String
    let seconds: Int
    var thumbnail: URL? = nil
    var album: String? = nil
    var video: Bool? = nil     // a music video rather than a song
    var explicit: Bool? = nil  // true only when YouTube marks it explicit; nil means unknown

    /// Colours used behind (or instead of) the cover.
    var colors: [Color] {
        let n = id.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }
        let h = Double(n) / 360
        return [Color(hue: h, saturation: 0.75, brightness: 0.95), Color(hue: (h + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.6)]
    }
    var art: LinearGradient { LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing) }

    init(id: String, title: String, artist: String, seconds: Int, thumbnail: URL? = nil, album: String? = nil, video: Bool? = nil, explicit: Bool? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.seconds = seconds
        self.thumbnail = thumbnail
        self.album = album
        self.video = video
        self.explicit = explicit
    }

    /// From the engine's JSON ("3:45" durations, a Google image address for the cover).
    init?(_ r: RawTrack) {
        guard let title = r.title, !title.isEmpty else { return nil }
        var secs = 0
        for part in (r.duration ?? "").split(separator: ":") { secs = secs * 60 + (Int(part) ?? 0) }
        self.init(id: r.videoId, title: title, artist: (r.artists ?? []).joined(separator: ", "), seconds: secs > 0 ? secs : 200, thumbnail: sizedURL(r.thumbnail, 400), album: r.album, video: r.video, explicit: r.explicit)
    }
}





/// The small explicit-content marker shown beside songs that YouTube marks explicit.
struct ExplicitBadge: View {
    var body: some View {
        Text("E")
            .font(.system(size: 8, weight: .bold))
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(Theme.muted.opacity(0.3), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
            .fixedSize()
    }
}

/// Global explicit-version preference. YouTube does not mark every clean edit, so a missing flag means
/// "unknown"; when both variants are present the explicitly marked one wins.
enum ExplicitPreference {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "preferExplicit") == nil || UserDefaults.standard.bool(forKey: "preferExplicit") }

    private static func sameVersion(_ a: Track, _ b: Track) -> Bool {
        SongMatch.normalize(a.title) == SongMatch.normalize(b.title)
            && SongMatch.normalize(a.artist) == SongMatch.normalize(b.artist)
            && abs(a.seconds - b.seconds) <= 10
    }

    /// Removes clean/unknown duplicates when the same song also has an explicitly marked version.
    static func dedupe(_ tracks: [Track]) -> [Track] {
        guard enabled else { return tracks }
        var out: [Track] = []
        for t in tracks {
            if let i = out.firstIndex(where: { sameVersion($0, t) }) {
                if t.explicit == true && out[i].explicit != true { out[i] = t }
            } else {
                out.append(t)
            }
        }
        return out
    }
}

/// A remote image cropped to fill whatever square it is given. (A 16:9 video thumbnail must not widen its parent.)
struct RemoteSquare: View {
    let url: URL?
    var px: Int = 360
    var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    Theme.placeholder
                    if let u = url {
                        CachedImage(url: resized(u, px), maxPixels: CGFloat(px))
                    }
                }
            }
            .clipped()
    }
}

/// Cover art: the saved copy for downloaded songs, otherwise the online image, over a quiet neutral square.
struct Cover: View {
    let track: Track
    var radius: CGFloat = 8
    /// Pixels to load (the longest side). Small rows load small images, which arrive much faster.
    var px: Int = 360
    var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    Theme.placeholder
                    if let local = Downloads.current?.artURL(for: track.id) {
                        CachedImage(url: local, maxPixels: CGFloat(px))
                    } else if let u = track.thumbnail {
                        CachedImage(url: resized(u, px), maxPixels: CGFloat(px))
                    } else {
                        Image(systemName: "music.note").font(.title3).foregroundStyle(Theme.muted)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// A Google-hosted cover at the given size (other addresses are left alone).
func resized(_ u: URL, _ px: Int) -> URL {
    let s = u.absoluteString
    if u.host?.contains("ytimg.com") == true { return sizedURL(s, px) ?? u }
    guard s.range(of: "=w\\d+-h\\d+", options: .regularExpression) != nil else { return u }
    return sizedURL(s, px) ?? u
}
