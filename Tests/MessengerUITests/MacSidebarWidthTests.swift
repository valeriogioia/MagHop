// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The width of the chats list in the Mac main window. One test at a time: the windows share the
/// commands of `MacAppState`.
@MainActor
@Suite(.serialized)
struct MacSidebarWidthTests {
    /// The main window with an empty chats list, and its split view.
    @MainActor
    private final class MainWindow {
        let model: MessengerModel
        let host: NSHostingView<MacHomeView>
        private let window: NSWindow
        private let directory: URL

        /// Creates the window at its initial size, without showing it.
        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sidebar-\(UUID().uuidString)")
            let store = try MessengerStore(directory: directory)
            store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "10.0.0.1", port: 4_242), displayName: "Ada"))
            model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: MacLayout.initialWindow),
                styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: MacHomeView(model: model, options: MessengerLaunchOptions()))
            window.contentView = host
        }

        /// Takes the window down and deletes its data.
        func close() {
            window.contentView = nil
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// The list opens at its ideal width, stays within its limits, keeps a width chosen between
    /// them, and hides when its edge is dragged far to the left; the app knows that it is hidden.
    @Test func widthStaysWithinTheLimits() async throws {
        let window = try MainWindow()
        defer { window.close() }
        let host = window.host

        var found: NSSplitView?
        try await settle {
            found = Self.splitView(in: host)
            return found?.arrangedSubviews.first?.frame.width == MacLayout.sidebarIdeal
        }
        let split = try #require(found)
        let list = try #require(split.arrangedSubviews.first)
        let item = try #require((split.delegate as? NSSplitViewController)?.splitViewItems.first)
        #expect(list.frame.width == MacLayout.sidebarIdeal)
        #expect(item.minimumThickness == MacLayout.sidebarMinimum)
        #expect(item.maximumThickness == MacLayout.sidebarMaximum)

        // A chosen width stays, also after the window's content changes.
        split.setPosition(345, ofDividerAt: 0)
        window.model.handle(.connection(.connected))
        try await Task.sleep(for: .milliseconds(200))
        #expect(list.frame.width == 345)
        split.setPosition(700, ofDividerAt: 0)
        try await settle { list.frame.width == MacLayout.sidebarMaximum }
        #expect(list.frame.width == MacLayout.sidebarMaximum)

        split.setPosition(60, ofDividerAt: 0)
        try await settle { item.isCollapsed && !MacAppState.shared.isSidebarShown }
        #expect(item.isCollapsed)
        #expect(!MacAppState.shared.isSidebarShown, "the toggle offers to show the list")
        MacAppState.shared.send(.toggleSidebar)
        try await settle { !item.isCollapsed && list.frame.width >= MacLayout.sidebarMinimum }
        #expect(!item.isCollapsed)
        #expect(list.frame.width >= MacLayout.sidebarMinimum)
    }

    /// A width remembered from an earlier run stays, within the limits; an earlier version could
    /// remember a list narrower than its minimum.
    @Test(arguments: [(168, 260), (189, 260), (345, 345), (600, 400)])
    func rememberedWidth(stored: Int, shown: Int) async throws {
        let window = try MainWindow()
        defer { window.close() }
        try await settle { Self.splitView(in: window.host) != nil }
        let split = try #require(Self.splitView(in: window.host))
        let name = "maghop-test-\(UUID().uuidString)"
        let key = "NSSplitView Subview Frames \(name)"
        UserDefaults.standard.set([
            "0.000000, 0.000000, \(stored).000000, 756.000000, NO, NO", "0.000000, 0.000000, 1240.000000, 756.000000, NO, NO",
        ], forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        split.autosaveName = name
        let list = try #require(split.arrangedSubviews.first)
        try await settle { list.frame.width == CGFloat(shown) }
        #expect(list.frame.width == CGFloat(shown))
        #expect((split.delegate as? NSSplitViewController)?.splitViewItems.first?.isCollapsed == false)
        split.autosaveName = nil
    }

    /// Waits for `condition`, for up to 10 s on a loaded machine; the expectations after it tell
    /// whether it came true.
    private func settle(until condition: () -> Bool) async throws {
        for _ in 1...200 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The first split view under `view`.
    private static func splitView(in view: NSView) -> NSSplitView? {
        (view as? NSSplitView) ?? view.subviews.lazy.compactMap { splitView(in: $0) }.first
    }
}
#endif
