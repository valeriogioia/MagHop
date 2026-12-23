// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The width of the chats list in the Mac main window.
@MainActor
struct MacSidebarWidthTests {
    /// The list opens at its ideal width, stays within its limits, keeps a width chosen between
    /// them, and hides when its edge is dragged far to the left; the app knows that it is hidden.
    @Test func widthStaysWithinTheLimits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sidebar-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "10.0.0.1", port: 4_242), displayName: "Ada"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: MacLayout.initialWindow), styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: MacHomeView(model: model, options: MessengerLaunchOptions()))
        window.contentView = host
        defer { window.contentView = nil }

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
        model.handle(.connection(.connected))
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
