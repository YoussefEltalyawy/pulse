import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

struct NowPlayingView: View {
    @Environment(PlayerModel.self) private var player
    @AppStorage("accent") private var accentHex = "#00c7d9"
    @Environment(TabRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0                       // 0 cover, 1 lyrics, 2 queue

    private var accent: Color {
        accentHex == "art" ? (player.artAccent ?? Theme.pulse) : Color(hex: accentHex)
    }

    var body: some View {
        let t = player.current
        ZStack {
            NowPlayingBackdrop(track: t)

            VStack(spacing: 0) {
                Capsule().fill(Color.white.opacity(0.4)).frame(width: 38, height: 5).padding(.top, 10).padding(.bottom, 14)

                if page == 0 {
                    Cover(track: t, radius: 14, px: 1200)
                        .aspectRatio(1, contentMode: .fit)
                        .shadow(color: Color.black.opacity(0.45), radius: 28, y: 16)
                        .scaleEffect(player.isPlaying ? 1 : 0.84)
                        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: player.isPlaying)
                        .padding(.horizontal, 26)
                        .frame(maxHeight: .infinity)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    titleRow(t).padding(.horizontal, 26)
                } else {
                    HStack(spacing: 12) {
                        Cover(track: t, radius: 8, px: 200).frame(width: 60, height: 60)
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                        titleText(t, compact: true)
                        Spacer(minLength: 6)
                        likeButton(t)
                        moreMenu(t)
                    }
                    .padding(.horizontal, 22)
                    Group {
                        if page == 1 { LyricsView() } else { QueueView() }
                    }
                    .frame(maxHeight: .infinity)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                                 .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                }

                ScrubberView().padding(.horizontal, 26).padding(.top, 18)
                transport.padding(.top, 6)
                VolumeRow().padding(.horizontal, 26).padding(.top, 10)
                bottomBar.padding(.top, 14).padding(.bottom, 10)
            }
        }
        .foregroundStyle(Color.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: page)
    }

    private func titleText(_ t: Track, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t.title).font(compact ? .ar(t.title, .headline, .semibold) : .ar(t.title, .title3, .bold)).lineLimit(1)
            artistLink(t, font: .ar(t.artist, compact ? .subheadline : .title3))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The artist's name opens their page; with several artists a menu asks which one.
    @ViewBuilder private func artistLink(_ t: Track, font: Font) -> some View {
        let pages = t.isLocalFile || !player.hasTrack ? [] : t.artistPages
        let name = Text(t.artist).font(font).foregroundStyle(Color.white.opacity(0.65)).lineLimit(1)
        if pages.isEmpty {
            name
        } else if pages.count == 1 {
            Button { open(pages[0]) } label: { name.padding(.vertical, 4).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityHint("Opens the artist").accessibilityIdentifier("now-artist")
        } else {
            Menu {
                ForEach(pages, id: \.id) { p in Button { open(p) } label: { Label(p.title, systemImage: "person.fill") } }
            } label: { name.padding(.vertical, 4).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityHint("Opens an artist").accessibilityIdentifier("now-artist")
        }
    }
    private func open(_ artist: Coll) {
        tap()
        router.opening = artist
        dismiss()
    }

    private func titleRow(_ t: Track) -> some View {
        HStack(spacing: 10) {
            titleText(t)
            likeButton(t)
            moreMenu(t)
        }
        .padding(.top, 8)
    }

    private func likeButton(_ t: Track) -> some View {
        let on = player.liked.contains(t.id)
        return GlassIconButton(symbol: on ? "heart.fill" : "heart", size: 36, color: on ? accent : Color.white,
                               label: on ? "Remove from liked" : "Like") { player.toggleLike(t) }
            .symbolEffect(.bounce, value: on)
    }

    private func moreMenu(_ t: Track) -> some View {
        Menu {
            TrackMenuItems(track: t)
            Button { tap(.medium); player.dislike(t) } label: {
                Label(player.lib.isDisliked(t) ? "Undo not interested" : "Not interested", systemImage: "hand.thumbsdown")
            }
            Divider()
            Menu {
                ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { s in
                    Button { player.setSpeed(s) } label: {
                        if player.speed == s { Label(String(format: "%g×", s), systemImage: "checkmark") } else { Text(String(format: "%g×", s)) }
                    }
                }
            } label: { Label("Speed (\(String(format: "%g×", player.speed)))", systemImage: "gauge.with.dots.needle.67percent") }
            Menu {
                Button("Off") { player.setSleep(minutes: nil) }
                Button("15 minutes") { player.setSleep(minutes: 15) }
                Button("30 minutes") { player.setSleep(minutes: 30) }
                Button("60 minutes") { player.setSleep(minutes: 60) }
                Button("End of this song") { player.setSleep(minutes: 0) }
            } label: { Label(player.sleepLabel.map { "Sleep timer: \($0)" } ?? "Sleep timer", systemImage: "moon.zzz") }
            if !player.status.isEmpty { Section(player.status) {} }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                .frame(width: 36, height: 36).contentShape(Circle())
        }
        .glassCircle()
        .accessibilityLabel("More")
    }

    private var transport: some View {
        HStack {
            Button { tap(); player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.shuffle ? accent : Color.white.opacity(0.6)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Shuffle")
            Spacer()
            Button { tap(); player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 60, height: 60)
            }
            .accessibilityLabel("Previous")
            Spacer()
            Button { tap(.medium); player.toggle() } label: {
                ZStack {
                    if player.showsLoading {
                        ProgressView().controlSize(.large).tint(Color.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 46, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .foregroundStyle(Color.white)
                .frame(width: 76, height: 76)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Spacer()
            Button { tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 60, height: 60)
            }
            .accessibilityLabel("Next")
            Spacer()
            Button { tap(); player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == 2 ? "repeat.1" : "repeat").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == 0 ? Color.white.opacity(0.6) : accent).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Repeat")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    private var bottomBar: some View {
        HStack {
            pageButton(1, "quote.bubble", "Lyrics")
            Spacer()
            AirPlayButton(accent: UIColor(accent)).frame(width: 44, height: 44)
            Spacer()
            pageButton(2, "list.bullet", "Queue")
        }
        .padding(.horizontal, 48)
    }

    private func pageButton(_ p: Int, _ symbol: String, _ label: String) -> some View {
        Button { tap(); page = page == p ? 0 : p } label: {
            Image(systemName: page == p && symbol != "list.bullet" ? symbol + ".fill" : symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(page == p ? Color.black : Color.white.opacity(0.8))
                .frame(width: 44, height: 44)
                .background { if page == p { Circle().fill(Color.white.opacity(0.9)) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The blurred, saturated cover filling the Now Playing screen, as in Apple Music.
struct NowPlayingBackdrop: View {
    let track: Track
    var body: some View {
        ZStack {
            Color.black
            Color(white: 0.08)
            Cover(track: track, radius: 0, px: 300)
                .scaleEffect(1.8)
                .blur(radius: 60)
                .saturation(1.5)
                .opacity(0.9)
            LinearGradient(colors: [Color.black.opacity(0.15), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: track.id)
    }
}

/// The system volume, as a slim bar between two speaker icons.
struct VolumeRow: View {
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 18, height: 18)
            SystemVolumeSlider()
                .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 18)
        }
        .frame(height: 24)
        .foregroundStyle(Color.white.opacity(0.6))
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> VolumeControlView { VolumeControlView() }
    func updateUIView(_ uiView: VolumeControlView, context: Context) {}
}

/// A slim volume bar drawn by Pulse, with the system volume control kept off-screen so the bar still
/// appears in Simulator builds where MPVolumeView hides itself. Dragging it drives the real system volume.
final class VolumeControlView: UIView {
    private let slider = UISlider()
    private let volumeView = MPVolumeView(frame: .zero)
    private var systemSlider: UISlider?
    private var volumeObservation: NSKeyValueObservation?

    override init(frame: CGRect) {
        super.init(frame: frame)

        volumeView.alpha = 0.01
        volumeView.isUserInteractionEnabled = false
        volumeView.frame = CGRect(x: -1000, y: -1000, width: 1, height: 1)
        addSubview(volumeView)

        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = AVAudioSession.sharedInstance().outputVolume
        slider.setThumbImage(UIImage(), for: .normal)
        slider.setMinimumTrackImage(Self.trackImage(color: .white), for: .normal)
        slider.setMaximumTrackImage(Self.trackImage(color: UIColor.white.withAlphaComponent(0.25)), for: .normal)
        slider.addTarget(self, action: #selector(volumeChanged(_:)), for: .valueChanged)
        addSubview(slider)

        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            DispatchQueue.main.async { self?.syncVolume(session.outputVolume) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 24) }

    override func layoutSubviews() {
        super.layoutSubviews()
        slider.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, systemSlider == nil else { return }
        volumeView.layoutIfNeeded()
        systemSlider = volumeSlider(in: volumeView)
    }

    private func syncVolume(_ value: Float) {
        if abs(slider.value - value) > 0.01 { slider.setValue(value, animated: true) }
    }

    @objc private func volumeChanged(_ sender: UISlider) {
        if systemSlider == nil { systemSlider = volumeSlider(in: volumeView) }
        guard let systemSlider else { return }
        systemSlider.value = sender.value
        systemSlider.sendActions(for: .valueChanged)
    }

    private func volumeSlider(in view: UIView) -> UISlider? {
        for subview in view.subviews {
            if let slider = subview as? UISlider { return slider }
            if let slider = volumeSlider(in: subview) { return slider }
        }
        return nil
    }

    private static func trackImage(color: UIColor) -> UIImage {
        let size = CGSize(width: 12, height: 4)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            color.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
        }
        return image.resizableImage(withCapInsets: UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2), resizingMode: .stretch)
    }
}

struct LyricsView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackClock.self) private var time

    var body: some View {
        Group {
            switch player.lyricsState {
            case .idle, .loading:
                VStack { Spacer(); ProgressView(); Text("Looking for lyrics…").font(.footnote).foregroundStyle(Theme.muted).padding(.top, 6); Spacer() }
                    .frame(maxWidth: .infinity)
            case .none:
                VStack(spacing: 6) {
                    Spacer()
                    Text("No lyrics for this song").font(.headline)
                    Text("Lyrics show here and follow the song line by line when they are available.").font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(.horizontal, 36)
            case .ready(let l):
                if let lines = l.lines, !lines.isEmpty, l.hasTimestamps == true { synced(lines, source: l.source) }
                else { plain(l) }
            }
        }
        .task(id: player.current.id) { await player.loadLyrics() }
    }

    private func activeIndex(_ lines: [LyricLine]) -> Int {
        var idx = 0
        for (i, l) in lines.enumerated() { if let s = l.start, s <= time.elapsed + 0.15 { idx = i } }
        return idx
    }

    private func synced(_ lines: [LyricLine], source: String?) -> some View {
        let active = activeIndex(lines)
        let rtl = lines.contains { $0.text.isArabic }
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: rtl ? .trailing : .leading, spacing: 16) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.ar(line.text, .title2, .bold))
                            .multilineTextAlignment(rtl ? .trailing : .leading)
                            .foregroundStyle(i == active ? Color.primary : Color.primary.opacity(0.32))
                            .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { if let s = line.start { tap(); player.seekTo(seconds: s) } }
                            .id(i)
                    }
                    if let s = source { Text(s).font(.caption).foregroundStyle(Theme.muted).padding(.top, 12) }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 40)
            }
            .onChange(of: active) { _, i in withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(i, anchor: .center) } }
        }
    }

    private func plain(_ l: Lyrics) -> some View {
        let text = l.lyrics ?? ""
        let rtl = text.isArabic
        return ScrollView(showsIndicators: false) {
            VStack(alignment: rtl ? .trailing : .leading, spacing: 10) {
                Text(text).font(.ar(text, .title3, .semibold)).multilineTextAlignment(rtl ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                if let s = l.source { Text(s).font(.caption).foregroundStyle(Theme.muted) }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
    }
}

struct QueueView: View {
    @Environment(PlayerModel.self) private var player

    private func row(_ i: Int) -> some View {
        TrackRow(track: player.queue[i], playing: i == player.index)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .onTapGesture { tap(); player.jump(to: i) }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if i != player.index {
                    Button(role: .destructive) { tap(.medium); player.removeFromQueue(at: i) } label: { Label("Remove", systemImage: "trash") }
                }
            }
            .contextMenu {
                if i > player.index + 1 { Button { player.moveQueueItem(from: i, to: i - 1) } label: { Label("Move up", systemImage: "arrow.up") } }
                if i < player.queue.count - 1 { Button { player.moveQueueItem(from: i, to: i + 1) } label: { Label("Move down", systemImage: "arrow.down") } }
                if i != player.index { Button { player.moveQueueItem(from: i, to: player.index + 1) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") } }
            }
    }

    var body: some View {
        let manual = player.manualCount
        let manualStart = player.index + 1
        let restStart = manualStart + manual
        let manualRows = manual > 0 ? Array(manualStart..<restStart) : []
        let restRows = restStart < player.queue.count ? Array(restStart..<player.queue.count) : []
        return List {
            if player.queue.indices.contains(player.index) {
                Section("Now playing") {
                    row(player.index)
                }
            }
            if !manualRows.isEmpty {
                Section("Next in queue") {
                    ForEach(manualRows, id: \.self) { row($0) }
                        .onMove { player.moveQueueSection(start: manualStart, count: manual, from: $0, to: $1) }
                }
            }
            if !restRows.isEmpty {
                Section("Next up") {
                    ForEach(restRows, id: \.self) { row($0) }
                        .onMove { player.moveQueueSection(start: restStart, count: restRows.count, from: $0, to: $1) }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

/// The seek bar and the two times: a slim line that grows while you drag it. Only this part redraws as the song plays.
struct ScrubberView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackClock.self) private var time
    @State private var scrubbing: Double?

    var body: some View {
        let total = max(1, time.duration)
        let fraction = scrubbing ?? min(1, time.elapsed / total)
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.22))
                    Capsule().fill(Color.primary.opacity(scrubbing == nil ? 0.8 : 1))
                        .frame(width: max(0, g.size.width * fraction))
                }
                .frame(height: scrubbing == nil ? 6 : 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in scrubbing = min(1, max(0, v.location.x / max(1, g.size.width))) }
                        .onEnded { _ in
                            if let s = scrubbing { player.seek(s); tap() }
                            scrubbing = nil
                        }
                )
            }
            .frame(height: 22)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: scrubbing == nil)
            HStack {
                Text(clock(fraction * total))
                Spacer()
                Text("-" + clock((1 - fraction) * total))
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(Color.primary.opacity(0.55))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(clock(fraction * total))
        .accessibilityAdjustableAction { dir in
            let step = 10 / total
            player.seek(min(1, max(0, fraction + (dir == .increment ? step : -step))))
        }
    }
}

/// The system AirPlay / output picker.
struct AirPlayButton: UIViewRepresentable {
    let accent: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.label.withAlphaComponent(0.8)
        v.activeTintColor = accent
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
