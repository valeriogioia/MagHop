// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import MessengerUI
import Testing

/// A report includes the text of a contact card, so its screens say when the card is not verified.
@Suite("Contact cards in a report")
@MainActor
struct SharedContactReportTests {
    @Test("The line over a card says that it is not verified, and only then")
    func origin() {
        let card = SharedContact(destination: Data(repeating: 1, count: 16), name: "Eli Brooks")
        var message = StoredMessage(
            peer: Data(repeating: 2, count: 16), direction: .inbound, text: card.fallbackText, date: Date(timeIntervalSince1970: 0),
            signature: .unknownSender
        )
        message.sharedContact = card
        #expect(ReportFlowView.origin(of: message, name: "Maya", time: "9:41") == "Maya · 9:41 · Not verified yet")
        message.signature = .valid
        #expect(ReportFlowView.origin(of: message, name: "Maya", time: "9:41") == "Maya · 9:41")
    }
}
