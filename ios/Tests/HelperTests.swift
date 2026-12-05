import Testing
import Foundation
import UIKit
@testable import Pulse

@Suite("Small helpers")
struct HelperTests {
    @Test func coverAddressesAreResized() {
        let u = sizedURL("https://lh3.googleusercontent.com/abc=w60-h60-l90-rj", 400)
        #expect(u?.absoluteString == "https://lh3.googleusercontent.com/abc=w400-h400-l90-rj")
    }

    @Test func youtubeVideoCoversUseLargerFiles() {
        let u = sizedURL("https://i.ytimg.com/vi/abc123/hqdefault.jpg", 1000)
        #expect(u?.absoluteString == "https://i.ytimg.com/vi/abc123/maxresdefault.jpg")
    }

    @Test func smallCachedCoversDoNotSatisfyLargeRequests() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cover-test-\(UUID().uuidString).jpg")
        let img = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1200)).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
        }
        try img.jpegData(compressionQuality: 0.9)!.write(to: file)
        defer { try? FileManager.default.removeItem(at: file); ImageCache.shared.invalidate(file) }

        #expect(await ImageCache.shared.load(file, maxPixels: 150) != nil)
        #expect(ImageCache.shared.image(file, maxPixels: 1000) == nil)
        #expect(await ImageCache.shared.load(file, maxPixels: 1000) != nil)
        #expect(ImageCache.shared.image(file, maxPixels: 1000) != nil)
    }

    @Test func otherAddressesAreLeftAlone() {
        #expect(sizedURL("https://example.com/a.jpg")?.absoluteString == "https://example.com/a.jpg")
        #expect(sizedURL(nil) == nil)
    }

    @Test(arguments: [(0, "0 songs"), (1, "1 song"), (2, "2 songs"), (42, "42 songs")])
    func songCountsPluralize(count: Int, text: String) {
        #expect(songsLabel(count) == text)
    }

    @Test func clockFormatsMinutesAndSeconds() {
        #expect(clock(0) == "0:00")
        #expect(clock(9) == "0:09")
        #expect(clock(90) == "1:30")
        #expect(clock(3_725) == "62:05")
        #expect(clock(-5) == "0:00")
    }

    @Test func tasteRoundTrips() {
        let stored = Taste.store([(id: "UC1", name: "Neon Harbor"), (id: "UC2", name: "Lila Moreno")])
        let back = Taste.artists(stored)
        #expect(back.count == 2)
        #expect(back[0].id == "UC1" && back[0].name == "Neon Harbor")
        #expect(Taste.langs("Hindi,English") == ["Hindi", "English"])
        #expect(Taste.langs("").isEmpty)
    }
}

@Suite("Songs from the engine")
struct TrackTests {
    private func raw(_ json: String) throws -> RawTrack {
        try JSONDecoder().decode(RawTrack.self, from: Data(json.utf8))
    }

    @Test func aSongIsBuiltFromEngineJSON() throws {
        let r = try raw(#"{"videoId":"abcdefghijk","title":"Midnight Drive","artists":["Neon Harbor","Guest"],"duration":"3:45","thumbnail":"https://lh3.googleusercontent.com/x=w60-h60"}"#)
        let t = try #require(Track(r))
        #expect(t.id == "abcdefghijk")
        #expect(t.artist == "Neon Harbor, Guest")
        #expect(t.seconds == 225)
        #expect(t.thumbnail?.absoluteString.contains("w400-h400") == true)
    }

    @Test(arguments: [("0:59", 59), ("1:02:03", 3_723), ("12", 12)])
    func durationsAreParsed(text: String, seconds: Int) throws {
        let r = try raw(#"{"videoId":"abcdefghijk","title":"T","duration":"\#(text)"}"#)
        #expect(Track(r)?.seconds == seconds)
    }

    @Test func aMissingDurationGetsADefault() throws {
        let r = try raw(#"{"videoId":"abcdefghijk","title":"T"}"#)
        #expect(Track(r)?.seconds == 200)
    }

    @Test func aSongWithoutATitleIsDropped() throws {
        #expect(Track(try raw(#"{"videoId":"abcdefghijk"}"#)) == nil)
        #expect(Track(try raw(#"{"videoId":"abcdefghijk","title":""}"#)) == nil)
    }
}

@Suite("Imported song matching")
struct ImportMatchingTests {
    private func track(_ id: String, _ title: String, _ artist: String, seconds: Int = 200, video: Bool? = nil, explicit: Bool? = nil) -> Track {
        Track(id: id, title: title, artist: artist, seconds: seconds, video: video, explicit: explicit)
    }

    @Test func sameArtistWithTheWrongTitleIsNotConfident() {
        let wrong = track("wrongwrong1", "ليه بنخبي و مش بنقول", "TUL8TE")
        let result = ImportSongMatch.rank([wrong], title: "Ba2eena Ghorab", artist: "TUL8TE", seconds: 188)
        #expect(result.confident == false)
        #expect(result.tracks.count == 1)                       // still available as a manual alternative
    }

    @Test func confidentYouTubeVideoCanBeUsedWhenNoSongExists() {
        let wrongSong = track("wrongwrong2", "Another Song", "TUL8TE")
        let video = track("videoid1234", "Ba2eena Ghorab", "TUL8TE", seconds: 188, video: true)
        let result = ImportSongMatch.rank([wrongSong, video], title: "Ba2eena Ghorab", artist: "TUL8TE", seconds: 188)
        #expect(result.confident)
        #expect(result.tracks.first?.id == "videoid1234")
    }

    @Test func correctSongBeatsSameArtistFallback() {
        let wrong = track("wrongwrong3", "Another Song", "Neon Harbor")
        let right = track("rightright1", "Midnight Drive", "Neon Harbor")
        let result = ImportSongMatch.rank([wrong, right], title: "Midnight Drive", artist: "Neon Harbor", seconds: nil)
        #expect(result.confident)
        #expect(result.tracks.first?.id == "rightright1")
    }


    @Test func explicitSpotifyTracksPreferExplicitYouTubeMatches() {
        let unknown = track("unknown0001", "Midnight Drive", "Neon Harbor")
        let explicit = track("explicit001", "Midnight Drive", "Neon Harbor", explicit: true)
        let result = ImportSongMatch.rank([unknown, explicit], title: "Midnight Drive", artist: "Neon Harbor", seconds: nil, explicit: true)
        #expect(result.tracks.first?.id == "explicit001")
    }

    @Test func cleanSpotifyTracksDepreferExplicitYouTubeMatches() {
        let explicit = track("explicit002", "Midnight Drive", "Neon Harbor", explicit: true)
        let unknown = track("unknown0002", "Midnight Drive", "Neon Harbor")
        let result = ImportSongMatch.rank([explicit, unknown], title: "Midnight Drive", artist: "Neon Harbor", seconds: nil, explicit: false)
        #expect(result.tracks.first?.id == "unknown0002")
    }

    @Test func rawTracksDecodeYouTubeExplicitBadges() throws {
        let r = try JSONDecoder().decode(RawTrack.self, from: Data(#"{"videoId":"abcdefghijk","title":"T","explicit":true}"#.utf8))
        #expect(Track(r)?.explicit == true)
    }



    @Test func explicitVariantReplacesTheSameCleanVersion() {
        UserDefaults.standard.set(true, forKey: "preferExplicit")
        let clean = Track(id: "clean000001", title: "Midnight Drive", artist: "Neon Harbor", seconds: 200)
        let explicit = Track(id: "explicit001", title: "Midnight Drive", artist: "Neon Harbor", seconds: 200, explicit: true)
        let out = ExplicitPreference.dedupe([clean, explicit])
        #expect(out.map(\.id) == ["explicit001"])
    }

    @Test func explicitDeduplicationCanBeTurnedOff() {
        UserDefaults.standard.set(false, forKey: "preferExplicit")
        defer { UserDefaults.standard.set(true, forKey: "preferExplicit") }
        let clean = Track(id: "clean000002", title: "Midnight Drive", artist: "Neon Harbor", seconds: 200)
        let explicit = Track(id: "explicit002", title: "Midnight Drive", artist: "Neon Harbor", seconds: 200, explicit: true)
        #expect(ExplicitPreference.dedupe([clean, explicit]).count == 2)
    }

    @Test func alternateQueriesDropFeaturedVersionClutter() {
        let q = SongQuery(title: "B's On The Table (feat. 21 Savage)", artist: "Drake, 21 Savage")
        #expect(q.alternateText == "B's On The Table Drake, 21 Savage")
    }

    @Test func importedSpotifyQueriesAreNotLimitedToSixty() {
        let imported = (1...65).map { SongQuery(title: "Song \($0)", artist: "Artist") }
        #expect(SearchListView.queries(text: "", imported: imported).count == 65)
    }

    @Test func plainLinesKeepTitleAndArtistSeparate() {
        let q = ListParser.parseDetailed("Midnight Drive - Neon Harbor")
        #expect(q.first?.title == "Midnight Drive")
        #expect(q.first?.artist == "Neon Harbor")
        #expect(q.first?.text == "Midnight Drive Neon Harbor")
    }
}
