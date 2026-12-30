// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import Foundation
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

    /// At accessibility text sizes a page is one column on the first side of a book, and has the
    /// whole width in every other pose.
    @Test func largestTextStaysBesideTheFold() {
        let frame = CGRect(x: 455, y: 0, width: 41, height: 669)
        let book = measured(951, 669, fold: .init(frame: frame, isActive: true))
        #expect(DuoArrangement.resolve(book, isAccessibilitySize: true) == .single)
        #expect(DuoArrangement.firstSide(book, isAccessibilitySize: true) == 455)
        #expect(DuoArrangement.firstSide(book, isAccessibilitySize: false) == nil)
        let flat = measured(951, 669, fold: .init(frame: frame, isActive: false))
        #expect(DuoArrangement.firstSide(flat, isAccessibilitySize: true) == nil)
        #expect(DuoArrangement.firstSide(measured(466, 678), isAccessibilitySize: true) == nil)
        let across = CGRect(x: 0, y: 455, width: 669, height: 41)
        #expect(DuoArrangement.firstSide(measured(669, 951, fold: .init(frame: across, isActive: true)), isAccessibilitySize: true) == nil)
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

    /// The composer stands below the fold where it fits, else right above: the keyboard of the
    /// iPhone Duo simulator starts 10 pt below the fold, a hardware keyboard's bar leaves room.
    @Test func composerSeatFollowsTheKeyboard() {
        let seats = DuoSeats(above: CGRect(x: 0, y: 0, width: 669, height: 455.5), below: CGRect(x: 0, y: 495.5, width: 669, height: 455.5))
        let system = CGRect(x: 0, y: 506, width: 669, height: 445)
        let bar = CGRect(x: 0, y: 880, width: 669, height: 71)
        #expect(seats.freeBelow(keyboard: nil) == seats.below)
        #expect(seats.freeBelow(keyboard: system).height == 10.5)
        #expect(seats.freeBelow(keyboard: CGRect(x: 0, y: 400, width: 669, height: 551)).height == 0)
        #expect(seats.composerSeat(height: 64, keyboard: nil) == .belowFold)
        #expect(seats.composerSeat(height: 64, keyboard: system) == .aboveFold)
        #expect(seats.composerSeat(height: 64, keyboard: bar) == .belowFold)
    }

    /// The open keyboard shrinks the available area, not the arrangement.
    @Test func keyboardKeepsTheSeatedArrangement() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        var open = measured(669, 951, fold: fold)
        let closed = DuoArrangement.resolve(open, isAccessibilitySize: false)
        open.available.size.height = 600
        #expect(DuoArrangement.resolve(open, isAccessibilitySize: false) == closed)
    }

    /// The lower half holds the latest message and the composer until the keyboard takes it: iOS
    /// then ends the free space at the fold, or at the bar of a hardware keyboard.
    @Test func lowerHalfFollowsTheFreeSpace() throws {
        let seats = DuoSeats(above: CGRect(x: 0, y: -82, width: 669, height: 455.5), below: CGRect(x: 0, y: 413.5, width: 669, height: 455.5))
        let closed = try #require(DuoSeating(seats: seats, availableEnd: 835).lowerHalf(composer: 64))
        #expect(closed == .init(fold: 40, height: 461.5, latestHeight: 357.5))
        let typing = DuoSeating(seats: seats, availableEnd: 373.67)
        #expect(typing.lowerHalf(composer: 64) == nil)
        #expect(typing.lowerHalf(composer: 0) == nil)
        #expect(DuoSeating(seats: seats, availableEnd: 424).lowerHalf(composer: 64) == nil)
        let bar = try #require(DuoSeating(seats: seats, availableEnd: 798).lowerHalf(composer: 64))
        #expect(bar.height == 424.5)
        #expect(bar.latestHeight == 320.5)
    }

    /// A composer that leaves too little above it keeps the latest message in the thread, and one
    /// that does not fit stands above the fold.
    @Test func tallComposerInTheLowerHalf() throws {
        let seats = DuoSeats(above: CGRect(x: 0, y: 0, width: 669, height: 455), below: CGRect(x: 0, y: 495, width: 669, height: 456))
        let seating = DuoSeating(seats: seats, availableEnd: 917)
        #expect(try #require(seating.lowerHalf(composer: 302)).latestHeight == 120)
        #expect(try #require(seating.lowerHalf(composer: 303)).latestHeight == 0)
        #expect(seating.lowerHalf(composer: 423) == nil)
    }

    /// Only the seated arrangement has halves.
    @Test func seatingOnlyWhenSeated() {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455, width: 669, height: 41), isActive: true)
        let seated = measured(669, 951, fold: fold)
        #expect(DuoArrangement.resolve(seated, isAccessibilitySize: false).seating(in: seated)?.availableEnd == 951)
        let cover = measured(466, 678)
        #expect(DuoArrangement.resolve(cover, isAccessibilitySize: false).seating(in: cover) == nil)
        let flat = measured(951, 669)
        #expect(DuoArrangement.resolve(flat, isAccessibilitySize: false).seating(in: flat) == nil)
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

    /// The frames of the iPhone Duo simulator (iOS 27.3): 84 pt of bars, or 82 pt on top.
    @Test func simulatorFrames() {
        let cover = DuoMeasurements(
            bounds: CGRect(x: 0, y: 0, width: 466, height: 678), available: CGRect(x: 0, y: 0, width: 382, height: 644)
        )
        #expect(DuoArrangement.resolve(cover, isAccessibilitySize: false) == .single)
        let landscape = CGRect(x: 0, y: 0, width: 951, height: 669)
        let beside = CGRect(x: 0, y: 0, width: 867, height: 635)
        let side = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        let flat = DuoMeasurements(bounds: landscape, available: beside, fold: .init(frame: side, isActive: false))
        #expect(DuoArrangement.resolve(flat, isAccessibilitySize: false) == .columns(listWidth: 380, gap: 0))
        let book = DuoMeasurements(bounds: landscape, available: beside, fold: .init(frame: side, isActive: true))
        #expect(DuoArrangement.resolve(book, isAccessibilitySize: false) == .columns(listWidth: 455.5, gap: 40))
        let upright = CGRect(x: 0, y: -82, width: 669, height: 951)
        let across = CGRect(x: 0, y: 373.5, width: 669, height: 40)
        // With the keyboard, iOS ends the safe area at the top of the fold.
        for height in [835, 373.67] {
            let seated = DuoMeasurements(
                bounds: upright, available: CGRect(x: 0, y: 0, width: 669, height: height),
                fold: .init(frame: across, isActive: true)
            )
            #expect(DuoArrangement.resolve(seated, isAccessibilitySize: false) == .seated(DuoSeats(
                above: CGRect(x: 0, y: -82, width: 669, height: 455.5), below: CGRect(x: 0, y: 413.5, width: 669, height: 455.5)
            )))
        }
    }

    /// Seated, two rows of Chats rest above the fold and the third starts after it.
    @Test func chatsRowsKeepClearOfTheFold() throws {
        let rows = DuoListFold.Rows(start: 116, height: 12 * 70 + 11 * 0.5, rowHeight: 70, count: 12)
        let fold = try #require(DuoListFold(rows: rows, foldTop: 273.5, strip: 40, viewport: 600, margin: 24))
        #expect(fold.pitch == 70.5)
        #expect(fold.boundary == 256.5)
        #expect(fold.gap == 57)
        for step in 0..<5 {
            let offset = fold.resting(at: CGFloat(step) * 70.5 + 20)
            for row in 0..<12 {
                let top = 116 + CGFloat(row) * 70.5 - offset
                let shown = top + fold.shift(top: top)
                #expect(shown + 70 <= 274 || shown >= 313.5, "row \(row) at \(offset)")
            }
        }
    }

    /// Between two rests a row moves over the fold without a jump.
    @Test func chatsRowsPassTheFoldSmoothly() throws {
        let rows = DuoListFold.Rows(start: 116, height: 12 * 70, rowHeight: 70, count: 12)
        let fold = try #require(DuoListFold(rows: rows, foldTop: 273.5, strip: 40, viewport: 600, margin: 24))
        var last = fold.shift(top: 0)
        #expect(last == 0)
        for top in stride(from: CGFloat(1), through: 400, by: 1) {
            let shift = fold.shift(top: top)
            #expect(shift >= last && shift - last < 1)
            last = shift
        }
        #expect(last == fold.gap)
    }

    /// At rest only the separator after the fold is hidden.
    @Test func chatsSeparatorAtTheFold() throws {
        let rows = DuoListFold.Rows(start: 116, height: 12 * 70 + 11 * 0.5, rowHeight: 70, count: 12)
        let fold = try #require(DuoListFold(rows: rows, foldTop: 273.5, strip: 40, viewport: 600, margin: 24))
        // The separators before the second, third and fourth row.
        #expect([186, 256.5, 327].map { fold.separatorOpacity(top: $0) } == [1, 0, 1])
    }

    /// The end of the list rests at a whole row too, and a short list does not start to scroll.
    @Test func chatsEndAtAWholeRow() throws {
        let long = DuoListFold.Rows(start: 116, height: 12 * 70, rowHeight: 70, count: 12)
        let fold = try #require(DuoListFold(rows: long, foldTop: 273.5, strip: 40, viewport: 600, margin: 24))
        let end = 116 + 840 + 24 + fold.gap + fold.endPadding - 600
        #expect(abs(fold.resting(at: end) - end) < 0.01)
        let short = DuoListFold.Rows(start: 116, height: 2 * 70, rowHeight: 70, count: 2)
        #expect(DuoListFold(rows: short, foldTop: 273.5, strip: 40, viewport: 600, margin: 24)?.endPadding == 0)
    }

    /// No step with the keyboard open, with no row above the fold, or with rows of other heights.
    @Test func chatsWithoutAFoldInView() {
        let rows = DuoListFold.Rows(start: 116, height: 840, rowHeight: 70, count: 12)
        #expect(DuoListFold(rows: rows, foldTop: 273.5, strip: 40, viewport: 273.5, margin: 24) == nil)
        #expect(DuoListFold(rows: rows, foldTop: 150, strip: 40, viewport: 600, margin: 24) == nil)
        let uneven = DuoListFold.Rows(start: 116, height: 900, rowHeight: 70, count: 12)
        #expect(DuoListFold(rows: uneven, foldTop: 273.5, strip: 40, viewport: 600, margin: 24) == nil)
    }

    /// The finding stays with the model that reported it.
    @Test func deviceFindingIsTiedToTheModel() throws {
        let name = "duo-device-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!DuoDevice.isKnown(model: "a", in: defaults))
        DuoDevice.remember(model: "a", in: defaults)
        #expect(DuoDevice.isKnown(model: "a", in: defaults))
        #expect(!DuoDevice.isKnown(model: "b", in: defaults))
        DuoDevice.remember(model: "", in: defaults)
        #expect(!DuoDevice.isKnown(model: "", in: defaults))
    }

    // MARK: - Active peers

    /// On the opened display the list keeps the column of Chats, and the choice has the rest.
    @Test func activePeersStandBesideTheirChoice() throws {
        let split = try #require(ActivePeerSplit(arrangement: .columns(listWidth: 381, gap: 0), seating: nil))
        let frames = split.frames(in: CGSize(width: 951, height: 600))
        #expect(frames.list == CGRect(x: 0, y: 0, width: 381, height: 600))
        #expect(frames.pane == CGRect(x: 381, y: 0, width: 570, height: 600))
        #expect(!split.isSeated)
    }

    /// In book pose neither the list nor the choice reaches into the fold.
    @Test func activePeersLeaveTheFoldEmptyInBookPose() throws {
        let split = try #require(ActivePeerSplit(arrangement: .columns(listWidth: 455.5, gap: 40), seating: nil))
        let frames = split.frames(in: CGSize(width: 951, height: 600))
        #expect(frames.list.maxX == 455.5)
        #expect(frames.pane.minX == 495.5)
        #expect(frames.pane.maxX == 951)
    }

    /// Half open the choice ends above the fold and the list starts below it, whether or not a
    /// navigation bar takes some height above.
    @Test(arguments: [951, 899] as [CGFloat])
    func activePeersStandBelowTheirChoiceHalfOpen(height: CGFloat) throws {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
        let device = measured(669, 951, fold: fold)
        let arrangement = DuoArrangement.resolve(device, isAccessibilitySize: false)
        let split = try #require(ActivePeerSplit(arrangement: arrangement, seating: arrangement.seating(in: device)))
        let frames = split.frames(in: CGSize(width: 669, height: height))
        let top = 951 - height
        #expect(split.isSeated)
        #expect(frames.pane.maxY + top == 455.5)
        #expect(frames.list.minY + top == 495.5)
        #expect(frames.list.maxY + top == 951)
    }

    /// The system keyboard takes the lower half: the choice keeps all the space that is left.
    @Test func activePeersKeepTheNameAboveTheKeyboard() throws {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
        var device = measured(669, 951, fold: fold)
        device.available.size.height = 455.5
        let arrangement = DuoArrangement.resolve(device, isAccessibilitySize: false)
        let split = try #require(ActivePeerSplit(arrangement: arrangement, seating: arrangement.seating(in: device)))
        let frames = split.frames(in: CGSize(width: 669, height: 455.5))
        #expect(frames.pane.height == 455.5)
        #expect(frames.list.height == 0)
    }

    /// While the search of the active peers is typed, the list has the half above the keyboard.
    @Test func searchedPeersStandAboveTheKeyboard() throws {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
        var device = measured(669, 951, fold: fold)
        let whole = DuoArrangement.resolve(device, isAccessibilitySize: false)
        let hardware = try #require(ActivePeerSplit(arrangement: whole, seating: whole.seating(in: device)))
        // With a hardware keyboard the lower half is free, so the list stays there.
        #expect(!hardware.raisesList(whileTyping: true))
        device.available.size.height = 455.5
        let arrangement = DuoArrangement.resolve(device, isAccessibilitySize: false)
        let split = try #require(ActivePeerSplit(arrangement: arrangement, seating: arrangement.seating(in: device)))
        #expect(split.raisesList(whileTyping: true))
        #expect(!split.raisesList(whileTyping: false))
        let frames = split.frames(in: CGSize(width: 669, height: 455.5), isTyping: true)
        #expect(frames.list == CGRect(x: 0, y: 0, width: 669, height: 455.5))
        #expect(frames.pane.height == 0)
    }

    /// One column, and every other device, keep the sheet.
    @Test func activePeersKeepTheSheetInOneColumn() {
        #expect(ActivePeerSplit(arrangement: .single, seating: nil) == nil)
        #expect(ActivePeerSplit(arrangement: nil, seating: nil) == nil)
    }

    /// Connection takes the whole opened display when it opens from Chats, not inside Settings.
    @Test func connectionFillsTheOpenedDisplay() {
        let peer = Data(repeating: 7, count: 16)
        #expect(SplitRoutes.fillsDuo([.connection]))
        #expect(SplitRoutes.fillsDuo([.chat(peer), .connection, .serverDetail(UUID())]))
        #expect(!SplitRoutes.fillsDuo([.chat(peer)]))
        #expect(!SplitRoutes.fillsDuo([.chat(peer), .settings, .connection]))
        #expect(!SplitRoutes.fillsDuo([]))
    }

    // MARK: - VoiceOver

    /// A pose that takes the focused element away gives it back; a focus that was elsewhere
    /// before stays there.
    @Test func spokenPlaceSurvivesOnlyTheChangeThatTookIt() {
        let start = Date(timeIntervalSince1970: 1_000)
        var place = SpokenPlace<Int>()
        #expect(place.interrupted(now: start) == nil)
        place.follow(nil, now: start)
        #expect(place.interrupted(now: start) == nil)
        place.follow(7, now: start)
        #expect(place.interrupted(now: start + 60) == 7)
        place.follow(nil, now: start + 60)
        #expect(place.interrupted(now: start + 60.5) == 7)
        place.follow(nil, now: start + 60.9)
        #expect(place.interrupted(now: start + 61.5) == nil)
        place.follow(8, now: start + 70)
        #expect(place.interrupted(now: start + 71) == 8)
    }

    // MARK: - Video

    /// The controls of a video take the fold and the free space below it, whatever ends it.
    @Test func videoControlsStandBelowTheFold() throws {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
        var device = measured(669, 951, fold: fold)
        device.available.size.height = 917
        let arrangement = DuoArrangement.resolve(device, isAccessibilitySize: false)
        let panel = try #require(arrangement.seating(in: device)).playerPanel
        #expect(panel.fold == 40)
        #expect(panel.height == 461.5)
        device.available.size.height = 455.5
        let covered = try #require(arrangement.seating(in: device)).playerPanel
        #expect(covered.height == 40)
    }

    // MARK: - Full pages

    /// The seated page of the boards: 82 pt of bars above, a 40 pt strip and 34 pt below.
    private func seatedPage(availableEnd: CGFloat = 917) -> DuoFoldedPage? {
        let fold = DuoMeasurements.Fold(frame: CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
        var device = measured(669, 951, fold: fold)
        device.available = CGRect(x: 0, y: 82, width: 669, height: availableEnd - 82)
        return DuoFoldedPage(device)
    }

    /// A page splits at the fold between its sections, and nothing stands in the strip.
    @Test func pagesSplitAtTheFold() throws {
        let page = try #require(seatedPage())
        #expect(page.reserved == 461.5)
        #expect(page.fold == 40)
        #expect(page.lower == 421.5)
        #expect(page.holdsSections)
        #expect(page.split(count: 5, mark: 4) == 4)
        // A short task, or a page with nothing above the mark, stays in one pane.
        #expect(page.split(count: 3, mark: nil) == nil)
        #expect(page.split(count: 3, mark: 0) == nil)
        #expect(page.split(count: 3, mark: 3) == nil)
    }

    /// The keyboard takes the lower half: the whole page stands above it, and keeps nothing free
    /// below that the keyboard has already taken.
    @Test func pagesStandAboveTheKeyboard() throws {
        let page = try #require(seatedPage(availableEnd: 455.5))
        #expect(page.reserved == 0)
        #expect(page.lower == 0)
        #expect(page.split(count: 5, mark: 4) == nil)
    }

    /// Closed, open and folded like a book, a page is one scroll view as before.
    @Test func pagesStayWholeInTheOtherPoses() {
        #expect(DuoFoldedPage(measured(466, 678)) == nil)
        let flat = DuoMeasurements.Fold(frame: CGRect(x: 475.5, y: 0, width: 0, height: 669), isActive: false)
        #expect(DuoFoldedPage(measured(951, 669, fold: flat)) == nil)
        let book = DuoMeasurements.Fold(frame: CGRect(x: 455, y: 0, width: 41, height: 669), isActive: true)
        #expect(DuoFoldedPage(measured(951, 669, fold: book)) == nil)
        #expect(DuoFoldedPage(nil as DuoSeating?) == nil)
    }

    /// The screens with sections for both halves split; forms and single lists stand above; the
    /// chats and the active peers keep their own arrangement.
    @Test func everyScreenHasAPlaceAtTheFold() {
        #expect(MainRoute.settings.duoPagePlace == .split)
        #expect(MainRoute.enterAddress(.openChat).duoPagePlace == .above)
        #expect(MainRoute.reviewContact(Data()).duoPagePlace == .above)
        #expect(MainRoute.connection.duoPagePlace == .own)
        #expect(MainRoute.chat(Data()).duoPagePlace == .own)
    }
}
