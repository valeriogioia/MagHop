// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// Chats sync on iPhone and iPad: a check for messages never moves the chats. The screen is the
/// one of the phones and tablets, drawn here in a window that is never shown.
@MainActor
struct MobileChatsSyncLayoutTests {
    /// A width of the chats with the window layout around them.
    struct Screen: CustomTestStringConvertible, Sendable {
        let name: String
        let width: CGFloat
        var layout: WindowLayout?
        var textSize = DynamicTypeSize.large

        /// The name in the results.
        var testDescription: String { name }

        static let all = [
            Screen(name: "iPhone", width: 393),
            Screen(name: "narrow iPhone", width: 320),
            Screen(name: "iPhone, accessibility text", width: 393, textSize: .accessibility3),
            Screen(name: "iPad sidebar", width: 322, layout: .columns),
            Screen(name: "narrow iPad window", width: 507, layout: .stack),
        ]
    }

    /// Everything outside the status line, the refresh button and the capsule of the result is
    /// drawn with the same pixels in every phase.
    @Test(arguments: Screen.all)
    func chatsKeepTheirPlace(screen: Screen) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        let host = NSHostingView(rootView: NavigationStack { ChatsView(model: model) { _ in } }
            .environment(\.windowLayout, screen.layout)
            .environment(\.dynamicTypeSize, screen.textSize)
            .environment(\.colorScheme, .light))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: screen.width, height: 800), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        model.handle(.connection(.connected))
        for peer in UInt8(1)...4 {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(peer) * 60)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: peer, count: 32), source: Data(repeating: peer, count: 16),
                sentAt: sent, receivedAt: sent, title: "", content: "Message \(peer)", signature: .valid, route: .direct
            )))
        }

        let idle = try await picture(of: host)
        _ = await model.retryInboxSync()
        let phases: [(String, InboxSyncState?)] = [
            ("asked for", nil), ("checking", .checking), ("receiving", .downloading(completed: 4, total: 7)),
            ("done", .finished(at: Date(), downloaded: 0)),
        ]
        var statusRows: Set<Int> = []
        for (name, state) in phases {
            if let state { model.handle(.inboxSync(state)) }
            let changed = try await picture(of: host).points(differingFrom: idle)
            #expect(!changed.isEmpty, "\(name) is drawn")
            // The status line is the first thing that changes; the rest of the header and the
            // chats do not, up to the capsule at the end of the list.
            let status = changed.filter { $0.y < 200 && !(screen.layout == .columns && $0.x > screen.width - 64) }
            if name != "done" {
                #expect(!status.isEmpty, "\(name) shows in the status line")
                statusRows.formUnion(status.map { Int($0.y) })
            }
            let others = changed.filter { point in
                !status.contains(point) && point.y < 640 && !(screen.layout == .columns && point.x > screen.width - 64)
            }
            #expect(others.isEmpty, "\(name): \(others.count) points moved, first \(String(describing: others.first))")
        }
        // One line of text, as tall in every phase.
        let height = (statusRows.max() ?? 0) - (statusRows.min() ?? 0)
        #expect(height < (screen.textSize.isAccessibilitySize ? 34 : 18), "the status takes \(height) pt")
    }

    /// The picture of `view` after its updates settled.
    private func picture(of view: NSView) async throws -> Picture {
        try await Task.sleep(for: .milliseconds(500))
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return Picture(bitmap: bitmap, size: view.bounds.size)
    }

    /// The pixels of the screen, addressed in points from the top left. They are compared as bytes,
    /// so that the main thread stays free for the other tests that draw views.
    @MainActor
    private struct Picture {
        let bitmap: NSBitmapImageRep
        let size: CGSize

        /// The points that differ from `other`.
        func points(differingFrom other: Picture) -> Set<CGPoint> {
            guard let bytes = bitmap.bitmapData, let otherBytes = other.bitmap.bitmapData,
                  bitmap.bytesPerRow == other.bitmap.bytesPerRow, bitmap.pixelsHigh == other.bitmap.pixelsHigh else {
                Issue.record("The pictures have different sizes")
                return []
            }
            let scale = bitmap.pixelsWide / Int(size.width)
            let pixel = bitmap.bitsPerPixel / 8
            var points: Set<CGPoint> = []
            for y in 0..<Int(size.height) {
                let row = y * scale * bitmap.bytesPerRow
                for x in 0..<Int(size.width) {
                    let offset = row + x * scale * pixel
                    if memcmp(bytes + offset, otherBytes + offset, pixel) != 0 {
                        points.insert(CGPoint(x: x, y: y))
                    }
                }
            }
            return points
        }
    }
}
#endif
