// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The address book of Contacts, drawn from the reference (`SavedContacts.icon`): SF Symbols has
/// none. It scales with the text size and takes the foreground style.
struct ContactsSymbol: View {
    /// The side of the symbol at the default text size.
    @ScaledMetric private var side: CGFloat

    /// Creates the symbol.
    ///
    /// - Parameter size: The side at the default text size.
    init(size: CGFloat = 20, relativeTo style: Font.TextStyle = .subheadline) {
        _side = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    /// The outline; decorative for VoiceOver.
    var body: some View {
        AddressBookShape()
            .stroke(style: StrokeStyle(lineWidth: side * 1.8 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

/// The strokes of the address book on the 24 pt grid of the reference: the cover, three rings at
/// its leading edge, and a person.
private struct AddressBookShape: Shape {
    /// The strokes, scaled to `rect`.
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: CGRect(x: 4.3, y: 2.5, width: 16.5, height: 19), cornerRadius: 3.5)
        for y in [7.0, 12, 17] {
            path.move(to: CGPoint(x: 2.2, y: y))
            path.addLine(to: CGPoint(x: 5.8, y: y))
        }
        path.addEllipse(in: CGRect(x: 10.4, y: 6.8, width: 5, height: 5))
        path.move(to: CGPoint(x: 8.8, y: 17.1))
        path.addCurve(to: CGPoint(x: 12.9, y: 14), control1: CGPoint(x: 9.3, y: 15.1), control2: CGPoint(x: 10.8, y: 14))
        path.addCurve(to: CGPoint(x: 17, y: 17.1), control1: CGPoint(x: 15, y: 14), control2: CGPoint(x: 16.5, y: 15.1))
        let scale = min(rect.width, rect.height) / 24
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}

/// The address book and "Contacts" in the accent color, which open the saved contacts from Chats.
/// The word leaves before anything is squeezed; the symbol keeps a 44 pt target.
struct ContactsEntryLabel: View {
    var showsTitle = true
    var font: Font = .subheadline.weight(.semibold)

    /// The symbol, with the word where it fits.
    var body: some View {
        Group {
            if showsTitle {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ContactsSymbol()
                        Text("Contacts")
                            .font(font)
                            .lineLimit(1)
                    }
                    ContactsSymbol()
                }
            } else {
                ContactsSymbol()
            }
        }
        .foregroundStyle(MagHopThemedStyle.accent)
        .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
    }
}
