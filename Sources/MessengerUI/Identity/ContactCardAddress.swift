// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The address of the contact card in monospaced digits, left to right: all 32 on one line where
/// they fit at `size`, else 16 and 16, else with further breaks every four digits. The text never
/// shrinks and no digit is cut.
struct ContactCardAddress: View {
    let card: ContactCardPresentation
    /// The text size, in points, already scaled for Dynamic Type.
    let size: CGFloat
    var weight: Font.Weight = .semibold

    /// The first of the three layouts that fits the width.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(card.address)
                .fixedSize()
            Text(card.addressLines.joined(separator: "\n"))
                .fixedSize()
            // Invisible break opportunities between the groups of four digits.
            Text(card.addressLines.map(AddressCard.wrappable).joined(separator: "\n"))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: size, weight: weight, design: .monospaced))
        .multilineTextAlignment(.leading)
        .environment(\.layoutDirection, .leftToRight)
    }
}
