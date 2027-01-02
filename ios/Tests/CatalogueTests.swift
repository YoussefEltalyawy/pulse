import Testing
import Foundation
@testable import Pulse

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func up() -> Int { lock.withLock { n += 1; return n } }
}

@Suite("Asking YouTube Music directly")
struct CatalogueTests {
    private static let hint = Data(#"{"contents":[{"searchSuggestionRenderer":{"suggestion":{"runs":[{"text":"halo"}]}}}]}"#.utf8)
    private func asking(_ f: @escaping Catalogue.Exchange) -> Catalogue { Catalogue(hedges: [0, 0.2, 0.4, 0.6, 0.8], exchange: f) }

    @Test func refusalsAreAnsweredByTheNextTry() async throws {
        let n = Counter()
        #expect(try await asking { _, _ in n.up() < 5 ? (Data(), 403) : (Self.hint, 200) }.suggest("h") == ["halo"])
    }
    @Test func aDeadConnectionDoesNotHoldUpTheAnswer() async throws {
        let began = Date()
        let c = asking { _, attempt in if attempt == 0 { try await Task.sleep(nanoseconds: 60_000_000_000) }; return (Self.hint, 200) }
        #expect(try await c.suggest("h") == ["halo"])
        #expect(Date().timeIntervalSince(began) < 5)
    }
    @Test func whenNothingWorksItSaysWhy() async {
        await #expect(throws: CatalogueError.self) { try await asking { _, _ in (Data(), 429) }.suggest("h") }
    }

    @Test func theSecondWayIsTakenWhenTheFirstNeverAnswers() async throws {
        let answer = try await Race.run(after: 0.1, { () async throws -> String in try await Task.sleep(nanoseconds: 60_000_000_000); return "a" }, else: { "b" })
        #expect(answer == "b")
    }

    private func run(_ text: String, _ id: String? = nil) -> String {
        "{\"text\":\"\(text)\"" + (id.map { ",\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"\($0)\"}}" } ?? "") + "}"
    }
    private func release(_ title: String, _ id: String, _ sub: String) -> String {
        "{\"musicTwoRowItemRenderer\":{\"title\":{\"runs\":[\(run(title))]},\"subtitle\":{\"runs\":[\(run(sub))]},\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"\(id)\"}}}}"
    }

    /// The photo and songs come first, then the lists grow.
    @Test func anArtistPageArrivesInParts() async throws {
        let song = "{\"musicResponsiveListItemRenderer\":{\"playlistItemData\":{\"videoId\":\"abcdefghijk\"},\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[\(run("Halo"))]}}},{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{}}}]}}"
        let first = "{\"header\":{\"musicImmersiveHeaderRenderer\":{\"title\":{\"runs\":[\(run("Beyoncé"))]},\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://x/p\"}]}}}}},\"contents\":[{\"musicShelfRenderer\":{\"contents\":[\(song)]}},{\"musicCarouselShelfRenderer\":{\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[\(run("Albums"))]},\"moreContentButton\":{\"buttonRenderer\":{\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"MORE\"}}}}}},\"contents\":[\(release("One", "MPREb_1", "Album • 2024"))]}}]}"
        let more = "{\"contents\":[\(release("One", "MPREb_1", "Album • 2024")),\(release("Two", "MPREb_2", "Album • 2020"))]}"
        let c = asking { req, _ in
            let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
            return (Data((body.contains("MORE") ? more : body.contains("UC1") ? first : "{}").utf8), 200)
        }
        let a = try await c.artistFirst("UC1")
        #expect(a.page.title == "Beyoncé" && a.page.thumbnail == "https://x/p")
        #expect(a.page.tracks?.first?.title == "Halo" && a.page.tracks?.first?.artists == ["Beyoncé"] && a.page.tracks?.first?.artistIds == ["UC1"])
        #expect(a.page.albums?.map(\.title) == ["One"])
        let all = await c.artistRest(a, id: "UC1") { _ in }
        #expect(all.albums?.map(\.title) == ["One", "Two"])
    }

    /// YouTube sometimes refuses every search for a while, but never what it suggests while typing.
    @Test func searchStillAnswersWhenYouTubeRefusesIt() async throws {
        func row(_ cols: [String], _ more: String) -> String {
            "{\"musicResponsiveListItemRenderer\":{\"flexColumns\":[\(cols.map { "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[\($0)]}}}" }.joined(separator: ","))],\(more)}}"
        }
        let artist = row([run("Beyoncé"), run("60M monthly audience")], "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC1\"}}")
        let song = row([run("Halo"), run("Song") + "," + run(" • ") + "," + run("Beyoncé", "UC1")], "\"playlistItemData\":{\"videoId\":\"abcdefghijk\"}")
        let answer = Data("{\"contents\":[\(artist),\(song)]}".utf8), searches = Counter()
        let c = asking { req, _ in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/v1/search") { _ = searches.up(); return (Data(), 403) }
            return path.hasSuffix("suggestions") ? (answer, 200) : (Data("{}".utf8), 200)
        }
        let r = try await c.find("beyonce", videos: true)
        #expect(r.top?.title == "Beyoncé" && r.songs.map(\.title) == ["Halo"] && r.partial == true)
        #expect(try await c.artists("beyonce").first?.id == "UC1")
        #expect(searches.up() < 12, "a refused search must not be asked over and over")
    }

    @Test func laterResultsGoBelowTheOnesOnScreen() {
        func song(_ id: String) -> RawTrack { RawTrack(videoId: id, title: "Song " + id, artists: ["A"], artistIds: nil, album: nil, albumId: nil, video: nil, explicit: nil, duration: nil, thumbnail: nil) }
        func found(_ ids: [String]) -> RawFind { RawFind(top: nil, songs: ids.map(song), artists: [], albums: [], playlists: []) }
        #expect(found(["c", "b", "a"]).below(found(["a", "b"])).songs.map(\.videoId) == ["a", "b", "c"])
    }

    @Test func aSavedPageIsThereAfterARestart() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let before = Saved("p", in: base)
        before.write(["a": 1], for: "k")
        before.settle()
        #expect(Saved("p", in: base).read("k", as: [String: Int].self)?.value == ["a": 1])
        #expect(Saved("p", in: base).read("other", as: [String: Int].self) == nil)
    }

    @Test func answersAreReadWithoutTheirMenus() throws {
        let d = try #require(J(Data(#"{"a":[1,-2.5,true,null,{"b":"x \"q\" \u00e9 \ud83d\ude00"}],"menu":{"b":"no"},"c":{"b":""},"e":{},"f":[]}"#.utf8)))
        #expect(d.all("b").map(\.string) == ["x \"q\" é 😀", ""])
        #expect(!d["a"][3].exists && d["a"].list.count == 5 && !d["menu"].exists)
        for bad in ["", "<html>", "[1]", #"{"a":1"#, #"{"a" 1}"#, #"{"a":"x}"#, "{}x"] { #expect(J(Data(bad.utf8)) == nil) }
    }

    @Test func titlesAreComparedWithoutDecoration() {
        #expect(Ranking.fold("  Déjà-Vu! ") == "deja vu")
        #expect(Ranking.fold("أنا غلطان") == Ranking.fold("انا غلطان"))
        #expect(Ranking.fit("kendrik", "kendrick") == 0.8)
    }
}
