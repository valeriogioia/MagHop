// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import Foundation
@testable import MessengerUI
import Testing

/// Contacts on the Mac: its sheet, and Tab in the details.
@MainActor
struct MacContactsPanelTests {
    /// Contacts is as wide as New chat and decides itself about a click outside, since Add contact
    /// inside it has text to lose.
    @Test func sheet() {
        #expect(MacSheet.contacts.width == MacSheet.newChat.width)
        #expect(!MacSheet.contacts.closesOnOutsideClick)
        #expect(MacSheet.contacts.route == .contacts)
    }

    /// A blocked contact never offers Message, and the question starts with Cancel after Back.
    @Test func controls() {
        #expect(MacContactsControl.details(isBlocked: false, isConfirming: false) == [.back, .message, .share, .remove])
        #expect(MacContactsControl.details(isBlocked: true, isConfirming: false) == [.back, .unblock, .remove])
        #expect(MacContactsControl.details(isBlocked: true, isConfirming: true) == [.back, .cancel, .confirm])
    }

    /// Tab goes around the controls in both directions, and starts at an end without a focus.
    @Test func tab() {
        let controls: [MacContactsControl] = [.back, .cancel, .confirm]
        #expect(MacContactsControl.next(after: .back, in: controls, isBackward: false) == .cancel)
        #expect(MacContactsControl.next(after: .confirm, in: controls, isBackward: false) == .back)
        #expect(MacContactsControl.next(after: .back, in: controls, isBackward: true) == .confirm)
        #expect(MacContactsControl.next(after: nil, in: controls, isBackward: false) == .back)
        #expect(MacContactsControl.next(after: .add, in: controls, isBackward: true) == .confirm)
        #expect(MacContactsControl.next(after: nil, in: [], isBackward: false) == nil)
    }
}
#endif
