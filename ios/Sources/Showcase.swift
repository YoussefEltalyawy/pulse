#if DEBUG
import Foundation

/// Real songs in the library, for the workflow's screenshots (launched with -pulse-showcase).
enum Showcase {
    private static let songs: [(String, String, String, Int, String)] = [
        ("FrsOnNxIrg8", "God's Plan", "Drake", 199, "9Oe4acEXgmAlCKgcgI6JlSXi2Tj30u6anzvfGBrunGO-fLhBTgzy-ei1ugPJpZDD5ArKFod9H4RTA5g0"),
        ("r5q5Sebo55k", "Wicked Games", "The Weeknd", 325, "etJLNJwsF5bB6b48EI5jN9E15m2ZkdiqWE2qqw7XcBhQJm5TDxW_bpXANrpzmab0GmAUs24EbW4md4p-"),
        ("ahTCY6593HM", "The Resistance", "Drake", 226, "uXJr10BiQzxjWVGhi-fYzFJKqVOj6oy_Zqjm-rIpveDly5YD3kLy40lsr71JnRWCH6wgEgFq7F7KvitB"),
        ("mckg2Eo51Qo", "Virginia Beach", "Drake", 252, "LNtaC8gTrKrnikWZwYenbpcW-1rTN9dOTvislu7UXVJELwo4ZRjrMfSW1ioPwklP5ktl8dgkWcilopNd"),
        ("YZLJ_GWJ5Ag", "Laugh Now Cry Later (feat. Lil Durk)", "Drake", 262, "cdt8oNK_PIVnJ_MUBzNQQEBjdVz3c52cg5bJEKggDdjvxxWifv5YLIJxgbIEUCtYEhqViLHfok5pGVfo"),
        ("B3J6tQTuubc", "Often", "The Weeknd", 250, "t4DZAIFhxwl1Qyt4UevVfFsRFBNUgNykGlm6XEuQj30iJ5j1CmUWSo8cQmYvC3iw9Tr1WHh_QUyMWtI"),
        ("AfRdRXCo3IU", "Jungle", "Drake", 321, "SlmTZt3dmf2H4G92zV34XKiQACYdDKwve16hSMK6UZ63Gas7WGYYoKq6M83KL_MXhA2r8HYLwp4OqZI"),
        ("SS7dwFUNlPE", "Valerie", "The Weeknd", 287, "oPtiqRddUNWudZaG7I-2D2392RK5ceh7OOc3E0RyUZi0RUx5bvb1VWs2P25EMBU5G2ybQLre29G9-8o"),
    ]
    @MainActor static func fill(_ lib: Library) {
        lib.clearHistory()
        lib.clearPlays()
        for (i, s) in songs.enumerated().reversed() {
            let t = Track(id: s.0, title: s.1, artist: s.2, seconds: s.3, thumbnail: URL(string: "https://yt3.googleusercontent.com/\(s.4)=w400-h400-l90-rj"))
            lib.addHistory(t)
            if !lib.likes.contains(where: { $0.id == t.id }) { _ = lib.toggleLike(t) }
            for _ in 0..<(8 - i) { lib.recordPlay(t, seconds: Double(s.3)) }
        }
    }
}
#endif
