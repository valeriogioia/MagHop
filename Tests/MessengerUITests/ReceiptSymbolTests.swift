// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@testable import MessengerUI
import Testing

/// The symbols of the receipts of a message being sent (design/Transfers-and-files-0.3.0.md, 20).
@MainActor
struct ReceiptSymbolTests {
    /// A clock while nothing happens, the antenna during an attempt, the paper plane for a relay.
    @Test func symbolsOfTheSteps() {
        #expect(MessageRow.symbol(for: .queued) == "clock")
        #expect(MessageRow.symbol(for: .reaching) == "antenna.radiowaves.left.and.right")
        #expect(MessageRow.symbol(for: .waitingForPath) == "hourglass")
        #expect(MessageRow.symbol(for: .waitingForLink) == "hourglass")
        #expect(MessageRow.symbol(for: .waitingForAirtime) == "clock")
        #expect(MessageRow.symbol(for: .waitingForContact) == "clock")
        #expect(MessageRow.symbol(for: .preparing) == "clock")
        #expect(MessageRow.symbol(for: .sendingToRelay) == "paperplane")
    }
}
