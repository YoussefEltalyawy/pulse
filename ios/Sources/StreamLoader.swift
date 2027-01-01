import AVFoundation
import UniformTypeIdentifiers

/// Feeds AVPlayer a YouTube song over the app's own IPv4 client, piece by piece, so it starts after the first few
/// kilobytes. AVPlayer picks IPv4 or IPv6 by itself, and YouTube refuses an address that is used from the other family
/// than the one it was issued to; that refusal used to mean downloading the whole song before hearing anything.
///
/// YouTube's audio is a fragmented MP4. Played as one file, AVPlayer visits every fragment of the song before the first
/// sound, so it is offered as a playlist of those fragments (`StreamServer`), which starts after the first ones.
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    typealias Fetch = @Sendable (ClosedRange<Int>) async throws -> Data

    static let scheme = "pulse-audio"
    let size: Int
    private let fetch: Fetch
    private let queue = DispatchQueue(label: "pulse.stream-loader")
    private let lock = NSLock()
    private var pieces: [Int: Task<Data, Error>] = [:]
    private var serving: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var stopped = false
    let token = UUID().uuidString                                // the song's address on the local server; unguessable
    private(set) var playlist: String?                           // set before the server knows the song

    init(size: Int, fetch: @escaping Fetch) {
        self.size = size
        self.fetch = fetch
    }

    /// Stops all downloading, when another song takes over.
    func stop() {
        let (a, b) = lock.withLock { () -> ([Task<Data, Error>], [Task<Void, Never>]) in
            defer { pieces = [:]; serving = [:]; stopped = true }
            return (Array(pieces.values), Array(serving.values))
        }
        StreamServer.shared.remove(token)
        a.forEach { $0.cancel() }
        b.forEach { $0.cancel() }
    }

    /// The song at a YouTube address; nil when its size is unknown.
    convenience init?(_ info: StreamInfo, userAgent: String) {
        guard let size = info.size, size > 0, let url = URL(string: info.url) else { return nil }
        self.init(size: size) { range in
            let want = range.count
            let r = try await v4Request(url: url, headers: ["Range": "bytes=\(range.lowerBound)-\(range.upperBound)", "User-Agent": userAgent], timeout: 15)
            guard r.status == 206, r.body.count >= want else {
                throw NSError(domain: "stream", code: r.status, userInfo: [NSLocalizedDescriptionKey: "YouTube answered \(r.status) for the audio"])
            }
            return Data(r.body.prefix(want))
        }
    }

    /// The song for AVPlayer, once its opening bytes are here. Throws when YouTube refuses them.
    @MainActor
    func makeItem() async throws -> AVPlayerItem {
        for i in 1..<Self.head { _ = piece(i) }
        let opening = try await bytes(0)
        if let text = Fragments(opening, size: size)?.playlist(media: "audio.m4a"), let port = await StreamServer.shared.port() {
            try Task.checkCancellation()
            if !lock.withLock({ stopped }) {
                playlist = text
                StreamServer.shared.add(self)
                let item = AVPlayerItem(url: URL(string: "http://127.0.0.1:\(port)/\(token)/list.m3u8")!)
                item.preferredForwardBufferDuration = 1          // the first fragment is enough to start
                return item
            }
        }
        return wholeFileItem()
    }

    /// The song as one file, for audio without an index of its fragments.
    func wholeFileItem() -> AVPlayerItem {
        let asset = AVURLAsset(url: URL(string: "\(Self.scheme)://song/audio.m4a")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return AVPlayerItem(asset: asset)
    }

    /// Gets the opening seconds ahead of time, for a song that is about to play.
    func warmUp() { for i in 0..<Self.head where i * Self.small < size { _ = piece(i) } }

    // MARK: pieces: six small ones, so the first sound comes early, then larger ones

    private static let small = 64 * 1024, large = 256 * 1024, head = 6

    static func index(at offset: Int) -> Int {
        offset < small * head ? offset / small : head + (offset - small * head) / large
    }
    static func range(of index: Int, size: Int) -> ClosedRange<Int>? {
        let start = index < head ? index * small : small * head + (index - head) * large
        guard index >= 0, start < size else { return nil }
        return start...min(size - 1, start + (index < head ? small : large) - 1)
    }

    private func piece(_ i: Int) -> Task<Data, Error>? {
        guard let range = Self.range(of: i, size: size) else { return nil }
        return lock.withLock {
            if let t = pieces[i] { return t }
            let fetch = self.fetch
            let t = Task.detached(priority: .userInitiated) {
                do { return try await fetch(range) }
                catch is CancellationError { throw CancellationError() }
                catch { try Task.checkCancellation(); return try await fetch(range) }      // one more try for a dropped connection
            }
            pieces[i] = t
            return t
        }
    }

    /// A piece that failed is forgotten, so a later request asks for it again.
    private func drop(_ i: Int) { lock.withLock { pieces[i] = nil } }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = UTType.mpeg4Audio.identifier
            info.contentLength = Int64(size)
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { request.finishLoading(); return true }
        let start = Int(data.requestedOffset)
        let end = data.requestsAllDataToEndOfResource ? size : min(size, start + data.requestedLength)
        let box = Box(request: request, data: data)
        let id = ObjectIdentifier(request)
        lock.withLock {
            serving[id] = Task.detached(priority: .userInitiated) {
                await self.serve(box, from: start, to: end)
                self.forget(id)
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        let id = ObjectIdentifier(request)
        lock.withLock { serving.removeValue(forKey: id) }?.cancel()
    }

    private func forget(_ id: ObjectIdentifier) { lock.withLock { serving[id] = nil } }

    private struct Box: @unchecked Sendable {
        let request: AVAssetResourceLoadingRequest
        let data: AVAssetResourceLoadingDataRequest
    }

    private func serve(_ box: Box, from start: Int, to end: Int) async {
        do {
            try await deliver(from: start, to: end) { bytes in
                if box.request.isCancelled { throw CancellationError() }
                box.data.respond(with: bytes)
            }
            if !box.request.isCancelled { box.request.finishLoading() }
        } catch {
            if !Task.isCancelled, !box.request.isCancelled { box.request.finishLoading(with: error) }
        }
    }

    private func bytes(_ i: Int) async throws -> Data {
        guard let job = piece(i) else { throw URLError(.cannotParseResponse) }
        do { return try await job.value } catch { drop(i); throw error }
    }

    /// Hands over the bytes of a range in order, each part as soon as it is here.
    func deliver(from start: Int, to end: Int, _ give: (Data) async throws -> Void) async throws {
        var at = start
        while at < end {
            try Task.checkCancellation()
            let i = Self.index(at: at)
            guard let range = Self.range(of: i, size: size) else { throw URLError(.cannotParseResponse) }
            for ahead in 0...3 { _ = piece(i + ahead) }                  // the next pieces load side by side
            let data = try await bytes(i)
            try Task.checkCancellation()
            let from = at - range.lowerBound, to = min(end - range.lowerBound, data.count)
            guard from < to else { throw URLError(.cannotParseResponse) }
            try await give(data.subdata(in: (data.startIndex + from)..<(data.startIndex + to)))
            at = range.lowerBound + to
        }
    }
}

/// Where the fragments of a fragmented MP4 are, read from the index (`sidx`) at its start.
struct Fragments {
    private(set) var header = 0                                  // the bytes before the index
    private(set) var list: [(offset: Int, length: Int, seconds: Double)] = []

    init?(_ opening: Data, size: Int) {
        let d = [UInt8](opening)
        func int(_ at: Int, _ bytes: Int) -> Int? {
            guard at >= 0, at + bytes <= d.count else { return nil }
            return d[at..<(at + bytes)].reduce(0) { ($0 << 8) | Int($1) }
        }
        var at = 0
        while let length = int(at, 4), let kind = int(at + 4, 4), length >= 8 {
            guard kind == 0x73696478 else { at += length; continue }          // "sidx"
            guard let version = int(at + 8, 1), let scale = int(at + 16, 4), scale > 0 else { return nil }
            let wide = version == 0 ? 4 : 8
            guard let skip = int(at + 20 + wide, wide), skip >= 0, skip < size, let count = int(at + 22 + wide * 2, 2), count > 0 else { return nil }
            header = at
            var offset = at + length + skip
            for n in 0..<count {
                let entry = at + 24 + wide * 2 + n * 12
                guard let reference = int(entry, 4), reference >> 31 == 0, reference > 0, let ticks = int(entry + 4, 4), offset + reference <= size else { return nil }
                list.append((offset, reference, Double(ticks) / Double(scale)))
                offset += reference
            }
            return
        }
        return nil
    }

    func playlist(media: String) -> String {
        let longest = Int((list.map(\.seconds).max() ?? 10).rounded(.up))
        var s = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(longest)\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n"
        s += "#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"\(media)\",BYTERANGE=\"\(header)@0\"\n"
        for f in list { s += "#EXTINF:\(f.seconds),\n#EXT-X-BYTERANGE:\(f.length)@\(f.offset)\n\(media)\n" }
        return s + "#EXT-X-ENDLIST\n"
    }
}
