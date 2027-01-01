// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS) && DEBUG
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The rows of Connection at the end of the first setup on the Mac: they end the setup and open their
/// screen in the Connection sheet over the chats.
@Suite("Rows at the end of the Mac setup", .serialized)
@MainActor
struct MacSetupRouteTests {
    /// A window that may stay outside every display: a sheet opens only over a window that is ordered in,
    /// and this one is never seen. macOS places the sheet on a display all the same, so the test makes it
    /// transparent as soon as it is there.
    private final class FarWindow: NSWindow {
        /// Keeps the place the test chose.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// A pressed row opens its screen with Back to Connection; the activity log is there only with a radio,
    /// where the setup has the regular Connection of the Mac.
    @Test(arguments: [(row: "Offline delivery", hasRadio: false), (row: "Offline delivery", hasRadio: true), (row: "Activity log", hasRadio: true)])
    func opensTheScreen(row: String, hasRadio: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-setup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "192.0.2.10", port: 4_242), displayName: "Maya"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        // The rows show while nothing is connected yet; then the setup ends by itself.
        if hasRadio { model.radio = RadioBoard.firstFailed.radio() }
        model.handle(.connection(.connecting))
        var options = MessengerLaunchOptions()
        options.screen = "setup"
        let window = FarWindow(
            contentRect: CGRect(origin: .zero, size: MacLayout.initialWindow), styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MacHomeView(model: model, options: options))
        window.alphaValue = 0
        window.orderFrontRegardless()
        // Only now: a new window is placed on a display.
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.contentView = nil
            window.orderOut(nil)
            MacAppState.shared.model = nil
        }

        let button = try #require(try await element(row, in: { window }), "the row shows at the end of the setup")
        #expect(window.attachedSheet == nil)
        #expect(!NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "\(window.frame)")
        _ = button.accessibilityPerformPress?()
        // Only the pushed screens have a Back button.
        #expect(try await element("Back", in: { window.attachedSheet }) != nil, "the sheet opens at the screen of the row")
        #expect(try await element(row, in: { window.attachedSheet }) != nil)
        #expect(try await element("Open chats", in: { window }, tries: 1) == nil, "the setup is over")
        #expect(!MacAppState.shared.isOnboarding)
    }

    /// The first element in a window whose spoken label starts with `label`; nil while there is none.
    private func element(_ label: String, in window: () -> NSWindow?, tries: Int = 60) async throws -> AnyObject? {
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        // The elements of SwiftUI answer the accessibility methods without declaring the protocol.
        func find(in element: AnyObject) -> AnyObject? {
            if element.accessibilityLabel?()?.hasPrefix(label) == true { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let found = find(in: child as AnyObject) { return found }
            }
            return nil
        }
        for _ in 0..<tries {
            NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
            window()?.alphaValue = 0
            if let content = window()?.contentView {
                content.layoutSubtreeIfNeeded()
                if let found = find(in: content) { return found }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}
#endif
