import SwiftUI

/// The wave on the current song: it moves while the song plays and stands still while it is paused or loading.
struct PlayingMark: View {
    @Environment(PlayerModel.self) private var player
    var body: some View {
        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, options: .repeating, isActive: player.isPlaying)
    }
}

struct TrackRow: View {
    let track: Track
    let playing: Bool
    var showsMenu = false
    var body: some View {
        HStack(spacing: 12) {
            Cover(track: track, radius: 6, px: 150).frame(width: 48, height: 48)
                .overlay {
                    if playing {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.35))
                        PlayingMark().font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.ar(track.title, .body)).foregroundStyle(playing ? Theme.accent : Color.primary).lineLimit(1)
                HStack(spacing: 4) {
                    if track.video == true { Image(systemName: "play.rectangle.fill").font(.caption2) }
                    if track.explicit == true { ExplicitBadge() }
                    Text(track.artist).font(.ar(track.artist, .subheadline)).lineLimit(1)
                }
                .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            if showsMenu {
                TrackMenuButton(track: track)
            } else {
                Text(clock(Double(track.seconds))).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityAddTraits(playing ? .isSelected : [])
    }
}

/// Everything you can do with a song, shared by the ⋯ button and the long-press menu.
struct TrackMenuItems: View {
    @Environment(PlayerModel.self) private var player
    let track: Track
    var body: some View {
        let t = track
        Button { player.playNext(t) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { player.addToQueue(t) } label: { Label("Add to queue", systemImage: "text.append") }
        Button { player.startRadio(t) } label: { Label("Start radio", systemImage: "dot.radiowaves.left.and.right") }
        Divider()
        Button { player.toggleLike(t) } label: {
            Label(player.liked.contains(t.id) ? "Remove from liked" : "Like", systemImage: player.liked.contains(t.id) ? "heart.slash" : "heart")
        }
        Menu {
            ForEach(player.lib.playlists) { p in
                Button(p.name) { player.add(t, to: p) }
            }
            Button { player.requestPlaylist(for: t) } label: { Label("New playlist…", systemImage: "plus") }
        } label: { Label("Add to playlist", systemImage: "music.note.list") }
        if player.dlProgress[t.id] != nil {
            Button(role: .destructive) { player.cancelDownload(t) } label: { Label("Stop download", systemImage: "xmark.circle") }
        } else if player.downloads.has(t.id) {
            Button(role: .destructive) { player.removeDownload(t) } label: { Label("Remove download", systemImage: "trash") }
        } else if !t.isLocalFile {
            Button { player.saveOffline(t) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
        if !t.isLocalFile { Button { player.saveToFiles(t) } label: { Label("Save to Files…", systemImage: "square.and.arrow.up") } }
    }
}

/// Saved, waiting to download, or a ring filling up while it downloads.
struct DownloadBadge: View {
    @Environment(PlayerModel.self) private var player
    let id: String
    var body: some View {
        if let p = player.dlProgress[id] {
            if p < 0 {
                Image(systemName: "clock").font(.caption).foregroundStyle(Theme.muted).accessibilityLabel("Waiting to download")
            } else {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.04, p))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14)
                .animation(.linear(duration: 0.25), value: p)
                .accessibilityLabel("Downloading \(Int(p * 100))%")
            }
        } else if player.downloads.has(id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Theme.accent).accessibilityLabel("Downloaded")
        }
    }
}

/// The ⋯ at the end of a song row, plus a small mark when the song is saved offline.
struct TrackMenuButton: View {
    @Environment(PlayerModel.self) private var player
    let track: Track
    var body: some View {
        HStack(spacing: 2) {
            DownloadBadge(id: track.id)
            Menu { TrackMenuItems(track: track) } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.7))
                    .frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
    }
}

/// Song list with swipes: right = like, left = play next. Each row has a ⋯ menu and a long-press menu.
struct SongList: View {
    @Environment(PlayerModel.self) private var player
    let tracks: [Track]
    var queue: [Track]? = nil                  // what plays after the tapped song, when this is only part of a longer list
    var onPlay: (() -> Void)? = nil
    var onRemove: ((Track) -> Void)? = nil
    var onMove: ((IndexSet, Int) -> Void)? = nil

    var body: some View {
        ForEach(tracks) { t in
            TrackRow(track: t, playing: player.isCurrent(t), showsMenu: true)
                .padding(.horizontal, 4)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .onTapGesture { tap(); onPlay?(); player.play(t, in: queue ?? tracks) }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button { tap(.medium); player.toggleLike(t) } label: {
                        Label("Like", systemImage: player.liked.contains(t.id) ? "heart.slash" : "heart.fill")
                    }
                    .tint(Theme.accent)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if let remove = onRemove {
                        Button(role: .destructive) { tap(.medium); remove(t) } label: { Label("Remove", systemImage: "trash") }
                    } else {
                        Button { tap(.medium); player.playNext(t) } label: {
                            Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        .tint(Theme.accent)
                    }
                }
                .contextMenu { TrackMenuItems(track: t) }
        }
        .onMove { offsets, destination in onMove?(offsets, destination) }
        .onAppear { ImageCache.shared.prefetch(tracks.prefix(20).compactMap { $0.thumbnail.map { resized($0, 150) } }, maxPixels: 150) }
    }
}

/// One song in a shelf. Tapping the cover or title plays it, holding it opens its menu, and so does the ⋯ beside the title.
struct SongCard: View {
    @Environment(PlayerModel.self) private var player
    let track: Track
    let queue: [Track]
    var size: CGFloat = 150

    var body: some View {
        let playing = player.isCurrent(track)
        VStack(alignment: .leading, spacing: 5) {
            Button { tap(); player.play(track, in: queue) } label: {
                Cover(track: track, radius: 10, px: 450).frame(width: size, height: size)
                    .overlay {
                        if playing {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.35))
                            PlayingMark().font(.title2.weight(.bold)).foregroundStyle(.white)
                        }
                    }
                    .holdable(radius: 10)
            }
            .buttonStyle(PressStyle())
            .contextMenu { TrackMenuItems(track: track) }
            .accessibilityLabel("\(track.title), \(track.artist)")
            .accessibilityIdentifier("card-\(track.id)")
            .accessibilityAddTraits(playing ? .isSelected : [])
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.ar(track.title, .subheadline, .medium)).foregroundStyle(playing ? Theme.accent : Color.primary).lineLimit(1)
                    Text(track.artist).font(.ar(track.artist, .caption)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { tap(); player.play(track, in: queue) }
                .contextMenu { TrackMenuItems(track: track) }
                .accessibilityHidden(true)
                Menu { TrackMenuItems(track: track) } label: {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.7))
                        .frame(width: 34, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More for \(track.title)")
                .accessibilityIdentifier("more-\(track.id)")
            }
            .frame(width: size)
        }
    }
}

/// Gives a little under the finger, so it is clear which song is being touched.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// A horizontal row of song cards.
struct TrackShelf: View {
    let title: String
    var subtitle: String? = nil
    let tracks: [Track]

    var body: some View {
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: title, subtitle: subtitle)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(tracks) { t in
                            SongCard(track: t, queue: tracks)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
        }
    }
}

extension View {
    /// A full-width row in Home's list: no background, no separator, edge to edge.
    func homeRow(top: CGFloat = 8, bottom: CGFloat = 8) -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
    }
    /// A section of Home's own page, which is not a List: a List treats everything in one row as a single thing to hold,
    /// so holding one song would lift the whole shelf.
    func homeBlock(top: CGFloat = 8, bottom: CGFloat = 8) -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading).padding(.top, top).padding(.bottom, bottom)
    }
    /// The area that reacts to a tap or a hold, and the shape that lifts while its menu is open.
    func holdable(radius: CGFloat = 8) -> some View {
        contentShape(Rectangle()).contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    /// One song to VoiceOver (and the hold test), not a picture and two texts.
    func songElement(_ id: String) -> some View {
        accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier(id)
    }
}

struct HomeView: View {
    @Environment(EngineHost.self) private var engine
    @Environment(PlayerModel.self) private var player
    @Environment(TabRouter.self) private var router
    @AppStorage("homeHide") private var hidden = ""             // comma-separated section ids switched off in Settings
    @AppStorage("ytSignedIn") private var signedIn = false
    @State private var ytShelves: [YTShelf] = []
    @AppStorage("tasteLangs") private var tasteLangs = ""
    @AppStorage("tasteArtists") private var tasteArtists = ""
    @AppStorage("hideTaste") private var hideTaste = false
    @State private var showTaste = false
    @State private var picked: [Track] = []
    @State private var pickedLabel = ""
    @State private var mood = 0
    @State private var quick: [Track] = []
    @AppStorage("musicSource") private var musicSource = "youtube"        // "youtube" or "lastfm" (Settings)
    @AppStorage("lastfmKey") private var lastfmKey = ""
    @State private var lfmTags: [String] = []
    @State private var because: [Track] = []
    @State private var becauseTitle = ""
    @State private var results: [Track] = []
    @State private var heading = ""
    @State private var busy = false
    @State private var error: String?
    @State private var mixes: [HomeMix] = []
    @State private var mixesLoaded = false
    @State private var again: [Track] = []                      // Listen again, as it was when Home came up: it must not move under your finger
    @State private var loadedFor = ""
    @State private var loadedAt: Date?
    @State private var loading: Task<Void, Never>?
    @State private var recents: [Coll] = []
    private let moods = ["All", "Relax", "Sleep", "Energize", "Sad", "Romance", "Focus", "Party"]

    private var lfm: Bool { musicSource == "lastfm" && !lastfmKey.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The chips at the top: moods, or Last.fm's most used tags when Last.fm is the source.
    private var moodNames: [String] { lfm ? ["All"] + lfmTags.prefix(7).map { $0.prefix(1).uppercased() + $0.dropFirst() } : moods }
    private var showingMood: Bool { mood > 0 }

    private func on(_ id: String) -> Bool { !hidden.split(separator: ",").contains(Substring(id)) }

    @AppStorage("userName") private var userName = ""
    @State private var now = Date()
    @State private var path = NavigationPath()
    @Environment(\.scenePhase) private var scenePhase

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: now)
        let g = h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
        let n = userName.trimmingCharacters(in: .whitespaces)
        let first = n.split(separator: " ").first.map(String.init) ?? n
        let short = first.count > 18 ? String(first.prefix(17)) + "…" : first
        return short.isEmpty ? g : "\(g), \(short)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {                                        // one view for the modifiers below, whichever page shows
                if showingMood { moodPage } else { homePage }
            }
            .pulseBackground()
            .navigationTitle(greeting)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    SettingsButton()
                }
            }
            .sheet(isPresented: $showTaste) { TasteSheet().environment(engine) }
            .navigationDestination(for: Coll.self) { CollectionScreen(coll: $0) }
            .navigationDestination(for: LibSource.self) { TrackListScreen(source: $0) }
            .navigationDestination(for: SongsPage.self) { SongsScreen(page: $0) }
            .task(id: musicSource + "|" + lastfmKey) {                  // choosing a different music source in Settings reloads Home
                await refresh()
            }
            .refreshable { await refresh(force: true) }
            .onAppear { recents = RecentPages.all(); now = Date(); again = Array(player.lib.history.prefix(12)) }
            .onChange(of: player.lib.history.isEmpty) { _, _ in again = Array(player.lib.history.prefix(12)) }
            .onChange(of: scenePhase) { _, p in if p == .active { now = Date() } }
            .miniPlayerClearance()
        }
        .environment(\.navPath, $path)
        .opensPages(on: 0, path: $path)
    }

    // MARK: - pages

    /// The shelves. Not a List, so that every card in them can be held by itself.
    private var homePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if on("moods") { moodChips.homeBlock(top: 4, bottom: 6) }
                errorText.homeBlock(top: 0, bottom: 0)
                homeSections
            }
            .padding(.bottom, 20)
        }
    }

    /// Songs for a mood: a List, for the swipes.
    private var moodPage: some View {
        List {
            if on("moods") { moodChips.homeRow(top: 4, bottom: 6) }
            if error != nil { errorText.homeRow() }
            SectionHeader(title: heading) {
                if !results.isEmpty { PillButton(title: "Play all", icon: "play.fill") { player.play(results[0], in: results) } }
            }
            .homeRow(top: 10, bottom: 4)
            if busy { RowsPlaceholder(count: 6).homeRow() }
            SongList(tracks: results)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var errorText: some View {
        if let e = error { Text(e).font(.caption2).foregroundStyle(Color.red).padding(.horizontal, 20).padding(.vertical, 8) }
    }

    // MARK: - sections

    @ViewBuilder private var homeSections: some View {
        if tasteLangs.isEmpty && tasteArtists.isEmpty && !hideTaste { tasteCard.homeBlock() }

        if on("jump") { jumpGrid.homeBlock(top: 4, bottom: 10) }

        if on("made") && !mixes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Made for you")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(mixes) { MixCard(mix: $0) }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .homeBlock()
        } else if on("made") && !mixesLoaded && !player.lib.plays.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Made for you")
                ShelfPlaceholder(size: 150)
            }
            .homeBlock()
        }

        if on("quick") {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Quick picks", subtitle: "Based on your listening") {
                    if !quick.isEmpty { PillButton(title: "Play all", icon: "play.fill") { player.play(quick[0], in: quick) } }
                }
                if quick.isEmpty && loading != nil { RowsPlaceholder(count: 4) } else { QuickPicksGrid(tracks: quick) }
            }
            .homeBlock()
        }

        if on("mix") && !picked.isEmpty { TrackShelf(title: "Picked for you", subtitle: pickedLabel, tracks: picked).homeBlock(top: 10, bottom: 10) }
        ForEach(Array(ytShelves.enumerated()), id: \.offset) { _, shelf in
            if !shelf.tracks.isEmpty {
                TrackShelf(title: shelf.title, subtitle: "From your YouTube Music", tracks: shelf.tracks.compactMap { Track($0) }).homeBlock(top: 10, bottom: 10)
            } else {
                Shelf(title: shelf.title, items: shelf.colls).homeBlock(top: 10, bottom: 10)
            }
        }
        if on("listen") && !again.isEmpty { TrackShelf(title: "Listen again", tracks: again).homeBlock(top: 10, bottom: 10) }
        if on("because") && !because.isEmpty { TrackShelf(title: becauseTitle, subtitle: "Because you played", tracks: because).homeBlock(top: 10, bottom: 10) }
    }

    private var moodChips: some View {
        ScrollViewReader { chips in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(moodNames.indices, id: \.self) { i in
                    Button {
                        tap()
                        withAnimation(.easeOut(duration: 0.2)) { mood = i }
                        if i == 0 { results = [] }
                        else if lfm { runTag(lfmTags[i - 1]) }
                        else { run("\(moods[i]) songs", heading: moods[i]) }
                    } label: {
                        Text(moodNames[i]).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(mood == i ? Color.primary : Theme.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(mood == i ? 0 : 0.1)))
                            .foregroundStyle(mood == i ? Theme.bg : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .onAppear { chips.scrollTo(mood, anchor: .center) }        // the chosen one stays in sight when the page changes
        }
    }

    private var tasteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text("**Make it yours.** Pick your music languages and a few artists you like, and Home gets a “Picked for you” shelf.")
                    .font(.subheadline)
                Spacer()
                Button { hideTaste = true } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted) }
                    .buttonStyle(.plain)
            }
            Button("Pick now") { showTaste = true }
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Theme.accent, in: Capsule())
                .foregroundStyle(Color.black)
                .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// Liked songs, Downloads and History, plus your most-used playlists and recent album/playlist pages.
    private var jumpGrid: some View {
        let playlists = player.lib.frequentPlaylists(limit: 3)
        let pages = Array(recents.prefix(max(0, 3 - playlists.count)))
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            PushLink(value: LibSource.likes) {
                JumpTile(title: "Liked songs") { SymbolArt(symbol: "heart.fill", colors: [Theme.accent, .purple]) }
            }
            PushLink(value: LibSource.downloads) {
                JumpTile(title: "Downloads") { SymbolArt(symbol: "arrow.down.circle.fill", colors: [.teal, .blue]) }
            }
            PushLink(value: LibSource.history) {
                JumpTile(title: "History") { SymbolArt(symbol: "clock.fill", colors: [.indigo, .black]) }
            }
            ForEach(playlists) { p in
                PushLink(value: LibSource.playlist(p.id)) {
                    JumpTile(title: p.name) { PlaylistArt(tracks: p.tracks, px: 180) }
                }
                .contextMenu {
                    Button { playPlaylist(p) } label: { Label("Play", systemImage: "play.fill") }
                        .disabled(p.tracks.isEmpty)
                    Button { playPlaylist(p, shuffle: true) } label: { Label("Shuffle", systemImage: "shuffle") }
                        .disabled(p.tracks.isEmpty)
                }
            }
            ForEach(pages) { c in
                PushLink(value: c) {
                    JumpTile(title: c.title) { RemoteSquare(url: sizedURL(ArtistImages.shared.photo(c), 400), px: 180) }
                }
                .contextMenu {
                    Button { Task { await playCollection(c, engine: engine, player: player) } } label: { Label("Play", systemImage: "play.fill") }
                    Button { Task { await playCollection(c, engine: engine, player: player, shuffle: true) } } label: { Label("Shuffle", systemImage: "shuffle") }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    private func playPlaylist(_ p: Playlist, shuffle: Bool = false) {
        guard !p.tracks.isEmpty else { return }
        player.lib.markPlaylistUsed(p.id)
        let list = shuffle ? p.tracks.shuffled() : p.tracks
        player.play(list[0], in: list)
    }

    // MARK: - loading

    /// Home with Last.fm as the source: the chart as Quick picks, similar songs, and your picks from Last.fm's artist and tag lists.
    private func loadLastFM() async {
        error = nil
        ytShelves = []
        do {
            let loc = EngineHost.loc()
            let list = try await (loc.isEmpty ? LastFM.chart(limit: 40) : LastFM.country(loc, limit: 40))
            let seeds = personalSeeds()
            let personal = await personalRadioMix(seeds: seeds, limit: 20, includeSeeds: true)
            quick = personal.count >= 8 ? personal : await SongMatcher.shared.resolveAll(list, max: 20)
        } catch { self.error = error.localizedDescription }
        if lfmTags.isEmpty { lfmTags = (try? await LastFM.topTags(limit: 8)) ?? [] }

        if on("because"), let last = player.lib.history.first, last.id.count >= 11 {
            becauseTitle = last.title
            let artist = last.artist.components(separatedBy: ", ").first ?? last.artist
            if let list = try? await LastFM.similar(artist: artist, track: last.title) {
                because = Array((await SongMatcher.shared.resolveAll(list, max: 14)).filter { $0.id != last.id })
            }
        }
        let artists = Taste.artists(tasteArtists), langs = Taste.langs(tasteLangs)
        if on("mix"), !artists.isEmpty || !langs.isEmpty {
            pickedLabel = (artists.prefix(2).map { $0.name } + langs.prefix(1)).joined(separator: ", ")
            var out: [Track] = []
            for a in artists.prefix(3) {
                if let list = try? await LastFM.artistTopTracks(a.name, limit: 6) { out += await SongMatcher.shared.resolveAll(list, max: 5) }
            }
            for l in langs.prefix(2) {
                if let list = try? await LastFM.tag(l.lowercased(), limit: 8) { out += await SongMatcher.shared.resolveAll(list, max: 6) }
            }
            var seen = Set<String>()
            picked = Array(out.filter { seen.insert($0.id).inserted }.shuffled().prefix(16))
        } else { picked = [] }
    }

    private func runTag(_ t: String) {
        busy = true
        error = nil
        results = []
        heading = t.prefix(1).uppercased() + t.dropFirst()
        Task {
            do {
                let list = try await LastFM.tag(t, limit: 40)
                results = await SongMatcher.shared.resolveAll(list, max: 30)
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    /// One seed per artist, preferring liked songs and then recent history, so recommendations follow the listener rather than the global chart.
    private func personalSeeds() -> [Track] {
        var artists = Set<String>()
        var out: [Track] = []
        for t in player.lib.likes + player.lib.history {
            let artist = t.artist.components(separatedBy: ", ").first ?? t.artist
            guard !artist.isEmpty, artists.insert(artist).inserted else { continue }
            out.append(t)
            if out.count == 8 { break }
        }
        return out
    }

    /// Fetches several radios at once. Slow or failing YouTube requests no longer add up one after another.
    private func radioMap(for seeds: [Track], limit: Int = 3) async -> [String: [Track]] {
        var unique: [Track] = []
        var seen = Set<String>()
        for seed in seeds where !seed.isLocalFile && seed.id.count >= 11 && seen.insert(seed.id).inserted { unique.append(seed) }
        let usable = unique.prefix(limit)
        let eng = engine
        return await withTaskGroup(of: (String, [Track]).self) { group in
            for seed in usable {
                group.addTask { (seed.id, (try? await eng.radio(seed.id)) ?? []) }
            }
            var out: [String: [Track]] = [:]
            for await (id, radio) in group where !radio.isEmpty { out[id] = radio }
            return out
        }
    }

    private func radioLists(for seeds: [Track], limit: Int = 3) async -> [[Track]] {
        let radios = await radioMap(for: seeds, limit: limit)
        return seeds.compactMap { radios[$0.id] }
    }

    /// Interleaves the radios of a few personal seeds, keeping the seed songs themselves when wanted.
    private func personalRadioMix(seeds: [Track], limit: Int, includeSeeds: Bool) async -> [Track] {
        var lists: [[Track]] = includeSeeds ? [seeds] : []
        lists += await radioLists(for: seeds)
        var seen = Set<String>()
        var out: [Track] = []
        let deepest = lists.map { $0.count }.max() ?? 0
        for i in 0..<deepest {
            for list in lists where i < list.count {
                let t = list[i]
                let artist = t.artist.components(separatedBy: ", ").first ?? t.artist
                let key = (t.title + "|" + artist).lowercased()
                guard seen.insert(key).inserted else { continue }
                out.append(t)
                if out.count == limit { return out }
            }
        }
        return out
    }

    /// What Home was made from; a different answer here means it has to be made again.
    private var recipe: String { [musicSource, lastfmKey, tasteLangs, tasteArtists, hidden, signedIn ? "in" : "", EngineHost.loc()].joined(separator: "|") }

    /// Home as it was last time, kept between launches so it is there at once.
    private struct Kept: Codable, Sendable {
        var quick: [Track], picked: [Track], pickedLabel: String, because: [Track], becauseTitle: String, mixes: [HomeMix], shelves: [YTShelf]
    }

    /// Loads Home when there is a reason to: the first time, after an hour, after a change in Settings, or when pulled down.
    /// Coming back from another tab or page leaves it exactly as it was.
    private func refresh(force: Bool = false) async {
        let key = recipe
        func recent() -> Bool { loadedFor == key && loadedAt.map { Date().timeIntervalSince($0) < 3600 } == true }
        if !force {
            if recent() { return }
            if loadedFor != key {
                if let running = loading { running.cancel(); loading = nil }
                if !loadedFor.isEmpty { quick = []; picked = []; because = []; mixes = []; ytShelves = []; results = []; mood = 0 }
                if let k: (value: Kept, at: Date) = Saved.pages.read("home:" + key) {
                    quick = k.value.quick; picked = k.value.picked; pickedLabel = k.value.pickedLabel
                    because = k.value.because; becauseTitle = k.value.becauseTitle; mixes = k.value.mixes; ytShelves = k.value.shelves
                    mixesLoaded = true
                    loadedAt = k.at
                } else { mixesLoaded = false; loadedAt = nil }
                loadedFor = key
                if recent() { return }
            }
        }
        if let running = loading { await running.value; return }
        // not tied to this view being on screen: switching tabs must not stop it halfway
        let job = Task { @MainActor in
            let ok = await loadAll()
            if Task.isCancelled { return }
            loading = nil
            guard ok, !quick.isEmpty else { return }               // not taken for finished: the next visit tries again
            loadedAt = Date()
            Saved.pages.write(Kept(quick: quick, picked: picked, pickedLabel: pickedLabel, because: because, becauseTitle: becauseTitle, mixes: mixes, shelves: ytShelves), for: "home:" + key)
        }
        loading = job
        await job.value
    }

    /// Every shelf on its own, each shown when it is ready.
    private func loadAll() async -> Bool {
        recents = RecentPages.all()
        if lfm {
            await loadLastFM()
            if on("made") { await buildMixes() }
            return error == nil
        }
        let seeds = personalSeeds()
        if quick.isEmpty && !seeds.isEmpty { quick = Array(seeds.prefix(8)) }       // immediate personal rows while radio catches up
        async let a = loadQuick(seeds)
        async let b: Void = loadPicked(seeds)
        async let c: Void = loadBecause()
        async let d: Void = loadShelves()
        async let e: Void = on("made") ? buildMixes() : ()
        _ = await (b, c, d, e)
        return await a
    }

    private func loadQuick(_ seeds: [Track]) async -> Bool {
        guard on("quick") || seeds.isEmpty else { return true }
        if !seeds.isEmpty {
            let personal = await personalRadioMix(seeds: seeds, limit: 24, includeSeeds: true)
            if personal.count >= 8 { if !Task.isCancelled { quick = personal; error = nil }; return true }
        }
        do {
            let t = try await engine.quickPicks()
            if Task.isCancelled { return false }
            if !t.isEmpty { quick = t }
            error = nil
            return !t.isEmpty
        } catch {
            if quick.isEmpty, !Task.isCancelled { self.error = Reach.shared.online ? "YouTube Music is slow to answer. Pull down to try again." : "You're offline. Your downloads still play." }
            return false
        }
    }

    private func loadPicked(_ seeds: [Track]) async {
        guard on("mix") else { return }
        let artists = Taste.artists(tasteArtists), langs = Taste.langs(tasteLangs)
        if !artists.isEmpty || !langs.isEmpty {
            let list = await engine.mix(artists: artists.prefix(6).map { $0.id }, langs: Array(langs.prefix(3)), limit: 16)
            if Task.isCancelled || list.isEmpty { return }
            pickedLabel = (artists.prefix(2).map { $0.name } + langs.prefix(1)).joined(separator: ", ")
            picked = list
        } else if seeds.count > 1 {
            let list = await personalRadioMix(seeds: Array(seeds.dropFirst().prefix(3)), limit: 24, includeSeeds: false)
            if Task.isCancelled || list.isEmpty { return }
            let taken = Set(seeds.prefix(8).map { $0.id })
            pickedLabel = "From your listening"
            picked = Array(list.filter { !taken.contains($0.id) }.prefix(16))
        }
    }

    private func loadBecause() async {
        guard on("because"), let last = player.lib.history.first, last.id.count >= 11, let r = try? await engine.radio(last.id), !Task.isCancelled else { return }
        becauseTitle = last.title
        because = Array(r.filter { $0.id != last.id }.prefix(14))
    }

    private func loadShelves() async {
        guard signedIn else { ytShelves = []; return }
        if let shelves: [YTShelf] = try? await engine.get("/api/ythome"), !Task.isCancelled { ytShelves = shelves }
    }

    /// "Made for you": two mixes from the artists you play most (your own songs by them, plus their radios),
    /// and "Discover": songs like the ones you like that you have not played yet.
    private func buildMixes() async {
        let history = player.lib.history
        var count: [String: Int] = [:]
        for p in player.lib.plays.suffix(3000) where p.secs >= 30 {
            let a = p.artist.components(separatedBy: ", ").first ?? p.artist
            if !a.isEmpty { count[a, default: 0] += 1 }
        }
        let top = count.sorted { $0.value > $1.value }.map { $0.key }
        let byArtist: (String) -> [Track] = { a in history.filter { $0.artist.hasPrefix(a) } }

        let artistGroups = (0..<2).map { k in Array(top.dropFirst(k * 3).prefix(3)) }.filter { !$0.isEmpty }
        let mixSeeds = artistGroups.map { artists in artists.prefix(2).compactMap { byArtist($0).first } }
        let discoverSeed = (player.lib.likes.isEmpty ? Array(history.prefix(20)) : player.lib.likes).randomElement()
        let radios = await radioMap(for: mixSeeds.flatMap { $0 } + (discoverSeed.map { [$0] } ?? []), limit: 6)

        var out: [HomeMix] = []
        for (k, artists) in artistGroups.enumerated() {
            let own = Array(artists.flatMap { Array(byArtist($0).prefix(4)) })
            let mixRadios = mixSeeds[k].compactMap { radios[$0.id] }
            var seen = Set<String>()
            var tracks: [Track] = []
            let lists = [own] + mixRadios
            for i in 0..<(lists.map { $0.count }.max() ?? 0) {
                for l in lists where i < l.count {
                    let t = l[i]
                    let artist = t.artist.components(separatedBy: ", ").first ?? t.artist
                    if seen.insert((t.title + "|" + artist).lowercased()).inserted { tracks.append(t) }
                }
            }
            guard tracks.count >= 5 else { continue }
            let names = artists.prefix(2).joined(separator: ", ")
            out.append(HomeMix(id: "mix\(k)", label: "Mix \(out.count + 1)", detail: artists.count > 2 ? "\(names) and more" : names,
                               tracks: Array(tracks.prefix(40)), tint: out.count))
        }

        if let seed = discoverSeed, let r = radios[seed.id] {
            let heard = Set(history.map { $0.id })
            let fresh = r.filter { !heard.contains($0.id) }
            if fresh.count >= 5 {
                out.append(HomeMix(id: "discover", label: "Discover", detail: "New songs like \(seed.title)", tracks: fresh, tint: 2))
            }
        }
        if Task.isCancelled { return }
        if !out.isEmpty || mixes.isEmpty { mixes = out }
        mixesLoaded = true
    }

    private func run(_ q: String, heading h: String) {
        busy = true
        error = nil
        results = []
        heading = h
        Task {
            do { results = try await engine.search(q) } catch { self.error = "Search failed: " + String(error.localizedDescription.prefix(160)) }
            busy = false
        }
    }
}
