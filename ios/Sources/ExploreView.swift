import SwiftUI

/// A square (or round, for artists) card for an album, playlist or artist.
struct CollCard: View {
    let c: Coll
    var size: CGFloat = 140

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteSquare(url: c.url, px: Int(size * 3))
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: c.kind == "artist" ? size / 2 : 10, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            Text(c.title).font(.ar(c.title, .subheadline, .medium)).lineLimit(1).frame(width: size, alignment: c.kind == "artist" ? .center : .leading)
            if let s = c.subtitle, !s.isEmpty, c.kind != "artist" {
                Text(s).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).frame(width: size, alignment: .leading)
            }
        }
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
    @AppStorage("recentSearches") private var recentStore = ""
    @State private var query = ""
    @State private var searching = false
    @State private var suggestions: [String] = []
    @State private var searched = ""
    @State private var songs: [Track] = []
    @State private var artists: [Coll] = []
    @State private var searchBusy = false
    @State private var submitted = false
    @State private var path = NavigationPath()
    @State private var top: [Track] = []
    @State private var topLocal = false
    @State private var release = 0
    private var lfm: Bool { musicSource == "lastfm" }
    private var hasKey: Bool { !lastfmKey.trimmingCharacters(in: .whitespaces).isEmpty }
    private var recent: [String] { recentStore.split(separator: "|").map(String.init) }
    private var showingResults: Bool { !searched.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty || showingResults { resultsList }
                else if searching { recentList }
                else { browse }
            }
            .animation(.easeOut(duration: 0.18), value: searching)
            .pulseBackground()
            .navigationTitle("Search")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { SettingsButton() } }
            .searchable(text: $query, isPresented: $searching, prompt: "Songs, artists, albums")
            .onSubmit(of: .search) { submit(query) }
            .task(id: query) { await loadSuggestions() }
            .onChange(of: query) { _, q in                                 // clearing the search box goes back to browsing
                if q.trimmingCharacters(in: .whitespaces).isEmpty { searched = ""; songs = []; artists = []; suggestions = [] }
                if q != searched { submitted = false }
            }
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
            .task(id: topLocal) { await loadTop() }
        }
        .environment(\.navPath, $path)
    }

    // MARK: - search

    private var resultsList: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        return List {
            if !submitted {
                ForEach(suggestions.prefix(searched.isEmpty ? 8 : 3), id: \.self) { s in suggestionRow(s, icon: "magnifyingglass") }
            }
            if searchBusy {
                RowsPlaceholder(count: 6).homeRow()
            } else if songs.isEmpty && artists.isEmpty && !searched.isEmpty && searched == q {
                Text("No results for “\(searched)”. Try another spelling or fewer words.").font(.subheadline).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 20).homeRow()
            }
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Artists")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(artists) { c in PushLink(value: c) { CollCard(c: c, size: 96) } }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .homeRow(top: 6, bottom: 10)
            }
            if !songs.isEmpty {
                SectionHeader(title: "Songs") { PillButton(title: "Play all", icon: "play.fill") { player.play(songs[0], in: songs) } }
                    .homeRow(top: 6, bottom: 2)
                SongList(tracks: songs)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .miniPlayerClearance()
    }

    private func submit(_ q: String) {
        let text = q.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        recentStore = ([text] + recent.filter { $0 != text }).prefix(8).joined(separator: "|")
        searched = text
        submitted = true
        searchBusy = true
        songs = []
        artists = []
        runSearch(text)
    }

    /// Songs and artists are fetched at the same time, and songs show as soon as they arrive.
    private func runSearch(_ text: String) {
        Task {
            async let people = try? engine.get("/api/artists/search?q=\(EngineHost.enc(text))", as: [Coll].self)
            let found = try? await engine.search(text)
            guard searched == text else { return }
            songs = found ?? []
            searchBusy = false
            ImageCache.shared.prefetch(songs.prefix(16).compactMap { $0.thumbnail.map { resized($0, 150) } }, maxPixels: 150)
            let a = await people
            guard searched == text else { return }
            withAnimation(.easeOut(duration: 0.2)) { artists = Array((a ?? []).prefix(8)) }
        }
    }

    private func loadSuggestions() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { suggestions = []; return }
        try? await Task.sleep(nanoseconds: 200_000_000)             // wait for a pause in typing
        if Task.isCancelled { return }
        if let s: [String] = try? await engine.get("/api/suggest?q=\(EngineHost.enc(q))"), !Task.isCancelled { suggestions = Array(s.prefix(8)) }
        try? await Task.sleep(nanoseconds: 450_000_000)             // still paused: show results while typing
        if Task.isCancelled || q.count < 2 || q == searched { return }
        searched = q
        if songs.isEmpty { searchBusy = true }
        runSearch(q)
    }

    /// Recent searches, shown when the search field is focused and empty.
    private var recentList: some View {
        List {
            if recent.isEmpty {
                Text("Search for songs, artists and albums.").font(.subheadline).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 20).homeRow(top: 16)
            } else {
                HStack {
                    Text("Recent searches").font(.title3.bold())
                    Spacer()
                    Button("Clear") { tap(); recentStore = "" }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .homeRow(top: 10, bottom: 4)
                ForEach(recent, id: \.self) { s in suggestionRow(s, icon: "clock") }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .miniPlayerClearance()
    }

    private func suggestionRow(_ s: String, icon: String) -> some View {
        Button { tap(); query = s; submit(s) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 22)
                Text(s).font(.ar(s, .body)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.left").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            data = try await engine.get("/api/explore")
            error = nil
        } catch { self.error = "Explore failed: " + String(error.localizedDescription.prefix(160)) }
        if let c: ChartsData = try? await engine.get("/api/charts?country=ZZ") { charts = c }
    }

    private func loadTop() async {
        if lfm { return }
        let loc = EngineHost.loc()
        let country = topLocal && !loc.isEmpty ? loc : "ZZ"
        if let raw: [RawTrack] = try? await engine.get("/api/trending?country=\(country)") { top = raw.compactMap { Track($0) } }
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

/// An album, playlist or artist page.
struct CollectionScreen: View {
    @Environment(EngineHost.self) private var engine
    @Environment(PlayerModel.self) private var player
    let coll: Coll
    @State private var page: PageData?
    @State private var error: String?

    private var tracks: [Track] { (page?.tracks ?? []).compactMap { Track($0) } }

    var body: some View {
        let list = tracks
        List {
            VStack(spacing: 12) {
                RemoteSquare(url: sizedURL(page?.thumbnail ?? coll.thumbnail, 800), px: 800)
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
                    if coll.kind != "liked" {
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
                if let e = error { Text(e).font(.caption).foregroundStyle(Color.red) }
                if page == nil && error == nil { ProgressView() }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !list.isEmpty { SongList(tracks: list) }

            if let albums = page?.albums, !albums.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { a in PushLink(value: a) { CollCard(c: a, size: 130) } }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } header: {
                    Text("Albums").font(.title3.bold()).foregroundStyle(Color.primary).textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(alignment: .top) {
            RemoteSquare(url: sizedURL(page?.thumbnail ?? coll.thumbnail, 300), px: 300)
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
        .task { await load() }
    }

    private func load() async {
        let kind = ["album", "playlist", "artist"].contains(coll.kind) ? coll.kind : "playlist"
        do {
            page = try await engine.get(coll.kind == "liked" ? "/api/liked" : "/api/\(kind)/\(EngineHost.enc(coll.id))")
            error = nil
            RecentPages.add(Coll(kind: coll.kind, id: coll.id, title: coll.title, subtitle: coll.subtitle, thumbnail: coll.thumbnail ?? page?.thumbnail))
        } catch { self.error = "Couldn't open this: " + String(error.localizedDescription.prefix(140)) }
    }
}
