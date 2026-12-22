// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import Foundation
@testable import MessengerUI
import Testing

@Suite("Mac save panel names")
@MainActor
struct MacFileSaverTests {
    /// A fixed date, 21 December 2026 at 09:38:05 in the current time zone.
    private static let date = DateComponents(calendar: .current, year: 2026, month: 12, day: 21, hour: 9, minute: 38, second: 5).date!

    @Test("An attachment's own name is kept, without any folder it claims")
    func ownName() {
        #expect(MacFileSaver.suggestedName("cabin.jpg", fallback: "Photo", fileExtension: "jpg", date: Self.date) == "cabin.jpg")
        #expect(MacFileSaver.suggestedName("../../etc/cabin.jpg", fallback: "Photo", fileExtension: "jpg", date: Self.date) == "cabin.jpg")
    }

    @Test("A missing or unusable name gets the dated default with the type's extension")
    func datedDefault() {
        #expect(MacFileSaver.suggestedName("", fallback: "Photo", fileExtension: "jpg", date: Self.date) == "Photo 2026-12-21 at 09.38.05.jpg")
        #expect(MacFileSaver.suggestedName("..", fallback: "Photo", fileExtension: nil, date: Self.date) == "Photo 2026-12-21 at 09.38.05")
    }
}
#endif
