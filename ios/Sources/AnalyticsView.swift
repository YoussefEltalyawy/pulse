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

/// The pages behind the two cards on top of the stats.
private enum StatsPage: Hashable { case artists, songs }

struct AnalyticsView: View {
    @Environment(PlayerModel.self) private var player
    @State private var path = NavigationPath()

    var body: some View {
        let plays = player.lib.plays
        let lookup = trackLookup()
        NavigationStack(path: $path) {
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
            .navigationTitle("Stats")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { SettingsButton() } }
            .navigationDestination(for: StatsPage.self) { page in
                let b = board(plays)
                switch page {
                case .artists: TopArtistsDetailView(artists: b.artists, songs: b.songs, allPlays: plays, weekLabel: b.label, lookup: lookup)
                case .songs: TopSongsDetailView(songs: b.songs, allPlays: plays, weekLabel: b.label, lookup: lookup)
                }
            }
            .navigationDestination(for: Coll.self) { CollectionScreen(coll: $0) }
        }
        .environment(\.navPath, $path)
        .opensPages(on: 4, path: $path)
    }

    /// This week's songs and artists; everything so far while the week is still empty.
    private func board(_ plays: [PlayEvent]) -> (songs: [SongStat], artists: [ArtistStat], label: String) {
        let start = weekStart(for: Date()), week = songStats(inWeek(plays, start: start))
        let songs = week.isEmpty ? songStats(plays) : week
        return (songs, artistStats(songs), week.isEmpty ? "All time" : weekLabel(start))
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
                artists: weekArtists.isEmpty ? allArtists : weekArtists,
                allPlays: plays,
                weekLabel: weekSongs.isEmpty ? "All time" : weekLabel(currentStart),
                lookup: lookup
            )

            let weeks = pastWeeks(plays, currentStart: currentStart)
            if !weeks.isEmpty { pastWeeksCard(weeks, lookup: lookup) }

            insightsCard(plays)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weeklyHero(minutes: Int, plays: Int, streak: Int, artist: ArtistStat?, song: SongStat?, songs: [SongStat], artists: [ArtistStat], allPlays: [PlayEvent], weekLabel: String, lookup: [String: Track]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 12) {
                minutesCard(minutes: minutes, plays: plays, streak: streak)
                if let artist {
                    NavigationLink(value: StatsPage.artists) {
                        artistCard(artist, songs: songs, lookup: lookup, artSize: 124)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 12) {
                if let song {
                    NavigationLink(value: StatsPage.songs) {
                        songCard(song, lookup: lookup, artSize: 128)
                    }
                    .buttonStyle(.plain)
                }
                smallStatCard(title: "Day streak", value: "\(streak)", note: "Keep it going")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func cardHeader(_ title: String, navigable: Bool = false) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Look.talyo ? Theme.muted : Color.white.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            if navigable { Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(Look.talyo ? Theme.muted : Color.white.opacity(0.72)) }
        }
    }

    private func minutesCard(minutes: Int, plays: Int, streak: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader("Minutes listened")
            Text("\(minutes)").font(.system(size: 54, weight: Look.talyo ? .semibold : .heavy, design: Look.talyo ? .serif : .default)).foregroundStyle(Theme.text).minimumScaleFactor(0.55).lineLimit(1)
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
            Text(value).font(.system(size: 40, weight: Look.talyo ? .semibold : .heavy, design: Look.talyo ? .serif : .default)).foregroundStyle(Theme.text).minimumScaleFactor(0.6).lineLimit(1)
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
            cardHeader("Top artist", navigable: true)
            Text(artist.name).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
            HStack {
                Spacer()
                ArtistStatImage(artist: artist.name, fallback: rep)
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
            cardHeader("Top song", navigable: true)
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
                .background(Look.talyo ? Theme.surface : Color(hex: "#242424"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .litEdge(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func insightsCard(_ plays: [PlayEvent]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("More insights").font(.title3.bold())
            weekChart(plays)
            Rectangle().fill(Look.talyo ? Theme.text.opacity(0.09) : Color.white.opacity(0.08)).frame(height: 1)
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


private func statsPrimaryArtist(_ artist: String) -> String {
    artist.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? artist
}

private func statsTrack(_ song: SongStat, lookup: [String: Track]) -> Track {
    lookup[song.id] ?? Track(id: song.id, title: song.title, artist: song.artist, seconds: 0)
}

private func statsWeekStart(for date: Date) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 1
    let parts = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
    return cal.date(from: parts) ?? cal.startOfDay(for: date)
}

/// In how many weeks each song (or artist) was among the ten most played. Counted in one pass over the plays.
private func weeksInTop10(_ plays: [PlayEvent], by key: (PlayEvent) -> String) -> [String: Int] {
    var week = Date.distantPast, next = Date.distantPast           // plays come in order, so the week rarely has to be worked out
    var counts: [Date: [String: Int]] = [:]
    for p in plays {
        if p.at < week || p.at >= next {
            week = statsWeekStart(for: p.at)
            next = Calendar.current.date(byAdding: .day, value: 7, to: week) ?? week
        }
        counts[week, default: [:]][key(p), default: 0] += 1
    }
    var out: [String: Int] = [:]
    for (_, c) in counts { for (k, _) in c.sorted(by: { $0.value > $1.value }).prefix(10) { out[k, default: 0] += 1 } }
    return out
}

private struct ArtistStatImage: View {
    @Environment(EngineHost.self) private var engine
    let artist: String
    let fallback: Track?
    var px: Int = ArtistImages.px
    @State private var found: (artist: String, url: URL?)?

    var body: some View {
        // a photo known from before shows at once. While a new artist is looked up the spot stays neutral: the song's
        // cover only stands in when there is no photo, so the picture never changes in front of you.
        let url = ArtistImages.shared.known(name: artist) ?? (found?.artist == artist ? found?.url : nil)
        ZStack {
            if let url {
                RemoteSquare(url: url, px: px)
            } else if found?.artist == artist || ArtistImages.shared.hasNone(name: artist), let fallback {
                Cover(track: fallback, radius: 0, px: px)
            } else {
                ZStack { Theme.placeholder; Image(systemName: "person.fill").foregroundStyle(Theme.accent) }
            }
        }
        .task(id: artist) {
            guard ArtistImages.shared.known(name: artist) == nil else { return }
            let name = artist, eng = engine
            let u = await ArtistImages.shared.find(name: name) { await eng.artists($0) }
            if !Task.isCancelled { found = (name, u) }
        }
    }
}

private func statsShareButton(_ text: String) -> some View {
    ShareLink(item: text) {
        Image(systemName: "square.and.arrow.up")
            .font(.headline.weight(.semibold))
            .frame(width: 38, height: 38)
            .surface(in: Circle())
    }
    .buttonStyle(.plain)
}

private struct TopSongsDetailView: View {
    let songs: [SongStat]
    let allPlays: [PlayEvent]
    let weekLabel: String
    let lookup: [String: Track]

    var body: some View {
        let topWeeks = weeksInTop10(allPlays) { $0.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(weekLabel).font(.title3).foregroundStyle(Theme.muted)
                    (Text("You listened to ") + Text("\(songs.count) songs").foregroundStyle(Theme.accent) + Text(weekLabel == "All time" ? "" : " this week"))
                        .font(.system(size: 34, weight: .heavy))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Rectangle().fill(Look.talyo ? Theme.text.opacity(0.09) : Color.white.opacity(0.12)).frame(height: 1)
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(Array(songs.prefix(20).enumerated()), id: \.element.id) { i, song in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(i + 1)").font(.title3).foregroundStyle(Theme.muted).frame(width: 24)
                                Cover(track: statsTrack(song, lookup: lookup), radius: 6, px: 220)
                                    .frame(width: 72, height: 72)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(song.title).font(.title3.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                    Text(song.artist).font(.body).foregroundStyle(Theme.muted).lineLimit(1)
                                    Text("\(song.count) play\(song.count == 1 ? "" : "s")").font(.body).foregroundStyle(Theme.muted)
                                }
                                Spacer(minLength: 0)
                            }
                            let weeks = topWeeks[song.id] ?? 0
                            if weeks > 0 {
                                Text("\(weeks) week\(weeks == 1 ? "" : "s") in top 10")
                                    .font(.body).foregroundStyle(Theme.muted)
                                    .padding(.leading, 36)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .miniPlayerClearance()
        .pulseBackground()
        .navigationTitle("Top songs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                statsShareButton("My top songs on Pulse: " + songs.prefix(3).map { "\($0.title) by \($0.artist)" }.joined(separator: ", "))
            }
        }
    }
}

private struct TopArtistsDetailView: View {
    let artists: [ArtistStat]
    let songs: [SongStat]
    let allPlays: [PlayEvent]
    let weekLabel: String
    let lookup: [String: Track]

    private func representative(_ artist: ArtistStat) -> Track? {
        songs.first { statsPrimaryArtist($0.artist) == artist.name }.map { statsTrack($0, lookup: lookup) }
    }

    /// The artist's page: with its id when a song of theirs brought it along.
    private func page(_ artist: ArtistStat) -> Coll {
        // "Tyler, The Creator" is listed here under the first part of the name
        representative(artist)?.artistPages.first { !$0.needsLookup && ($0.title == artist.name || $0.title.hasPrefix(artist.name + ", ")) } ?? .artist(named: artist.name)
    }

    var body: some View {
        let weeks = weeksInTop10(allPlays) { statsPrimaryArtist($0.artist) }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(weekLabel).font(.title3).foregroundStyle(Theme.muted)
                    (Text("You listened to ") + Text("\(artists.count) artists").foregroundStyle(Theme.accent) + Text(weekLabel == "All time" ? "" : " this week"))
                        .font(.system(size: 34, weight: .heavy))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Rectangle().fill(Look.talyo ? Theme.text.opacity(0.09) : Color.white.opacity(0.12)).frame(height: 1)
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(artists.prefix(20).enumerated()), id: \.element.name) { i, artist in
                        PushLink(value: page(artist)) { HStack(spacing: 14) {
                            Text("\(i + 1)").font(.title3).foregroundStyle(Theme.muted).frame(width: 24)
                            ArtistStatImage(artist: artist.name, fallback: representative(artist))
                                .frame(width: 76, height: 76)
                            .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(artist.name).font(.title3.weight(.semibold)).lineLimit(1)
                                let weeks = weeks[artist.name] ?? 0
                                Text(weeks > 0 ? "\(weeks) week\(weeks == 1 ? "" : "s") in top 10" : "\(artist.count) plays")
                                    .font(.body).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        }.contentShape(Rectangle()) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .miniPlayerClearance()
        .pulseBackground()
        .navigationTitle("Top artists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                statsShareButton("My top artists on Pulse: " + artists.prefix(3).map { $0.name }.joined(separator: ", "))
            }
        }
    }
}

private struct SpotifyCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Look.talyo ? Theme.surface : Color(hex: "#242424")).shadow(color: Theme.lift, radius: 5, y: 2)
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(Look.talyo ? 0 : 0.035), lineWidth: 0.7))
            .litEdge(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private extension View {
    func spotifyCard() -> some View { modifier(SpotifyCard()) }
}
