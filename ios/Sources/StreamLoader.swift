import AVFoundation
import UniformTypeIdentifiers

/// Feeds AVPlayer a YouTube song over the app's own IPv4 client, piece by piece, so it starts after the first few
/// kilobytes. AVPlayer picks IPv4 or IPv6 by itself, and YouTube refuses an address that is used from the other family
/// than the one it was issued to; that refusal used to mean downloading the whole song before hearing anything.
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    typealias Fetch = @Sendable (ClosedRange<Int>) async throws -> Data

    static let scheme = "pulse-audio"
    let size: Int
    private let fetch: Fetch
    private let queue = DispatchQueue(label: "pulse.stream-loader")
    private let lock = NSLock()
    private var pieces: [Int: Task<Data, Error>] = [:]
    private var serving: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(size: Int, fetch: @escaping Fetch) {
        self.size = size
        self.fetch = fetch
    }

    /// Stops all downloading, when another song takes over.
    func stop() {
        let (a, b) = lock.withLock { () -> ([Task<Data, Error>], [Task<Void, Never>]) in
            defer { pieces = [:]; serving = [:] }
            return (Array(pieces.values), Array(serving.values))
        }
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

    func makeItem() -> AVPlayerItem {
        let asset = AVURLAsset(url: URL(string: "\(Self.scheme)://song/audio.m4a")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return AVPlayerItem(asset: asset)
    }

    /// Gets the opening seconds ahead of time, for a song that is about to play.
    func warmUp() { for i in 0..<Self.head where i * Self.small < size { _ = piece(i) } }

    // MARK: pieces: four small ones, so the first sound comes early, then larger ones

    private static let small = 64 * 1024, large = 256 * 1024, head = 4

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
        var at = start
        while at < end {
            guard !Task.isCancelled, !box.request.isCancelled else { return }
            let i = Self.index(at: at)
            guard let range = Self.range(of: i, size: size), let job = piece(i) else { break }
            if range.upperBound + 1 < end { for ahead in 1...3 { _ = piece(i + ahead) } }       // the next pieces load side by side
            do {
                let bytes = try await job.value
                if Task.isCancelled || box.request.isCancelled { return }
                let from = at - range.lowerBound, to = min(end - range.lowerBound, bytes.count)
                guard from < to else { throw URLError(.cannotParseResponse) }
                box.data.respond(with: bytes.subdata(in: (bytes.startIndex + from)..<(bytes.startIndex + to)))
                at = range.lowerBound + to
            } catch {
                drop(i)
                if !box.request.isCancelled { box.request.finishLoading(with: error) }
                return
            }
        }
        if !box.request.isCancelled { box.request.finishLoading() }
    }
}
