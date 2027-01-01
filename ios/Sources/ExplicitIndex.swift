import Foundation

/// What is already known about explicit versions: for a song that is not marked explicit, the explicit copy that stands in
/// for it, or that there is none. Kept between launches, so each song is looked up once rather than at every start.
@MainActor
final class ExplicitIndex {
    private struct Entry: Codable { var song: Track?; var at: Date }
    private var entries: [String: Entry] = [:]
    private let file: URL
    private var saving = false
    private static let keep: TimeInterval = 90 * 86_400             // look again after a while: new versions do appear

    init(file: URL? = nil) {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        self.file = file ?? base.appendingPathComponent("explicit-versions.json")
        if let d = try? Data(contentsOf: self.file), let e = try? JSONDecoder().decode([String: Entry].self, from: d) {
            let old = Date().addingTimeInterval(-Self.keep)
            entries = e.filter { $0.value.at > old }
        }
    }

    func checked(_ id: String) -> Bool { entries[id] != nil }
    func version(of id: String) -> Track? { entries[id]?.song }

    func set(_ id: String, _ song: Track?) {
        entries[id] = Entry(song: song, at: Date())
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            saving = false
            writeNow()
        }
    }
    func writeNow() { if let d = try? JSONEncoder().encode(entries) { try? d.write(to: file, options: .atomic) } }
}

@MainActor private final class AnsweredOnce { var done = false }

/// The result of `work`, or nil when it takes longer than `seconds`. The work itself carries on; nobody waits for it.
@MainActor
func within<T: Sendable>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
    let once = AnsweredOnce()
    return await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
        Task { @MainActor in
            let v = await work()
            if !once.done { once.done = true; c.resume(returning: v) }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !once.done { once.done = true; c.resume(returning: nil) }
        }
    }
}
