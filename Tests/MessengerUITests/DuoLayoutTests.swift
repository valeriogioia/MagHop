// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
@testable import MessengerUI
import Testing

@Suite("iPhone Duo layout")
struct DuoLayoutTests {
    /// Measurements of a window without safe areas, the reference frames of design/duo.
    private func measured(_ width: CGFloat, _ height: CGFloat, fold: DuoMeasurements.Fold? = nil) -> DuoMeasurements {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        return DuoMeasurements(bounds: bounds, available: bounds, fold: fold)
    }

    /// The cover display has no fold and no room for two columns.
    @Test func coverShowsOneColumn() {
        #expect(DuoArrangement.resolve(measured(466, 678), isAccessibilitySize: false) == .single)
    }

    /// The flat opened display matches the reference: 381 pt of Chats, 570 pt of thread.
    @Test func flatShowsTheListBesideTheThread() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 475.5, y: 0, width: 0, height: 669), isActive: false)
        guard case .columns(let list, let gap) = DuoArrangement.resolve(measured(951, 669, fold: fold), isAccessibilitySize: false) else {
            Issue.record("Expected columns")
            return
        }
        #expect(abs(list - 381) <= 1)
        #expect(gap == 0)
    }

    /// System bars on the thread's side take their room from the thread, not from Chats.
    @Test func systemBarsKeepTheListWidth() {
        var bars = measured(951, 669)
        bars.available.size.width = 867
        #expect(DuoArrangement.resolve(bars, isAccessibilitySize: false) == .columns(listWidth: 380, gap: 0))
    }

    /// Partly folded like a book, the columns stop at the two edges of the fold.
    @Test func bookSplitsAtTheFold() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: true)
        #expect(DuoArrangement.resolve(measured(951, 669, fold: fold), isAccessibilitySize: false) == .columns(listWidth: 455, gap: 41))
    }

    /// Partly folded on a surface, the halves lie above and below the fold and never touch it.
    @Test func seatedKeepsClearOfTheFold() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        guard case .seated(let seats) = DuoArrangement.resolve(measured(669, 951, fold: fold), isAccessibilitySize: false) else {
            Issue.record("Expected the seated arrangement")
            return
        }
        #expect(seats.above == CGRect(x: 0, y: 0, width: 669, height: 455))
        #expect(seats.below == CGRect(x: 0, y: 496, width: 669, height: 455))
    }

    /// The composer area ends at the keyboard, wherever the system puts it.
    @Test func composerFollowsTheKeyboard() {
        let seats = DuoSeats(above: CGRect(x: 0, y: 0, width: 669, height: 455), below: CGRect(x: 0, y: 496, width: 669, height: 455))
        #expect(seats.composerArea(keyboard: nil) == seats.below)
        #expect(seats.composerArea(keyboard: CGRect(x: 0, y: 951, width: 669, height: 300)) == seats.below)
        #expect(seats.composerArea(keyboard: CGRect(x: 0, y: 700, width: 669, height: 251)).height == 204)
        #expect(seats.composerArea(keyboard: CGRect(x: 0, y: 400, width: 669, height: 551)).height == 0)
    }

    /// The open keyboard shrinks the available area, not the arrangement.
    @Test func keyboardKeepsTheSeatedArrangement() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        var open = measured(669, 951, fold: fold)
        let closed = DuoArrangement.resolve(open, isAccessibilitySize: false)
        open.available.size.height = 600
        open.keyboard = CGRect(x: 0, y: 600, width: 669, height: 351)
        #expect(DuoArrangement.resolve(open, isAccessibilitySize: false) == closed)
    }

    /// Opened upright and flat, and half of the display in Split View, use one column.
    @Test func narrowOpenedWindowsShowOneColumn() {
        let upright = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 475.5, width: 669, height: 0), isActive: false)
        #expect(DuoArrangement.resolve(measured(669, 951, fold: upright), isAccessibilitySize: false) == .single)
        #expect(DuoArrangement.resolve(measured(475, 669), isAccessibilitySize: false) == .single)
    }

    /// A fold near an edge does not leave a useless strip.
    @Test func foldNearAnEdgeIsNotUsed() {
        let low = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 900, width: 669, height: 41), isActive: true)
        #expect(DuoArrangement.resolve(measured(669, 951, fold: low), isAccessibilitySize: false) == .single)
        let side = DuoMeasurements.Fold(frame: CGRect(x: 100, y: 0, width: 41, height: 669), isActive: true)
        #expect(DuoArrangement.resolve(measured(951, 669, fold: side), isAccessibilitySize: false) == .columns(listWidth: 380, gap: 0))
    }

    /// Accessibility text sizes read in one column; seated, the thread stays above the fold.
    @Test func accessibilitySizes() {
        #expect(DuoArrangement.resolve(measured(951, 669), isAccessibilitySize: true) == .single)
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        guard case .seated = DuoArrangement.resolve(measured(669, 951, fold: fold), isAccessibilitySize: true) else {
            Issue.record("Expected the seated arrangement")
            return
        }
    }

    /// The shared screens use the iPad's split only for columns.
    @Test func sharedWindowLayout() {
        #expect(DuoArrangement.single.windowLayout == .stack)
        #expect(DuoArrangement.columns(listWidth: 381, gap: 0).windowLayout == .columns)
        #expect(DuoArrangement.seated(DuoSeats(above: .zero, below: .zero)).windowLayout == .stack)
    }
}
