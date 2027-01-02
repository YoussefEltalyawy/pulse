import Foundation

/// Two ways to the same answer: the second starts when the first fails or takes too long, and whichever succeeds first counts.
/// It never waits for the loser, which matters because a call into the web view can't be cancelled and may never return.
final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<T, Error>?
    private var jobs: [Task<Void, Never>] = []
    private var ended = false
    private var secondStarted = false
    private var failures = 0
    private var firstError: Error?

    static func run(after patience: Double, _ first: @escaping @Sendable () async throws -> T, else second: @escaping @Sendable () async throws -> T) async throws -> T {
        let r = Race()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                r.lock.withLock { r.waiting = c }
                if Task.isCancelled { r.end(.failure(CancellationError())); return }
                r.add(Task { do { r.end(.success(try await first())) } catch { r.failed(error, main: true); r.startSecond(second) } })
                r.add(Task { try? await Task.sleep(nanoseconds: UInt64(patience * 1e9)); if !Task.isCancelled { r.startSecond(second) } })
            }
        } onCancel: { r.end(.failure(CancellationError())) }
    }
    /// Fails when there is no answer in time.
    static func run(within limit: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let r = Race()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                r.lock.withLock { r.waiting = c }
                if Task.isCancelled { r.end(.failure(CancellationError())); return }
                r.add(Task { do { r.end(.success(try await work())) } catch { r.end(.failure(error)) } })
                r.add(Task { try? await Task.sleep(nanoseconds: UInt64(limit * 1e9)); if !Task.isCancelled { r.end(.failure(URLError(.timedOut))) } })
            }
        } onCancel: { r.end(.failure(CancellationError())) }
    }

    private func add(_ t: Task<Void, Never>) { if lock.withLock({ if !ended { jobs.append(t) }; return ended }) { t.cancel() } }
    private func startSecond(_ second: @escaping @Sendable () async throws -> T) {
        guard lock.withLock({ if secondStarted || ended { return false }; secondStarted = true; return true }) else { return }
        add(Task { do { self.end(.success(try await second())) } catch { self.failed(error, main: false) } })
    }
    private func failed(_ e: Error, main: Bool) {
        let over: Error? = lock.withLock { failures += 1; if main || firstError == nil { firstError = e }; return failures == 2 ? firstError : nil }
        if let over { end(.failure(over)) }
    }
    private func end(_ r: Result<T, Error>) {
        let (c, rest): (CheckedContinuation<T, Error>?, [Task<Void, Never>]) = lock.withLock {
            guard !ended, let c = waiting else { return (nil, []) }
            ended = true
            waiting = nil
            defer { jobs = [] }
            return (c, jobs)
        }
        rest.forEach { $0.cancel() }
        c?.resume(with: r)
    }
}

/// Answers kept between launches, so a page seen before is there at once.
final class Saved: @unchecked Sendable {
    static let pages = Saved("pages")
    private let dir: URL
    private let lock = NSLock()
    private var memory: [String: (data: Data, at: Date)] = [:]
    private var order: [String] = []
    private let queue = DispatchQueue(label: "pulse.saved", qos: .utility)

    init(_ name: String, in base: URL? = nil) {
        let root = base ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        dir = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        queue.asyncAfter(deadline: .now() + 20) { [dir] in             // the oldest go when there are many
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys), files.count > 400 else { return }
            let dated = files.map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) }.sorted { $0.1 > $1.1 }
            for (f, _) in dated.dropFirst(300) { try? FileManager.default.removeItem(at: f) }
        }
    }

    private func file(_ key: String) -> URL {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return dir.appendingPathComponent(String(h, radix: 36) + ".json")
    }
    private struct Box<V: Codable>: Codable { let key: String; let at: Date; let value: V }

    func write<V: Codable & Sendable>(_ value: V, for key: String, at: Date = Date()) {
        guard let d = try? JSONEncoder().encode(Box(key: key, at: at, value: value)) else { return }
        keep(d, key, at)
        let f = file(key)
        queue.async { try? d.write(to: f, options: .atomic) }
    }
    /// Waits until everything is on the disk.
    func settle() { queue.sync {} }
    private func keep(_ d: Data, _ key: String, _ at: Date) {
        lock.withLock {
            memory[key] = (d, at)
            order.removeAll { $0 == key }
            order.append(key)
            if order.count > 60 { memory[order.removeFirst()] = nil }
        }
    }
    /// From memory, or the disk. A page is some 20 KB, so this takes a millisecond or two.
    func read<V: Codable>(_ key: String, as: V.Type = V.self) -> (value: V, at: Date)? {
        let d = lock.withLock { memory[key]?.data } ?? (try? Data(contentsOf: file(key)))
        guard let d, let b = try? JSONDecoder().decode(Box<V>.self, from: d), b.key == key else { return nil }
        return (b.value, b.at)
    }
}
