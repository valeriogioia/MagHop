// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// Keeps whole rows of Chats clear of the fold while iPhone Duo is seated
/// (design/duo/README.md, Layout and continuity: Seated).
///
/// The rows after the fold stand lower by `gap`. While the list scrolls, a row takes that step
/// little by little as it passes the fold, and the list comes to rest only at whole rows, so no
/// row stops in the strip. All values are in the coordinates of the scroll view.
struct DuoListFold: Equatable, Sendable {
    /// Where the rows are in the content of the scroll view.
    struct Rows: Equatable, Sendable {
        /// The upper edge of the first row.
        var start: CGFloat
        /// The height of all rows with the separators between them.
        var height: CGFloat
        /// The height of one row.
        var rowHeight: CGFloat
        /// The number of rows.
        var count: Int
    }

    /// From one row to the next, with the separator.
    let pitch: CGFloat
    /// The end of the last row above the fold while the list is at rest.
    let boundary: CGFloat
    /// How much lower the rows after the fold stand.
    let gap: CGFloat
    /// Space after the last row that lets the end of the list rest at a whole row as well.
    let endPadding: CGFloat

    /// The step for rows measured in a scroll view `viewport` high, with the strip of the fold
    /// from `foldTop` down; nil when the strip is not in view, as with the keyboard open, when
    /// no row fits above it, or when the rows differ in height.
    /// - Parameter margin: the space after the last row in every pose.
    init?(rows: Rows, foldTop: CGFloat, strip: CGFloat, viewport: CGFloat, margin: CGFloat) {
        guard rows.count > 0, rows.rowHeight > 0, strip > 0, foldTop + strip < viewport else { return nil }
        let between = rows.count - 1
        let separator = between > 0 ? (rows.height - CGFloat(rows.count) * rows.rowHeight) / CGFloat(between) : 0
        // Rows of other heights would leave more or less than a separator.
        guard separator > -0.5, separator < 2 else { return nil }
        let pitch = rows.rowHeight + separator
        let above = ((foldTop - rows.start + separator) / pitch).rounded(.down)
        guard above >= 1 else { return nil }
        self.pitch = pitch
        boundary = rows.start + above * pitch - separator
        gap = foldTop + strip - boundary
        let excess = rows.start + rows.height + margin + gap - viewport
        endPadding = excess > 0 ? (excess / pitch).rounded(.up) * pitch - excess : 0
    }

    /// How much lower a row stands whose undisturbed upper edge is at `top`: nothing while it
    /// ends above the fold, the whole gap once it starts after it, and a part in between.
    func shift(top: CGFloat) -> CGFloat {
        gap * min(max((top - boundary) / pitch + 1, 0), 1)
    }

    /// How visible the separator with its undisturbed upper edge at `top` is: the one after the
    /// fold is hidden at rest, since the fold itself divides the rows there.
    func separatorOpacity(top: CGFloat) -> CGFloat {
        min(abs(top - boundary) / (pitch / 2), 1)
    }

    /// The nearest place where the list rests.
    func resting(at offset: CGFloat) -> CGFloat {
        max(0, (offset / pitch).rounded() * pitch)
    }
}

/// Brings Chats to rest at whole rows around the fold; without a fold the list stops anywhere.
struct DuoListSnap: ScrollTargetBehavior {
    let fold: DuoListFold?

    /// Moves the place where a scroll would end to the nearest whole row.
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard let fold else { return }
        target.rect.origin.y = fold.resting(at: target.rect.origin.y)
    }
}

extension View {
    /// Moves a row of Chats, or the separator before one, out of the fold; unchanged without one.
    @ViewBuilder
    func clear(of fold: DuoListFold?, isDuo: Bool, isSeparator: Bool = false) -> some View {
        if isDuo {
            visualEffect { content, proxy in
                let top = proxy.frame(in: .scrollView).minY
                return content
                    .offset(y: fold?.shift(top: top) ?? 0)
                    .opacity(isSeparator ? fold?.separatorOpacity(top: top) ?? 1 : 1)
            }
        } else {
            self
        }
    }
}
