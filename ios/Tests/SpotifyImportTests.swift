import Testing
@testable import Pulse

@Suite("Spotify playlist import")
struct SpotifyImportTests {
    @Test func playlistLinksAndURIsAreRead() {
        #expect(SpotifyImporter.playlistID("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc") == "37i9dQZF1DXcBWIGoYBM5M")
        #expect(SpotifyImporter.playlistID("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M") == "37i9dQZF1DXcBWIGoYBM5M")
        #expect(SpotifyImporter.playlistID("not a playlist") == nil)
    }

    @Test func embeddedPlaylistJsonBecomesSearchLines() throws {
        let json = #"{"props":{"pageProps":{"state":{"data":{"entity":{"type":"playlist","title":"Night Drive","trackList":[{"title":"Midnight Drive","subtitle":"Neon Harbor","isExplicit":true},{"title":"Slow Burn","subtitle":"The Quiet Hours"}]}}}}}}"#
        let html = #"<html><script id="__NEXT_DATA__" type="application/json">"# + json + #"</script></html>"#
        let playlist = try SpotifyImporter.parse(html, fallbackID: "abc")
        #expect(playlist.name == "Night Drive")
        #expect(playlist.trackCount == 2)
        #expect(playlist.lines == ["Midnight Drive - Neon Harbor", "Slow Burn - The Quiet Hours"])
        #expect(playlist.tracks.first?.explicit == true)
        #expect(playlist.tracks.last?.explicit == nil)
    }
    @Test func embedParsingKeepsMoreThanSixtySongs() throws {
        let rows = (1...65).map { #"{"uri":"spotify:track:abcdefghij\#($0)","title":"Song \#($0)","subtitle":"Artist","duration":180000}"# }.joined(separator: ",")
        let json = #"{"props":{"pageProps":{"state":{"data":{"entity":{"type":"playlist","title":"Large","trackList":[\#(rows)]}}}}}}"#
        let html = #"<html><script id="__NEXT_DATA__" type="application/json">"# + json + #"</script></html>"#
        let playlist = try SpotifyImporter.parse(html, fallbackID: "abc")
        #expect(playlist.trackCount == 65)
        #expect(playlist.lines.count == 65)
        #expect(playlist.lines.last == "Song 65 - Artist")
    }

}
