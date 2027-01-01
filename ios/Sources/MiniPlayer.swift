import SwiftUI

/// The floating mini player used before iOS 26: a glass bar above the tab bar.
struct MiniPlayer: View {
    @Environment(PlayerModel.self) private var player
    let open: () -> Void
    @State private var drag: CGFloat = 0

    var body: some View {
        let t = player.current
        HStack(spacing: 12) {
            Cover(track: t, radius: 8, px: 150).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.ar(t.title, .subheadline, .semibold)).lineLimit(1).accessibilityIdentifier("playing-title")
                Text(t.artist).font(.ar(t.artist, .caption)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            MiniControls()
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 7)
        .overlay(alignment: .bottom) { MiniProgress().padding(.horizontal, 18).padding(.bottom, 2) }
        .glassRounded(24, interactive: true)
        .offset(x: drag)
        .contentShape(Rectangle())
        .onTapGesture { tap(); open() }
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { v in drag = max(-90, min(90, v.translation.width * 0.6)) }
                .onEnded { v in
                    if v.translation.width < -72 { tap(.medium); player.next() }
                    else if v.translation.width > 72 { tap(.medium); player.previous() }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { drag = 0 }
                }
        )
    }
}

/// The mini player docked in the iOS 26 tab bar, like Apple Music's. Shows "Not Playing" until something plays.
struct AccessoryPlayer: View {
    @Environment(PlayerModel.self) private var player
    let open: () -> Void

    var body: some View {
        let t = player.current
        HStack(spacing: 10) {
            if player.hasTrack {
                Cover(track: t, radius: 6, px: 120).frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title).font(.ar(t.title, .subheadline, .semibold)).lineLimit(1).accessibilityIdentifier("playing-title")
                    Text(t.artist).font(.ar(t.artist, .caption)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface).frame(width: 32, height: 32)
                    .overlay { Image(systemName: "music.note").font(.caption).foregroundStyle(.secondary) }
                Text("Not Playing").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            MiniControls().disabled(!player.hasTrack)
        }
        .padding(.leading, 10).padding(.trailing, 4)
        .contentShape(Rectangle())
        .onTapGesture { if player.hasTrack { tap(); open() } }
        .gesture(
            DragGesture(minimumDistance: 20).onEnded { v in
                if v.translation.width < -60 { tap(.medium); player.next() }
                else if v.translation.width > 60 { tap(.medium); player.previous() }
                else if v.translation.height < -30, player.hasTrack { open() }
            }
        )
    }
}

/// Play / pause and next, shared by both mini players.
struct MiniControls: View {
    @Environment(PlayerModel.self) private var player
    var body: some View {
        HStack(spacing: 0) {
            Button { tap(); player.toggle() } label: {
                Group {
                    if player.showsLoading { ProgressView() }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).contentTransition(.symbolEffect(.replace)) }
                }
                .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.body).frame(width: 38, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("Next")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
    }
}

/// The thin progress line on the mini player. It is its own view so only it redraws as the song plays.
struct MiniProgress: View {
    @Environment(PlaybackClock.self) private var time
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Theme.accent)
                .frame(width: g.size.width * min(1, time.elapsed / max(1, time.duration)), height: 2)
        }
        .frame(height: 2)
    }
}

/// Leaves room at the bottom of a scrolling screen for the floating mini player (before iOS 26; the glass tab bar
/// makes room for its own docked player).
struct MiniPlayerClearance: ViewModifier {
    @Environment(PlayerModel.self) private var player
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: height) }
    }
    private var height: CGFloat {
        if #available(iOS 26.0, *) { return 0 }
        return player.hasTrack ? 76 : 0
    }
}
extension View {
    func miniPlayerClearance() -> some View { modifier(MiniPlayerClearance()) }
}
