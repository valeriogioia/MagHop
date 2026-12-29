// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import MessengerUI

/// The room that photos and videos in a chat are fitted to.
@MainActor
@Suite("Photo fit bounds")
struct PhotoFitBoundsTests {
    /// What the photos were told last.
    @MainActor private final class Measured {
        var bounds: PhotoFitBounds?
    }

    /// Stands for the messages, and notes the bounds they get.
    private struct Probe: View {
        let measured: Measured
        @Environment(\.photoFitBounds) private var bounds

        var body: some View {
            Color.clear
                .onAppear { measured.bounds = bounds }
                .onChange(of: bounds) { _, bounds in measured.bounds = bounds }
        }
    }

    /// The bounds in a window of 466 × 678 pt, the closed iPhone Duo, with these safe areas.
    private func bounds(safeArea: EdgeInsets) async throws -> PhotoFitBounds? {
        let measured = Measured()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 466, height: 678), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(
            rootView: Probe(measured: measured).modifier(PhotoFitBoundsReader()).safeAreaPadding(safeArea)
        )
        for _ in 0..<10 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        return measured.bounds
    }

    @Test("The buttons beside the chat take room from photos and videos, on either side", arguments: [
        EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84),
        EdgeInsets(top: 0, leading: 84, bottom: 0, trailing: 0),
        EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
    ])
    func sides(safeArea: EdgeInsets) async throws {
        let bounds = try #require(try await bounds(safeArea: safeArea))
        #expect(bounds.columnWidth == 466 - safeArea.leading - safeArea.trailing)
        #expect(bounds.windowHeight == 678)
    }

    @Test("The header, the composer and the keyboard do not change the size of a photo")
    func topAndBottom() async throws {
        let bounds = try await bounds(safeArea: EdgeInsets(top: 110, leading: 0, bottom: 300, trailing: 0))
        #expect(bounds == PhotoFitBounds(columnWidth: 466, windowHeight: 678))
    }
}
#endif
