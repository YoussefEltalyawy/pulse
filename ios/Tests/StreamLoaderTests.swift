import Testing
import Foundation
import AVFoundation
@testable import Pulse

private final class SampleBundle {}

/// Counts what the loader asks for.
private actor Requests {
    private(set) var ranges: [ClosedRange<Int>] = []
    func add(_ r: ClosedRange<Int>) -> Int { ranges.append(r); return ranges.count }
}

@Suite("Streaming through the app's own connection", .serialized)
@MainActor
struct StreamLoaderTests {
    /// A minute of noise in the layout YouTube uses for audio: a tiny header, an index, then ten-second fragments.
    private func sample() throws -> Data {
        try Data(contentsOf: #require(Bundle(for: SampleBundle.self).url(forResource: "dash-sample", withExtension: "m4a")))
    }

    @Test func piecesCoverTheWholeSongWithoutGaps() {
        let size = 1_234_567
        var at = 0, i = 0
        while let r = StreamLoader.range(of: i, size: size) {
            #expect(r.lowerBound == at)
            #expect(StreamLoader.index(at: r.lowerBound) == i && StreamLoader.index(at: r.upperBound) == i)
            at = r.upperBound + 1
            i += 1
        }
        #expect(at == size)
        #expect(StreamLoader.range(of: 0, size: 10) == 0...9)
    }

    @Test func aSongStartsBeforeItHasFullyArrived() async throws {
        let data = try sample(), log = Requests()
        let late = 200_000                                       // nothing past this point ever arrives
        let loader = StreamLoader(size: data.count) { r in
            _ = await log.add(r)
            if r.lowerBound > late { try await Task.sleep(nanoseconds: 60_000_000_000) }
            try await Task.sleep(nanoseconds: 50_000_000)
            return data.subdata(in: r.lowerBound..<(r.upperBound + 1))
        }
        let player = AVPlayer()
        player.isMuted = true
        let item = try await loader.makeItem()
        player.replaceCurrentItem(with: item)
        player.play()
        let began = Date()
        while item.status == .unknown, Date().timeIntervalSince(began) < 20 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(item.status == .readyToPlay, "\(String(describing: item.error))")
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate, !item.isPlaybackBufferEmpty { player.playImmediately(atRate: 1) }
        while player.currentTime().seconds < 0.5, Date().timeIntervalSince(began) < 30 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(player.currentTime().seconds >= 0.5)
        print("PULSE loader: half a second played \(Date().timeIntervalSince(began))s after the tap")
        player.replaceCurrentItem(with: nil)
        loader.stop()
    }

    @Test func seekingFarAheadWorks() async throws {
        let data = try sample()
        let loader = StreamLoader(size: data.count) { r in data.subdata(in: r.lowerBound..<(r.upperBound + 1)) }
        let player = AVPlayer()
        player.isMuted = true
        let item = try await loader.makeItem()
        player.replaceCurrentItem(with: item)
        player.play()
        let began = Date()
        while item.status == .unknown, Date().timeIntervalSince(began) < 20 { try await Task.sleep(nanoseconds: 20_000_000) }
        await player.seek(to: CMTime(seconds: 45, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        #expect(abs(player.currentTime().seconds - 45) < 0.5)
        while player.currentTime().seconds < 45.3, Date().timeIntervalSince(began) < 30 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(player.currentTime().seconds >= 45.3 && player.currentTime().seconds < 60)
        player.replaceCurrentItem(with: nil)
        loader.stop()
    }

    @Test func aRefusedAddressFailsInsteadOfHanging() async throws {
        let loader = StreamLoader(size: 1_000_000) { _ in throw URLError(.noPermissionsToReadFile) }
        await #expect(throws: (any Error).self) { _ = try await loader.makeItem() }
        loader.stop()
    }

    @Test func theIndexBecomesAPlaylist() throws {
        let data = try sample()
        let f = try #require(Fragments(data.prefix(65_536), size: data.count))
        #expect(f.list.count == 6 && f.header == 729)
        #expect(f.list.first?.offset == 841 && abs(f.list.reduce(0) { $0 + $1.seconds } - 60) < 0.1)
        #expect(f.playlist(media: "a").components(separatedBy: "#EXTINF").count == 7)
        #expect(Fragments(Data(repeating: 7, count: 500), size: 500) == nil)
        #expect(Fragments(Data(), size: 10) == nil)
    }

    /// Without an index it still plays, as one file.
    @Test func audioWithoutAnIndexStillPlays() async throws {
        let data = try sample()
        let loader = StreamLoader(size: data.count) { r in data.subdata(in: r.lowerBound..<(r.upperBound + 1)) }
        let item = loader.wholeFileItem()
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.play()
        let began = Date()
        while item.status == .unknown, Date().timeIntervalSince(began) < 20 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(item.status == .readyToPlay)
        player.replaceCurrentItem(with: nil)
        loader.stop()
    }

    @Test func aDroppedConnectionIsTriedAgain() async throws {
        let data = try sample(), log = Requests()
        let loader = StreamLoader(size: data.count) { r in
            if await log.add(r) == 1 { throw URLError(.networkConnectionLost) }
            return data.subdata(in: r.lowerBound..<(r.upperBound + 1))
        }
        let item = try await loader.makeItem()
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.play()
        let began = Date()
        while item.status == .unknown, Date().timeIntervalSince(began) < 20 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(item.status == .readyToPlay)
        player.replaceCurrentItem(with: nil)
        loader.stop()
    }

    @Test func searchRequestsUseTheKeptAliveConnection() throws {
        #expect(Bridge.pooled(try #require(URL(string: "https://www.youtube.com/youtubei/v1/search?alt=json"))))
        #expect(!Bridge.pooled(try #require(URL(string: "https://www.youtube.com/youtubei/v1/player?alt=json"))))
        #expect(!Bridge.pooled(try #require(URL(string: "https://www.youtube.com/sw.js_data"))))
    }
}
