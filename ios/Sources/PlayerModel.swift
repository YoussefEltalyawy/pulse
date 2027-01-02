import SwiftUI
import Combine
import AVFoundation
import MediaPlayer
import Network

private let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

/// iOS asks for the lock-screen cover from a background thread. The closure is built here, outside any actor,
/// so Swift does not mark it "main thread only" (which would crash the app the moment iOS calls it).
func makeNowPlayingArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}

/// The playback position. It changes four times a second, so it lives apart from PlayerModel:
/// only the views that show the time (scrubber, progress bar, lyrics) redraw on every tick, not every list and menu.
@MainActor
@Observable
final class PlaybackClock {
    var elapsed: Double = 0
    var duration: Double = 0
}

enum LyricsState {
    case idle
    case loading
    case none
    case ready(Lyrics)
}

/// Plays real songs: the engine finds a stream address, AVPlayer streams it, and if YouTube refuses the stream
/// the song is downloaded first (over the app's IPv4 client) and played from a file.
@MainActor
@Observable
final class PlayerModel {
    var queue: [Track] = []
    var hasTrack = false                    // false until a song has been played (or restored from last time)
    var index = 0
    var isPlaying = false
    var isLoading = false                   // a song was chosen and hasn't started yet
    var isBuffering = false
    var showsLoading: Bool { isLoading || isBuffering }
    var dlProgress: [String: Double] = [:]  // songs being saved: -1 waiting, otherwise 0...1
    private var streamCache: [String: (info: StreamInfo, at: Date)] = [:]
    let time = PlaybackClock()
    var elapsed: Double { get { time.elapsed } set { time.elapsed = newValue } }
    var duration: Double { get { time.duration } set { if abs(time.duration - newValue) > 0.01 { time.duration = newValue } } }
    var naming = false                      // the "New playlist" name prompt
    let lib = Library()
    let downloads = Downloads()
    private var pendingTrack: Track?
    var message: String?
    var status = "Nothing played yet"
    var lyricsState: LyricsState = .idle
    var autoplay = true
    var speed: Float = 1
    var shuffle = false
    var renaming: UUID?                       // the playlist whose name is being changed
    var repeatMode = 0                      // 0 off, 1 all, 2 one
    var artAccent: Color?                    // the accent when Settings → Appearance is set to "Artwork"
    var sleepLabel: String?                  // "15 min", "End of song", or nil when off
    var shareItem: ShareItem?                // a tagged .m4a ready for the share sheet

    private let engine = EngineHost.shared
    private let player = AVPlayer()
    private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var bag = Set<AnyCancellable>()
    private var lastInfoUpdate = 0.0
    private var nowArtwork: MPMediaItemArtwork?
    private var nowArtworkFor: String?
    private var playingTrack: Track?
    private var listened = 0.0
    private var lastSec = 0.0
    private var radioSeen = Set<String>()
    private var lyricsFor: String?
    private var sleepTask: Task<Void, Never>?
    private var expected = 0.0                           // how long YouTube says this song is (0 = unknown)
    private var endedHandled = false
    private var extending = false
    private var resumeAt = 0.0                          // where to carry on when the restored song is played
    private var lastSaveAt = Date.distantPast
    private var fallbackStreak = 0                      // songs in a row whose stream was refused (Auto then downloads first)
    private var songsSinceStreamTry = 0
    private var prefetch: (id: String, task: Task<(file: URL, info: StreamInfo)?, Never>)?
    private var streamingItem: AVPlayerItem?             // the current direct YouTube stream; nil for files
    private var streamStallSince: Date?
    private var lastStreamProgress: Double?
    private var recoveryAttempt = 0                      // refreshed stream tries for this song before downloading it
    private var manualIDs: [String] = []                // songs added with Play next/Add to queue, in the order they should play
    private var saveTasks: [String: Task<Void, Never>] = [:]
    private var cancelledDownloads = Set<String>()
    private var explicitUpgradeRunning = false
    private var explicitManual = false                   // the running check was asked for in Settings, so it does everything at once
    private let explicitIndex = ExplicitIndex()
    private var streamLoader: StreamLoader?              // feeds the current stream; AVFoundation only keeps a weak reference
    private var warmed: (url: String, loader: StreamLoader)?   // the next song's opening seconds, already here
    private var streamRefused = false                    // the last address failed outright, rather than just being slow
    private var preferDirect = false                     // AVPlayer's own connection worked last time and ours did not
    private let network = NWPathMonitor()
    private var networkName: String?
    /// The contiguous block of manually queued songs after the current song (Spotify's "Next in queue").
    var manualCount: Int {
        var count = 0, i = index + 1
        while i < queue.count, manualIDs.contains(queue[i].id) { count += 1; i += 1 }
        return count
    }
    /// Download-first: always, or in Auto after two refused streams in a row (streaming is tried again every 8th song).
    private var downloadMode: Bool { startMode == "download" || (startMode == "auto" && fallbackStreak >= 2) }
    private var orderBackup: [Track] = []              // the queue's order before shuffle was switched on
    private var recentSignals: [(artist: String, skipped: Bool)] = []
    private var dynamicQueue: Bool { UserDefaults.standard.object(forKey: "dynamic") == nil || UserDefaults.standard.bool(forKey: "dynamic") }
    private var quality: String { UserDefaults.standard.string(forKey: "quality") ?? "high" }
    private var downloadQuality: String { UserDefaults.standard.string(forKey: "dlQuality") ?? "high" }
    private var startMode: String { UserDefaults.standard.string(forKey: "playbackMode") ?? "auto" }
    private var autoDownload: Bool { UserDefaults.standard.bool(forKey: "autoDl") }

    /// Gets the next song ready while this one plays: its song version, its explicit version, its address and its first
    /// seconds, so skipping to it is immediate.
    private func warmNext() {
        guard queue.indices.contains(index + 1), !downloadMode else { return }
        let n = queue[index + 1]
        guard Self.streamable(n), !downloads.has(n.id) else { return }
        Task {
            var song = await songVersion(of: n)
            if ExplicitPreference.enabled, song.explicit != true, let e = try? await explicitCounterpart(for: song) { song = e }
            guard queue.indices.contains(index + 1), queue[index + 1].id == n.id else { return }      // the queue moved on
            if song.id != n.id {
                queue[index + 1] = song
                manualIDs = manualIDs.map { $0 == n.id ? song.id : $0 }
            }
            guard !downloads.has(song.id), let info = await lookUp(song.id) else { return }
            guard queue.indices.contains(index + 1), queue[index + 1].id == song.id, warmed?.url != info.url else { return }
            guard let loader = StreamLoader(info, userAgent: mobileUA) else { return }
            warmed?.loader.stop()
            warmed = (info.url, loader)
            loader.warmUp()
        }
    }

    /// Looks up addresses for songs that are likely to be tapped next (the best search results, the top of an album).
    func prepare(_ list: [Track]) {
        guard !downloadMode else { return }
        for t in list.prefix(2) where Self.streamable(t) && !downloads.has(t.id) {
            Task {
                let song = await songVersion(of: explicitStandIn(t) ?? t)
                if !downloads.has(song.id) { _ = await lookUp(song.id) }
            }
        }
    }

    private static func streamable(_ t: Track) -> Bool { !t.isLocalFile && t.id.count >= 11 }

    /// An address for a song, remembered for an hour.
    private func lookUp(_ id: String) async -> StreamInfo? {
        let key = id + quality
        if let c = streamCache[key], Date().timeIntervalSince(c.at) < 3600 { return c.info }
        guard let info = try? await engine.stream(id, quality: quality, quick: true) else { return nil }
        streamCache = streamCache.filter { Date().timeIntervalSince($0.value.at) < 3600 }
        streamCache[key] = (info, Date())
        return info
    }

    /// Addresses are tied to the network they were issued on, so a change of network starts over.
    private func watchNetwork() {
        network.pathUpdateHandler = { @Sendable [weak self] path in
            let name = path.status == .satisfied ? path.availableInterfaces.first?.name ?? "?" : "none"
            Task { @MainActor in self?.networkChanged(to: name) }
        }
        network.start(queue: DispatchQueue(label: "pulse.network"))
    }
    private func networkChanged(to name: String) {
        defer { networkName = name }
        guard let before = networkName, before != name else { return }
        streamCache = [:]
        warmed?.loader.stop()
        warmed = nil
        preferDirect = false
        Task {
            await engine.forgetStreams()
            if isPlaying, name != "none" { warmNext() }
        }
    }

    /// "Download songs I play": keeps a copy of the song that is playing. A file already fetched for playback is
    /// copied; a streamed song is downloaded quietly in the background.
    private func autoSave(_ t: Track, file: URL? = nil) {
        guard autoDownload, !t.isLocalFile, !downloads.has(t.id), t.id.count >= 11 else { return }
        if let f = file {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            if (try? FileManager.default.copyItem(at: f, to: copy)) != nil, (try? downloads.adopt(copy, track: t)) != nil { return }
        }
        saveOffline(t, quiet: true)
    }
    private var sleepAtEnd = false
    private var segments: [[Double]] = []               // SponsorBlock: parts to skip, [start, end]
    private var sponsorBlockOn: Bool { UserDefaults.standard.bool(forKey: "sponsorBlock") }

    private static let nothing = Track(id: "none", title: "Nothing playing", artist: "", seconds: 1)
    var current: Track { queue.indices.contains(index) ? queue[index] : Self.nothing }
    var liked: Set<String> { lib.likedIDs }

    /// The songs as they were tapped, by the id of the version that plays instead (the explicit one, or the song of a music video).
    private var tappedAs: [String: Set<String>] = [:]
    func plays(_ version: Track, insteadOf t: Track) {
        tappedAs[version.id, default: []].formUnion((tappedAs[t.id] ?? []).union([t.id]))
    }
    /// This row's song is the one being played, whichever version of it that is and whatever cover the row shows.
    func isCurrent(_ t: Track) -> Bool {
        guard hasTrack else { return false }
        let id = current.id
        return t.id == id || tappedAs[id]?.contains(t.id) == true || (ExplicitPreference.enabled && explicitIndex.version(of: t.id)?.id == id)
    }

    init() {
        // Never waited for: the audio system can take seconds to answer, and the app would stand still meanwhile.
        // It is switched on when a song starts, so opening Pulse doesn't stop what another app is playing.
        Self.audio(on: false)

        player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            let s = t.seconds
            MainActor.assumeIsolated { self?.tick(s) }          // delivered on the main queue, so no task is needed
        }
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in Task { @MainActor in self?.monitorStreamHealth() } }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor in self?.songEnded() } }
            .store(in: &bag)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in
                guard let self = self else { return }
                self.isPlaying = (s != .paused)
                self.isBuffering = s == .waitingToPlayAtSpecifiedRate
                if s == .playing { self.isLoading = false }
                self.updateNowPlaying(force: true)
                if s == .paused { self.saveState(force: true) }
            }
            .store(in: &bag)
        player.allowsExternalPlayback = false            // music goes to AirPlay as sound, which also works for streams fed by StreamLoader
        setupRemote()
        restore()
        watchNetwork()
        if hasTrack { prepare([current]) }               // pressing play after opening the app starts at once
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)     // well clear of the app's own start
            self?.upgradeExplicitVersions()
        }
    }

    nonisolated private static let audioQueue = DispatchQueue(label: "pulse.audio", qos: .userInitiated)
    nonisolated private static func audio(on: Bool) {
        audioQueue.async {
            let s = AVAudioSession.sharedInstance()
            if s.category != .playback { try? s.setCategory(.playback, mode: .default) }
            if on { try? s.setActive(true) }
        }
    }

    // MARK: choosing what plays

    func play(_ t: Track) {
        if let i = queue.firstIndex(of: t) { index = i } else { queue.insert(t, at: min(index + 1, queue.count)); index = min(index + 1, queue.count - 1) }
        start()
    }
    /// A list of songs (search results): the tapped one plays and the rest follow.
    func play(_ t: Track, in list: [Track]) {
        flushListen()                                   // count the old song before the queue changes
        manualIDs.removeAll()
        if shuffle && list.count > 1 {                  // the chosen song first, the rest shuffled
            orderBackup = list
            queue = [t] + list.filter { $0.id != t.id }.shuffled()
            index = 0
        } else {
            orderBackup = []
            queue = list
            index = list.firstIndex(of: t) ?? 0
        }
        start()
    }

    /// A station: the song plays and similar songs keep coming. If it is already playing, it carries on and only what follows changes.
    func startRadio(_ t: Track) {
        orderBackup = []
        if t.id == current.id, player.currentItem != nil {
            queue = [t]
            index = 0
        } else {
            flushListen()
            queue = [t]
            index = 0
            start()
        }
        flash(LastFM.active ? "Starting Last.fm radio" : "Starting radio")
        Task { await topUp(force: true, plain: true) }
    }

    func toggleShuffle() {
        guard hasTrack else { return }
        shuffle.toggle()
        let cur = current
        if shuffle {
            orderBackup = queue
            queue = [cur] + queue.enumerated().filter { $0.offset != index }.map { $0.element }.shuffled()
            index = 0
        } else if !orderBackup.isEmpty {
            let known = Set(orderBackup.map { $0.id })
            queue = orderBackup + queue.filter { !known.contains($0.id) }      // radio songs added meanwhile stay at the end
            index = queue.firstIndex(where: { $0.id == cur.id }) ?? 0
            orderBackup = []
        }
        flash(shuffle ? "Shuffle on" : "Shuffle off")
    }
    func cycleRepeat() {
        repeatMode = (repeatMode + 1) % 3
        flash(["Repeat off", "Repeat all", "Repeat one"][repeatMode])
    }

    /// "Not interested": the song goes, and it is never suggested again.
    func dislike(_ t: Track) {
        if lib.toggleDislike(t) {
            if lib.isLiked(t) { lib.toggleLike(t) }
            flash("Won't suggest this again")
            if t.id == current.id {
                next()
            } else {
                let cur = current
                queue.removeAll { $0.id == t.id }
                index = queue.firstIndex(where: { $0.id == cur.id }) ?? 0
            }
        } else {
            flash("Removed from not interested")
        }
    }
    func next() {
        if queue.isEmpty { return }
        if index + 1 < queue.count { index += 1; start(); return }
        if repeatMode == 1 { index = 0; start(); return }                      // repeat all: back to the first song
        guard autoplay else { player.pause(); flash("End of the queue"); return }
        Task {                                                                  // the end of the queue: fetch similar songs first
            await topUp(force: true)
            if index + 1 < queue.count { index += 1; start() } else { player.pause(); flash("End of the queue") }
        }
    }
    func previous() {
        guard hasTrack, !queue.isEmpty else { return }
        if elapsed > 3 { seek(0) } else { index = (index + queue.count - 1) % queue.count; start() }
    }
    func toggle() {
        guard hasTrack else { return }
        if player.currentItem == nil { start(resume: true); return }
        if player.timeControlStatus == .paused {
            Self.audio(on: true)
            if streamLoader != nil { Task { _ = await StreamServer.shared.port() } }      // iOS may have closed it during a long pause
            player.play()
        } else { player.pause() }
    }
    func seek(_ fraction: Double) {
        let d = duration > 0 ? duration : Double(current.seconds)
        let target = max(0, min(1, fraction)) * d
        seekExactly(target)
        elapsed = target
    }
    func toggleLike(_ t: Track) {
        let now = lib.toggleLike(t)
        flash(now ? "Added to liked" : "Removed from liked")
        if now && UserDefaults.standard.bool(forKey: "smartDl") { saveOffline(t, quiet: true) }      // Smart downloads
    }
    func playNext(_ t: Track) {
        if !hasTrack { play(t); return }
        guard t != current else { return }
        let cur = current
        queue.removeAll { $0 == t }
        manualIDs.removeAll { $0 == t.id }
        index = queue.firstIndex(of: cur) ?? 0
        queue.insert(t, at: min(index + 1, queue.count))
        manualIDs.insert(t.id, at: 0)
        flash("Playing next: \(t.title)")
    }
    // MARK: playlists
    /// Asks for a name; the song (if any) goes into the new playlist.
    func requestPlaylist(for t: Track?) { pendingTrack = t; naming = true }
    func createPlaylist(named name: String) {
        let p = lib.newPlaylist(name, with: pendingTrack)
        flash("Created \(p.name)")
        pendingTrack = nil
    }
    func cancelPlaylist() { pendingTrack = nil }
    func add(_ t: Track, to p: Playlist) {
        flash(lib.add(t, to: p.id) ? "Added to \(p.name)" : "Already in \(p.name)")
    }
    /// Puts a song in the listener-owned queue. If Pulse had only lined it up automatically,
    /// that automatic occurrence moves into the manual block instead of blocking the action.
    private func insertManual(_ t: Track) {
        if let existing = queue.indices.first(where: { $0 != index && queue[$0].id == t.id }) {
            queue.remove(at: existing)
            if existing < index { index -= 1 }
        }
        if hasTrack {
            queue.insert(t, at: min(index + 1 + manualCount, queue.count))
        } else {
            queue.append(t)
        }
        manualIDs.removeAll { $0 == t.id }
        manualIDs.append(t.id)
    }

    func addToQueue(_ t: Track) {
        guard !manualIDs.contains(t.id) else { flash("Already in your queue"); return }
        insertManual(t)
        flash("Added to queue")
    }

    func addToQueue(_ list: [Track]) {
        var added = 0
        for t in list where !manualIDs.contains(t.id) {
            insertManual(t)
            added += 1
        }
        flash(added == 0 ? "Already in your queue" : "Added \(added) song\(added == 1 ? "" : "s") to queue")
    }

    func notify(_ text: String) { flash(text) }

    /// Saves a song for offline listening.
    func saveOffline(_ t: Track, quiet: Bool = false) {
        if t.isLocalFile { if !quiet { flash("Local files are already on this device") }; return }
        if downloads.has(t.id) { if !quiet { flash("Already saved") }; return }
        if t.id.count < 11 { if !quiet { flash("This is a sample song") }; return }
        if dlProgress[t.id] != nil { if !quiet { flash("Already downloading") }; return }
        if !quiet { flash("Downloading \(t.title)…") }
        let id = t.id
        let task = Task {
            do {
                try await saveOfflineNow(t)
                if !quiet { flash("Saved for offline: \(t.title)") }
            } catch is CancellationError {
            } catch {
                if !quiet { flash("Download failed: " + String(error.localizedDescription.prefix(80))) }
            }
            saveTasks[id] = nil
        }
        saveTasks[id] = task
    }

    /// Stops an accidental or unwanted download. Waiting downloads are skipped; active ones stop at the next chunk.
    func cancelDownload(_ t: Track) {
        cancelledDownloads.insert(t.id)
        saveTasks[t.id]?.cancel()
        saveTasks[t.id] = nil
        dlProgress[t.id] = nil
        flash("Download stopped")
    }

    /// Saves a whole list sequentially, so playlists do not have to be downloaded song by song.
    func saveOffline(_ list: [Track]) {
        let missing = list.filter { !$0.isLocalFile && !downloads.has($0.id) && $0.id.count >= 11 && dlProgress[$0.id] == nil }
        guard !missing.isEmpty else { flash(list.isEmpty ? "Nothing to download" : "Already saved"); return }
        flash("Downloading \(missing.count) song\(missing.count == 1 ? "" : "s")…")
        Task {
            var saved = 0, failed = 0
            for t in missing { dlProgress[t.id] = -1 }
            for (i, t) in missing.enumerated() {
                if cancelledDownloads.contains(t.id) { cancelledDownloads.remove(t.id); dlProgress[t.id] = nil; continue }
                flash("Downloading \(i + 1) of \(missing.count): \(t.title)")
                do {
                    try await saveOfflineNow(t)
                    saved += 1
                } catch {
                    failed += 1
                }
            }
            flash(failed == 0 ? "Saved \(saved) songs for offline" : "Saved \(saved); \(failed) failed")
        }
    }

    private func saveOfflineNow(_ t: Track) async throws {
        if cancelledDownloads.contains(t.id) { cancelledDownloads.remove(t.id); throw CancellationError() }
        dlProgress[t.id] = 0
        defer { dlProgress[t.id] = nil; cancelledDownloads.remove(t.id) }
        let info = try await engine.stream(t.id, quality: downloadQuality)
        let tmp = try await download(info, t, quiet: true)
        let secs = info.approxMs.map { $0 / 1000 } ?? t.seconds        // the real length, so a saved copy plays right
        let saved = Track(id: t.id, title: t.title, artist: t.artist, seconds: secs, thumbnail: t.thumbnail, album: t.album, video: t.video, explicit: t.explicit)
        try downloads.adopt(tmp, track: saved)
    }
    /// Makes a tagged .m4a (title, artist, album, cover) and opens the share sheet, where "Save to Files" is one of the actions.
    func saveToFiles(_ t: Track) {
        if t.id.count < 11 { flash("This is a sample song"); return }
        flash("Preparing the file…")
        Task {
            do {
                let audio: Data
                if let local = downloads.url(for: t.id) {
                    audio = try Data(contentsOf: local)
                } else {
                    let info = try await engine.stream(t.id, quality: downloadQuality)
                    let tmp = try await download(info, t, quiet: true)
                    audio = try Data(contentsOf: tmp)
                    try? FileManager.default.removeItem(at: tmp)
                }
                var cover: Data?
                if let u = sizedURL(t.thumbnail?.absoluteString, 544), let (d, _) = try? await URLSession.shared.data(from: u) { cover = d }
                let tagged = M4ATagger.tag(audio, title: t.title, artist: t.artist, album: t.album, cover: cover)
                let safe = "\(t.artist.isEmpty ? "" : t.artist + " - ")\(t.title)".components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: " ")
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent(String(safe.prefix(100)) + ".m4a")
                try tagged.write(to: file, options: .atomic)
                shareItem = ShareItem(url: file)
            } catch {
                flash("Couldn't prepare the file: " + String(error.localizedDescription.prefix(80)))
            }
        }
    }

    func removeDownload(_ t: Track) { downloads.remove(t); flash("Removed download") }
    private func flash(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.message == text { self?.message = nil } }
    }

    // MARK: getting the audio

    private func start(resume: Bool = false) {
        Self.audio(on: true)
        loadTask?.cancel()
        if !resume { resumeAt = 0 }
        hasTrack = true
        flushListen()
        let t = current
        manualIDs = manualIDs.filter { id in queue.enumerated().contains { $0.offset > index && $0.element.id == id } }
        playingTrack = t
        listened = 0
        lastSec = 0
        Task { await updateArtAccent(t) }
        Task { await loadNowArtwork(t) }
        lib.addHistory(t)
        extendQueueIfNeeded(t)
        segments = []
        expected = 0
        endedHandled = false
        streamingItem = nil
        streamStallSince = nil
        lastStreamProgress = nil
        recoveryAttempt = 0
        if sponsorBlockOn { Task { await loadSegments(t) } }
        elapsed = 0
        duration = Double(t.seconds)
        status = "Finding the song…"
        isLoading = true
        player.pause()
        player.replaceCurrentItem(with: nil)
        streamLoader?.stop()
        streamLoader = nil
        updateNowPlaying(force: true)
        saveState(force: true)
        loadTask = Task { await load(t) }
    }

    /// The song version of a music video (clean audio, album art), like YouTube Music does; the video itself when it has none.
    private func songVersion(of t: Track) async -> Track {
        guard t.video == true, Self.streamable(t) else { return t }
        let path = "/api/counterpart/\(t.id)?title=\(EngineHost.encValue(t.title))&artist=\(EngineHost.encValue(t.artist))&dur=\(EngineHost.enc(clock(Double(t.seconds))))"
        guard let raw = try? await engine.get(path, as: RawTrack?.self), let song = Track(raw) else { return t }
        return song
    }

    /// The explicit copy already known to replace this song.
    private func explicitStandIn(_ t: Track) -> Track? {
        guard ExplicitPreference.enabled, t.explicit != true, !downloads.has(t.id) else { return nil }
        return explicitIndex.version(of: t.id)
    }

    /// What to actually play for the chosen song. A video's song version gets a moment to turn up; if it is slow, the video plays.
    private func resolveSong(_ t: Track) async -> Track {
        var song = explicitStandIn(t) ?? t
        if song.video == true, Self.streamable(song), !downloads.has(song.id) {
            let asked = song
            Task { _ = await lookUp(asked.id) }              // at the same time, so falling back to the video costs nothing
            song = await within(1.5) { await self.songVersion(of: asked) } ?? asked
            song = explicitStandIn(song) ?? song
        }
        guard song.id != t.id, !Task.isCancelled else { return t }
        plays(song, insteadOf: t)                        // first, so the tapped row stays marked
        if queue.indices.contains(index), queue[index].id == t.id { queue[index] = song }
        playingTrack = song
        duration = Double(song.seconds)
        let now = song
        Task { await updateArtAccent(now) }
        Task { await loadNowArtwork(now) }
        return song
    }

    /// Direct YouTube streams can die after the first bytes (network family changes, throttling or an address YouTube
    /// stops honouring). AVPlayer otherwise waits forever on the same item, which is why pause/unpause looked broken.
    /// Refresh a stalled stream once at the current position; if it stalls again, use the reliable download path.
    private func monitorStreamHealth() {
        guard let item = streamingItem else { streamStallSince = nil; return }
        guard item === player.currentItem else { streamingItem = nil; streamStallSince = nil; return }
        let failed = item.status == .failed
        var stalled = failed || player.timeControlStatus == .waitingToPlayAtSpecifiedRate

        // AVPlayer can keep saying "playing" while its clock is not moving (especially when googlevideo stops
        // answering mid-stream). Treat a motionless playback clock with an empty buffer as a stall too.
        if !stalled, player.timeControlStatus == .playing, item.isPlaybackBufferEmpty {
            if let before = lastStreamProgress, abs(elapsed - before) < 0.05 {
                stalled = true
            } else {
                streamStallSince = nil
            }
        } else if player.timeControlStatus == .playing, !item.isPlaybackBufferEmpty {
            streamStallSince = nil
        }
        lastStreamProgress = elapsed

        guard stalled else { streamStallSince = nil; return }
        if streamStallSince == nil { streamStallSince = Date() }
        let wait: TimeInterval = failed ? 0.5 : 8
        guard let since = streamStallSince, Date().timeIntervalSince(since) >= wait else { return }
        restartStream(at: elapsed)
    }

    private func restartStream(at position: Double) {
        guard let t = playingTrack else { return }
        streamingItem = nil
        streamStallSince = nil
        lastStreamProgress = nil
        recoveryAttempt += 1
        preferDirect.toggle()                            // the other way in may fare better
        if startMode == "auto" { fallbackStreak += 1 }
        resumeAt = max(0, position - 1)                  // a little context before the stall
        let downloadOnly = recoveryAttempt > 1 || startMode == "download"
        status = downloadOnly ? "Stream stalled. Downloading instead…" : "Stream stalled. Refreshing the address…"
        loadTask?.cancel()
        loadTask = Task { await load(t, freshStream: 2, forceDownload: downloadOnly) }
    }

    private func load(_ original: Track, freshStream: Int = 0, forceDownload: Bool = false) async {
        if original.isLocalFile {
            if let file = LocalMusic.shared.url(for: original.id) {
                player.replaceCurrentItem(with: AVPlayerItem(url: file))
                player.play()
                status = "Playing a local file"
            } else {
                status = "This local file is no longer available"
                isLoading = false
            }
            return
        }
        let t = await resolveSong(original)
        if Task.isCancelled { return }
        if let local = downloads.url(for: t.id) {                  // a saved copy plays with no network
            expected = Double(downloads.tracks.first(where: { $0.id == t.id })?.seconds ?? 0)
            player.replaceCurrentItem(with: AVPlayerItem(url: local))
            player.play()
            status = "Playing a saved copy"
            warmNext()
            return
        }
        // a copy fetched ahead of time while the previous song played (download-first only)
        if downloadMode, let p = prefetch, p.id == t.id, let got = await p.task.value {
            prefetch = nil
            expected = Double(got.info.approxMs ?? 0) / 1000
            player.replaceCurrentItem(with: AVPlayerItem(url: got.file))
            player.play()
            status = "Playing a copy fetched ahead of time"
            return
        }
        do {
            var info: StreamInfo
            let cached = streamCache.removeValue(forKey: t.id + quality)
            if freshStream == 0, let c = cached, Date().timeIntervalSince(c.at) < 3600 { info = c.info }   // looked up ahead of time
            else { info = try await engine.stream(t.id, fresh: freshStream, quality: quality, quick: freshStream == 0) }
            try Task.checkCancellation()
            expected = Double(info.approxMs ?? 0) / 1000
            status = "Got an address (\((info.bitrate ?? 0) / 1000) kbps). Trying to stream…"
            let mode = startMode                       // "auto", "stream" (never downloads) or "download" (waits for the whole song first)
            var tryStreaming = mode != "download" && !forceDownload
            if mode == "auto" && fallbackStreak >= 2 {  // streams keep being refused: download first, but look again every 8th song
                songsSinceStreamTry += 1
                tryStreaming = songsSinceStreamTry % 8 == 0
            }
            var item = tryStreaming ? await stream(info) : nil
            try Task.checkCancellation()
            if tryStreaming, item == nil, streamRefused, freshStream == 0 {
                status = "The address was refused. Getting a fresh one…"
                info = try await engine.stream(t.id, fresh: 1, quality: quality)
                try Task.checkCancellation()
                item = await stream(info)
                try Task.checkCancellation()
            }
            if let item {
                fallbackStreak = 0
                streamingItem = item
                status = "Streaming directly from YouTube"
                warmNext()
                autoSave(t)
                return                                    // the health monitor refreshes or downloads this stream if it later stalls
            } else {
                if mode == "auto" && tryStreaming { fallbackStreak += 1 }
                if mode == "stream" { throw NSError(domain: "play", code: 1, userInfo: [NSLocalizedDescriptionKey: "YouTube refused the stream, and the start mode is Stream (it never downloads). Change it in Settings."]) }
                status = forceDownload ? "Stream stalled. Downloading instead…" : mode == "download" ? "Downloading first…" : "Stream refused. Downloading first…"
            }
            try Task.checkCancellation()
            let file = try await download(info, t)
            try Task.checkCancellation()
            let local = AVPlayerItem(url: file)
            player.replaceCurrentItem(with: local)
            player.play()
            status = "Playing from a downloaded file"
            autoSave(t, file: file)
            warmNext()
        } catch is CancellationError {
        } catch {
            status = "Couldn't play: " + String(error.localizedDescription.prefix(180))
            isLoading = false
        }
    }

    /// Plays the address as it arrives, over the app's IPv4 connection or AVPlayer's own, whichever worked last first.
    /// Returns the item once it is ready to play; nil when both fail or take too long.
    private func stream(_ info: StreamInfo) async -> AVPlayerItem? {
        streamRefused = false
        for direct in preferDirect ? [true, false] : [false, true] {
            if Task.isCancelled { return nil }
            let item: AVPlayerItem
            streamLoader?.stop()
            streamLoader = nil
            if direct {
                guard let url = URL(string: info.url) else { continue }
                item = AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": mobileUA]]))
            } else {
                guard let loader = warmed?.url == info.url ? warmed?.loader : StreamLoader(info, userAgent: mobileUA) else { continue }
                if warmed?.url != info.url { warmed?.loader.stop() }
                warmed = nil
                streamLoader = loader
                let made = await within(6) { () -> AVPlayerItem? in
                    do { return try await loader.makeItem() } catch {
                        if self.streamLoader === loader { self.streamRefused = true }
                        return nil
                    }
                }
                if Task.isCancelled { return nil }
                guard let made else { continue }
                item = made
            }
            if await starts(item) { preferDirect = direct; return item }
            if Task.isCancelled { return nil }
            if item.status == .failed { streamRefused = true }
        }
        return nil
    }

    /// Hands the item to the player and waits until it can play.
    private func starts(_ item: AVPlayerItem) async -> Bool {
        player.replaceCurrentItem(with: item)
        player.play()
        for _ in 0..<120 {                                       // up to 6 seconds; a healthy address needs a fraction of one
            if Task.isCancelled { return false }
            switch item.status {
            case .readyToPlay:
                // start with what is there instead of waiting for a comfortable buffer (unless it was paused meanwhile)
                // (only at normal speed: at another one, AVPlayer can get stuck when told twice)
                if speed == 1, player.timeControlStatus == .waitingToPlayAtSpecifiedRate, !item.isPlaybackBufferEmpty { player.playImmediately(atRate: 1) }
                item.preferredForwardBufferDuration = 60         // it has started; from here on, stay well ahead
                return true
            case .failed: return false
            default: try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        return false
    }

    /// The whole song in a temporary file, fetched with ranged requests over IPv4.
    /// Known-size files download four ranges at a time: serial one-megabyte requests made fallback playback wait
    /// for several fresh TLS connections even on a fast network. If a ranged request fails, the serial path below
    /// still owns YouTube address renewal and remains the conservative fallback.
    private func download(_ info: StreamInfo, _ t: Track, quiet: Bool = false) async throws -> URL {
        if let total = info.size, total > 2 * 1_048_576 {
            do { return try await downloadParallel(info, t, total: total, quiet: quiet) }
            catch is CancellationError { throw CancellationError() }
            catch { if !quiet { status = "Fast download interrupted. Retrying carefully…" } }
        }
        return try await downloadSerial(info, t, quiet: quiet)
    }

    private func downloadParallel(_ info: StreamInfo, _ t: Track, total: Int, quiet: Bool) async throws -> URL {
        guard let url = URL(string: info.url) else { throw URLError(.badURL) }
        let chunk = 1_048_576
        let ranges: [(Int, Int)] = stride(from: 0, to: total, by: chunk).map { ($0, min($0 + chunk - 1, total - 1)) }
        var pieces = Array(repeating: Data(), count: ranges.count)
        var received = 0
        for batchStart in stride(from: 0, to: ranges.count, by: 4) {
            try Task.checkCancellation()
            if cancelledDownloads.contains(t.id) { throw CancellationError() }
            let batchEnd = min(batchStart + 4, ranges.count)
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                for i in batchStart..<batchEnd {
                    let range = ranges[i]
                    group.addTask {
                        try Task.checkCancellation()
                        let r = try await v4Request(url: url, headers: ["Range": "bytes=\(range.0)-\(range.1)", "User-Agent": mobileUA], timeout: 30)
                        guard r.status == 206 else { throw NSError(domain: "dl", code: r.status, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(r.status) for a ranged download"]) }
                        let expected = range.1 - range.0 + 1
                        guard r.body.count >= expected else { throw V4Error.truncated }
                        return (i, Data(r.body.prefix(expected)))
                    }
                }
                for try await (i, body) in group {
                    pieces[i] = body
                    received += body.count
                    if self.dlProgress[t.id] != nil { self.dlProgress[t.id] = min(1, Double(received) / Double(total)) }
                    if !quiet { self.status = "Downloading… \(min(100, received * 100 / total))%" }
                }
            }
        }
        guard received == total else { throw V4Error.truncated }
        var data = Data()
        data.reserveCapacity(total)
        for piece in pieces { data.append(piece) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(t.id).m4a")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Serial fallback with address renewal: one ranged request at a time over IPv4.
    private func downloadSerial(_ info: StreamInfo, _ t: Track, quiet: Bool = false) async throws -> URL {
        guard var url = URL(string: info.url) else { throw URLError(.badURL) }
        let chunk = 1_048_576
        var data = Data()
        var total = info.size ?? 0
        var start = 0
        var renewals = 0
        while total == 0 || start < total {
            try Task.checkCancellation()
            if cancelledDownloads.contains(t.id) { throw CancellationError() }
            let end = start + chunk - 1
            let r = try await v4Request(url: url, headers: ["Range": "bytes=\(start)-\(end)", "User-Agent": mobileUA], timeout: 40)
            if (r.status == 403 || r.status == 410) && renewals < 2 {
                // YouTube refused this address partway (or from the start): ask for a fresh one with a new session and
                // carry on from the same byte when it is the same file, or start over when it is a different one.
                renewals += 1
                if !quiet { status = "YouTube refused the address. Getting a fresh one…" }
                let again = try await engine.stream(t.id, fresh: 2, quality: quality)
                guard let u = URL(string: again.url) else { throw URLError(.badURL) }
                url = u
                if again.itag != info.itag || (again.size ?? 0) != total { data = Data(); start = 0; total = again.size ?? 0 }
                continue
            }
            guard r.status == 206 || r.status == 200 else { throw NSError(domain: "dl", code: r.status, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(r.status) for the audio"]) }
            if let cr = r.headers.first(where: { $0.key.lowercased() == "content-range" })?.value, let slash = cr.firstIndex(of: "/"), let n = Int(cr[cr.index(after: slash)...]) { total = n }
            data.append(r.body)
            if r.status == 200 { break }
            start += r.body.count
            if total > 0, dlProgress[t.id] != nil { dlProgress[t.id] = min(1, Double(start) / Double(total)) }
            if total == 0 && r.body.count < chunk { break }
            if r.body.isEmpty { break }
            if total > 0 && !quiet { status = "Downloading… \(min(100, data.count * 100 / total))%" }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(t.id).m4a")
        try data.write(to: file, options: .atomic)
        return file
    }

    private func tick(_ seconds: Double) {
        if seconds.isFinite, !(player.currentItem == nil) {
            if seconds > lastSec, seconds - lastSec < 2 { listened += seconds - lastSec }
            lastSec = seconds
            elapsed = seconds
            saveState()
            if resumeAt > 1, let item = player.currentItem, item.status == .readyToPlay {     // the restored song carries on where it was
                let r = resumeAt
                resumeAt = 0
                seekTo(seconds: r)
            }
            if !segments.isEmpty, let hit = segments.first(where: { seconds >= $0[0] && seconds < $0[1] - 0.6 }) { seekTo(seconds: hit[1]) }
        }
        // iOS sometimes reads these audio files as twice as long (and plays silence after the real end), so when the
        // player's length is far above what YouTube says, trust YouTube, and end the song at the real end.
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 {
            let doubled = expected > 0 && d > expected * 1.5
            duration = doubled ? expected : d
            if doubled && seconds >= expected - 0.3 { songEnded() }
        } else if expected > 0 {
            duration = expected
        }
        if downloadMode, duration > 0, elapsed / duration > 0.2 { prefetchNext() }
        updateNowPlaying(force: false)
    }

    /// Download-first only: fetch the next song while this one plays, so there is no wait between songs.
    private func prefetchNext() {
        guard queue.indices.contains(index + 1) else { return }
        let n = queue[index + 1]
        guard !n.isLocalFile, n.id.count >= 11, downloads.url(for: n.id) == nil, prefetch?.id != n.id else { return }
        let q = quality
        let eng = engine
        prefetch = (n.id, Task { [weak self] () -> (file: URL, info: StreamInfo)? in
            guard let self = self,
                  let info = try? await eng.stream(n.id, quality: q),
                  let file = try? await self.download(info, n, quiet: true) else { return nil }
            return (file, info)
        })
    }


    // MARK: explicit versions

    /// Finds an explicitly marked copy of the same recording, and remembers the answer (also when there is none).
    private func explicitCounterpart(for t: Track) async throws -> Track? {
        if t.explicit == true { return nil }
        if explicitIndex.checked(t.id) { return explicitIndex.version(of: t.id) }
        let q = SongQuery(title: t.title, artist: t.artist)
        var answered = false
        for query in q.alternateText == q.text ? [q.text] : [q.alternateText, q.text] {
            guard let hits = try? await engine.songs(query) else { continue }
            answered = true
            if let e = ExplicitPreference.explicitVersion(of: t, in: hits) { explicitIndex.set(t.id, e); return e }
        }
        guard answered else { throw URLError(.networkConnectionLost) }
        explicitIndex.set(t.id, nil)
        return nil
    }

    /// Upgrades library, queue and downloaded songs to explicit variants where YouTube exposes one. After a start it checks a
    /// few new songs, one at a time and never while a song is loading; switching the setting on checks everything now.
    func upgradeExplicitVersions(manual: Bool = false) {
        guard ExplicitPreference.enabled else { if manual { flash("Explicit versions are off") }; return }
        if manual { explicitManual = true }
        guard !explicitUpgradeRunning else { if manual { flash("Checking songs for explicit versions…") }; return }

        var candidates: [Track] = []
        var seen = Set<String>()
        for t in queue + lib.playlists.flatMap(\.tracks) + downloads.tracks + lib.likes + lib.history {
            guard t.explicit != true, Self.streamable(t), seen.insert(t.id).inserted else { continue }
            if explicitIndex.checked(t.id) && explicitIndex.version(of: t.id) == nil { continue }      // known to have none
            candidates.append(t)
        }
        guard !candidates.isEmpty else { explicitManual = false; if manual { flash("Everything already uses explicit versions") }; return }
        explicitUpgradeRunning = true
        if manual { flash("Checking songs for explicit versions…") }

        Task {
            var replacements: [String: (old: Track, new: Track)] = [:]
            var scanIndex = 0
            while scanIndex < candidates.count, explicitManual || scanIndex < 40 {
                while isLoading, !explicitManual { try? await Task.sleep(nanoseconds: 500_000_000) }
                let batch = Array(candidates[scanIndex..<min(scanIndex + (explicitManual ? 3 : 1), candidates.count)])
                await withTaskGroup(of: (Track, Track?).self) { group in
                    for old in batch { group.addTask { (old, try? await self.explicitCounterpart(for: old)) } }
                    for await (old, found) in group { if let found { replacements[old.id] = (old, found) } }
                }
                scanIndex += batch.count
                if !explicitManual { try? await Task.sleep(nanoseconds: 700_000_000) }
            }
            let manual = explicitManual
            explicitManual = false

            guard ExplicitPreference.enabled else { explicitUpgradeRunning = false; return }

            // Downloads must be replaced before their library references change; if a replacement download
            // fails, the old offline copy and its references stay untouched.
            var usable: [String: (old: Track, new: Track)] = [:]
            var downloadReplaced = Set<String>()
            for (oldID, pair) in replacements {
                guard downloads.has(oldID) else { usable[oldID] = pair; continue }
                guard dlProgress[oldID] == nil else { continue }
                do {
                    if !downloads.has(pair.new.id) { try await saveOfflineNow(pair.new) }
                    downloads.remove(pair.old)
                    downloadReplaced.insert(oldID)
                    usable[oldID] = pair
                } catch {
                    // Keep the playable non-explicit offline copy rather than leaving the song unavailable offline.
                }
            }

            var changed = 0
            for (oldID, pair) in usable {
                var touched = downloadReplaced.contains(oldID)
                touched = lib.replaceTrack(oldID, with: pair.new) || touched
                for i in queue.indices where i != index && queue[i].id == oldID {
                    queue[i] = pair.new
                    touched = true
                }
                for i in orderBackup.indices where orderBackup[i].id == oldID { orderBackup[i] = pair.new }
                manualIDs = manualIDs.map { $0 == oldID ? pair.new.id : $0 }
                if touched { changed += 1 }
            }
            if changed > 0 { saveState(force: true) }
            explicitUpgradeRunning = false
            if manual || changed > 0 {
                flash(changed == 0 ? "No explicit versions found" : "Updated \(changed) song\(changed == 1 ? "" : "s") to explicit versions")
            }
        }
    }

    // MARK: remembering what was playing

    private struct SavedPlayback: Codable {
        var queue: [Track]
        var index: Int
        var elapsed: Double
    }

    /// Keeps the queue and position, so the mini player is there next time the app opens.
    private func saveState(force: Bool = false) {
        guard hasTrack, !queue.isEmpty else { return }
        if !force && Date().timeIntervalSince(lastSaveAt) < 8 { return }
        lastSaveAt = Date()
        let lo = max(0, index - 5), hi = min(queue.count, index + 40)
        let saved = SavedPlayback(queue: Array(queue[lo..<hi]), index: index - lo, elapsed: elapsed)
        if let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: "lastPlayback") }
    }

    private func restore() {
        guard let d = UserDefaults.standard.data(forKey: "lastPlayback"),
              let s = try? JSONDecoder().decode(SavedPlayback.self, from: d), s.queue.indices.contains(s.index) else { return }
        queue = s.queue
        index = s.index
        hasTrack = true
        duration = Double(current.seconds)
        elapsed = s.elapsed
        resumeAt = s.elapsed
        status = "Ready"
    }

    // MARK: speed, sleep timer, SponsorBlock

    func setSpeed(_ s: Float) {
        speed = s
        player.defaultRate = s
        if player.timeControlStatus != .paused { player.rate = s }
    }

    /// minutes: nil turns it off, 0 means "at the end of this song".
    func setSleep(minutes: Int?) {
        sleepTask?.cancel()
        sleepAtEnd = false
        sleepLabel = nil
        guard let m = minutes else { return }
        if m == 0 { sleepAtEnd = true; sleepLabel = "End of song"; return }
        sleepLabel = "\(m) min"
        sleepTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(m) * 60_000_000_000)
            if Task.isCancelled { return }
            player.pause()
            sleepLabel = nil
            flash("Sleep timer: paused")
        }
    }

    private func songEnded() {
        if endedHandled { return }
        endedHandled = true
        if sleepAtEnd { sleepAtEnd = false; sleepLabel = nil; flash("Sleep timer: paused"); return }
        if repeatMode == 2 {                                                    // repeat one: the same song again
            endedHandled = false
            lastSec = 0
            seekTo(seconds: 0)
            player.play()
            return
        }
        next()
    }

    private struct SBItem: Decodable { let segment: [Double] }
    /// Non-music parts of a music video (intros, outros, talking), from SponsorBlock. Songs it has no data for play normally.
    private func loadSegments(_ t: Track) async {
        guard !t.isLocalFile, t.id.count >= 11 else { return }
        let cats = "%5B%22music_offtopic%22,%22intro%22,%22outro%22,%22selfpromo%22,%22sponsor%22,%22interaction%22%5D"
        guard let url = URL(string: "https://sponsor.ajay.app/api/skipSegments?videoID=\(t.id)&categories=\(cats)&actionTypes=%5B%22skip%22%5D"),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let items = try? JSONDecoder().decode([SBItem].self, from: data) else { return }
        if current.id == t.id { segments = items.map { $0.segment }.filter { $0.count == 2 } }
    }

    // MARK: queue, radio, lyrics, stats

    /// Counts a play for Analytics once a song has been left (finished, skipped, or replaced).
    private func flushListen() {
        if let t = playingTrack {
            if listened >= 5 { lib.recordPlay(t, seconds: listened) }
            if listened >= 2 {
                let skipped = listened / max(1, duration) < 0.3
                recentSignals.append((primaryArtist(t), skipped))
                if recentSignals.count > 20 { recentSignals.removeFirst(recentSignals.count - 20) }
                if skipped && dynamicQueue { pruneAfterSkip(t) }
            }
        }
        playingTrack = nil
        listened = 0
    }

    private func primaryArtist(_ t: Track) -> String { (t.artist.components(separatedBy: ", ").first ?? "").lowercased() }

    /// Skipped an artist twice recently? Stop lining up more of them in the next few slots.
    private func pruneAfterSkip(_ t: Track) {
        let a = primaryArtist(t)
        guard !a.isEmpty, recentSignals.filter({ $0.skipped && $0.artist == a }).count >= 2 else { return }
        var i = min(queue.count, index + 9) - 1
        while i > index {
            if queue.indices.contains(i), primaryArtist(queue[i]) == a { queue.remove(at: i) }
            i -= 1
        }
    }

    // MARK: lock screen artwork

    /// The cover for the lock screen and Control Center.
    private func loadNowArtwork(_ t: Track) async {
        guard let u = downloads.artURL(for: t.id) ?? sizedURL(t.thumbnail?.absoluteString, 544) ?? t.thumbnail else { return }
        guard let img = await ImageCache.shared.load(u) else { return }
        guard current.id == t.id else { return }
        nowArtwork = makeNowPlayingArtwork(img)
        nowArtworkFor = t.id
        updateNowPlaying(force: true)
    }

    // MARK: accent from the artwork

    func refreshArtAccent() { Task { await updateArtAccent(current) } }

    private func updateArtAccent(_ t: Track) async {
        guard UserDefaults.standard.string(forKey: "accent") == "art",
              let u = sizedURL(t.thumbnail?.absoluteString, 60),
              let (d, _) = try? await URLSession.shared.data(from: u),
              let cg = UIImage(data: d)?.cgImage,
              let c = Self.vivid(cg) else { return }
        artAccent = c
    }

    /// The most vivid colour in a picture.
    private static func vivid(_ cg: CGImage) -> Color? {
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var best = (score: -1.0, r: 0.0, g: 0.0, b: 0.0)
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            let score = (mx == 0 ? 0 : (mx - mn) / mx) * mx
            if mx > 0.35, score > best.score { best = (score, r, g, b) }
        }
        return best.score < 0.15 ? nil : Color(red: best.r, green: best.g, blue: best.b)
    }

    /// Near the end of the queue, ask the engine for songs like the current one and add them (once per song).
    /// It waits for the song itself to start first, so the lookups do not compete with it.
    private func extendQueueIfNeeded(_ t: Track) {
        Task {
            for _ in 0..<50 { if isLoading { try? await Task.sleep(nanoseconds: 100_000_000) } else { break } }
            if current.id == t.id || isLoading == false { await topUp() }
        }
    }

    /// Songs like this one: from Last.fm's similar tracks (matched on YouTube Music), falling back to YouTube Music's own radio.
    private static func songsLike(_ s: Track, lastFM: Bool, engine: EngineHost) async -> [Track] {
        if lastFM {
            let artist = s.artist.components(separatedBy: ", ").first ?? s.artist
            if let similar = try? await LastFM.similar(artist: artist, track: s.title), !similar.isEmpty {
                let matched = await SongMatcher.shared.resolveAll(similar, max: 16)
                if !matched.isEmpty { return matched }
            }
        }
        return (try? await engine.radio(s.id)) ?? []
    }

    /// Keeps the queue going: when three or fewer songs are left (or `force`), adds songs like the last one. Unless `plain`, a couple of
    /// songs you like are used as extra seeds too, so the mix drifts toward your taste. Songs marked "not interested" are left out.
    private func topUp(force: Bool = false, plain: Bool = false, lastFM: Bool? = nil) async {
        guard !extending, autoplay, let last = queue.last, !last.isLocalFile, last.id.count >= 11 else { return }
        if !force && queue.count - index > 3 { return }
        extending = true
        defer { extending = false }
        var seeds = [last]
        if dynamicQueue && !plain {
            let pool = (Array(lib.likes.prefix(30)) + Array(lib.history.prefix(10))).filter { $0.id.count >= 11 && $0.id != last.id }
            seeds += Array(pool.shuffled().prefix(2))
        }
        let eng = engine
        // with Last.fm chosen as the music source (Settings), radio uses Last.fm's similar songs
        let useLastFM = lastFM ?? LastFM.active
        let lists = await withTaskGroup(of: (Int, [Track]).self) { group -> [[Track]] in
            for (i, s) in seeds.enumerated() { group.addTask { (i, await PlayerModel.songsLike(s, lastFM: useLastFM, engine: eng)) } }
            var out = [[Track]](repeating: [], count: seeds.count)
            for await (i, l) in group { out[i] = l }
            return out
        }
        var cands: [(track: Track, score: Double)] = []
        for (li, l) in lists.enumerated() {
            for (i, t) in l.enumerated() { cands.append((t, 1 - Double(i) / Double(max(1, l.count)) + (li == 0 ? 0.15 : 0))) }
        }
        cands.sort { $0.score > $1.score }
        var seen = Set(queue.map { $0.id })
        var more: [Track] = []
        for c in cands where !seen.contains(c.track.id) && !lib.isDisliked(c.track) {
            seen.insert(c.track.id)
            more.append(c.track)
            if more.count >= 25 { break }
        }
        if !more.isEmpty { queue.append(contentsOf: more) }
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        start()
    }
    func removeFromQueue(at i: Int) {
        guard queue.indices.contains(i), i != index else { return }
        let removed = queue.remove(at: i)
        manualIDs.removeAll { $0 == removed.id }
        if i < index { index -= 1 }
    }
    func moveInQueue(from offsets: IndexSet, to destination: Int) {
        guard !queue.isEmpty else { return }
        let cur = current
        queue.move(fromOffsets: offsets, toOffset: destination)
        index = queue.firstIndex(of: cur) ?? min(index, max(0, queue.count - 1))
    }
    func moveQueueItem(from source: Int, to destination: Int) {
        guard queue.indices.contains(source), queue.indices.contains(destination), source != destination else { return }
        let cur = current
        let item = queue.remove(at: source)
        queue.insert(item, at: destination)
        index = queue.firstIndex(of: cur) ?? min(index, max(0, queue.count - 1))
    }

    /// Reorders one contiguous upcoming section (manual queue or automatic next-up) without disturbing the rest.
    func moveQueueSection(start: Int, count: Int, from offsets: IndexSet, to destination: Int) {
        guard start >= 0, count >= 0, queue.count >= start + count else { return }
        var section = Array(queue[start..<(start + count)])
        section.move(fromOffsets: offsets, toOffset: destination)
        queue.replaceSubrange(start..<(start + count), with: section)
    }
    /// Exactly there: left to itself, AVPlayer goes to the nearest fragment of a stream, up to ten seconds away.
    private func seekExactly(_ seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func seekTo(seconds: Double) {
        seekExactly(max(0, seconds))
        elapsed = seconds
    }

    func loadLyrics() async {
        let t = current
        if lyricsFor == t.id { return }
        lyricsFor = t.id
        lyricsState = .loading
        do {
            let l = try await engine.lyrics(for: t)
            if lyricsFor == t.id { lyricsState = (l.lines?.isEmpty == false || (l.lyrics ?? "").isEmpty == false) ? .ready(l) : .none }
        } catch {
            if lyricsFor == t.id { lyricsState = .none }
        }
    }

    // MARK: lock screen and headphones

    private func updateNowPlaying(force: Bool) {
        guard hasTrack else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        let now = Date().timeIntervalSince1970
        if !force && now - lastInfoUpdate < 1 { return }
        lastInfoUpdate = now
        let t = current
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : Double(t.seconds),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let a = nowArtwork, nowArtworkFor == t.id { info[MPMediaItemPropertyArtwork] = a }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        // These handlers are called by iOS, not always on the main thread: `@Sendable` keeps Swift from marking them "main thread only".
        c.playCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.toggleIfPaused(true) }; return .success }
        c.pauseCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.toggleIfPaused(false) }; return .success }
        c.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { @Sendable [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                let pos = e.positionTime
                Task { @MainActor in
                    guard let self = self else { return }
                    let d = self.duration > 0 ? self.duration : Double(self.current.seconds)
                    self.seek(pos / d)
                }
            }
            return .success
        }
    }
    private func toggleIfPaused(_ wantPlaying: Bool) {
        if wantPlaying && player.timeControlStatus == .paused { toggle() }
        if !wantPlaying && player.timeControlStatus != .paused { toggle() }
    }
}

func clock(_ s: Double) -> String {
    let n = max(0, Int(s))
    return String(format: "%d:%02d", n / 60, n % 60)
}
