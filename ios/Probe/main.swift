import AVFoundation
import Network
import UniformTypeIdentifiers

setvbuf(stdout, nil, _IONBF, 0)
let orig = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
nonisolated(unsafe) var t0 = Date()
func say(_ s: String) { print(String(format: "  %6.3f ", Date().timeIntervalSince(t0)) + s) }
func be32(_ d: Data, _ o: Int) -> Int { d[o..<(o+4)].reduce(0) { $0 << 8 | Int($1) } }
func put32(_ d: inout Data, _ o: Int, _ v: Int) { for i in 0..<4 { d[o+i] = UInt8((v >> (24 - 8*i)) & 255) } }

// sidx of the sample: version 1, 6 references
let sidx = orig.range(of: Data("sidx".utf8))!.lowerBound - 4
let sidxEnd = sidx + be32(orig, sidx)
let count = be32(orig, sidx + 36) & 0xffff
var segs: [(off: Int, len: Int, dur: Double)] = []
do { var at = sidxEnd; for i in 0..<count { let e = sidx + 40 + i*12; let l = be32(orig, e) & 0x7fffffff; segs.append((at, l, Double(be32(orig, e+4)) / 44100)); at += l } }
print("segments", segs, "size", orig.count)

// the same file with the real length written into the header
var timed = orig
do {
    let secs = segs.reduce(0) { $0 + $1.dur }
    let mvhd = orig.range(of: Data("mvhd".utf8))!.upperBound, tkhd = orig.range(of: Data("tkhd".utf8))!.upperBound, mdhd = orig.range(of: Data("mdhd".utf8))!.upperBound
    put32(&timed, mvhd + 16, Int(secs * 1000)); put32(&timed, tkhd + 20, Int(secs * 1000)); put32(&timed, mdhd + 16, Int(secs * 44100))
}

func playlist(_ media: String) -> String {
    var s = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:11\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"\(media)\",BYTERANGE=\"\(sidx)@0\"\n"
    for g in segs { s += "#EXTINF:\(g.dur),\n#EXT-X-BYTERANGE:\(g.len)@\(g.off)\n\(media)\n" }
    return s + "#EXT-X-ENDLIST\n"
}

final class Loader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let data: Data, limit: Int, ranged: Bool
    let q = DispatchQueue(label: "l")
    init(_ d: Data, _ l: Int, _ r: Bool) { data = d; limit = l; ranged = r }
    func resourceLoader(_ r: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource q0: AVAssetResourceLoadingRequest) -> Bool {
        let path = q0.request.url!.lastPathComponent
        let body = path.hasSuffix("m3u8") ? Data(playlist("audio.m4a").utf8) : data
        if let i = q0.contentInformationRequest {
            i.contentType = path.hasSuffix("m3u8") ? "public.m3u-playlist" : UTType.mpeg4Audio.identifier
            i.contentLength = Int64(body.count); i.isByteRangeAccessSupported = ranged
        }
        guard let d = q0.dataRequest else { q0.finishLoading(); return true }
        let a = Int(d.requestedOffset), b = d.requestsAllDataToEndOfResource ? body.count : min(body.count, a + d.requestedLength)
        say("ask \(path) \(a)..<\(b)\(d.requestsAllDataToEndOfResource ? " to end" : "")\(q0.contentInformationRequest != nil ? " +info" : "")")
        step(q0, d, body, a, b); return true
    }
    func step(_ r: AVAssetResourceLoadingRequest, _ d: AVAssetResourceLoadingDataRequest, _ body: Data, _ at: Int, _ end: Int) {
        q.asyncAfter(deadline: .now() + 0.1) {
            if r.isCancelled { return }
            if at >= end { r.finishLoading(); return }
            if at >= self.limit { return }                        // never arrives
            let to = min(end, at + 65536, max(self.limit, 0))
            d.respond(with: body.subdata(in: at..<to)); self.step(r, d, body, to, end)
        }
    }
    func resourceLoader(_ r: AVAssetResourceLoader, didCancel q0: AVAssetResourceLoadingRequest) { say("cancelled \(q0.dataRequest?.requestedOffset ?? -1)") }
}

/// A tiny local web server: the playlist, and byte ranges of the song.
final class Server: @unchecked Sendable {
    let l: NWListener, limit: Int, q = DispatchQueue(label: "s")
    var port: UInt16 { l.port!.rawValue }
    init(_ limit: Int) { self.limit = limit
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        l = try! NWListener(using: p)
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        l.newConnectionHandler = { [self] c in c.start(queue: q); read(c, Data()) }
        l.start(queue: q); ready.wait()
    }
    func read(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] d, _, done, e in
            guard let d, e == nil else { c.cancel(); return }
            var all = have + d
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { read(c, all); return }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self); all = Data(all[end.upperBound...])
            let path = head.split(separator: " ")[1]
            let range = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("range:") }.map { $0.split(separator: "=")[1].split(separator: "-", omittingEmptySubsequences: false).map { Int($0) } }
            say("GET \(path) \(range.map { "\($0)" } ?? "whole")")
            if path.hasSuffix("m3u8") {
                let b = Data(playlist("audio.m4a").utf8)
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(b.count)\r\n\r\n".utf8) + b, completion: .contentProcessed { _ in }); read(c, all); return
            }
            let a = range?[0] ?? 0, b = (range?[1] ?? orig.count - 1)
            c.send(content: Data("HTTP/1.1 206 Partial Content\r\nContent-Type: audio/mp4\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(a)-\(b)/\(orig.count)\r\nContent-Length: \(b-a+1)\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            body(c, a, b + 1) { self.read(c, all) }
        }
    }
    func body(_ c: NWConnection, _ at: Int, _ end: Int, _ then: @escaping () -> Void) {
        q.asyncAfter(deadline: .now() + 0.1) { [self] in
            if at >= end { then(); return }
            if at >= limit { return }
            let to = min(end, at + 65536, limit)
            c.send(content: orig.subdata(in: at..<to), completion: .contentProcessed { _ in }); body(c, to, end, then)
        }
    }
}

@MainActor func run(_ name: String, _ item: AVPlayerItem, seek: Double? = nil) async {
    t0 = Date(); print("== \(name)")
    let p = AVPlayer(); p.isMuted = true; p.replaceCurrentItem(with: item); p.play()
    var ready = false, moved = false
    while Date().timeIntervalSince(t0) < 6 {
        if !ready, item.status != .unknown { ready = true; say("STATUS \(item.status.rawValue) duration \(item.duration.seconds) error \(String(describing: item.error))")
            if item.status == .failed { break }; p.playImmediately(atRate: 1) }
        if !moved, p.currentTime().seconds > 0.2 { moved = true; say("MOVING")
            if let seek { await p.seek(to: CMTime(seconds: seek, preferredTimescale: 600)); say("SOUGHT \(p.currentTime().seconds)") } }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    say("end: status \(item.status.rawValue) at \(p.currentTime().seconds) waiting \(p.reasonForWaitingToPlay?.rawValue ?? "-") loaded \(item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds })")
    p.replaceCurrentItem(with: nil)
}
func asset(_ l: Loader, _ path: String = "audio.m4a") -> AVPlayerItem {
    let a = AVURLAsset(url: URL(string: "pulse-audio://song/" + path)!); a.resourceLoader.setDelegate(l, queue: l.q); return AVPlayerItem(asset: a)
}
let all = Int.max / 2, cut = 262144
let loaders = [Loader(orig, all, true), Loader(orig, cut, true), Loader(orig, cut, false), Loader(timed, all, true), Loader(timed, cut, true), Loader(orig, cut, true)]
let names = ["A everything arrives", "B cut at 256 KB", "C cut, no ranges", "D length in header, everything", "E length in header, cut"]
for (i, n) in names.enumerated() { await run(n, asset(loaders[i])) }
await run("F playlist through the delegate", asset(loaders[5], "list.m3u8"))
let s1 = Server(cut), s2 = Server(all)
await run("G local playlist, cut", AVPlayerItem(url: URL(string: "http://127.0.0.1:\(s1.port)/list.m3u8")!))
await run("H local playlist, everything, seek 45", AVPlayerItem(url: URL(string: "http://127.0.0.1:\(s2.port)/list.m3u8")!), seek: 45)
