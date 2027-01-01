import Testing
import SwiftUI
import UIKit
@testable import Pulse

/// Draws a view in a real window and looks at the pixels.
@MainActor
@Suite("Layout", .serialized)
struct LayoutTests {
    /// How far from the left edge, in points, the first thing that is not background is drawn.
    private func leftEdge(tracks n: Int) async throws -> CGFloat {
        let size = CGSize(width: 390, height: 300)
        let tracks = (0..<n).map { Track(id: "song\($0)", title: "Title \($0)", artist: "Artist", seconds: 100) }
        let player = PlayerModel()
        // inside a List, as on Home
        let page = List { QuickPicksGrid(tracks: tracks).homeRow() }.listStyle(.plain).scrollContentBackground(.hidden).background(Color.black)
            .environment(player).environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: page)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        try await Task.sleep(nanoseconds: 900_000_000)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: f).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        window.isHidden = true
        let cg = try #require(image.cgImage)
        var px = [UInt8](repeating: 0, count: 390 * 300 * 4)
        let ctx = try #require(CGContext(data: &px, width: 390, height: 300, bitsPerComponent: 8, bytesPerRow: 390 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        for x in 0..<390 {
            var lit = 0
            for y in 0..<300 where Int(px[(y * 390 + x) * 4]) + Int(px[(y * 390 + x) * 4 + 1]) + Int(px[(y * 390 + x) * 4 + 2]) > 45 { lit += 1 }
            if lit >= 20 { return CGFloat(x) }
        }
        return 390
    }

    @Test(arguments: [2, 4, 9]) func quickPicksStartAtTheMargin(count: Int) async throws {
        let x = try await leftEdge(tracks: count)
        #expect(abs(x - 20) <= 2, "\(count) songs start at \(x) instead of 20")
    }
}
