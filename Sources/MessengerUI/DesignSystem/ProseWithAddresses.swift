// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A text in which complete LXMF addresses have monospaced digits (design/README.md, Addresses in
/// text), in the font around it. An address stays on one line where 32 digits fit, else it breaks
/// after the sixteenth, and with the largest text after every eighth or fourth. The system would break
/// it anywhere, with a hyphen that is not a part of it.
///
/// The breaks are invisible characters, on the screen only: VoiceOver reads `text`, and Copy and
/// reports take the stored text. On the Mac, where the text can be selected, there are none: 32 digits
/// always fit, and a selected address is copied as it is.
struct ProseWithAddresses: View {
    private let text: String
    private let lines: AddressLines?

    /// Creates the text, shown as it is.
    init(_ text: String) {
        self.text = text
        lines = AddressLines(AttributedString(text))
    }

    /// The text, with the widest groups of digits that fit.
    var body: some View {
        if let lines {
            AddressLinesText(lines: lines)
                .accessibilityLabel(Text(verbatim: text))
        } else {
            Text(verbatim: text)
        }
    }
}

/// A text with addresses, for each number of digits that can stay together.
struct AddressLines {
    /// The digits that stay together, from the widest.
    static let groups = [32, 16, 8, 4]

    /// The text with monospaced addresses and no breaks.
    let whole: AttributedString
    /// The text for each of `groups`; the first is `whole`.
    let broken: [AttributedString]

    /// Prepares `content`; nil when it has no address outside its links.
    init?(_ content: AttributedString) {
        let plain = String(content.characters)
        var whole = content
        var isFound = false
        for range in AddressesInText.ranges(in: plain) {
            guard let place = Range(NSRange(range, in: plain), in: whole),
                  !whole[place].runs.contains(where: { $0.link != nil }) else { continue }
            whole[place].inlinePresentationIntent = .code
            isFound = true
        }
        guard isFound else { return nil }
        self.init(marked: whole)
    }

    /// Prepares a text whose addresses are monospaced already.
    ///
    /// - Parameter breaks: Whether the addresses may break inside.
    init(marked whole: AttributedString, breaks: Bool = Self.breaks) {
        self.whole = whole
        broken = breaks ? Self.groups.map { $0 == Self.groups[0] ? whole : Self.breaking(whole, every: $0) } : [whole]
    }

    /// Whether this device breaks addresses inside; see `ProseWithAddresses`.
    static var breaks: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// `content` with an invisible place to break after every `count` digits of its addresses.
    static func breaking(_ content: AttributedString, every count: Int) -> AttributedString {
        let plain = String(content.characters)
        var result = content
        // From the end, so that the places before stay right.
        for range in AddressesInText.ranges(in: plain).reversed() {
            let start = NSRange(range, in: plain).location
            for digit in stride(from: ContactAddress.digitCount - count, to: 0, by: -count) {
                guard let place = Range(NSRange(location: start + digit, length: 1), in: result),
                      result[place].inlinePresentationIntent?.contains(.code) == true else { continue }
                var gap = AttributedString("\u{200B}")
                gap.mergeAttributes(result[place].runs.first?.attributes ?? AttributeContainer())
                result.insert(gap, at: place.lowerBound)
            }
        }
        return result
    }
}

/// `AddressLines` with the widest groups of digits that fit.
struct AddressLinesText: View {
    let lines: AddressLines

    /// The first text whose groups fit; the last one in any case.
    var body: some View {
        if lines.broken.count == 1 {
            Text(lines.whole)
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(lines.broken.indices, id: \.self) { index in
                    AddressLinesLayout {
                        Text(lines.broken[index])
                        Text(verbatim: String(repeating: "0", count: AddressLines.groups[index]))
                            .monospaced()
                            .lineLimit(1)
                            .hidden()
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

/// Lays out a text as if it were alone, and needs the width of the digits after it: `ViewThatFits`
/// would otherwise ask for the whole text on one line.
private struct AddressLinesLayout: Layout {
    /// The size of the text; without a proposed width, as wide as the digits.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard proposal.width == nil else { return subviews[0].sizeThatFits(proposal) }
        let width = subviews[1].sizeThatFits(.unspecified).width.rounded(.up)
        return CGSize(width: width, height: subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    /// Places the text, and the hidden digits over it.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        subviews[1].place(at: bounds.origin, proposal: .unspecified)
    }

    /// The first line of the text, for rows aligned by it.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        bounds.minY + subviews[0].dimensions(in: ProposedViewSize(bounds.size))[guide]
    }
}
