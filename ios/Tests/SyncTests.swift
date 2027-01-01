import Testing
import Foundation
@testable import Pulse

@MainActor
@Suite("Pulse sync")
struct SyncTests {
    private func makeLibrary() -> Library {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sync-lib-\(UUID().uuidString).json")
        return Library(file: file)
    }

    private func song(_ id: String, _ title: String = "Song") -> Track {
        Track(id: id, title: title, artist: "Artist", seconds: 180)
    }

    @Test func exportAndApplyRoundTripsLikesPlaylistsAndTombstones() throws {
        let libA = makeLibrary()
        let t1 = song("aaaaaaaaaaa", "First")
        let t2 = song("bbbbbbbbbbb", "Second")
        libA.toggleLike(t1)
        libA.toggleLike(t2)
        libA.toggleLike(t2) // unlike -> tombstone
        let p = libA.newPlaylist("Chill", with: t1)
        libA.addHistory(t1)
        libA.recordPlay(t1, seconds: 90)

        let doc = libA.exportSyncDocument(preferences: [
            "accent": SyncPrefEntry(value: "#00c7d9", updatedAt: 1000)
        ])

        #expect(doc.likes["aaaaaaaaaaa"]?.deleted == nil)
        #expect(doc.likes["bbbbbbbbbbb"]?.deleted == true)
        #expect(doc.playlists[p.id.uuidString]?.name == "Chill")
        #expect(doc.history.count == 1)
        #expect(doc.plays.count == 1)

        let libB = makeLibrary()
        libB.toggleLike(t2) // should be removed by tombstone
        libB.applySyncDocument(doc)

        #expect(libB.isLiked(t1) == true)
        #expect(libB.isLiked(t2) == false)
        #expect(libB.playlist(p.id)?.name == "Chill")
        #expect(libB.history.first?.id == "aaaaaaaaaaa")
        #expect(libB.plays.count == 1)
    }

    @Test func whatTheDesktopKnowsAboutASongSurvivesTheTrip() throws {
        let json = #"{"id":"a","title":"T","artist":"Wegz","seconds":1,"artistId":"UC1","albumId":"MPREb1","explicit":true}"#
        let t = try JSONDecoder().decode(SyncTrack.self, from: Data(json.utf8)).toTrack()
        #expect(t.artistPages.first?.id == "UC1")
        let back = SyncTrack(t)
        #expect(back.artistId == "UC1" && back.albumId == "MPREb1" && back.explicit == true)
    }

    @Test func mutationCallbackFiresOnLocalEditsButNotRemoteApply() {
        let lib = makeLibrary()
        var count = 0
        lib.onMutation = { count += 1 }

        lib.toggleLike(song("aaaaaaaaaaa"))
        #expect(count == 1)

        lib.applySyncDocument(.empty)
        #expect(count == 1)
    }
}
