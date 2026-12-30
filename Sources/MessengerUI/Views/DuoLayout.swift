// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics

/// What iPhone Duo reports about the space of the app, in the coordinate space of the main
/// screens. Every value comes from the system (bounds, safe area, reserved regions, keyboard),
/// so the layout never knows a display size, a camera position or a keyboard height.
struct DuoMeasurements: Equatable, Sendable {
    /// The fold as the system reports it: the division region of the inner display.
    struct Fold: Equatable, Sendable {
        /// The strip that content keeps clear of, with the system's margins, also while flat.
        var frame: CGRect
        /// Whether the device is partly folded, so the fold divides the display.
        var isActive: Bool

        /// Whether the fold runs from side to side, with one half above the other.
        var isHorizontal: Bool {
            frame.width > frame.height
        }
    }

    /// The whole area of the app, safe areas and keyboard included.
    var bounds: CGRect
    /// The area left by the safe areas (status, camera, system bars, keyboard).
    var available: CGRect
    /// The fold; nil on the cover display and wherever the app does not span it.
    var fold: Fold?
    /// The areas covered by a camera.
    var cameras: [CGRect] = []
}

/// The two halves of the seated arrangement, above and below the fold.
struct DuoSeats: Equatable, Sendable {
    /// The thread's half, above the fold.
    let above: CGRect
    /// The half of the keyboard, or of the latest reply and the composer, below the fold.
    let below: CGRect

    /// Where the latest reply and the composer stand.
    enum ComposerSeat: Equatable, Sendable {
        /// Right above the fold, at the end of the thread, with the keyboard below.
        case aboveFold
        /// In the lower half.
        case belowFold
    }

    /// The part of the lower half that `keyboard` leaves free.
    func freeBelow(keyboard: CGRect?) -> CGRect {
        guard let keyboard, keyboard.intersects(below) else { return below }
        return CGRect(x: below.minX, y: below.minY, width: below.width, height: max(0, keyboard.minY - below.minY))
    }

    /// The one rule for the seat of the composer: below the fold wherever its `height` fits
    /// there, else right above it. The system keyboard of iPhone Duo fills the lower half, so
    /// typing brings the composer above the fold; a hardware keyboard leaves it below.
    func composerSeat(height: CGFloat, keyboard: CGRect?) -> ComposerSeat {
        freeBelow(keyboard: keyboard).height >= height ? .belowFold : .aboveFold
    }
}

/// The seated halves with the space that the system leaves free right now.
///
/// iOS takes the keyboard out of the safe area, and with the system keyboard of iPhone Duo ends
/// it at the fold, so the free space alone says where the composer fits.
struct DuoSeating: Equatable, Sendable {
    /// The halves above and below the fold.
    let seats: DuoSeats
    /// The lower end of the space left by the keyboard and the home indicator.
    let availableEnd: CGFloat

    /// What the lower half shows while the composer stands in it.
    struct LowerHalf: Equatable, Sendable {
        /// The strip of the fold, which stays empty.
        let fold: CGFloat
        /// The height from the upper edge of the fold to the end of the free space.
        let height: CGFloat
        /// The most that the latest message takes above the composer; 0 keeps it in the thread.
        let latestHeight: CGFloat
    }

    /// The lowest strip that still shows a message above the composer.
    static let minimumLatestHeight: CGFloat = 120

    /// The lower half with a composer of this height, or nil when the composer ends the thread
    /// above the fold, as it does while the system keyboard is open.
    func lowerHalf(composer: CGFloat) -> LowerHalf? {
        let covered = CGRect(
            x: seats.below.minX, y: availableEnd, width: seats.below.width, height: max(0, seats.below.maxY - availableEnd)
        )
        let free = seats.freeBelow(keyboard: covered).height
        guard free > 0, seats.composerSeat(height: composer, keyboard: covered) == .belowFold else { return nil }
        let fold = seats.below.minY - seats.above.maxY
        let rest = free - composer
        return LowerHalf(fold: fold, height: fold + free, latestHeight: rest >= Self.minimumLatestHeight ? rest : 0)
    }
}

/// How the chats use iPhone Duo (design/duo/README.md, Layout and continuity). The same rules
/// serve both displays, every pose and Split View: only the measured space decides.
///
/// - `single`: one column, Chats or one thread. The cover display, a narrow window, the opened
///   display held upright, and accessibility text sizes.
/// - `columns`: Chats beside the conversation on the opened display. Partly folded like a book,
///   the columns meet at the fold.
/// - `seated`: partly folded on a surface, the thread above the fold; `DuoSeats` places the
///   composer.
enum DuoArrangement: Equatable, Sendable {
    case single
    case columns(listWidth: CGFloat, gap: CGFloat)
    case seated(DuoSeats)

    /// The share of the width that Chats takes on the flat display, from the reference frame of
    /// the design (381 of 951 pt); the narrowest widths below come first.
    static let listShare: CGFloat = 0.4
    /// The narrowest Chats beside the conversation.
    static let minimumListWidth: CGFloat = 320
    /// The lowest half that still holds the composer or a readable piece of the thread.
    static let minimumSeatHeight: CGFloat = 160

    /// The arrangement for what the system reports and the current text size.
    static func resolve(_ measured: DuoMeasurements, isAccessibilitySize: Bool) -> DuoArrangement {
        let fold = measured.fold.flatMap { $0.isActive && !$0.frame.isNull ? $0 : nil }
        if let fold, fold.isHorizontal {
            return seats(measured.bounds, fold: fold.frame).map(DuoArrangement.seated) ?? .single
        }
        let area = measured.available
        guard !isAccessibilitySize, area.width >= WindowLayout.columnsWidth else { return .single }
        if let fold, let columns = columns(area, fold: fold.frame) {
            return columns
        }
        // Measured across the whole display, so the system bars beside the thread do not move it.
        let share = measured.bounds.minX + measured.bounds.width * listShare - area.minX
        let widest = area.width - WindowLayout.minimumConversationWidth
        return .columns(listWidth: min(max(share, minimumListWidth), widest).rounded(), gap: 0)
    }

    /// The halves above and below a fold, or nil when it leaves too little on either side.
    private static func seats(_ bounds: CGRect, fold: CGRect) -> DuoSeats? {
        guard fold.minY - bounds.minY >= minimumSeatHeight, bounds.maxY - fold.maxY >= minimumSeatHeight else { return nil }
        return DuoSeats(
            above: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: fold.minY - bounds.minY),
            below: CGRect(x: bounds.minX, y: fold.maxY, width: bounds.width, height: bounds.maxY - fold.maxY)
        )
    }

    /// The columns on the two sides of a fold, or nil when it leaves too little on either side.
    private static func columns(_ area: CGRect, fold: CGRect) -> DuoArrangement? {
        let list = fold.minX - area.minX
        guard list >= minimumListWidth, area.maxX - fold.maxX >= minimumListWidth else { return nil }
        return .columns(listWidth: list, gap: fold.width)
    }

    /// The width of the first side of a display folded like a book, for a page at an accessibility
    /// text size: such a page is one column and must not run across the fold. Nil where the page
    /// has the whole width, or where the chats stand in columns.
    static func firstSide(_ measured: DuoMeasurements, isAccessibilitySize: Bool) -> CGFloat? {
        guard isAccessibilitySize, let fold = measured.fold, fold.isActive, !fold.frame.isNull, !fold.isHorizontal,
              case .columns(let width, _)? = columns(measured.available, fold: fold.frame) else { return nil }
        return width
    }

    /// The seated halves with the space free in `measured`; nil in every other arrangement.
    func seating(in measured: DuoMeasurements) -> DuoSeating? {
        guard case .seated(let seats) = self else { return nil }
        return DuoSeating(seats: seats, availableEnd: measured.available.maxY)
    }

    /// The window layout the shared screens follow: Chats beside the conversation, or a stack.
    var windowLayout: WindowLayout {
        if case .columns = self { return .columns }
        return .stack
    }
}
