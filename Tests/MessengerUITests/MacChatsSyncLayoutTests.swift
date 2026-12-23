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
    /// A connected model with chats, and its sidebar in a window that is never shown.
    @MainActor
    private final class Sidebar {
        let model: MessengerModel
        let host: NSHostingView<Host>
        private let directory: URL
        private let window: NSWindow

        /// Creates the chats of `chats` peers, the last one newest.
        init(width: CGFloat, chats: UInt8) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sync-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            host = NSHostingView(rootView: Host(model: model))
            window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: width, height: 600), styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            model.handle(.connection(.connected))
            for peer in 1...chats {
                receive(from: peer, number: peer)
            }
        }

        /// Receives message `number` from a peer, sent `number` minutes after the first.
        func receive(from peer: UInt8, number: UInt8) {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(number) * 60)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: number, count: 32), source: Data(repeating: peer, count: 16),
                sentAt: sent, receivedAt: sent, title: "", content: "Message \(number)", signature: .valid, route: .direct
            )))
        }

        /// Takes the sidebar down and deletes its data.
        func close() {
            window.contentView = nil
            try? FileManager.default.removeItem(at: directory)
        }
    }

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
        let sidebar = try Sidebar(width: width, chats: 4)
        defer { sidebar.close() }
        let (model, host) = (sidebar.model, sidebar.host)

        let idle = try await picture(of: host)
        // The first chats are there to compare.
        #expect((200..<330).contains { y in idle.colors(inRow: y, to: Int(width)).count > 1 })
        var labels: [String] = []
        var shown = idle
        let phases: [(String, InboxSyncState)] = [
            ("checking", .checking), ("receiving", .transferring(completed: 4, total: 7, batch: 1, fraction: 0.42)),
            ("done", .finished(at: Date(), downloaded: 0)), ("failed", .relayUnreachable(retryAt: Date().addingTimeInterval(480))),
        ]
        for (name, state) in phases {
            model.handle(.inboxSync(state))
            // The status of the check shows after 400 ms.
            try await Task.sleep(for: .milliseconds(name == "checking" ? 500 : 0))
            labels.append(model.chatsSyncStatus(now: Date()).label)
            // Each phase looks different from the one before.
            shown = try await picture(of: host, changedFrom: shown)
            let moved = shown.rows(differingFrom: idle)
            #expect(moved.allSatisfy { $0 < Self.headerEnd }, "\(name) at \(width) pt: \(moved)")
            #expect(name != "checking" || !moved.isEmpty, "the status of the check is drawn")
        }
        #expect(labels == [
            "Connected, checking for messages...", "Connected, receiving 4 of 7", "Connected", "Connected",
        ])
    }

    /// Messages that arrive while the list is scrolled keep the chats being read in place; at the
    /// top the newest chat shows.
    @Test func arrivalsKeepTheReadingPlace() async throws {
        let sidebar = try Sidebar(width: 310, chats: 30)
        defer { sidebar.close() }
        let top = try await picture(of: sidebar.host)
        let scroll = try #require(Self.scrollView(in: sidebar.host))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 630))
        scroll.reflectScrolledClipView(scroll.contentView)
        let before = try await picture(of: sidebar.host, changedFrom: top)
        let offset = scroll.contentView.bounds.minY
        sidebar.receive(from: 1, number: 100)
        // The list makes up for the chat that moved to the top: the offset changes, the chats do not.
        try await settle(sidebar.host) { scroll.contentView.bounds.minY != offset }
        let moved = try await picture(of: sidebar.host).rows(differingFrom: before).filter { (200..<540).contains($0) }
        #expect(moved.isEmpty, "\(moved.count) rows moved, offset \(scroll.contentView.bounds.minY)")

        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        let topAgain = try await picture(of: sidebar.host, changedFrom: before)
        sidebar.receive(from: 2, number: 101)
        _ = try await picture(of: sidebar.host, changedFrom: topAgain)
        #expect(scroll.contentView.bounds.minY <= 0)
    }

    /// The first vertical scroll view under `view`.
    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, (scroll.documentView?.frame.height ?? 0) > 600 { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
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

    /// Lets the updates of `view` run until `condition`, for up to 30 s on a loaded machine; the
    /// expectations after it tell whether it came true.
    private func settle(_ view: NSView, until condition: () throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition(), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    /// The picture of `view` after its updates settled: the same for 400 ms in a row, over at
    /// least 10 looks, and different from `previous` when an update is known to come.
    private func picture(of view: NSView, changedFrom previous: Picture? = nil) async throws -> Picture {
        var latest = try draw(view)
        if let previous {
            try await settle(view) {
                latest = try draw(view)
                return latest.bytes != previous.bytes
            }
        }
        let deadline = Date().addingTimeInterval(30)
        var since = Date(), looks = 0
        while Date().timeIntervalSince(since) < 0.4 || looks < 10, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
            let next = try draw(view)
            looks += 1
            if next.bytes != latest.bytes {
                (latest, since, looks) = (next, Date(), 0)
            }
        }
        return latest
    }

    /// The picture of `view` as it is now.
    private func draw(_ view: NSView) throws -> Picture {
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

        /// The pixels, to compare whole pictures.
        var bytes: Data {
            bitmap.bitmapData.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.pixelsHigh) } ?? Data()
        }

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
