import SwiftUI

struct SpotifyTrack: Equatable {
    let id: String
    let title: String
    let artist: String
    let seconds: Int?
    let explicit: Bool?
    let position: Int

    var line: String { [title, artist].filter { !$0.isEmpty }.joined(separator: " - ") }

    func at(position: Int) -> SpotifyTrack {
        SpotifyTrack(id: id, title: title, artist: artist, seconds: seconds, explicit: explicit, position: position)
    }
}

struct SpotifyPlaylistImport {
    let id: String
    let name: String
    let tracks: [SpotifyTrack]
    let trackCount: Int
    var lines: [String] { tracks.map { $0.line } }
}

/// Reads public Spotify playlist embeds. Spotify exposes the first page of songs there without a login;
/// its anonymous embed token also lets Pulse read the full public playlist ordering for longer lists.
enum SpotifyImporter {
    private struct EmbedPage {
        let name: String
        let tracks: [SpotifyTrack]
        let token: String?
    }

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "spotify-import", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }

    /// The kind ("playlist", "album" or "track") and id in a Spotify link or URI.
    static func link(_ input: String) -> (kind: String, id: String)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in [#"spotify:(playlist|album|track):([A-Za-z0-9]{10,40})"#, #"(playlist|album|track)/([A-Za-z0-9]{10,40})"#] {
            if let r = try? NSRegularExpression(pattern: pattern),
               let m = r.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let k = Range(m.range(at: 1), in: trimmed), let i = Range(m.range(at: 2), in: trimmed) {
                return (String(trimmed[k]), String(trimmed[i]))
            }
        }
        return nil
    }

    static func playlistID(_ input: String) -> String? { link(input)?.id }

    static func fetchPlaylist(_ input: String) async throws -> SpotifyPlaylistImport {
        guard let l = link(input), let embed = URL(string: "https://open.spotify.com/embed/\(l.kind)/\(l.id)") else {
            throw failure("Paste a public Spotify playlist, album or song link, for example https://open.spotify.com/playlist/…")
        }
        let html = try await fetchString(embed)
        let page = try parseEmbed(html, fallbackID: l.id)
        guard l.kind == "playlist", let token = page.token else {
            return SpotifyPlaylistImport(id: l.id, name: page.name, tracks: page.tracks, trackCount: page.tracks.count)
        }

        guard let full = try? await fetchPlaylistOrder(l.id, token: token), !full.tracks.isEmpty else {
            return SpotifyPlaylistImport(id: l.id, name: page.name, tracks: page.tracks, trackCount: page.tracks.count)
        }

        var byID: [String: SpotifyTrack] = [:]
        for track in page.tracks { byID[track.id] = track }
        let missingIDs = full.tracks.map { $0.id }.filter { byID[$0] == nil }
        for fetched in await fetchMissingTracks(Array(Set(missingIDs))) { byID[fetched.id] = fetched }

        let ordered = full.tracks.compactMap { item -> SpotifyTrack? in
            byID[item.id]?.at(position: item.position)
        }
        return SpotifyPlaylistImport(id: l.id, name: page.name, tracks: ordered, trackCount: max(full.length, ordered.count))
    }

    private static func fetchString(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw failure("Spotify answered \(status). Check that the playlist is public.") }
        return String(decoding: data, as: UTF8.self)
    }

    /// Embed-only parsing, used by tests and as the first import phase.
    static func parse(_ html: String, fallbackID: String) throws -> SpotifyPlaylistImport {
        let page = try parseEmbed(html, fallbackID: fallbackID)
        return SpotifyPlaylistImport(id: fallbackID, name: page.name, tracks: page.tracks, trackCount: page.tracks.count)
    }

    private static func parseEmbed(_ html: String, fallbackID: String) throws -> EmbedPage {
        let pattern = #"<script id="__NEXT_DATA__" type="application/json">(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            throw failure("Spotify didn't expose this playlist. It may be private or the page format changed.")
        }
        let json = String(html[range]).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
              let root = object as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let data = state["data"] as? [String: Any],
              let entity = data["entity"] as? [String: Any] else {
            throw failure("Couldn't read the Spotify playlist data.")
        }

        let settings = state["settings"] as? [String: Any]
        let session = settings?["session"] as? [String: Any]
        let token = session?["accessToken"] as? String
        let rows = (entity["trackList"] as? [[String: Any]]) ?? [entity]
        let tracks: [SpotifyTrack] = rows.enumerated().compactMap { index, row in
            guard let title = nonEmpty(row["title"] as? String) ?? nonEmpty(row["name"] as? String) else { return nil }
            let uri = (row["uri"] as? String) ?? ""
            let id = uri.hasPrefix("spotify:track:") ? String(uri.split(separator: ":").last ?? "") : ((row["id"] as? String) ?? "\(fallbackID)-\(index + 1)")
            let named = ((row["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
            let artist = nonEmpty(row["subtitle"] as? String) ?? named
            let ms = row["duration"] as? Int
            return SpotifyTrack(id: id, title: title, artist: artist, seconds: ms.map { $0 / 1000 }, explicit: row["isExplicit"] as? Bool, position: index + 1)
        }
        guard !tracks.isEmpty else { throw failure("No public songs were found at this link.") }
        let title = nonEmpty(entity["title"] as? String) ?? nonEmpty(entity["name"] as? String) ?? "Spotify playlist"
        return EmbedPage(name: title, tracks: tracks, token: token)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func fetchPlaylistOrder(_ id: String, token: String) async throws -> (length: Int, tracks: [(id: String, position: Int)]) {
        guard let url = URL(string: "https://spclient.wg.spotify.com/playlist/v2/playlist/\(id)") else { throw failure("Bad Spotify playlist id.") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw failure("Spotify didn't expose the rest of this public playlist.")
        }
        let items = ((root["contents"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        let tracks: [(id: String, position: Int)] = items.enumerated().compactMap { index, item in
            guard let uri = item["uri"] as? String, uri.hasPrefix("spotify:track:") else { return nil }
            return (String(uri.split(separator: ":").last ?? ""), index + 1)
        }
        return ((root["length"] as? Int) ?? tracks.count, tracks)
    }

    /// Spotify's embed carries about 100 songs. Tracks after that are looked up individually,
    /// four at a time, using the same public embed metadata format.
    private static func fetchMissingTracks(_ ids: [String]) async -> [SpotifyTrack] {
        var out: [SpotifyTrack] = []
        var i = 0
        while i < ids.count {
            let batch = Array(ids[i..<min(i + 4, ids.count)])
            await withTaskGroup(of: SpotifyTrack?.self) { group in
                for id in batch {
                    group.addTask {
                        guard let url = URL(string: "https://open.spotify.com/embed/track/\(id)"),
                              let html = try? await Self.fetchString(url),
                              let page = try? Self.parseEmbed(html, fallbackID: id),
                              var track = page.tracks.first else { return nil }
                        track = SpotifyTrack(id: id, title: track.title, artist: track.artist, seconds: track.seconds, explicit: track.explicit, position: 0)
                        return track
                    }
                }
                for await track in group { if let track { out.append(track) } }
            }
            i += 4
        }
        return out
    }
}

/// Paste a public Spotify playlist link, fetch its songs, then hand the list to the existing matcher/review flow.
struct SpotifyImportView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var loading = false
    @State private var error: String?
    @State private var imported: SpotifyPlaylistImport?

    var body: some View {
        if let imported {
            SearchListView(
                initialText: imported.lines.joined(separator: "\n"),
                playlistName: imported.name,
                navigationTitle: imported.name,
                autoStart: true,
                importedTracks: imported.tracks
            )
        } else {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 34))
                            .foregroundStyle(Theme.accent)
                        Text("Import from Spotify")
                            .font(.title.bold())
                        Text("Paste a public playlist, album or song link. Pulse reads public Spotify playlist data, including playlists longer than 100 songs when Spotify exposes them, finds confident matches on YouTube Music or YouTube videos, then lets you review them before saving.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }

                    TextField("https://open.spotify.com/playlist/…", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(13)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let error {
                        Text(error).font(.footnote).foregroundStyle(Color.red)
                    }

                    Button { Task { await load() } } label: {
                        HStack {
                            if loading { ProgressView().tint(Color.black) }
                            Text(loading ? "Reading from Spotify…" : "Import").font(.headline)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.accent, in: Capsule()).foregroundStyle(Color.black)
                    }
                    .buttonStyle(.plain)
                    .disabled(loading || SpotifyImporter.playlistID(link) == nil)

                    Text("Private Spotify playlists cannot be read without signing in. Very large public playlists can take longer because every song must be matched.")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    Spacer()
                }
                .padding(22)
                .pulseBackground()
                .navigationTitle("Spotify import")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Close") { dismiss() } } }
            }
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            imported = try await SpotifyImporter.fetchPlaylist(link)
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
