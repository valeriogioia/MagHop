// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import Testing

/// The window of the video player on the Mac: it closes with App Lock, and it never passes for the
/// conversation.
@Suite(.serialized)
@MainActor
struct MacVideoWindowTests {
    /// Opens a video of a draft in the window; its file need not exist, as nothing plays.
    private func openVideo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        let facts = VideoFacts(
            duration: 18, geometry: PhotoGeometry(pixelWidth: 1280, pixelHeight: 720, orientation: 1),
            hasAudio: true, hasCaptions: false, size: 900
        )
        let source = VideoSource(url: directory.appendingPathComponent("none.mov"), name: "Lake trail.mov", facts: facts)
        VideoWindow.open(VideoPlayback(source), model: model, showInChat: nil)
    }

    @Test("The lock closes the video, and so does the cover once another app is in front")
    func closesWithLock() throws {
        _ = NSApplication.shared
        for (shield, isActive, closes) in [
            (AppLockGuard.Shield.lockScreen, true, true), (.lockScreen, false, true),
            (.cover, false, true), (.cover, true, false), (.none, false, false),
        ] {
            try openVideo()
            #expect(VideoWindow.isOpen)
            AppLockGuard.closeViewers(for: shield, isActive: isActive)
            #expect(VideoWindow.isOpen == !closes, "\(shield), active \(isActive)")
            #expect(NSApp.windows.contains { $0.identifier == VideoWindow.identifier && $0.isVisible } == !closes)
            VideoWindow.close()
        }
    }

    @Test("The video window is not the main window, so it marks nothing as read")
    func isNotMainWindow() throws {
        _ = NSApplication.shared
        try openVideo()
        defer { VideoWindow.close() }
        let window = try #require(NSApp.windows.first { $0.identifier == VideoWindow.identifier })
        #expect(window.canBecomeMain)
        #expect(!MacAppState.isMainWindow(window))
        #expect(MacAppState.mainWindow !== window)
    }
}
#endif
