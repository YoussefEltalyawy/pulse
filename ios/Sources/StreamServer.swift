import Foundation
import Network

/// A web server only this phone can reach (127.0.0.1), which hands AVPlayer the song as a playlist. AVPlayer accepts
/// playlist parts only over HTTP, not from a resource loader.
final class StreamServer: @unchecked Sendable {
    static let shared = StreamServer()

    private let queue = DispatchQueue(label: "pulse.stream-server")
    private let lock = NSLock()
    private var songs: [String: StreamLoader] = [:]
    private var listener: NWListener?
    private var lastPort: NWEndpoint.Port?
    private var checked = Date.distantPast

    func add(_ song: StreamLoader) { lock.withLock { songs[song.token] = song } }
    func remove(_ token: String) { lock.withLock { songs[token] = nil } }
    private func song(_ token: String) -> StreamLoader? { lock.withLock { songs[token] } }

    /// The port it listens on. iOS can take the socket away while the app is suspended, so after a pause it is tried
    /// first and opened again at the same port, which lets a paused song carry on.
    func port() async -> UInt16? {
        let (now, fresh) = lock.withLock { (listener, Date().timeIntervalSince(checked) < 20) }
        if let now, case .ready = now.state, let port = now.port {
            if fresh { return port.rawValue }
            if await answers(port) { touch(); return port.rawValue }
        }
        now?.cancel()
        let before = lock.withLock { lastPort }
        if let before, let port = await open(before) { return port }
        return await open(.any)
    }

    private func touch() { lock.withLock { checked = Date() } }

    private func open(_ port: NWEndpoint.Port) async -> UInt16? {
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        guard let l = try? NWListener(using: p) else { return nil }
        l.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            c.start(queue: self.queue)
            Task.detached(priority: .userInitiated) { await self.serve(c); c.cancel() }
        }
        let up = await settled { done in
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: done(true)
                case .failed, .cancelled, .waiting: done(false)
                default: break
                }
            }
            l.start(queue: self.queue)
        }
        guard up, let got = l.port else { l.cancel(); return nil }
        lock.withLock { listener = l; lastPort = got; checked = Date() }
        return got.rawValue
    }

    private func answers(_ port: NWEndpoint.Port) async -> Bool {
        let c = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        defer { c.cancel() }
        return await settled { done in
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: done(true)
                case .failed, .cancelled, .waiting: done(false)
                default: break
                }
            }
            c.start(queue: self.queue)
        }
    }

    /// The first answer given, or false after a second.
    private func settled(_ start: (@escaping @Sendable (Bool) -> Void) -> Void) async -> Bool {
        final class Once: @unchecked Sendable {
            let lock = NSLock()
            var waiting: CheckedContinuation<Bool, Never>?
            func answer(_ v: Bool) { lock.withLock { defer { waiting = nil }; return waiting }?.resume(returning: v) }
        }
        let once = Once()
        return await withCheckedContinuation { c in
            once.waiting = c
            start { once.answer($0) }
            queue.asyncAfter(deadline: .now() + 1) { once.answer(false) }
        }
    }

    // MARK: one connection, which can carry several requests

    private func serve(_ c: NWConnection) async {
        var have = Data()
        while true {
            while have.range(of: Data("\r\n\r\n".utf8)) == nil {
                guard have.count < 65_536, let more = await receive(c) else { return }
                have.append(more)
            }
            let end = have.range(of: Data("\r\n\r\n".utf8))!
            let lines = String(decoding: have[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            have = Data(have[end.upperBound...])
            let parts = (lines.first ?? "").split(separator: " ").dropFirst().first?.split(separator: "/") ?? []
            do {
                guard parts.count == 2, let song = song(String(parts[0])) else {
                    try await send(c, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8)); continue
                }
                if parts[1] == "list.m3u8", let text = song.playlist {
                    let body = Data(text.utf8)
                    try await send(c, Data("HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body)
                    continue
                }
                let asked = lines.first { $0.lowercased().hasPrefix("range: bytes=") }.map { $0.dropFirst(13).split(separator: "-", omittingEmptySubsequences: false) }
                let from = asked?.first.flatMap { Int($0) } ?? 0
                let to = min(song.size - 1, asked?.last.flatMap { Int($0) } ?? song.size - 1)
                guard from >= 0, from <= to else {
                    try await send(c, Data("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Length: 0\r\n\r\n".utf8)); continue
                }
                let status = asked == nil ? "200 OK" : "206 Partial Content\r\nContent-Range: bytes \(from)-\(to)/\(song.size)"
                try await send(c, Data("HTTP/1.1 \(status)\r\nContent-Type: audio/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: \(to - from + 1)\r\n\r\n".utf8))
                try await song.deliver(from: from, to: to + 1) { try await self.send(c, $0) }
            } catch { return }                                   // closing the connection makes AVPlayer ask again
        }
    }

    private func receive(_ c: NWConnection) async -> Data? {
        await withCheckedContinuation { k in
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                k.resume(returning: error == nil && data?.isEmpty == false ? data : nil)
            }
        }
    }
    private func send(_ c: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
        }
    }
}
