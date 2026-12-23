// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@testable import MessengerUI
import SwiftUI
import Testing

/// The editable address stays on one line (design/Implementation-review-2026-12-23.md, 8).
@MainActor
@Suite("Address field")
struct AddressTextFieldTests {
    /// A full address, wider than the field below.
    private nonisolated static let address = "68ad0b1c2d3e4f5061728394a5b6128c"

    #if os(macOS)
    /// The address in a narrow field: ours, or a field that wraps, for comparison.
    private struct Narrow: View {
        @State var text: String
        var wraps = false
        @FocusState private var focused: Bool

        /// The field, as wide as about 20 digits.
        var body: some View {
            Group {
                if wraps {
                    TextField("LXMF address", text: $text, axis: .vertical).font(.system(.body, design: .monospaced))
                } else {
                    AddressTextField(label: "LXMF address", text: $text, focus: $focused)
                }
            }
            .frame(width: 160)
        }
    }

    /// The height a field takes.
    private func height(_ view: Narrow) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.height
    }

    @Test("A long address takes the height of one line")
    func oneLine() {
        let short = height(Narrow(text: "68"))
        #expect(short > 0)
        #expect(height(Narrow(text: Self.address)) == short)
        #expect(height(Narrow(text: Self.address + Self.address)) == short)
        #expect(height(Narrow(text: Self.address, wraps: true)) > height(Narrow(text: "68", wraps: true)))
    }
    #endif

    @Test("Line breaks are dropped and nothing else changes", arguments: [
        (address, address),
        ("68ad0b1c2d3e4f50\n61728394a5b6128c", address),
        ("68ad0b1c2d3e4f50\r\n61728394a5b6128c\n", address),
        ("<\(address)>", "<\(address)>"),
        ("not an address", "not an address"),
        ("", ""),
    ])
    func singleLine(entry: String, expected: String) {
        #expect(AddressTextField.singleLine(entry) == expected)
    }

    @Test("A pasted address has no spaces; a typed one is refused with its reason", arguments: [
        ("68ad0b1c2d3e4f50 61728394a5b6128c ", address),
        ("68ad0b1c2d3e4f50\n61728394a5b6128c\n", address),
        (address, address),
        (" ", " "),
        ("a", "a"),
    ])
    func pasted(entry: String, expected: String) {
        #expect(AddressTextField.pasted(entry) == expected)
    }
}
