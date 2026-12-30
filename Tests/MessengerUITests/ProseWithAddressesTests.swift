// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Foundation
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

@Suite("Addresses in ordinary text")
@MainActor
struct ProseWithAddressesTests {
    static let address = "21c45d3883d3cc96d2102278c1ffa8dc"

    /// The runs of a text with monospaced digits.
    func monospaced(_ text: AttributedString) -> [String] {
        text.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map { String(text[$0.range].characters) }
    }

    /// A message with `text`, received from somebody.
    func message(_ text: String, signature: SignatureState = .valid) -> StoredMessage {
        StoredMessage(peer: Data(repeating: 2, count: 16), direction: .inbound, text: text, date: Date(timeIntervalSince1970: 0), signature: signature)
    }

    @Test("Only the address is monospaced, and no character changes", arguments: [SignatureState.valid, .unknownSender, .invalid])
    func marks(signature: SignatureState) {
        let text = "Eli’s address is \(Self.address), see https://example.com/\(Self.address) 🏔️"
        let content = MessageLinkText.content(for: message(text, signature: signature))
        #expect(String(content.characters) == text)
        // The one in a link belongs to the link; an unsafe message has no links.
        #expect(monospaced(content).count == (signature == .invalid ? 2 : 1) && monospaced(content).first == Self.address)
        #expect(MessageLinkText.content(for: message("No address")).runs.allSatisfy { $0.inlinePresentationIntent == nil })
        #expect(AddressLines(AttributedString("No address")) == nil)
    }

    @Test("Breaks are only between the groups of digits, and invisible", arguments: [16, 8, 4])
    func breaks(count: Int) throws {
        let text = "🏔️ First \(Self.address), then \(Self.address.uppercased())."
        let lines = try #require(AddressLines(AttributedString(text)))
        let broken = String(AddressLines.breaking(lines.whole, every: count).characters)
        #expect(broken.replacingOccurrences(of: "\u{200B}", with: "") == text)
        let digits = Array(Self.address)
        let groups = stride(from: 0, to: 32, by: count).map { String(digits[$0 ..< $0 + count]) }.joined(separator: "\u{200B}")
        #expect(broken == "🏔️ First \(groups), then \(groups.uppercased()).")
    }

    @Test("Selected text on the Mac has no invisible characters")
    func selection() throws {
        let lines = try #require(AddressLines(AttributedString("To \(Self.address)")))
        #expect(lines.broken.map { String($0.characters) } == ["To \(Self.address)"])
    }

    @Test("An address takes one line where it fits, else lines of 16, 8 or 4 digits")
    func fits() throws {
        var whole = AttributedString(Self.address)
        whole.inlinePresentationIntent = .code
        let lines = AddressLines(marked: whole, breaks: true)
        #expect(lines.broken.count == AddressLines.groups.count)
        let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
        let digit = ("0" as NSString).size(withAttributes: [.font: font]).width
        /// The height of the text in a space for a number of digits.
        func height(_ digits: CGFloat) -> CGFloat {
            let view = AddressLinesText(lines: lines).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
            return NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: (digits + 0.5) * digit, height: 10_000)).height
        }
        let line = height(40)
        for (digits, count) in [(32.0, 1.0), (31, 2), (16, 2), (15, 4), (8, 4), (7, 8), (4, 8)] {
            #expect(abs(height(digits) - line * count) <= count, "\(digits) digits fit: \(height(digits)) for \(count) lines of \(line)")
        }
    }

    @Test("The words of a search result are marked without losing the digits of an address")
    func search() {
        let content = MessageLinkText.content(for: message("Write to \(Self.address)"))
        let marked = SearchHighlight.marking("21c45d", in: content)
        #expect(monospaced(marked).joined() == Self.address)
        #expect(marked.runs.contains { $0.backgroundColor != nil && String(marked[$0.range].characters) == "21c45d" })
    }
}
#endif
