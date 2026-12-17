import Foundation

struct SongQuery: Equatable {
    let title: String
    let artist: String
    var seconds: Int? = nil
    var explicit: Bool? = nil

    var text: String { [title, artist].filter { !$0.isEmpty }.joined(separator: " ") }

    /// A less cluttered search form without "(feat. …)" / bracketed version text. YouTube sometimes
    /// treats the long form as a different clean edit, while this form finds the main album version.
    var alternateText: String {
        let t = title.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return [t, artist].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Turns pasted text (one song per line, or a CSV exported from another app) into search queries.
enum ListParser {
    /// One CSV line to cells, honouring "quoted, values".
    static func cells(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quoted = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { cur.append("\""); i += 1 } else { quoted = false }
                } else { cur.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { out.append(cur); cur = "" }
            else { cur.append(c) }
            i += 1
        }
        out.append(cur)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Pasted text to structured title/artist queries: plain lines, or the title and artist columns of a CSV.
    static func parseDetailed(_ raw: String) -> [SongQuery] {
        let lines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return [] }
        let head = cells(first).map { $0.lowercased() }
        if head.count > 1, let ti = head.firstIndex(where: { ["track", "song", "title", "track name", "song name"].contains($0) }) {
            let ai = head.firstIndex(where: { $0.contains("artist") })
            return lines.dropFirst().compactMap { l in
                let c = cells(l)
                guard ti < c.count else { return nil }
                let artist = ai.flatMap { $0 < c.count ? c[$0].components(separatedBy: CharacterSet(charactersIn: ";|")).first : nil } ?? ""
                let title = c[ti].trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? nil : SongQuery(title: title, artist: artist.trimmingCharacters(in: .whitespaces))
            }
        }
        var seen = Set<String>()
        return lines.compactMap { l in
            var s = l.replacingOccurrences(of: "^\\s*\\d+[.)]\\s*", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            var title = s
            var artist = ""
            if let r = try? NSRegularExpression(pattern: "\\s+[-–—]\\s+"),
               let match = r.matches(in: s, range: NSRange(s.startIndex..., in: s)).last,
               let split = Range(match.range, in: s) {
                title = String(s[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
                artist = String(s[split.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            let q = SongQuery(title: title, artist: artist)
            guard !q.title.isEmpty, seen.insert(q.text).inserted else { return nil }
            return q
        }
    }

    /// Pasted text to search queries: plain lines, or the title and artist columns of a CSV.
    static func parse(_ raw: String) -> [String] { parseDetailed(raw).map { $0.text } }
}
