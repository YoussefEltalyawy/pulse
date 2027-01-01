import AVFoundation

struct StreamInfo { let url: String; let size: Int? }
let orig = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
@MainActor func run(_ name: String, cut: Int, latency: Double, rate: Float = 1, seek: Double? = nil, forward: Double = 0, algo: AVAudioTimePitchAlgorithm? = nil, whole: Bool = false, later: Float? = nil, viaDefault: Bool = false) async {
    let t0 = Date(); print("== \(name)")
    @Sendable func say(_ s: String) { print(String(format: "  %6.3f ", Date().timeIntervalSince(t0)) + s) }
    let l = StreamLoader(size: orig.count) { r in
        if r.lowerBound >= cut { try await Task.sleep(nanoseconds: 60_000_000_000) }
        try await Task.sleep(nanoseconds: UInt64(latency * 1e9)); return orig.subdata(in: r.lowerBound..<(r.upperBound + 1)) }
    guard let item = whole ? l.wholeFileItem() : try? await l.makeItem() else { say("NO ITEM"); return }
    say("item \(item.asset)")
    item.preferredForwardBufferDuration = forward
    if let algo { item.audioTimePitchAlgorithm = algo }
    let p = AVPlayer(); p.isMuted = true; if viaDefault { p.defaultRate = rate }; p.replaceCurrentItem(with: item); p.play()
    var ready = false, moved = false
    while Date().timeIntervalSince(t0) < (seek == nil ? 4 : 8) {
        if !ready, item.status != .unknown { ready = true; say("STATUS \(item.status.rawValue) duration \(item.duration.seconds) error \(String(describing: item.error)) empty \(item.isPlaybackBufferEmpty)")
            item.preferredForwardBufferDuration = 0; if !viaDefault { p.playImmediately(atRate: rate) } }
        if !moved, p.currentTime().seconds > 0.05 { moved = true; say("MOVING"); if let later { p.rate = later }
            if let seek { await p.seek(to: CMTime(seconds: seek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); say("SOUGHT \(p.currentTime().seconds)") } }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    say("end: status \(item.status.rawValue) at \(p.currentTime().seconds) rate \(p.rate) loaded \(item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }) errors \(item.errorLog()?.events.count ?? 0)")
    p.replaceCurrentItem(with: nil); l.stop()
}
@main struct Main { static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    for n in 1...3 { await run("short buffer, then normal \(n)", cut: .max, latency: 0.15, forward: 1) }
    await run("1.5 whole file", cut: .max, latency: 0.1, rate: 1.5, whole: true)
    await run("1.5 playlist", cut: .max, latency: 0.1, rate: 1.5)
    await run("1.5 playlist timeDomain", cut: .max, latency: 0.1, rate: 1.5, algo: .timeDomain)
    await run("1.5 playlist spectral", cut: .max, latency: 0.1, rate: 1.5, algo: .spectral)
    await run("1.5 playlist varispeed", cut: .max, latency: 0.1, rate: 1.5, algo: .varispeed)
    await run("1.5 once moving", cut: .max, latency: 0.1, later: 1.5)
    await run("1.5 once moving, timeDomain", cut: .max, latency: 0.1, algo: .timeDomain, later: 1.5)
    await run("1.5 by default rate", cut: .max, latency: 0.1, rate: 1.5, viaDefault: true)
} }
