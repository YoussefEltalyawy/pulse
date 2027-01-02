import SwiftUI
import ImageIO

/// Decoded covers kept in memory, so scrolling a list shows them at once instead of reloading them every time a row comes back.
/// Downloads go through their own session with a large disk cache, identical requests share one download, and pictures are
/// decoded straight to the size they are drawn at (much faster than decoding the full image and scaling it).
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    private let cache = NSCache<NSURL, UIImage>()
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var anySize: [String: NSURL] = [:]            // the last loaded size of each picture
    private let session: URLSession

    private init() {
        cache.totalCostLimit = 120 << 20
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 600 << 20, diskPath: "covers")
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.timeoutIntervalForRequest = 20
        session = URLSession(configuration: cfg)
    }

    /// A cached image is only a hit when it is at least about as large as the caller needs.
    /// Otherwise a small row thumbnail could be reused, blurry, on the full-screen Now Playing cover.
    func image(_ url: URL, maxPixels: CGFloat = 0) -> UIImage? {
        guard let img = cache.object(forKey: url as NSURL) else { return nil }
        guard maxPixels > 0 else { return img }
        let pixels = max(img.size.width * img.scale, img.size.height * img.scale)
        return pixels + 8 >= maxPixels ? img : nil
    }
    /// The same picture at another size, to show until the right one is there.
    func standIn(for url: URL) -> UIImage? {
        guard let k = CachedImage.picture(url), let u = lock.withLock({ anySize[k] }) else { return nil }
        return cache.object(forKey: u)
    }
    func invalidate(_ url: URL) { cache.removeObject(forKey: url as NSURL) }

    /// From memory, or downloaded and decoded off the main thread. `maxPixels` is the longest side to decode to.
    func load(_ url: URL, maxPixels: CGFloat = 600) async -> UIImage? {
        if let hit = image(url, maxPixels: maxPixels) { return hit }
        let requestKey = url.absoluteString + "#" + String(Int(maxPixels))
        if let running = lock.withLock({ inFlight[requestKey] }) { return await running.value }
        let session = self.session
        let job = Task.detached(priority: .userInitiated) { () -> UIImage? in
            if url.isFileURL { return (try? Data(contentsOf: url)).flatMap { Self.decode($0, maxPixels: maxPixels) } }
            for wait in [0, 1, 3] as [UInt64] {                        // a dropped connection or a busy server: try again
                if wait > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }
                guard let (data, resp) = try? await session.data(from: url) else { continue }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if code == 404 || code == 410 { return nil }
                if code < 400, let img = Self.decode(data, maxPixels: maxPixels) { return img }
                session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
            }
            return nil
        }
        lock.withLock { inFlight[requestKey] = job }
        let img = await job.value
        lock.withLock { inFlight[requestKey] = nil }
        if let img, let k = CachedImage.picture(url) { lock.withLock { if anySize.count > 3000 { anySize = [:] }; anySize[k] = url as NSURL } }
        if let img { cache.setObject(img, forKey: url as NSURL, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4)) }
        return img
    }

    /// Starts loading covers that are about to scroll into view.
    func prefetch(_ urls: [URL], maxPixels: CGFloat = 300) {
        for u in urls.prefix(24) where image(u, maxPixels: maxPixels) == nil {
            Task(priority: .utility) { _ = await load(u, maxPixels: maxPixels) }
        }
    }

    private static func decode(_ data: Data, maxPixels: CGFloat) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else { return UIImage(data: data) }
        let thumb = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixels),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

/// A remote image that fills its frame. It is shown immediately when it is already cached, and fades in otherwise.
struct CachedImage: View {
    let url: URL?
    var maxPixels: CGFloat = 600
    @State private var img: UIImage?
    @State private var shown: URL?                 // what `img` is a picture of

    init(url: URL?, maxPixels: CGFloat = 600) {
        self.url = url
        self.maxPixels = maxPixels
        let cached = url.flatMap { ImageCache.shared.image($0, maxPixels: maxPixels) }
        let other = cached == nil ? url.flatMap { ImageCache.shared.standIn(for: $0) } : nil
        _img = State(initialValue: cached ?? other)
        _shown = State(initialValue: cached == nil && other == nil ? nil : url)
    }

    var body: some View {
        ZStack {
            if let img = img {
                Image(uiImage: img).resizable().scaledToFill().transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            guard let u = url else { img = nil; shown = nil; return }
            if let c = ImageCache.shared.image(u, maxPixels: maxPixels) { img = c; shown = u; return }
            // a row that now shows something else must not keep the last picture up while the new one loads;
            // another size of the same picture may
            if Self.picture(shown) != Self.picture(u) { img = ImageCache.shared.standIn(for: u); shown = img == nil ? nil : u }
            guard let loaded = await ImageCache.shared.load(u, maxPixels: maxPixels), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { img = loaded; shown = u }
        }
    }
}

extension CachedImage {
    /// An image address without its size, so two sizes of one picture count as the same.
    nonisolated static func picture(_ u: URL?) -> String? { u?.absoluteString.replacingOccurrences(of: "=w\\d+-h\\d+.*$", with: "", options: .regularExpression) }
}

/// The gear that opens Settings. It sits in the top bar of every tab so it is always in reach.
struct SettingsButton: View {
    @Environment(PlayerModel.self) private var player
    @Environment(EngineHost.self) private var engine
    @Environment(PulseAccountStore.self) private var sync
    @State private var show = false

    var body: some View {
        Button { show = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .sheet(isPresented: $show) { SettingsView().environment(player).environment(engine).environment(sync) }
    }
}
