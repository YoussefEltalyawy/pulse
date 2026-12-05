import SwiftUI

/// Ranks YouTube Music songs and YouTube videos for an imported line. Artist similarity alone is never enough:
/// the candidate title must overlap the requested title before it can be selected automatically.
enum ImportSongMatch {
    private static func tokens(_ s: String) -> Set<String> {
        Set(SongMatch.normalize(s).split(separator: " ").map(String.init).filter { $0.count > 1 })
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let an = SongMatch.normalize(a), bn = SongMatch.normalize(b)
        guard !an.isEmpty, !bn.isEmpty else { return 0 }
        if an == bn { return 1 }
        let at = tokens(a), bt = tokens(b)
        guard !at.isEmpty, !bt.isEmpty else { return 0 }
        return Double(at.intersection(bt).count) / Double(min(at.count, bt.count))
    }

    static func assessment(_ candidate: Track, title: String, artist: String, seconds: Int?, explicit: Bool? = nil) -> (score: Double, title: Double, artist: Double) {
        let ts = similarity(candidate.title, title)
        let ars = artist.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : similarity(candidate.artist, artist)
        var score = ts * 6 + ars * 2.5
        if let seconds, abs(candidate.seconds - seconds) <= 8 { score += 0.5 }
        else if let seconds, abs(candidate.seconds - seconds) <= 20 { score += 0.25 }
        if candidate.video == true { score -= 0.15 }       // prefer the song object only as a tie-breaker; videos remain valid fallbacks
        if explicit == true, candidate.explicit == true { score += 0.8 }
        if explicit == false, candidate.explicit == true { score -= 0.8 }
        return (score, ts, ars)
    }

    static func confident(title: Double, artist: Double, requestedArtist: String) -> Bool {
        title >= 0.55 && (requestedArtist.trimmingCharacters(in: .whitespaces).isEmpty || artist >= 0.35 || title >= 0.9)
    }

    static func rank(_ hits: [Track], title: String, artist: String, seconds: Int?, explicit: Bool? = nil) -> (tracks: [Track], confident: Bool) {
        let scored = hits.enumerated().map { index, hit in
            (hit: hit, index: index, result: assessment(hit, title: title, artist: artist, seconds: seconds, explicit: explicit))
        }.sorted {
            if $0.result.score != $1.result.score { return $0.result.score > $1.result.score }
            return $0.index < $1.index
        }
        guard let best = scored.first else { return ([], false) }
        return (scored.map { $0.hit }, confident(title: best.result.title, artist: best.result.artist, requestedArtist: artist))
    }
}

/// Search a list: paste several songs, check the best match for each line, then play them, queue them or save them as a playlist.
struct SearchListView: View {
    @Environment(EngineHost.self) private var engine
    @Environment(PlayerModel.self) private var player
    @Environment(\.dismiss) private var dismiss

    private struct Row: Identifiable {
        let id = UUID()
        let query: String
        let parsed: SongQuery
        var hits: [Track] = []
        var pick = 0
        var skip = false
        var confident = true
        var chosen: Track? { hits.indices.contains(pick) && !skip ? hits[pick] : nil }
    }

    @State private var text: String
    @State private var rows: [Row] = []
    @State private var phase = 0                  // 0 type the list, 1 searching, 2 check the matches
    @State private var progress = 0
    @State private var name: String
    @State private var autoStarted = false
    private let maxLines = 500
    private let title: String
    private let autoStart: Bool
    private let importedQueries: [SongQuery]?

    init(initialText: String = "", playlistName: String = "", navigationTitle: String = "Search a list", autoStart: Bool = false, importedTracks: [SpotifyTrack]? = nil) {
        _text = State(initialValue: initialText)
        _name = State(initialValue: playlistName)
        self.title = navigationTitle
        self.autoStart = autoStart
        self.importedQueries = importedTracks?.map { SongQuery(title: $0.title, artist: $0.artist, seconds: $0.seconds, explicit: $0.explicit) }
    }

    private var chosen: [Track] { rows.compactMap { $0.chosen } }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case 0: input
                case 1: searching
                default: review
                }
            }
            .pulseBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Close") { dismiss() } } }
            .task {
                guard autoStart, !autoStarted, phase == 0 else { return }
                autoStarted = true
                await search()
            }
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One song per line, for example “Excuses - AP Dhillon”. A CSV exported from another app works too.")
                .font(.footnote).foregroundStyle(Theme.muted)
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(minHeight: 200)
            Button { Task { await search() } } label: {
                Text("Find songs").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(Color.black)
            }
            .buttonStyle(.plain)
            .disabled(parse(text).isEmpty)
            Text("Each line is matched against YouTube Music first, then YouTube videos when needed. You check the best match before anything plays. Up to \(maxLines) manual songs.")
                .font(.caption).foregroundStyle(Theme.muted)
            Spacer()
        }
        .padding(20)
    }

    private var searching: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
            Text("Searching… \(progress) of \(rows.count)").font(.subheadline).foregroundStyle(Theme.muted)
            Spacer()
        }
    }

    private var review: some View {
        let list = chosen
        return List {
            Section {
                ForEach(rows.indices, id: \.self) { i in rowView(i) }
            } header: {
                Text("\(list.count) song\(list.count == 1 ? "" : "s") found")
                    .font(.title3.bold()).foregroundStyle(Color.primary).textCase(nil)
            } footer: {
                Text("Tap 1/4 to see the next match for a line, or the ✕ to leave a song out.")
            }

            Section {
                HStack(spacing: 10) {
                    Button { tap(); player.play(list[0], in: list); dismiss() } label: {
                        Label("Play all", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(Theme.accent, in: Capsule()).foregroundStyle(Color.black)
                    }
                    Button { tap(); list.forEach { player.addToQueue($0) }; dismiss() } label: {
                        Label("Add to queue", systemImage: "text.append").frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(Theme.surface, in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .disabled(list.isEmpty)
                .listRowBackground(Color.clear)
                TextField("Playlist name", text: $name)
                Button("Save as playlist") {
                    let p = player.lib.newPlaylist(name.isEmpty ? "Song list" : name)
                    list.forEach { player.lib.add($0, to: p.id) }
                    player.notify("Saved \(songsLabel(list.count))")
                    dismiss()
                }
                .disabled(list.isEmpty)
                Button("Download matched songs") {
                    player.saveOffline(list)
                    dismiss()
                }
                .disabled(list.isEmpty)
            }
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func rowView(_ i: Int) -> some View {
        let r = rows[i]
        if r.hits.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.query).font(.body.weight(.semibold)).lineLimit(1)
                Text("No match found").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .opacity(0.65)
        } else {
            let t = r.hits[r.pick]
            HStack(spacing: 12) {
                Cover(track: t, radius: 8, px: 150).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(t.title).font(.ar(t.title, .body, .semibold)).lineLimit(1)
                        if t.explicit == true {
                            Text("E").font(.system(size: 8, weight: .bold)).padding(.horizontal, 3).padding(.vertical, 1)
                                .background(Theme.muted.opacity(0.3), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                                .fixedSize()
                        }
                    }
                    Text("\(t.artist) · for “\(r.query)”").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    if !r.confident {
                        Text("No confident match — tap + only if this is the right song").font(.caption2).foregroundStyle(Color.orange).lineLimit(1)
                    }
                }
                Spacer()
                if r.hits.count > 1 {
                    Button { rows[i].pick = (r.pick + 1) % r.hits.count } label: {
                        Text("\(r.pick + 1)/\(r.hits.count)").font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button { rows[i].skip.toggle() } label: { Image(systemName: r.skip ? "plus.circle" : "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
            }
            .opacity(r.skip ? (r.confident ? 0.4 : 0.85) : 1)
        }
    }

    static func queries(text: String, imported: [SongQuery]?, manualLimit: Int = 500) -> [SongQuery] {
        imported ?? Array(ListParser.parseDetailed(text).prefix(manualLimit))
    }

    private func search() async {
        let queries = Self.queries(text: text, imported: importedQueries, manualLimit: maxLines)
        rows = queries.map { Row(query: $0.text, parsed: $0) }
        progress = 0
        phase = 1
        let eng = engine
        var i = 0
        while i < queries.count {                              // four searches at a time
            let batch = Array(i..<min(i + 4, queries.count))
            await withTaskGroup(of: (Int, [Track]).self) { group in
                for j in batch {
                    group.addTask {
                        let q = queries[j]
                        var hits = (try? await eng.search(q.text)) ?? []
                        // Explicit Spotify rows deserve one broader retry when the first result is not marked
                        // explicit: the long "feat." query can surface a clean edit and hide the album version.
                        if q.explicit == true {
                            let first = ImportSongMatch.rank(hits, title: q.title, artist: q.artist, seconds: q.seconds, explicit: q.explicit).tracks.first
                            if first?.explicit != true, q.alternateText != q.text, let extra = try? await eng.search(q.alternateText) {
                                var seen = Set(hits.map { $0.id })
                                hits.append(contentsOf: extra.filter { seen.insert($0.id).inserted })
                            }
                        }
                        return (j, hits)
                    }
                }
                for await (j, hits) in group {
                    let q = queries[j]
                    let ranked = ImportSongMatch.rank(hits, title: q.title, artist: q.artist, seconds: q.seconds, explicit: q.explicit)
                    rows[j].hits = Array(ranked.tracks.prefix(4))
                    rows[j].confident = ranked.confident
                    rows[j].skip = !ranked.confident
                    progress += 1
                }
            }
            i += 4
        }
        phase = 2
    }

    private func parse(_ raw: String) -> [String] { ListParser.parse(raw) }
}
