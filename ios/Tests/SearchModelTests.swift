import Testing
import Foundation
@testable import Pulse

@MainActor
@Suite("The search page")
struct SearchModelTests {
    private func found(_ title: String) throws -> SearchResults {
        SearchResults(try JSONDecoder().decode(RawFind.self, from: Data(#"{"top":null,"songs":[{"videoId":"abcdefghijk","title":"\#(title)","artists":["A"],"duration":"3:00"}],"artists":[],"albums":[],"playlists":[]}"#.utf8)))
    }
    private func store() -> UserDefaults { UserDefaults(suiteName: "search-\(UUID().uuidString)")! }
    private func settle(_ m: SearchModel) async throws {
        for _ in 0..<200 where m.busy { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func resultsArriveWithoutPressingSearch() async throws {
        var asked: [String] = []
        let m = SearchModel(defaults: store(), pauseMs: 30, find: { asked.append($0); return try self.found($0) }, suggest: { [$0, $0 + " live"] })
        m.type("h"); m.type("ha"); m.type("halo")
        #expect(m.busy)                                          // never blank: the page knows it is waiting from the first letter
        try await settle(m)
        #expect(asked == ["halo"])                               // only what was left standing is searched
        #expect(m.results?.songs.first?.title == "halo")
        #expect(m.suggestions == ["halo live"])
        #expect(m.recents.isEmpty)                               // half-typed words are not remembered
    }

    @Test func aSlowOldAnswerDoesNotReplaceTheNewOne() async throws {
        let m = SearchModel(defaults: store(), pauseMs: 0, find: { q in
            if q == "old" { try? await Task.sleep(nanoseconds: 300_000_000) }
            return try self.found(q)
        }, suggest: { _ in [] })
        m.type("old")
        try await Task.sleep(nanoseconds: 50_000_000)
        m.type("new")
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(m.resultsFor == "new")
    }

    @Test func aPassingFailureIsNeverShown() async throws {
        var calls = 0
        let m = SearchModel(defaults: store(), pauseMs: 0, retryMs: [5, 5], find: { calls += 1; if calls < 3 { throw URLError(.timedOut) }; return try self.found($0) }, suggest: { _ in [] })
        m.type("halo")
        for _ in 0..<200 where m.busy { #expect(!m.failed); try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(m.results != nil && !m.failed && calls == 3)
    }

    @Test func goingBackToAnEarlierSearchIsInstant() async throws {
        var calls = 0
        let m = SearchModel(defaults: store(), pauseMs: 0, find: { calls += 1; return try self.found($0) }, suggest: { _ in [] })
        m.type("one"); try await settle(m)
        m.type("two"); try await settle(m)
        m.type("One ")
        #expect(!m.busy && m.results?.songs.first?.title == "one")
        #expect(calls == 2)
    }

    @Test func aFailureIsShownAndCanBeRetried() async throws {
        var down = true
        let m = SearchModel(defaults: store(), pauseMs: 0, retryMs: [5], find: { if down { throw URLError(.notConnectedToInternet) }; return try self.found($0) }, suggest: { _ in [] })
        m.type("halo"); try await settle(m)
        #expect(m.failed && m.results == nil)
        down = false
        m.retry(); try await settle(m)
        #expect(!m.failed && m.results != nil)
    }

    @Test func itGoesOnTryingUntilThereIsAnAnswer() async throws {
        var calls = 0
        let m = SearchModel(defaults: store(), pauseMs: 0, retryMs: [5], laterMs: 20, find: { calls += 1; if calls < 6 { throw URLError(.timedOut) }; return try self.found($0) }, suggest: { _ in [] })
        m.type("halo")
        for _ in 0..<300 where m.results == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(m.results != nil && !m.failed && !m.busy && calls == 6)          // nobody pressed anything
    }

    @Test func firstResultsShowBeforeTheSearchIsComplete() async throws {
        let m = SearchModel(defaults: store(), pauseMs: 0, search: { q, early in
            early(try self.found("first"))
            try await Task.sleep(nanoseconds: 200_000_000)
            return try self.found("complete")
        }, suggest: { _ in [] })
        m.type("halo")
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(m.results?.songs.first?.title == "first" && m.busy)
        try await settle(m)
        #expect(m.results?.songs.first?.title == "complete")
    }

    @Test func recentSearchesAreKeptOnceNewestFirstAndCanBeRemoved() {
        let d = store()
        let m = SearchModel(defaults: d, find: { try self.found($0) }, suggest: { _ in [] })
        m.remember("Halo"); m.remember("AC|DC"); m.remember("halo ")
        #expect(m.recents == ["halo", "AC DC"])
        m.forget("halo")
        #expect(SearchModel(defaults: d, find: { try self.found($0) }, suggest: { _ in [] }).recents == ["AC DC"])
    }

    @Test func yourOwnSongsMatchAtOnce() {
        let songs = [Track(id: "1", title: "Déjà Vu", artist: "Beyoncé", seconds: 1), Track(id: "2", title: "Halo", artist: "Beyoncé", seconds: 1)]
        #expect(SearchModel.inLibrary("beyonce hal", songs).map(\.id) == ["2"])
        #expect(SearchModel.inLibrary("deja", songs + songs).map(\.id) == ["1"])
        #expect(SearchModel.inLibrary("  ", songs).isEmpty)
    }

    @Test func typedTextSurvivesTheTripToTheEngine() {
        #expect(EngineHost.encValue("R&B #1 + more") == "R%26B%20%231%20%2B%20more")
    }
}

@MainActor
@Suite("Artist photos")
struct ArtistImagesTests {
    private func artist(_ id: String, _ name: String, _ photo: String?) -> Coll { Coll(kind: "artist", id: id, title: name, subtitle: nil, thumbnail: photo) }
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("photos-\(UUID().uuidString).json") }

    @Test func theFirstPhotoStaysEvenAfterARestart() {
        let f = file(), a = ArtistImages(file: f)
        a.remember(artist("UC1", "Drake", "https://x/one=w60-h60"))
        a.remember(artist("UC1", "Drake", "https://x/two=w60-h60"))
        #expect(a.photo(artist("UC1", "Drake", "https://x/three=w60-h60")) == "https://x/one=w60-h60")
        a.writeNow()
        #expect(ArtistImages(file: f).photo(artist("UC1", "Drake", nil)) == "https://x/one=w60-h60")
    }

    @Test func aNameIsLookedUpOnceAndNeverGetsAStranger() async {
        let a = ArtistImages(file: file())
        var calls = 0
        let search: @MainActor (String) async -> [Coll]? = { _ in calls += 1; return [self.artist("UC2", "Someone Else", "https://x/s=w60-h60"), self.artist("UC1", "DRAKE", "https://x/d=w60-h60")] }
        let first = await a.find(name: "Drake", search: search), again = await a.find(name: "Drake", search: search)
        #expect(first?.absoluteString.contains("/d=") == true && first == again && calls == 1)
        #expect(await a.find(name: "Nobody", search: search) == nil)
    }

    @Test func aFailedLookupIsTriedAgainAndAFoundArtistIsKeptForNextTime() async {
        let f = file(), a = ArtistImages(file: f)
        var calls = 0
        let c = await a.artist(name: "Tommy Gun") { _ in calls += 1; return calls < 2 ? nil : [self.artist("UC7", "TOMMY GUN", "https://x/t=w60-h60")] }
        #expect(c?.id == "UC7" && calls == 2)
        a.writeNow()
        let later = ArtistImages(file: f)
        #expect(later.known(name: "tommy gun") != nil)
        #expect(await later.artist(name: "Tommy Gun") { _ in calls += 1; return nil }?.id == "UC7")
        #expect(calls == 2)
    }

    @Test func photosSavedByAnOlderVersionAreStillRead() throws {
        let f = file()
        try Data(#"{"ids":{"UC1":{"url":"https://x/a=w60-h60","at":\#(Date().timeIntervalSinceReferenceDate)}},"names":{"drake":{"url":"https://x/a=w60-h60","at":\#(Date().timeIntervalSinceReferenceDate)}}}"#.utf8).write(to: f)
        #expect(ArtistImages(file: f).known(name: "Drake") != nil)
    }

    @Test func aSongLeadsToItsArtists() throws {
        func track(_ json: String) throws -> Track { try #require(Track(try JSONDecoder().decode(RawTrack.self, from: Data(json.utf8)))) }
        let duo = try track(#"{"videoId":"a","title":"T","artists":["Wingii","Husayn"],"artistIds":["UC1","UC2"]}"#)
        #expect(duo.artistPages.map(\.id) == ["UC1", "UC2"] && duo.artistPages.map(\.title) == ["Wingii", "Husayn"])
        let one = try track(#"{"videoId":"a","title":"T","artists":["Tyler, The Creator"],"artistIds":["UC3"]}"#)
        #expect(one.artistPages.map(\.title) == ["Tyler, The Creator"])
        let unsure = try track(#"{"videoId":"a","title":"T","artists":["A","B"],"artistIds":["UC9"]}"#)       // whose id is it?
        #expect(unsure.artistPages.allSatisfy(\.needsLookup) && unsure.artistPages.count == 2)
        #expect(duo == Track(id: "a", title: "T", artist: "Wingii, Husayn", seconds: 200))                      // ids don't make it another song
        #expect(Track(id: "x", title: "T", artist: "", seconds: 1).artistPages.isEmpty)
    }

    @Test func theSquareCropIsKeptAtEverySize() {
        #expect(sizedURL("https://x/a=w60-h60-p-l90-rj", 400)?.absoluteString == "https://x/a=w400-h400-p-l90-rj")
    }
}

@MainActor
@Suite("Explicit versions", .serialized)
struct ExplicitVersionTests {
    private func t(_ id: String, _ title: String, _ artist: String = "Drake", _ secs: Int = 200, e: Bool? = nil) -> Track { Track(id: id, title: title, artist: artist, seconds: secs, explicit: e) }

    @Test func guestsAndCleanLabelsDoNotHideTheMatch() {
        #expect(ExplicitPreference.sameVersion(t("a", "Rich Flex (Clean)", "Drake"), t("b", "Rich Flex", "Drake, 21 Savage", 205, e: true)))
        #expect(ExplicitPreference.sameVersion(t("a", "Rich Flex - Clean"), t("b", "Rich Flex")))
    }

    @Test func differentRecordingsAreKeptApart() {
        #expect(!ExplicitPreference.sameVersion(t("a", "God's Plan"), t("b", "God's Plan (Remix)")))
        #expect(!ExplicitPreference.sameVersion(t("a", "God's Plan"), t("b", "God's Plan (Live)")))
        #expect(!ExplicitPreference.sameVersion(t("a", "God's Plan"), t("b", "God's Plan", "KIDZ BOP")))
        #expect(!ExplicitPreference.sameVersion(t("a", "God's Plan"), t("b", "God's Plan", "Drake", 320)))
        #expect(ExplicitPreference.explicitVersion(of: t("a", "Home"), in: [t("b", "Home Again", e: true)]) == nil)
    }

    @Test func answersAreRememberedIncludingNo() {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("explicit-\(UUID().uuidString).json")
        let x = ExplicitIndex(file: f)
        x.set("clean", t("dirty", "Song", e: true)); x.set("none", nil)
        x.writeNow()
        let y = ExplicitIndex(file: f)
        #expect(y.version(of: "clean")?.id == "dirty")
        #expect(y.checked("none") && y.version(of: "none") == nil && !y.checked("new"))
    }

    @Test func slowWorkIsNotWaitedFor() async {
        let began = Date()
        let r: Int? = await within(0.1) { try? await Task.sleep(nanoseconds: 3_000_000_000); return 1 }
        #expect(r == nil && Date().timeIntervalSince(began) < 2)
        #expect(await within(2) { 7 } == 7)
    }
}
