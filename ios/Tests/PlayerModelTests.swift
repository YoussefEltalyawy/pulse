import Testing
@testable import Pulse

@MainActor
@Suite("The queue")
struct PlayerModelTests {
    private func song(_ id: String) -> Track {
        Track(id: id, title: id, artist: "Artist", seconds: 200)
    }

    @Test func addingAnAutomaticallyQueuedSongMovesItIntoTheManualQueue() {
        let player = PlayerModel()
        let current = song("current0000")
        let firstAutomatic = song("first000000")
        let wanted = song("wanted00000")
        let later = song("later000000")
        player.queue = [current, firstAutomatic, wanted, later]
        player.index = 0
        player.hasTrack = true

        player.addToQueue(wanted)
        #expect(player.queue.map(\.id) == [current.id, wanted.id, firstAutomatic.id, later.id])
        #expect(player.manualCount == 1)

        player.addToQueue(later)
        #expect(player.queue.map(\.id) == [current.id, wanted.id, later.id, firstAutomatic.id])
        #expect(player.manualCount == 2)
    }

    /// Tapping a song on an album can play another version of it (explicit, or the song of a video); the row stays marked.
    @Test func theTappedSongStaysMarkedWhenAnotherVersionPlays() {
        let player = PlayerModel()
        let tapped = song("tapped00000"), video = song("video000000"), played = song("played00000"), other = song("other000000")
        player.queue = [tapped, other]
        player.index = 0
        player.hasTrack = true
        #expect(player.isCurrent(tapped) && !player.isCurrent(other))

        player.plays(video, insteadOf: tapped)
        player.plays(played, insteadOf: video)
        player.queue[0] = played
        #expect(player.isCurrent(tapped) && player.isCurrent(played) && !player.isCurrent(other))

        player.index = 1
        #expect(player.isCurrent(other) && !player.isCurrent(tapped))
    }

    /// An album page that is refreshed may show another size of the cover or learn more about the song.
    @Test func aRefreshedPageKeepsTheMark() {
        let player = PlayerModel()
        player.queue = [song("same0000000")]
        player.index = 0
        player.hasTrack = true
        var again = song("same0000000")
        again.album = "Album"
        again.explicit = true
        #expect(player.isCurrent(again))
    }
}
