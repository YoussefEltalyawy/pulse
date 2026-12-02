import SwiftUI

struct SpotifyPlaylistImport {
    let id: String
    let name: String
    let lines: [String]
    let trackCount: Int
}

/// Reads public Spotify playlist embeds. Spotify exposes the first page of songs there without a login,
/// which is enough for personal playlist migration and avoids putting API secrets in the app.
enum SpotifyImporter {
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
        guard let l = link(input), let url = URL(string: "https://open.spotify.com/embed/\(l.kind)/\(l.id)") else {
            throw failure("Paste a public Spotify playlist, album or song link, for example https://open.spotify.com/playlist/…")
        }
        let id = l.id
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw failure("Spotify answered \(status). Check that the playlist is public.") }
        let html = String(decoding: data, as: UTF8.self)
        return try parse(html, fallbackID: id)
    }

    static func parse(_ html: String, fallbackID: String) throws -> SpotifyPlaylistImport {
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
        let rows = (entity["trackList"] as? [[String: Any]]) ?? [entity]       // a single song's page has no list
        let lines = rows.compactMap { row -> String? in
            guard let title = (row["title"] as? String) ?? (row["name"] as? String), !title.isEmpty else { return nil }
            let named = ((row["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
            let artist = (row["subtitle"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? named
            return [title, artist].filter { !$0.isEmpty }.joined(separator: " - ")
        }
        guard !lines.isEmpty else { throw failure("No public songs were found at this link.") }
        let title = (entity["title"] as? String) ?? (entity["name"] as? String) ?? "Spotify playlist"
        return SpotifyPlaylistImport(id: fallbackID, name: title, lines: lines, trackCount: lines.count)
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
                autoStart: true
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
                        Text("Paste a public playlist, album or song link. Pulse reads the song names from Spotify's public embed page, finds matching songs on YouTube Music, then lets you review them before saving.")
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

                    Text("Private Spotify playlists cannot be read without signing in. Public embeds may expose only the first page of very long playlists.")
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
