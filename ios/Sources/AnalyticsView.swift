import SwiftUI

private struct SongStat {
    let id: String
    let title: String
    let artist: String
    let secs: Double
    let count: Int
}

private struct ArtistStat {
    let name: String
    let secs: Double
    let count: Int
}

private struct WeekSummary: Identifiable {
    let start: Date
    let plays: [PlayEvent]
    let topSong: SongStat?
    let playCount: Int
    var id: TimeInterval { start.timeIntervalSince1970 }
}

struct AnalyticsView: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        let plays = player.lib.plays
        let lookup = trackLookup()
        NavigationStack {
            ScrollView {
                if plays.isEmpty {
                    emptyState
                } else {
                    content(plays, lookup: lookup)
                }
            }
            .scrollIndicators(.hidden)
            .miniPlayerClearance()
            .pulseBackground()
            .navigationTitle("Listening stats")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { SettingsButton() } }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.fill").font(.system(size: 40)).foregroundStyle(Theme.accent)
            Text("Nothing to show yet").font(.title3.bold())
            Text("Play some songs. Your listening time, top artists and streak are worked out here, on your phone.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 36)
        .padding(.top, 80)
    }

    private func duration(_ secs: Double) -> String {
        if secs < 60 { return "\(Int(secs)) sec" }
        let m = Int(secs / 60)
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }

    private func primaryArtist(_ artist: String) -> String {
        artist.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? artist
    }

    private func songStats(_ plays: [PlayEvent]) -> [SongStat] {
        struct Acc { var title = ""; var artist = ""; var secs = 0.0; var count = 0 }
        var grouped: [String: Acc] = [:]
        for p in plays {
            let key = p.id.isEmpty ? "\(p.title)|\(p.artist)" : p.id
            var a = grouped[key] ?? Acc()
            a.title = a.title.isEmpty ? p.title : a.title
            a.artist = a.artist.isEmpty ? p.artist : a.artist
            a.secs += p.secs
            a.count += 1
            grouped[key] = a
        }
        return grouped.map { key, a in SongStat(id: key, title: a.title, artist: a.artist, secs: a.secs, count: a.count) }
            .sorted { $0.secs == $1.secs ? $0.count > $1.count : $0.secs > $1.secs }
    }

    private func artistStats(_ songs: [SongStat]) -> [ArtistStat] {
        var grouped: [String: (secs: Double, count: Int)] = [:]
        for s in songs {
            let artist = primaryArtist(s.artist)
            guard !artist.isEmpty else { continue }
            grouped[artist, default: (0, 0)].secs += s.secs
            grouped[artist, default: (0, 0)].count += s.count
        }
        return grouped.map { ArtistStat(name: $0.key, secs: $0.value.secs, count: $0.value.count) }
            .sorted { $0.secs > $1.secs }
    }

    private func streak(_ plays: [PlayEvent]) -> Int {
        let cal = Calendar.current
        let days = Set(plays.map { cal.startOfDay(for: $0.at) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day) ?? day }
        var n = 0
        while days.contains(day) {
            n += 1
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day.addingTimeInterval(-86400)
        }
        return n
    }

    private func weekStart(for date: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 1                                   // Spotify-style Sunday-Saturday weeks
        let parts = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: parts) ?? cal.startOfDay(for: date)
    }

    private func weekLabel(_ start: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
        return "\(f.string(from: start)) – \(f.string(from: end))"
    }

    private func inWeek(_ plays: [PlayEvent], start: Date) -> [PlayEvent] {
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: start) else { return [] }
        return plays.filter { $0.at >= start && $0.at < end }
    }

    private func pastWeeks(_ plays: [PlayEvent], currentStart: Date) -> [WeekSummary] {
        var starts = Set<Date>()
        for p in plays {
            let start = weekStart(for: p.at)
            if start != currentStart { starts.insert(start) }
        }
        return starts.sorted(by: >).prefix(8).map { start in
            let weekPlays = inWeek(plays, start: start)
            return WeekSummary(start: start, plays: weekPlays, topSong: songStats(weekPlays).first, playCount: weekPlays.count)
        }
    }

    private func trackLookup() -> [String: Track] {
        var out: [String: Track] = [:]
        for t in player.lib.history + player.lib.likes + player.downloads.tracks + player.lib.playlists.flatMap(\.tracks) {
            if out[t.id] == nil { out[t.id] = t }
        }
        return out
    }

    private func displayTrack(_ song: SongStat, lookup: [String: Track]) -> Track {
        lookup[song.id] ?? Track(id: song.id, title: song.title, artist: song.artist, seconds: 0)
    }

    @ViewBuilder
    private func content(_ plays: [PlayEvent], lookup: [String: Track]) -> some View {
        let currentStart = weekStart(for: Date())
        let currentPlays = inWeek(plays, start: currentStart)
        let weekSongs = songStats(currentPlays)
        let weekArtists = artistStats(weekSongs)
        let allSongs = songStats(plays)
        let allArtists = artistStats(allSongs)
        let weekTotal = currentPlays.reduce(0) { $0 + $1.secs }

        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("This week").font(.title.bold())
                Text(weekLabel(currentStart)).font(.title3).foregroundStyle(Theme.muted)
            }

            weeklyHero(
                minutes: Int(weekTotal / 60), plays: currentPlays.count, streak: streak(plays),
                artist: weekArtists.first ?? allArtists.first,
                song: weekSongs.first ?? allSongs.first,
                songs: weekSongs.isEmpty ? allSongs : weekSongs,
                lookup: lookup
            )

            topSongsCard(weekSongs.isEmpty ? allSongs : weekSongs, lookup: lookup, weekIsEmpty: weekSongs.isEmpty)

            let weeks = pastWeeks(plays, currentStart: currentStart)
            if !weeks.isEmpty { pastWeeksCard(weeks, lookup: lookup) }

            insightsCard(plays)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weeklyHero(minutes: Int, plays: Int, streak: Int, artist: ArtistStat?, song: SongStat?, songs: [SongStat], lookup: [String: Track]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 12) {
                minutesCard(minutes: minutes, plays: plays, streak: streak)
                if let artist {
                    artistCard(artist, songs: songs, lookup: lookup, artSize: 124)
                }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 12) {
                if let song {
                    songCard(song, lookup: lookup, artSize: 128)
                }
                smallStatCard(title: "Day streak", value: "\(streak)", note: "Keep it going")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func cardHeader(_ title: String) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.white.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(Color.white.opacity(0.72))
        }
    }

    private func minutesCard(minutes: Int, plays: Int, streak: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader("Minutes listened")
            Text("\(minutes)").font(.system(size: 54, weight: .heavy, design: .default)).minimumScaleFactor(0.55).lineLimit(1)
                .padding(.top, 16)
            Text("\(plays) plays").font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.top, 16)
        }
        .padding(14)
        .spotifyCard()
    }

    private func smallStatCard(title: String, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader(title)
            Text(value).font(.system(size: 40, weight: .heavy, design: .default)).minimumScaleFactor(0.6).lineLimit(1)
                .padding(.top, 12)
            Text(note).font(.subheadline).foregroundStyle(Theme.muted)
                .padding(.top, 8)
        }
        .padding(14)
        .spotifyCard()
    }

    private func artistCard(_ artist: ArtistStat, songs: [SongStat], lookup: [String: Track], artSize: CGFloat) -> some View {
        let rep = songs.first { primaryArtist($0.artist) == artist.name }.map { displayTrack($0, lookup: lookup) }
        return VStack(alignment: .leading, spacing: 5) {
            cardHeader("Top artist")
            Text(artist.name).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
            HStack {
                Spacer()
                Group {
                    if let rep {
                        Cover(track: rep, radius: artSize / 2, px: 400)
                    } else {
                        ZStack { Theme.placeholder; Image(systemName: "person.fill").font(.title).foregroundStyle(Theme.accent) }
                    }
                }
                .frame(width: artSize, height: artSize)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                Spacer()
            }
            .padding(.top, 5)
            Text("\(artist.count) plays").padding(.top, 8).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .spotifyCard()
    }

    private func songCard(_ song: SongStat, lookup: [String: Track], artSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            cardHeader("Top song")
            Text(song.title).font(.title3.bold()).lineLimit(3).minimumScaleFactor(0.78).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Cover(track: displayTrack(song, lookup: lookup), radius: 5, px: 500)
                    .frame(width: artSize, height: artSize)
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                Spacer()
            }
            .padding(.top, 5)
            Text("\(song.count) plays").padding(.top, 8).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .spotifyCard()
    }

    private func topSongsCard(_ songs: [SongStat], lookup: [String: Track], weekIsEmpty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            (Text("You listened to ") + Text("\(songs.count) songs").foregroundStyle(Theme.accent) + Text(weekIsEmpty ? " overall" : " this week"))
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(songs.prefix(5).enumerated()), id: \.element.id) { i, song in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.subheadline.bold()).foregroundStyle(Theme.accent).frame(width: 20, alignment: .leading)
                    Cover(track: displayTrack(song, lookup: lookup), radius: 8, px: 150)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.body.weight(.semibold)).lineLimit(1)
                        Text(song.artist).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        Text("\(song.count) play\(song.count == 1 ? "" : "s")").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
            }
        }
        .padding(16)
        .spotifyCard()
    }

    private func pastWeeksCard(_ weeks: [WeekSummary], lookup: [String: Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Past weeks").font(.title3.bold())
            ForEach(weeks) { week in
                HStack(spacing: 12) {
                    if let song = week.topSong {
                        Cover(track: displayTrack(song, lookup: lookup), radius: 7, px: 120)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(weekLabel(week.start)).font(.headline)
                            Text(song.title).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            Text("\(song.count) plays").font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color(hex: "#242424"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func insightsCard(_ plays: [PlayEvent]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("More insights").font(.title3.bold())
            weekChart(plays)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            hourCard(plays)
        }
        .padding(16)
        .spotifyCard()
    }

    private func lastSevenDays(_ plays: [PlayEvent]) -> [(label: String, mins: Double)] {
        let cal = Calendar.current
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return (0..<7).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: Date())) ?? Date()
            let secs = plays.filter { cal.isDate($0.at, inSameDayAs: day) }.reduce(0) { $0 + $1.secs }
            return (f.string(from: day), secs / 60)
        }
    }

    private func weekChart(_ plays: [PlayEvent]) -> some View {
        let days = lastSevenDays(plays)
        let peak = max(5, days.map { $0.mins }.max() ?? 5)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Last 7 days").font(.headline)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    VStack(spacing: 6) {
                        Text(d.mins >= 1 ? "\(Int(d.mins))" : "").font(.caption2).foregroundStyle(Theme.muted)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                            .frame(height: max(3, 110 * d.mins / peak))
                        Text(d.label).font(.caption2).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 112, alignment: .bottom)
        }
    }

    private func byHour(_ plays: [PlayEvent]) -> [Double] {
        var mins = [Double](repeating: 0, count: 24)
        let cal = Calendar.current
        for p in plays { mins[cal.component(.hour, from: p.at)] += p.secs / 60 }
        return mins
    }

    private func hourName(_ h: Int) -> String {
        let n = h % 12 == 0 ? 12 : h % 12
        return "\(n) \(h < 12 ? "AM" : "PM")"
    }

    private func hourCard(_ plays: [PlayEvent]) -> some View {
        let hours = byHour(plays)
        let peak = max(5, hours.max() ?? 5)
        let best = hours.firstIndex(of: hours.max() ?? 0) ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            Text("By hour of the day").font(.headline)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { h in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(h == best ? Theme.accent : Theme.accent.opacity(0.45))
                        .frame(height: max(3, 80 * hours[h] / peak))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 80, alignment: .bottom)
            HStack {
                ForEach(["12 AM", "6 AM", "12 PM", "6 PM"], id: \.self) { l in
                    Text(l).font(.caption2).foregroundStyle(Theme.muted)
                    if l != "6 PM" { Spacer() }
                }
            }
            if (hours.max() ?? 0) > 0 {
                Text("You listen most around \(hourName(best)).").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
}

private struct SpotifyCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(hex: "#242424"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.035), lineWidth: 0.7))
    }
}

private extension View {
    func spotifyCard() -> some View { modifier(SpotifyCard()) }
}
