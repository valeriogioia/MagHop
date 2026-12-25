// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
@testable import MessengerUI
import CoreGraphics
import Testing

/// The height of the Mac sheets.
struct MacSheetHeightTests {
    /// The sheet takes the height of its content, rounded up so the last point does not scroll.
    @Test func followsContent() {
        #expect(MacSheetHeight.fitting(content: 742.3, current: nil, tallest: 1_000) == 743)
        #expect(MacSheetHeight.fitting(content: 900, current: 743, tallest: 1_000) == 900)
    }

    /// Short content keeps a sensible minimum.
    @Test func shortContentKeepsTheMinimum() {
        #expect(MacSheetHeight.fitting(content: 120, current: nil, tallest: 1_000) == MacSheetHeight.minimum)
        #expect(MacSheetHeight.fitting(content: 0, current: nil, tallest: 1_000) == MacSheetHeight.minimum)
    }

    /// Content taller than the display stops there and scrolls.
    @Test func tallContentStopsAtTheDisplay() {
        #expect(MacSheetHeight.fitting(content: 4_000, current: nil, tallest: 872) == 872)
        #expect(MacSheetHeight.fitting(content: 4_000, current: 872, tallest: 872) == 872)
    }

    /// A display shorter than the minimum wins, also over the height the sheet had elsewhere.
    @Test func smallDisplay() {
        #expect(MacSheetHeight.fitting(content: 700, current: nil, tallest: 380) == 380)
        #expect(MacSheetHeight.fitting(content: 100, current: nil, tallest: 380) == 380)
        #expect(MacSheetHeight.fitting(content: 700, current: 700, tallest: 380) == 380)
    }

    /// A line that goes away does not shrink the sheet; a group that goes away does.
    @Test func ignoresSmallShrinks() {
        #expect(MacSheetHeight.fitting(content: 684, current: 700, tallest: 1_000) == 700)
        #expect(MacSheetHeight.fitting(content: 600, current: 700, tallest: 1_000) == 600)
    }

    /// A pushed screen makes the sheet taller but never shorter; the first screen does both.
    @Test func pushedScreensOnlyGrow() {
        #expect(MacSheetHeight.fitting(content: 300, current: 743, tallest: 1_000, keepsHeight: true) == 743)
        #expect(MacSheetHeight.fitting(content: 900, current: 743, tallest: 1_000, keepsHeight: true) == 900)
        #expect(MacSheetHeight.fitting(content: 743, current: 900, tallest: 1_000) == 743)
        // The display still wins, for example after moving to a smaller one.
        #expect(MacSheetHeight.fitting(content: 300, current: 743, tallest: 520, keepsHeight: true) == 520)
    }

    /// Three active peers with a notice (743 pt of content) fit a 1080 pt display with a Dock.
    @Test func displayLeavesRoomForThreePeers() {
        #expect(MacSheetHeight.tallest(display: 960, roomBelowTop: nil) >= 743)
        #expect(MacSheetHeight.tallest(display: 40, roomBelowTop: nil) == 0)
    }

    /// An open sheet grows only down to the Dock, whatever is free above it.
    @Test func openSheetGrowsDownToTheDock() {
        #expect(MacSheetHeight.tallest(display: 960, roomBelowTop: 700) == 700 - MacSheetHeight.barHeight)
        #expect(MacSheetHeight.tallest(display: 960, roomBelowTop: 955) == MacSheetHeight.tallest(display: 960, roomBelowTop: nil))
    }
}
#endif
