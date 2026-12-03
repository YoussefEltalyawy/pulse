import SwiftUI
import UniformTypeIdentifiers

enum LibSource: Hashable {
    case likes
    case history
    case downloads
    case localFiles
    case playlist(UUID)
}

struct LibraryView: View {
    @Environment(PlayerModel.self) private var player
    @State private var picking = false
    @State private var importingAudio = false
    @State private var showSettings = false
    @State private var showList = false
    @State private var showSpotify = false
    @AppStorage("ytSignedIn") private var signedIn = false
    @Environment(EngineHost.self) private var engine

    var body: some View {
        let lib = player.lib
        NavigationStack {
            List {
                Button { tap(); showSpotify = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "square.and.arrow.down.on.square.fill")
                            .font(.title3).foregroundStyle(Color.black)
                            .frame(width: 44, height: 44)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Import from Spotify").font(.body.weight(.semibold))
                            Text("Bring over a playlist, album or song").font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    .padding(12)
                    .frostedCard(radius: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 10, trailing: 16))

                NavigationLink(value: LibSource.likes) {
                    entry("heart.fill", "Liked songs", songsLabel(lib.likes.count))
                }
                .listRowBackground(Color.clear)
                if signedIn {
                    NavigationLink(value: Coll(kind: "liked", id: "LM", title: "YouTube liked music", subtitle: "YouTube Music", thumbnail: nil)) {
                        entry("play.rectangle.fill", "YouTube liked music", "From your account")
                    }
                    .listRowBackground(Color.clear)
                }
                NavigationLink(value: LibSource.downloads) {
                    entry("arrow.down.circle.fill", "Downloads", songsLabel(player.downloads.tracks.count))
                }
                .listRowBackground(Color.clear)
                NavigationLink(value: LibSource.localFiles) {
                    entry("folder.fill", "Local files", songsLabel(LocalMusic.shared.tracks.count))
                }
                .listRowBackground(Color.clear)
                NavigationLink(value: LibSource.history) {
                    entry("clock.fill", "History", songsLabel(lib.history.count))
                }
                .listRowBackground(Color.clear)

                Section {
                    ForEach(lib.playlists) { p in
                        NavigationLink(value: LibSource.playlist(p.id)) {
                            playlistEntry(p)
                        }
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button { player.renaming = p.id } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { lib.deletePlaylist(p.id) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { lib.deletePlaylist(lib.playlists[i].id) }
                    }
                } header: {
                    HStack {
                        Text("Playlists").font(.title3.bold()).foregroundStyle(Color.primary).textCase(nil)
                        Spacer()
                        Button { player.requestPlaylist(for: nil) } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                    }
                }

                if !lib.saved.isEmpty {
                    Section {
                        ForEach(lib.saved) { c in
                            NavigationLink(value: c) {
                                entry(c.kind == "artist" ? "person.fill" : c.kind == "album" ? "square.stack.fill" : "music.note.list", c.title, c.subtitle ?? "")
                            }
                            .listRowBackground(Color.clear)
                        }
                        .onDelete { offsets in
                            for i in offsets { lib.toggleSaved(lib.saved[i]) }
                        }
                    } header: {
                        Text("Saved").font(.title3.bold()).foregroundStyle(Color.primary).textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .pulseBackground()
            .miniPlayerClearance()
            .navigationTitle("Library")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    SettingsButton()
                    Menu {
                        Button { importingAudio = true } label: { Label("Import local audio", systemImage: "folder.badge.plus") }
                        Button { picking = true } label: { Label("Import backup", systemImage: "square.and.arrow.down") }
                        Button { exportBackup() } label: { Label("Back up to a file", systemImage: "square.and.arrow.up") }
                        Button { showSpotify = true } label: { Label("Import from Spotify", systemImage: "music.note.list") }
                        Button { showList = true } label: { Label("Search a list", systemImage: "list.bullet.rectangle") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .fileImporter(isPresented: $importingAudio, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    Task {
                        let count = await LocalMusic.shared.importFiles(urls)
                        player.notify(count == 0 ? "No audio files were imported" : "Imported \(count) audio file\(count == 1 ? "" : "s")")
                    }
                case .failure(let e):
                    player.notify("Couldn't import audio: " + e.localizedDescription)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let r = try player.lib.importWebBackup(try Data(contentsOf: url))
                        player.notify("Imported \(r.likes) likes, \(r.playlists) playlists, \(r.history) history, \(r.plays) plays")
                    } catch { player.notify("Import failed: " + error.localizedDescription) }
                case .failure(let e):
                    player.notify("Couldn't open the file: " + e.localizedDescription)
                }
            }
            .navigationDestination(for: LibSource.self) { TrackListScreen(source: $0) }
            .sheet(isPresented: $showSettings) { SettingsView().environment(player).environment(engine) }
            .sheet(isPresented: $showList) { SearchListView().environment(engine).environment(player) }
            .sheet(isPresented: $showSpotify) { SpotifyImportView().environment(player).environment(engine) }
            .navigationDestination(for: Coll.self) { CollectionScreen(coll: $0) }
        }
    }

    /// A backup file in the web app's format (the web app can restore it too), handed to the share sheet.
    private func exportBackup() {
        let day = ISO8601DateFormatter().string(from: Date()).prefix(10)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Pulse-backup-\(day).json")
        do {
            try player.lib.exportWebBackup().write(to: file, options: .atomic)
            player.shareItem = ShareItem(url: file)
        } catch { player.notify("Couldn't make the backup: " + error.localizedDescription) }
    }

    private func playlistEntry(_ p: Playlist) -> some View {
        HStack(spacing: 14) {
            PlaylistArt(tracks: p.tracks)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(.ar(p.name, .body, .semibold)).lineLimit(1)
                Text(songsLabel(p.tracks.count)).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
    }

    private func entry(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.2), lineWidth: 0.6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ar(title, .body, .semibold)).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 4)
    }
}

/// One list of songs: liked, history, or a playlist. It reads from the library each time, so it stays current.
struct TrackListScreen: View {
    @Environment(PlayerModel.self) private var player
    let source: LibSource

    private var title: String {
        switch source {
        case .likes: return "Liked songs"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .localFiles: return "Local files"
        case .playlist(let id): return player.lib.playlist(id)?.name ?? "Playlist"
        }
    }
    private var tracks: [Track] {
        switch source {
        case .likes: return player.lib.likes
        case .history: return player.lib.history
        case .downloads: return player.downloads.tracks
        case .localFiles: return LocalMusic.shared.tracks
        case .playlist(let id): return player.lib.playlist(id)?.tracks ?? []
        }
    }

    var body: some View {
        let list = tracks
        List {
            if list.isEmpty {
                Text(source == .likes ? "Swipe a song right to like it." : source == .history ? "Songs you play show up here." : source == .downloads ? "Long-press a song and choose Download." : source == .localFiles ? "Import audio from the Library menu to play files stored on this iPhone." : "Long-press a song and choose Add to playlist.")
                    .foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
            } else {
                if case .playlist = source {
                    VStack(spacing: 12) {
                        PlaylistArt(tracks: list, px: 300)
                            .frame(width: 230, height: 230)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                        Text(title).font(.ar(title, .title2, .bold)).multilineTextAlignment(.center).lineLimit(2)
                        Text("\(list.count) song\(list.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(Theme.muted)
                        PlayShuffleBar(play: { player.play(list[0], in: list) },
                                       shuffle: {
                                           if !player.shuffle { player.toggleShuffle() }
                                           if let r = list.randomElement() { player.play(r, in: list) }
                                       })
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .homeRow(top: 8, bottom: 14)
                }
                if source == .downloads {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Image(systemName: "internaldrive.fill").font(.title3).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Storage used").font(.body.weight(.semibold))
                                Text("\(list.count) downloaded song\(list.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(bytes(player.downloads.totalBytes)).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(14)
                    .frostedCard(radius: 18)
                    .padding(.horizontal, 16)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                SongList(tracks: list, onRemove: removeAction)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .pulseBackground()
        .miniPlayerClearance()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !list.isEmpty {
                    Button { tap(); player.play(list[0], in: list) } label: { Label("Play all", systemImage: "play.fill") }
                    Menu {
                        Button { player.addToQueue(list) } label: { Label("Add all to queue", systemImage: "text.append") }
                        Button { player.saveOffline(list) } label: { Label("Download all", systemImage: "arrow.down.circle") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            if case .playlist(let pid) = source {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { player.renaming = pid } label: { Image(systemName: "pencil") }
                        .accessibilityLabel("Rename playlist")
                }
            }
            if source == .history && !list.isEmpty {
                ToolbarItem(placement: .navigationBarLeading) { Button("Clear") { player.lib.clearHistory() } }
            }
        }
        .onAppear {
            if case .playlist(let id) = source { player.lib.markPlaylistUsed(id) }
        }
    }

    private func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    private var removeAction: ((Track) -> Void)? {
        switch source {
        case .playlist(let id): return { t in player.lib.remove(t, from: id) }
        case .likes: return { t in player.lib.toggleLike(t) }
        case .downloads: return { t in player.removeDownload(t) }
        case .localFiles: return { t in LocalMusic.shared.remove(t) }
        case .history: return nil
        }
    }
}

/// A playlist cover made from its songs' artwork: one cover, or four in a grid when the songs have different covers.
struct PlaylistArt: View {
    let tracks: [Track]
    var px: Int = 200
    var body: some View {
        let covers = Self.picks(tracks)
        Group {
            if covers.count >= 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { cell(covers[0]); cell(covers[1]) }
                    GridRow { cell(covers[2]); cell(covers[3]) }
                }
            } else if let first = covers.first {
                Cover(track: first, radius: 0, px: px * 2)
            } else {
                ZStack {
                    Theme.placeholder
                    Image(systemName: "music.note.list").font(.title2).foregroundStyle(Theme.accent)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func cell(_ t: Track) -> some View { Cover(track: t, radius: 0, px: px).aspectRatio(1, contentMode: .fit) }

    static func picks(_ tracks: [Track]) -> [Track] {
        var seen = Set<String>()
        var out: [Track] = []
        for t in tracks {
            guard let u = t.thumbnail else { continue }
            if seen.insert(t.album ?? u.absoluteString).inserted { out.append(t) }
            if out.count == 4 { break }
        }
        return out
    }
}
