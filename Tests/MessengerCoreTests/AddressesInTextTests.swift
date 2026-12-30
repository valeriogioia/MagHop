// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@Suite("LXMF addresses in text")
struct AddressesInTextTests {
    static let address = "21c45d3883d3cc96d2102278c1ffa8dc"

    /// The addresses found in a text.
    func found(_ text: String) -> [String] {
        AddressesInText.ranges(in: text).map { String(text[$0]) }
    }

    @Test("A complete address is found in prose, in either case and beside punctuation", arguments: [
        address, "Write to \(address).", "<\(address)>", "Eli’s: “\(address)”", "lxmf:\(address)", "\(address)\n", "🏔️\(address)🏔️",
    ])
    func finds(text: String) {
        #expect(found(text) == [Self.address])
        #expect(found(text.uppercased()) == [Self.address.uppercased()])
    }

    @Test("A part of something longer, or something else, is no address", arguments: [
        "", "Hello", String(address.dropLast()), address + "0", address + address, "x\(address)", "\(address)_1", String(repeating: "g", count: 32),
        "21c45d3883d3cc96 d2102278c1ffa8dc", String(repeating: "é", count: 32),
    ])
    func ignores(text: String) {
        #expect(found(text).isEmpty)
    }

    @Test("Several addresses come in order, and a huge or hostile text stays within the limits")
    func limits() {
        let other = "ee1475a82264881531d6b3ecfe264670"
        #expect(found("\(Self.address) and \(other)") == [Self.address, other])
        #expect(AddressesInText.ranges(in: String(repeating: Self.address + " ", count: 500)).count == AddressesInText.maxAddresses)
        #expect(found(String(repeating: " ", count: AddressesInText.maxScannedLength) + Self.address).isEmpty)
    }
}
