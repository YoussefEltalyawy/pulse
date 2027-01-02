import SwiftUI

/// A square (or round, for artists) card for an album, playlist or artist.
struct CollCard: View {
    let c: Coll
    var size: CGFloat = 140

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteSquare(url: sizedURL(ArtistImages.shared.photo(c), 400), px: Int(size * 3))
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: c.kind == "artist" ? size / 2 : 10, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            HStack(spacing: 4) {
                Text(c.title).font(.ar(c.title, .subheadline, .medium)).lineLimit(1)
                if c.explicit == true { ExplicitBadge() }
            }
            .frame(width: size, alignment: c.kind == "artist" ? .center : .leading)
            if let s = c.subtitle, !s.isEmpty, c.kind != "artist" {
                Text(s).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).frame(width: size, alignment: .leading)
            }
        }
        .onAppear { ArtistImages.shared.remember(c) }
    }
}

struct Shelf: View {
    let title: String
    let items: [Coll]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.title2.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { c in
                            PushLink(value: c) { CollCard(c: c, size: 150) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
        }
    }
}

struct ExploreView: View {
    @Environment(EngineHost.self) private var engine
    @Environment(PlayerModel.self) private var player
    @Environment(TabRouter.self) private var router
    @State private var data: ExploreData?
    @State private var charts: ChartsData?
    @State private var error: String?
    @AppStorage("musicSource") private var musicSource = "youtube"        // "youtube" or "lastfm" (Settings)
    @AppStorage("lastfmKey") private var lastfmKey = ""
    @AppStorage("preferExplicit") private var preferExplicit = true
    @AppStorage("ytVideos") private var ytVideos = true
    @State private var query = ""
    @State private var searching = false
    @State private var model: SearchModel?
    @State private var path = NavigationPath()
    @State private var top: [Track] = []
    @State private var topLocal = false
    @State private var release = 0
    private var lfm: Bool { musicSource == "lastfm" }
    private var hasKey: Bool { !lastfmKey.trimmingCharacters(in: .whitespaces).isEmpty }
    private var typing: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let m = model, typing { resultsList(m) }
                else if let m = model, searching { recentList(m) }
                else { browse }
            }
            .animation(.easeOut(duration: 0.18), value: searching)
            .pulseBackground()
            .navigationTitle("Search")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { SettingsButton() } }
            .searchable(text: $query, isPresented: $searching, prompt: "Songs, artists, albums")
            .autocorrectionDisabled()
            .onSubmit(of: .search) { model?.submit(query) }
            .onChange(of: query) { _, q in model?.type(q) }
            .onChange(of: Reach.shared.online) { _, up in if up, model?.failed == true { model?.retry() } }
            .onChange(of: preferExplicit) { _, _ in model?.forgetResults() }
            .onChange(of: ytVideos) { _, _ in model?.forgetResults() }
            .onAppear { if model == nil { model = makeModel() } }
            #if DEBUG
            .task { await debugScript() }
            #endif
            .task(id: router.focusSearch) {                                // Home's search button
                if router.focusSearch { searching = true; router.focusSearch = false }
            }
            .navigationDestination(for: Coll.self) { CollectionScreen(coll: $0) }
            .navigationDestination(for: MoodItem.self) { MoodScreen(mood: $0) }
            .navigationDestination(for: SongsPage.self) { SongsScreen(page: $0) }
            .navigationDestination(for: LFMSource.self) { LastFMListScreen(source: $0) }
            .navigationDestination(for: LFMAlbum.self) { LastFMAlbumScreen(album: $0) }
            .navigationDestination(for: LFMArtist.self) { LastFMArtistScreen(artist: $0) }
            .task(id: musicSource) { await load() }
            .task(id: musicSource) { await loadCharts() }
            .task(id: topLocal) { await loadTop() }
        }
        .environment(\.navPath, $path)
        .opensPages(on: TabRouter.search, path: $path)
    }

    // MARK: - search

    #if DEBUG
    /// For the screenshots taken on the build machine: -pulse-search TEXT, -pulse-artist ID, -pulse-play (the first result, with timings).
    private func debugScript() async {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        if let id = value("-pulse-artist") { path.append(Coll(kind: "artist", id: id, title: "", subtitle: nil, thumbnail: nil)) }
        let eng = engine
        if args.contains("-pulse-load") {                          // everything Home and Stats ask for, at the same moment as a search
            let started = Date()
            Task {
                await withTaskGroup(of: Int.self) { g in
                    for id in ["9qnqYL0eNNI", "tvTRZJ-4EyI", "JGwWNGJdvx8", "fJ9rUzIMcZQ", "kJQP7kiw5Fk"] { g.addTask { (try? await eng.radio(id))?.count ?? 0 } }
                    var sizes: [Int] = []
                    for await n in g { sizes.append(n) }
                    print("PULSE radios: \(sizes) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
                }
            }
            Task {
                let names = ["Drake", "Wegz", "Marwan Pablo", "TUL8TE", "Kendrick Lamar", "Tommy Gun", "Skepta", "Husayn", "fakemink", "SZA", "Cairokee", "Amr Diab", "Nettspend", "Playboi Carti", "Travis Scott", "Future", "The Weeknd", "Frank Ocean", "Lege-Cy", "Central Cee"]
                await ArtistImages.shared.warmUp(names) { await eng.artists($0) }
                print("PULSE photos: \(names.filter { ArtistImages.shared.known(name: $0) != nil }.count) of \(names.count) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
            }
        }
        if let name = value("-pulse-open") { router.opening = .artist(named: name) }
        guard let text = value("-pulse-search") else { return }
        let began = Date()
        query = text
        model?.type(text)
        while model?.results == nil, model?.failed != true, Date().timeIntervalSince(began) < 40 { try? await Task.sleep(nanoseconds: 50_000_000) }
        print("PULSE search “\(text)”: \(String(format: "%.2f", Date().timeIntervalSince(began)))s, first: \(model?.results?.songs.first.map { $0.title + " – " + $0.artist } ?? "none")")
        if let second = value("-pulse-then") {                     // the same again with everything already running, which is the usual case
            let again = Date()
            query = second
            model?.type(second)
            while model?.resultsFor != second, model?.failed != true, Date().timeIntervalSince(again) < 30 { try? await Task.sleep(nanoseconds: 20_000_000) }
            print("PULSE next search “\(second)”: \(String(format: "%.2f", Date().timeIntervalSince(again)))s, first: \(model?.results?.songs.first.map { $0.title + " – " + $0.artist } ?? "none")")
        }
        guard args.contains("-pulse-play"), let songs = model?.results?.songs, let first = songs.first else { return }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let tapped = Date()
        player.play(first, in: songs)
        while player.elapsed < 0.05, Date().timeIntervalSince(tapped) < 30 { try? await Task.sleep(nanoseconds: 20_000_000) }
        print("PULSE play: \(String(format: "%.2f", Date().timeIntervalSince(tapped)))s, \(player.elapsed > 0 ? "playing" : "silent"), \(player.status)")
        if let artist = player.current.artistPages.first { router.opening = artist }      // what tapping the name in Now Playing does
    }
    #endif

    private func makeModel() -> SearchModel {
        let eng = engine, pl = player
        return SearchModel(
            search: { q, early in try await eng.find(q, early: early) },
            suggest: { try await eng.suggest($0) },
            onResults: { r in
                ArtistImages.shared.remember(r.artists)
                ImageCache.shared.prefetch(r.songs.prefix(12).compactMap { $0.thumbnail.map { resized($0, 150) } }, maxPixels: 150)
                let asked = r.songs.first?.id, page = r.top ?? r.artists.first
                Task {                                             // once the results stay put, get the likeliest songs ready to play
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if let now = self.model?.results?.songs.first?.id, now == asked {
                        pl.prepare(r.songs)
                        if let page { Pages.shared.prefetch(page) }        // and the page most likely to be opened
                    }
                }
            })
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func resultsList(_ m: SearchModel) -> some View {
        let mine = SearchModel.inLibrary(query, player.downloads.tracks + player.lib.likes + player.lib.playlists.flatMap(\.tracks) + player.lib.history)
        let r = m.results
        return List {
            ForEach(m.suggestions.prefix(r == nil ? 6 : 3), id: \.self) { s in suggestionRow(s, icon: "magnifyingglass", m) }

            if let r {
                if let top = r.top {
                    SectionHeader(title: "Top result").homeRow(top: 8, bottom: 4)
                    topCard(top, m)
                }
                if !r.songs.isEmpty {
                    SectionHeader(title: "Songs") { PillButton(title: "Play all", icon: "play.fill") { m.remember(query); player.play(r.songs[0], in: r.songs) } }
                        .homeRow(top: 8, bottom: 2)
                    SongList(tracks: Array(r.songs.prefix(6)), queue: r.songs, onPlay: { m.remember(query) })
                }
                let artists = r.artists.filter { $0.id != r.top?.id }, albums = r.albums.filter { $0.id != r.top?.id }
                shelf("Artists", Array(artists.prefix(8)), size: 96, m)
                shelf("Albums", albums, size: 130, m)
                if r.songs.count > 6 {
                    SectionHeader(title: "More songs").homeRow(top: 8, bottom: 2)
                    SongList(tracks: Array(r.songs.dropFirst(6)), queue: r.songs, onPlay: { m.remember(query) })
                }
                shelf("Playlists", r.playlists, size: 130, m)
                if r.isEmpty && !m.busy { note("No results for “\(m.resultsFor)”. Try another spelling or fewer words.") }
            } else {
                if !mine.isEmpty {
                    SectionHeader(title: "In your library").homeRow(top: 8, bottom: 2)
                    SongList(tracks: mine, onPlay: { m.remember(query) })
                }
                if m.busy { RowsPlaceholder(count: mine.isEmpty ? 7 : 4).homeRow(top: 10) }
            }
            if m.failed {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(Reach.shared.online ? "YouTube Music is slow to answer. Still trying…" : "You're offline. Results will appear once you're connected.")
                        .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity)
                .homeRow(top: 16)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .overlay(alignment: .top) {                              // newer results are on their way; the last ones stay readable
            if m.busy, r != nil { ProgressView().controlSize(.small).padding(8).glassCapsule().padding(.top, 4) }
        }
        .miniPlayerClearance()
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.muted).padding(.horizontal, 20).homeRow(top: 12)
    }

    @ViewBuilder private func shelf(_ title: String, _ items: [Coll], size: CGFloat, _ m: SearchModel) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { c in
                            Button { open(c, m) } label: { CollCard(c: c, size: size) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .homeRow(top: 8, bottom: 10)
        }
    }

    private func open(_ c: Coll, _ m: SearchModel) {
        tap()
        m.remember(query)
        path.append(c)
    }

    /// The artist, album or playlist that fits best, as one wide card.
    private func topCard(_ c: Coll, _ m: SearchModel) -> some View {
        Button { open(c, m) } label: {
            HStack(spacing: 14) {
                RemoteSquare(url: sizedURL(ArtistImages.shared.photo(c), 400), px: 260).frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: c.kind == "artist" ? 38 : 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.title).font(.ar(c.title, .title3, .bold)).lineLimit(2)
                    Text([c.kind.capitalized, c.kind == "artist" ? "" : c.subtitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .homeRow(top: 0, bottom: 8)
    }

    /// Recent searches, shown when the search field is focused and empty.
    private func recentList(_ m: SearchModel) -> some View {
        List {
            if m.recents.isEmpty {
                note("Search for songs, artists and albums.")
            } else {
                HStack {
                    Text("Recent searches").font(.title3.bold())
                    Spacer()
                    Button("Clear") { tap(); m.forgetAll() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .homeRow(top: 10, bottom: 4)
                ForEach(m.recents, id: \.self) { s in suggestionRow(s, icon: "clock", m, recent: true) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .miniPlayerClearance()
    }

    /// Tapping the row searches for it. The button on the right puts a suggestion in the field to add to, or removes a recent search.
    private func suggestionRow(_ s: String, icon: String, _ m: SearchModel, recent: Bool = false) -> some View {
        HStack(spacing: 0) {
            Button { tap(); query = s; m.submit(s); hideKeyboard() } label: {
                HStack(spacing: 14) {
                    Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 22)
                    Text(s).font(.ar(s, .body)).foregroundStyle(Color.primary).lineLimit(1)
                    Spacer(minLength: 8)
                }
                .padding(.leading, 20)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { tap(); if recent { m.forget(s) } else { query = s + " " } } label: {
                Image(systemName: recent ? "xmark" : "arrow.up.left").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 52, height: 42).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recent ? "Remove \(s)" : "Edit \(s)")
        }
        .homeRow(top: 0, bottom: 0)
    }

    // MARK: - browsing

    private var browse: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let e = error { Text(e).font(.caption).foregroundStyle(Color.red).padding(.horizontal, 20) }
                if lfm {
                    if hasKey { LastFMExplore() } else { LastFMSetupNote() }
                } else {
                    releases
                    topSongs
                    if charts == nil { ShelfPlaceholder() } else {
                        Shelf(title: "Charts", items: charts?.playlists ?? [])
                        Shelf(title: "Top artists", items: charts?.artists ?? [])
                    }
                    if data == nil && error == nil {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(0..<6, id: \.self) { _ in Placeholder(height: 92, radius: 10) }
                        }
                        .padding(.horizontal, 20)
                    }
                    ForEach(data?.moods ?? [], id: \.self) { sec in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(sec.section).font(.title2.bold()).padding(.horizontal, 20)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(sec.items, id: \.self) { m in
                                    PushLink(value: m) { BrowseTile(title: m.title) }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 140)
        }
        .refreshable { await load(); await loadTop() }
    }

    /// New releases as large cards that page sideways.
    @ViewBuilder private var releases: some View {
        let items = Array((data?.newReleases ?? []).prefix(8))
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "New releases")
            if items.isEmpty {
                Placeholder(height: 150, radius: 20).padding(.horizontal, 20)
            } else {
                TabView(selection: $release) {
                    ForEach(items.indices, id: \.self) { i in
                        ReleaseCard(c: items[i]) { Task { await playCollection(items[i], engine: engine, player: player) } }
                            .padding(.horizontal, 20)
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 150)
                HStack(spacing: 5) {
                    ForEach(items.indices, id: \.self) { i in
                        Capsule().fill(i == release ? Color.primary : Color.primary.opacity(0.25)).frame(width: i == release ? 16 : 6, height: 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(.easeOut(duration: 0.2), value: release)
            }
        }
    }

    /// The most played songs right now, numbered: worldwide, or in your country.
    private var topSongs: some View {
        let loc = EngineHost.loc()
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Top songs", subtitle: topLocal ? "In \(Locale.current.localizedString(forRegionCode: loc) ?? loc)" : "Worldwide") {
                HStack(spacing: 10) {
                    if !loc.isEmpty {
                        PillButton(title: topLocal ? loc : "Global", icon: "globe") { topLocal.toggle() }
                    }
                    if !top.isEmpty { SeeAll(value: SongsPage(title: "Top songs", tracks: top)) }
                }
            }
            if top.isEmpty { RowsPlaceholder(count: 5) }
            ForEach(Array(top.prefix(5).enumerated()), id: \.element.id) { n, t in
                HStack(spacing: 12) {
                    Text("\(n + 1)").font(.headline.weight(.heavy).monospacedDigit()).frame(width: 22)
                    Cover(track: t, radius: 8, px: 150).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.ar(t.title, .subheadline, .semibold)).lineLimit(1)
                        Text(t.artist).font(.ar(t.artist, .caption)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if player.current == t && player.isPlaying { Image(systemName: "waveform").foregroundStyle(Theme.accent) }
                }
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
                .onTapGesture { tap(); player.play(t, in: top) }
                .contextMenu {
                    Button { player.startRadio(t) } label: { Label("Start radio", systemImage: "dot.radiowaves.left.and.right") }
                    Button { player.playNext(t) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                    Button { player.toggleLike(t) } label: { Label("Like", systemImage: "heart") }
                }
            }
        }
    }

    private func load() async {
        if lfm { return }
        do {
            try await engine.kept("/api/explore") { data = $0 }
            error = nil
        } catch { self.error = "Explore failed: " + String(error.localizedDescription.prefix(160)) }
    }
    private func loadCharts() async {
        if lfm { return }
        try? await engine.kept("/api/charts?country=ZZ") { (c: ChartsData) in ArtistImages.shared.remember(c.artists); charts = c }
    }

    private func loadTop() async {
        if lfm { return }
        let loc = EngineHost.loc()
        let country = topLocal && !loc.isEmpty ? loc : "ZZ"
        try? await engine.kept("/api/trending?country=\(country)") { (raw: [RawTrack]) in top = raw.compactMap { Track($0) } }
    }
}

/// A large new-release card: the cover, the title, and a play button.
struct ReleaseCard: View {
    let c: Coll
    let play: () -> Void
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
        NavigationLink(value: c) {
            HStack(spacing: 14) {
                RemoteSquare(url: c.url, px: 360).frame(width: 118, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text("NEW RELEASE").font(.caption2.weight(.heavy)).tracking(1.2).opacity(0.85)
                    Text(c.title).font(.ar(c.title, .title3, .heavy)).lineLimit(2)
                    if let s = c.subtitle, !s.isEmpty { Text(s).font(.footnote).opacity(0.85).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 146)
            .background(
                LinearGradient(colors: [nameColor(c.title, brightness: 0.45), nameColor(c.title + "·", brightness: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        PlayDot(size: 38, action: play).padding(14)
        }
    }
}

/// A colour tile for a mood or genre, with a tilted square in the corner.
struct BrowseTile: View {
    let title: String
    var body: some View {
        ZStack(alignment: .topLeading) {
            nameColor(title)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [nameColor(title + "x", brightness: 0.95), nameColor(title + "y", brightness: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Image(systemName: "music.note").font(.title3.weight(.bold)).foregroundStyle(.white.opacity(0.85)) }
                .frame(width: 58, height: 58)
                .rotationEffect(.degrees(24))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                .offset(x: 10, y: 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            Text(title).font(.headline.weight(.heavy)).foregroundStyle(.white).lineLimit(2).padding(12)
        }
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct MoodScreen: View {
    @Environment(EngineHost.self) private var engine
    let mood: MoodItem
    @State private var items: [Coll] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            if !loaded { ProgressView().padding(.top, 60) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
                ForEach(items) { c in
                    PushLink(value: c) { CollCard(c: c, size: 150) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 140)
        }
        .pulseBackground()
        .navigationTitle(mood.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let p = EngineHost.enc(mood.params)
            items = (try? await engine.get("/api/mood?params=\(p)", as: [Coll].self)) ?? []
            loaded = true
        }
    }
}

/// All of an artist's albums, or all singles and EPs.
struct ReleasesPage: Hashable {
    let title: String
    let artist: String
    let items: [Coll]
}

struct ReleasesScreen: View {
    let page: ReleasesPage
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
                ForEach(page.items) { c in PushLink(value: c) { CollCard(c: c, size: 150) } }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 140)
        }
        .pulseBackground()
        .navigationTitle("\(page.artist): \(page.title)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// An album, playlist or artist page.
struct CollectionScreen: View {
    @Environment(EngineHost.self) private var engine
    @Environment(PlayerModel.self) private var player
    private let asked: Coll
    @State private var found: Coll?                 // the artist, when the page was opened by name
    private var coll: Coll { found ?? asked }
    @State private var page: PageData?
    @State private var complete = false
    @State private var error: String?

    init(coll: Coll) {
        // an artist known only by name may have been looked up before, and a page seen before is there from the first frame
        let known = coll.needsLookup ? ArtistImages.shared.knownArtist(coll.title) : nil
        asked = known ?? coll
        _page = State(initialValue: Pages.shared.saved(known ?? coll))
    }

    /// An artist keeps the photo you tapped on; albums and playlists take the page's own cover.
    private var picture: String? {
        coll.kind == "artist" ? ArtistImages.shared.photo(coll) ?? page?.thumbnail : page?.thumbnail ?? coll.thumbnail
    }
    private var albums: [Coll] { ExplicitPreference.albums(page?.albums ?? []) }
    private var singles: [Coll] { ExplicitPreference.albums(page?.singles ?? []) }

    private var tracks: [Track] { (page?.tracks ?? []).compactMap { Track($0) } }

    var body: some View {
        let list = tracks
        List {
            VStack(spacing: 12) {
                RemoteSquare(url: sizedURL(picture, 800), px: 800)
                .frame(width: 250, height: 250)
                .clipShape(RoundedRectangle(cornerRadius: coll.kind == "artist" ? 125 : 14, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 24, y: 14)
                .padding(.top, 6)
                VStack(spacing: 3) {
                    Text(page?.title ?? coll.title).font(.title2.bold()).multilineTextAlignment(.center)
                    if let s = page?.subtitle ?? coll.subtitle, !s.isEmpty {
                        Text(s).font(.title3).foregroundStyle(Theme.accent).multilineTextAlignment(.center).lineLimit(2)
                    }
                    if let m = page?.meta, !m.isEmpty { Text(m).font(.caption).foregroundStyle(Theme.muted) }
                }
                .padding(.horizontal, 20)
                if !list.isEmpty {
                    PlayShuffleBar(
                        play: { player.play(list[0], in: list) },
                        shuffle: { let s = list.shuffled(); player.play(s[0], in: s) }
                    )
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                }
                HStack(spacing: 14) {
                    if coll.kind != "liked" && !coll.needsLookup {
                        let saved = player.lib.isSaved(coll)
                        GlassIconButton(symbol: saved ? "checkmark" : "plus", size: 42,
                                        label: saved ? "Remove from library" : (coll.kind == "artist" ? "Follow" : "Save to library")) {
                            let on = player.lib.toggleSaved(coll)
                            player.notify(on ? (coll.kind == "artist" ? "Following" : "Saved to library") : (coll.kind == "artist" ? "Unfollowed" : "Removed from library"))
                        }
                    }
                    if let rid = page?.radioVideoId, let first = list.first(where: { $0.id == rid }) ?? list.first {
                        GlassIconButton(symbol: "dot.radiowaves.left.and.right", size: 42, label: "Start radio") { player.startRadio(first) }
                    }
                    if !list.isEmpty {
                        GlassIconButton(symbol: "arrow.down", size: 42, label: "Download all") { player.saveOffline(list) }
                        Menu {
                            Button { player.addToQueue(list) } label: { Label("Add all to queue", systemImage: "text.append") }
                            Button { player.saveOffline(list) } label: { Label("Download all", systemImage: "arrow.down.circle") }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary)
                                .frame(width: 42, height: 42).contentShape(Circle())
                        }
                        .glassCircle()
                    }
                }
                if let e = error {
                    Text(e).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    PillButton(title: "Try again", icon: "arrow.clockwise") { Task { await load() } }
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !list.isEmpty { SongList(tracks: list) }
            if page == nil && error == nil { RowsPlaceholder(count: 5).homeRow() }

            releases("Albums", albums)
            releases("Singles & EPs", singles)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(alignment: .top) {
            RemoteSquare(url: sizedURL(picture, 300), px: 300)
                .frame(height: 460)
                .blur(radius: 70)
                .opacity(0.55)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .pulseBackground()
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerClearance()
        .navigationDestination(for: ReleasesPage.self) { ReleasesScreen(page: $0) }
        .task { await load() }
    }

    /// A shelf of an artist's releases, with all of them one tap away.
    @ViewBuilder private func releases(_ title: String, _ items: [Coll]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: title) {
                    if items.count > 3 {
                        PushLink(value: ReleasesPage(title: title, artist: coll.title, items: items)) {
                            Text("See all \(items.count)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).fixedSize()
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { a in PushLink(value: a) { CollCard(c: a, size: 130) } }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .homeRow(top: 12, bottom: 8)
        }
    }

    /// Shows each part as it arrives, and keeps trying while the page is open.
    private func load() async {
        guard !complete else { return }                         // back from a page further on
        #if DEBUG
        let began = Date()
        func note(_ what: String) { print("PULSE page +\(String(format: "%.2f", Date().timeIntervalSince(began)))s \(what)") }
        #endif
        error = nil
        for wait in [0, 1, 2, 4, 8, 8, 8, 8] as [UInt64] {
            if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
            if Task.isCancelled { return }
            do {
                if coll.needsLookup {
                    let eng = engine
                    guard let c = await ArtistImages.shared.artist(name: coll.title, search: { await eng.artists($0) }) else {
                        if ArtistImages.shared.hasNone(name: coll.title) { error = "Couldn't find \(coll.title) on YouTube Music."; return }
                        throw URLError(.cannotLoadFromNetwork)
                    }
                    found = c
                    #if DEBUG
                    note("photo")
                    #endif
                }
                if coll.kind == "liked" { page = try await engine.get("/api/liked") } else {
                    try await Pages.shared.open(coll) { p in
                        let isFirst = page == nil
                        if page != p { page = p }
                        #if DEBUG
                        note("\(p.title ?? "?"): \(p.tracks?.count ?? 0) songs, \(p.albums?.count ?? 0) albums, \(p.singles?.count ?? 0) singles, photo: \(picture != nil)")
                        #endif
                        if isFirst { player.prepare(Array(tracks.prefix(1))) }
                    }
                }
                if Task.isCancelled { return }
                error = nil
                complete = true
                let seen = Coll(kind: coll.kind, id: coll.id, title: page?.title ?? coll.title, subtitle: coll.subtitle, thumbnail: coll.thumbnail ?? page?.thumbnail)
                ArtistImages.shared.remember(seen)
                RecentPages.add(seen)
                return
            } catch CatalogueError.notFound {
                error = "This page is no longer on YouTube Music."
                return
            } catch {
                if Task.isCancelled { return }
                if coll.kind == "liked" { self.error = "Couldn't open this: " + String(error.localizedDescription.prefix(140)) }
                else if wait >= 2 { self.error = Reach.shared.online ? "YouTube Music is slow to answer. Still trying…" : "You're offline. This page will open once you're connected." }
            }
        }
    }
}
