import SwiftUI

/// The state behind the search page. Results arrive while you type, nothing needs to be submitted, and there is always
/// something to look at: songs you already have match at once, then suggestions, then YouTube Music's results.
@MainActor
@Observable
final class SearchModel {
    private(set) var results: SearchResults?
    private(set) var resultsFor = ""                  // the text `results` belong to
    private(set) var suggestions: [String] = []
    private(set) var busy = false
    private(set) var failed = false                   // no answer so far; it goes on trying by itself
    private(set) var recents: [String]

    typealias Early = @MainActor (SearchResults) -> Void
    @ObservationIgnored private let find: @MainActor (String, @escaping Early) async throws -> SearchResults
    @ObservationIgnored private let suggest: @MainActor (String) async throws -> [String]
    @ObservationIgnored private let onResults: @MainActor (SearchResults) -> Void
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let pause: UInt64
    @ObservationIgnored private let retries: [UInt64]     // a failed search is tried again by itself before anything is said
    @ObservationIgnored private let later: UInt64         // and after that again and again, this far apart, until there is an answer
    @ObservationIgnored private var typed = ""
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hints: Task<Void, Never>?
    @ObservationIgnored private var cache: [String: SearchResults] = [:]
    @ObservationIgnored private var order: [String] = []

    convenience init(defaults: UserDefaults = .standard, pauseMs: UInt64 = 150, retryMs: [UInt64] = [500, 2000], laterMs: UInt64 = 4000,
                     find: @escaping @MainActor (String) async throws -> SearchResults,
                     suggest: @escaping @MainActor (String) async throws -> [String]) {
        self.init(defaults: defaults, pauseMs: pauseMs, retryMs: retryMs, laterMs: laterMs, search: { q, _ in try await find(q) }, suggest: suggest)
    }

    /// `search` may hand over first results before it returns the complete ones.
    init(defaults: UserDefaults = .standard, pauseMs: UInt64 = 150, retryMs: [UInt64] = [500, 2000], laterMs: UInt64 = 4000,
         search: @escaping @MainActor (String, @escaping Early) async throws -> SearchResults,
         suggest: @escaping @MainActor (String) async throws -> [String],
         onResults: @escaping @MainActor (SearchResults) -> Void = { _ in }) {
        self.defaults = defaults
        self.pause = pauseMs * 1_000_000
        self.retries = retryMs.map { $0 * 1_000_000 }
        self.later = max(1, laterMs) * 1_000_000
        self.find = search
        self.suggest = suggest
        self.onResults = onResults
        recents = (defaults.string(forKey: Self.recentKey) ?? "").split(separator: "|").map(String.init)
    }

    static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func key(_ s: String) -> String { clean(s).lowercased() }

    /// The text in the field changed.
    func type(_ text: String) {
        let q = Self.clean(text)
        guard Self.key(q) != Self.key(typed) else { return }
        typed = q
        work?.cancel()
        hints?.cancel()
        failed = false
        guard !q.isEmpty else { results = nil; resultsFor = ""; suggestions = []; busy = false; return }
        loadSuggestions(q)
        load(q, after: pause)
    }

    /// Return was pressed, or a suggestion chosen: no waiting for a pause in typing.
    func submit(_ text: String) {
        let q = Self.clean(text)
        guard !q.isEmpty else { return }
        remember(q)
        hints?.cancel()
        suggestions = []
        if Self.key(q) == Self.key(typed), Self.key(q) == Self.key(resultsFor), !failed { return }      // already on screen
        typed = q
        load(q, after: 0)
    }

    func retry() { if !typed.isEmpty { load(typed, after: 0) } }

    private func load(_ q: String, after wait: UInt64) {
        work?.cancel()
        failed = false
        if let hit = cache[Self.key(q)] { show(hit, for: q); return }
        busy = true                                    // from the first letter, so the page never goes blank
        work = Task {
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            if Task.isCancelled { return }
            var tries = 0
            while true {
                let wait = tries == 0 ? 0 : tries <= retries.count ? retries[tries - 1] : later
                if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
                if Task.isCancelled { return }
                guard let found = try? await find(q, { [weak self] first in self?.preview(first, for: q) }) else {
                    if Task.isCancelled { return }
                    tries += 1
                    if tries > retries.count, !failed { busy = false; failed = true }      // said, but not given up
                    continue
                }
                if !found.partial { store(found, for: q) }
                if Task.isCancelled { return }         // typing went on; the answer is kept for later
                show(found, for: q)
                return
            }
        }
    }

    /// The first results, while the rest is on its way.
    private func preview(_ r: SearchResults, for q: String) {
        guard Self.key(q) == Self.key(typed), busy || failed, !r.isEmpty else { return }
        results = r
        resultsFor = q
        failed = false
        busy = true
    }

    private func show(_ r: SearchResults, for q: String) {
        results = r
        resultsFor = q
        busy = false
        failed = false
        onResults(r)
    }

    private func store(_ r: SearchResults, for q: String) {
        let k = Self.key(q)
        order.removeAll { $0 == k }
        order.append(k)
        cache[k] = r
        if order.count > 40 { cache[order.removeFirst()] = nil }
    }
    /// Settings that shape the results (videos, explicit versions) changed.
    func forgetResults() { cache = [:]; order = [] }

    private func loadSuggestions(_ q: String) {
        hints = Task {
            try? await Task.sleep(nanoseconds: pause / 3)
            if Task.isCancelled { return }
            guard let s = try? await suggest(q), !Task.isCancelled else { return }
            suggestions = Array(s.filter { Self.key($0) != Self.key(q) }.prefix(6))
        }
    }

    // MARK: recent searches

    private static let recentKey = "recentSearches"

    /// Kept when a search was useful: submitted, or something in it was opened or played.
    func remember(_ text: String) {
        let q = Self.clean(text.replacingOccurrences(of: "|", with: " "))
        guard !q.isEmpty else { return }
        recents = Array(([q] + recents.filter { Self.key($0) != Self.key(q) }).prefix(12))
        saveRecents()
    }
    func forget(_ text: String) { recents.removeAll { $0 == text }; saveRecents() }
    func forgetAll() { recents = []; saveRecents() }
    private func saveRecents() { defaults.set(recents.joined(separator: "|"), forKey: Self.recentKey) }

    /// Songs already in the library that fit what is typed; every word has to start a word of the title or artist.
    static func inLibrary(_ text: String, _ tracks: [Track], limit: Int = 3) -> [Track] {
        func words(_ s: String) -> [String] {
            s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        }
        let wanted = words(text)
        guard !wanted.isEmpty, clean(text).count >= 2 else { return [] }
        var seen = Set<String>(), out: [Track] = []
        for t in tracks where !seen.contains(t.id) {
            let have = words(t.title) + words(t.artist)
            guard wanted.allSatisfy({ w in have.contains { $0.hasPrefix(w) } }) else { continue }
            seen.insert(t.id)
            out.append(t)
            if out.count == limit { break }
        }
        return out
    }
}
