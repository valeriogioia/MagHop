// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// Chats sync on Mac: a check for messages never moves the chats.
@MainActor
struct MacChatsSyncLayoutTests {
    /// The sidebar as the window hosts it.
    private struct Host: View {
        let model: MessengerModel
        @State private var query = ""
        @FocusState private var focused: Bool

        /// The list on its own.
        var body: some View {
            MacChatsSidebar(
                model: model, selection: .constant(nil), query: $query, searchFocused: $focused,
                perform: { _ in }, openMessage: { _, _, _ in }, openSettings: {}
            )
            .environment(\.colorScheme, .light)
        }
    }

    /// Everything below the header, except the refresh control, is drawn with the same pixels
    /// in every phase, at the three widths of the design.
    @Test(arguments: [CGFloat(260), 310, 400])
    func chatsKeepTheirPlace(width: CGFloat) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 9, count: 16)), store: store)
        model.handle(.connection(.connected))
        let sent = Date(timeIntervalSince1970: 1_700_000_000)
        for index in UInt8(1)...4 {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: index, count: 32), source: Data(repeating: index, count: 16),
                sentAt: sent, receivedAt: sent, title: "", content: "Message \(index)", signature: .valid, route: .direct
            )))
        }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: 600), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Host(model: model))
        window.contentView = host
        defer { window.contentView = nil }

        let idle = try await picture(of: host)
        // The first chats are there to compare.
        #expect((200..<330).contains { y in idle.colors(inRow: y, to: Int(width)).count > 1 })
        var labels: [String] = []
        let phases: [(String, InboxSyncState)] = [
            ("checking", .checking), ("receiving", .downloading(completed: 4, total: 7)),
            ("done", .finished(at: Date(), downloaded: 0)), ("failed", .relayUnreachable(retryAt: Date().addingTimeInterval(480))),
        ]
        for (name, state) in phases {
            model.handle(.inboxSync(state))
            // The status of the check shows after 400 ms.
            try await Task.sleep(for: .milliseconds(name == "checking" ? 500 : 0))
            labels.append(model.chatsSyncStatus(now: Date()).label)
            let moved = try await picture(of: host).rows(differingFrom: idle)
            #expect(moved.allSatisfy { $0 < Self.headerEnd }, "\(name) at \(width) pt: \(moved)")
            #expect(name != "checking" || !moved.isEmpty, "the status of the check is drawn")
        }
        #expect(labels == [
            "Connected, checking for messages...", "Connected, receiving 4 of 7", "Connected", "Connected",
        ])
    }

    /// The complete status fits on one line at every width of the sidebar.
    @Test func statusFits() {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        for label in ["Connected, checking for messages...", "Connected, receiving 128 of 256"] {
            let text = (label as NSString).size(withAttributes: [.font: font]).width + 13
            #expect(text <= 310 - 32 - 40)
            #expect(text - 0.12 * Double(label.count) <= 260 - 32 + 10)
        }
    }

    /// Where the header with the status line ends and the search field starts, in points.
    private static let headerEnd = 116

    /// The picture of `view` after its updates settled.
    private func picture(of view: NSView) async throws -> Picture {
        try await Task.sleep(for: .milliseconds(400))
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return Picture(bitmap: bitmap, size: view.bounds.size)
    }

    /// The pixels of the sidebar, addressed in points from the top left.
    @MainActor
    private struct Picture {
        let bitmap: NSBitmapImageRep
        let size: CGSize

        /// The color at a point, as text to compare.
        private func color(_ x: Int, _ y: Int) -> String {
            let scale = CGFloat(bitmap.pixelsWide) / size.width
            return bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.description ?? "none"
        }

        /// The different colors of the row `y`, up to `end`.
        func colors(inRow y: Int, to end: Int) -> Set<String> {
            Set((0..<end).map { color($0, y) })
        }

        /// The rows that differ from `other`, leaving out the refresh control beside the filters.
        func rows(differingFrom other: Picture) -> [Int] {
            (0..<Int(size.height)).filter { y in
                let end = Int(size.width) - ((150..<200).contains(y) ? 48 : 0)
                return (0..<end).contains { color($0, y) != other.color($0, y) }
            }
        }
    }
}
#endif
