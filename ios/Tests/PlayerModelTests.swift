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
}
