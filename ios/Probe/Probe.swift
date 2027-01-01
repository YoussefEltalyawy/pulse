import AVFoundation

struct StreamInfo { let url: String; let size: Int? }
let orig = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
@MainActor func run(_ name: String, cut: Int, latency: Double, rate: Float = 1, seek: Double? = nil, forward: Double = 0, end: Bool = false) async {
    let t0 = Date(); print("== \(name)")
    @Sendable func say(_ s: String) { print(String(format: "  %6.3f ", Date().timeIntervalSince(t0)) + s) }
    let l = StreamLoader(size: orig.count) { r in
        if r.lowerBound >= cut { try await Task.sleep(nanoseconds: 60_000_000_000) }
        try await Task.sleep(nanoseconds: UInt64(latency * 1e9)); return orig.subdata(in: r.lowerBound..<(r.upperBound + 1)) }
    guard let item = try? await l.makeItem() else { say("NO ITEM"); return }
    say("item \(item.asset)")
    item.preferredForwardBufferDuration = forward
    let p = AVPlayer(); p.isMuted = true; p.replaceCurrentItem(with: item); p.play()
    var ready = false, moved = false
    while Date().timeIntervalSince(t0) < (seek == nil ? 4 : 8) {
        if !ready, item.status != .unknown { ready = true; say("STATUS \(item.status.rawValue) duration \(item.duration.seconds) error \(String(describing: item.error)) empty \(item.isPlaybackBufferEmpty)")
            p.playImmediately(atRate: rate) }
        if !moved, p.currentTime().seconds > 0.05 { moved = true; say("MOVING")
            if let seek { await p.seek(to: CMTime(seconds: seek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); say("SOUGHT \(p.currentTime().seconds)") } }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    say("end: status \(item.status.rawValue) at \(p.currentTime().seconds) rate \(p.rate) loaded \(item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }) errors \(item.errorLog()?.events.count ?? 0)")
    p.replaceCurrentItem(with: nil); l.stop()
}
@main struct Main { static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    await run("everything, 0.15 s a piece", cut: .max, latency: 0.15)
    await run("only the first 128 KB", cut: 131072, latency: 0.15)
    await run("only the first 128 KB, short buffer", cut: 131072, latency: 0.15, forward: 1)
    await run("only the first 192 KB", cut: 196608, latency: 0.15)
    await run("speed 1.5", cut: .max, latency: 0.15, rate: 1.5)
    await run("seek to 45", cut: .max, latency: 0.15, seek: 45)
    await run("seek near the end", cut: .max, latency: 0.15, seek: 57)
} }
