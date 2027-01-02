import Foundation

/// A JSON reader for YouTube's answers. They run to half a megabyte, most of it menus and tracking, and Foundation turns all
/// of it into objects. This one skips those parts while reading, and makes a string only when it is asked for.
struct J {
    final class Text: @unchecked Sendable { let bytes: [UInt8]; init(_ b: [UInt8]) { bytes = b } }
    indirect enum Node { case object([(key: UInt64, value: Node)]), array([Node]), string(Int, Int, escaped: Bool), other, null }

    let node: Node?
    private let text: Text
    private static let nothing = Text([])
    init(_ n: Node?, _ t: Text? = nil) { node = n; text = t ?? Self.nothing }
    static let none = J(nil)

    init?(_ data: Data) {
        let t = Text([UInt8](data))
        let root: Node? = t.bytes.withUnsafeBufferPointer { b in
            var r = Reader(b: b)
            guard let n = r.value(0) else { return nil }
            r.space()
            return r.i == b.count ? n : nil
        }
        guard let root, case .object = root else { return nil }
        self.init(root, t)
    }

    /// The same text with another shape around it.
    func made(_ n: Node) -> J { J(n, text) }
    static func object(_ pairs: [(String, J)]) -> Node { .object(pairs.compactMap { p in p.1.node.map { (Self.key(p.0), $0) } }) }

    subscript(_ k: String) -> J {
        guard case .object(let o)? = node else { return J(nil, text) }
        let h = Self.key(k)
        return J(o.first { $0.key == h }?.value, text)
    }
    subscript(_ i: Int) -> J { if case .array(let a)? = node, a.indices.contains(i) { return J(a[i], text) }; return J(nil, text) }
    var list: [J] { if case .array(let a)? = node { return a.map { J($0, text) } }; return [] }
    var exists: Bool { switch node { case nil, .null?: return false; default: return true } }
    var string: String? {
        guard case .string(let a, let b, let escaped)? = node else { return nil }
        if !escaped { return String(decoding: text.bytes[a..<b], as: UTF8.self) }
        return try? JSONDecoder().decode([String].self, from: Data([0x5b, 0x22] + text.bytes[a..<b] + [0x22, 0x5d])).first
    }
    /// The text of { runs: [{ text }] } or { simpleText }.
    var words: String { self["runs"].exists ? self["runs"].list.compactMap { $0["text"].string }.joined() : self["simpleText"].string ?? "" }
    /// The address of the largest picture.
    var picture: String? { self["thumbnails"].list.last?["url"].string }
    var browseId: String { self["navigationEndpoint"]["browseEndpoint"]["browseId"].string ?? "" }

    /// Every value stored under `key`, anywhere below, in order.
    func all(_ key: String) -> [J] {
        guard let node else { return [] }
        var out: [J] = []
        walk(node, Self.key(key), &out)
        return out
    }
    private func walk(_ n: Node, _ h: UInt64, _ out: inout [J]) {
        switch n {
        case .array(let a): for x in a { walk(x, h, &out) }
        case .object(let o): for (k, x) in o { if k == h { out.append(J(x, text)) } else { walk(x, h, &out) } }
        default: break
        }
    }

    private static func key(_ s: String) -> UInt64 {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return h
    }
    private static let skipped: Set<UInt64> = Set(["menu", "trackingParams", "clickTrackingParams", "responseContext", "frameworkUpdates", "loggingContext", "accessibility", "accessibilityData", "microformat", "serviceEndpoints"].map(key))

    private struct Reader {
        let b: UnsafeBufferPointer<UInt8>
        var i = 0

        mutating func space() { while i < b.count, b[i] == 0x20 || b[i] == 0x0a || b[i] == 0x0d || b[i] == 0x09 { i += 1 } }

        mutating func value(_ depth: Int) -> Node? {
            space()
            guard i < b.count, depth < 400 else { return nil }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var out: [(key: UInt64, value: Node)] = []
                space()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(out) }
                while true {
                    space()
                    guard i < b.count, b[i] == 0x22, let (s, e, _) = quoted() else { return nil }
                    var h: UInt64 = 14_695_981_039_346_656_037
                    for k in s..<e { h = (h ^ UInt64(b[k])) &* 1_099_511_628_211 }
                    space()
                    guard i < b.count, b[i] == UInt8(ascii: ":") else { return nil }
                    i += 1
                    if J.skipped.contains(h) { guard skip() else { return nil } } else {
                        guard let v = value(depth + 1) else { return nil }
                        out.append((h, v))
                    }
                    space()
                    guard i < b.count else { return nil }
                    i += 1
                    if b[i - 1] == UInt8(ascii: "}") { return .object(out) }
                    if b[i - 1] != UInt8(ascii: ",") { return nil }
                }
            case UInt8(ascii: "["):
                i += 1
                var out: [Node] = []
                space()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(out) }
                while true {
                    guard let v = value(depth + 1) else { return nil }
                    out.append(v)
                    space()
                    guard i < b.count else { return nil }
                    i += 1
                    if b[i - 1] == UInt8(ascii: "]") { return .array(out) }
                    if b[i - 1] != UInt8(ascii: ",") { return nil }
                }
            case 0x22:
                guard let (s, e, x) = quoted() else { return nil }
                return .string(s, e, escaped: x)
            default:
                let from = i
                while i < b.count, b[i] != UInt8(ascii: ","), b[i] != UInt8(ascii: "}"), b[i] != UInt8(ascii: "]"), b[i] > 0x20 { i += 1 }
                let c = b[from]
                guard i > from, c == UInt8(ascii: "-") || (0x30...0x39).contains(c) || c == UInt8(ascii: "t") || c == UInt8(ascii: "f") || c == UInt8(ascii: "n") else { return nil }
                return c == UInt8(ascii: "n") ? .null : .other
            }
        }

        /// Standing on the opening quote: where the text starts and ends, and whether it has escapes.
        private mutating func quoted() -> (Int, Int, Bool)? {
            i += 1
            let s = i
            var escaped = false
            while i < b.count {
                if b[i] == 0x22 { i += 1; return (s, i - 1, escaped) }
                if b[i] == 0x5c { escaped = true; i += 1 }
                i += 1
            }
            return nil
        }

        /// Passes over a value without keeping anything.
        private mutating func skip() -> Bool {
            space()
            guard i < b.count else { return false }
            if b[i] == 0x22 { return quoted() != nil }
            guard b[i] == UInt8(ascii: "{") || b[i] == UInt8(ascii: "[") else { return value(0) != nil }
            var open = 0
            while i < b.count {
                switch b[i] {
                case 0x22: if quoted() == nil { return false }; continue
                case UInt8(ascii: "{"), UInt8(ascii: "["): open += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"): open -= 1; if open == 0 { i += 1; return true }
                default: break
                }
                i += 1
            }
            return false
        }
    }
}
