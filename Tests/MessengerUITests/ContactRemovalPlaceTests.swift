// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
#endif
import Foundation
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

@MainActor
@Suite("The menu of a contact and what follows a removal")
struct ContactRemovalPlaceTests {
    /// A blocked contact offers no message and is not shared; the red command is always last.
    @Test func commands() {
        #expect(SavedContactCommand.menu(isBlocked: false) == [.message, .share, .copyAddress, .remove])
        #expect(SavedContactCommand.menu(isBlocked: true) == [.copyAddress, .remove])
        #expect(SavedContactCommand.allCases.filter(\.isDestructive) == [.remove])
    }

    /// The list gets the notice and the next row, and keeps both contacts' places on a failure.
    @Test func place() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ContactRemoval-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16)), store: try MessengerStore(directory: folder)
        )
        let contacts = ContactsModel.shared(for: model)
        let ada = Data(repeating: 1, count: 16)
        let bea = Data(repeating: 2, count: 16)
        contacts.save(ada, alias: "Ada")
        contacts.save(bea, alias: "Bea")
        let place = ContactsPlace()
        #expect(!place.remove(ada), "Contacts is closed")
        place.start(contacts: contacts, isDuo: false)
        place.choose(ada)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        let failed = place.remove(ada)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        #expect(!failed)
        #expect(place.notice == nil && place.nextFocus == nil && place.book?.selection == ada)

        #expect(place.remove(ada))
        #expect(place.notice?.text == "\u{2068}Ada\u{2069} removed from Contacts")
        #expect(place.nextFocus == .row(bea) && place.book?.selection == nil)
    }

    #if os(macOS)
    /// Shift-F10 opens the menu, F10 alone and the other keys do not.
    @Test func macMenu() {
        let f10 = String(MacContactMenu.f10)
        #expect(MacContactMenu.opens(characters: f10, modifiers: [.shift]))
        #expect(!MacContactMenu.opens(characters: f10, modifiers: []))
        #expect(!MacContactMenu.opens(characters: f10, modifiers: [.shift, .command]))
        #expect(!MacContactMenu.opens(characters: "f", modifiers: [.shift]))
        var chosen: [SavedContactCommand] = []
        let menu = MacContactMenu.make(SavedContactCommand.menu(isBlocked: false)) { chosen.append($0) }
        #expect(menu.items.map(\.title) == ["Message", "Share contact", "Copy address", "", "Remove from Contacts"])
        #expect(menu.items[3].isSeparatorItem)
        let item = menu.items[4]
        // The words stay on the highlight, in its own color, and turn red again after it.
        func color() -> NSColor? {
            item.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        }
        #expect(color() == .systemRed)
        menu.delegate?.menu?(menu, willHighlight: item)
        #expect(item.attributedTitle?.string == "Remove from Contacts" && color() == .selectedMenuItemTextColor)
        menu.delegate?.menu?(menu, willHighlight: menu.items[0])
        #expect(color() == .systemRed)
        #expect(menu.items.allSatisfy { $0.isSeparatorItem || $0.image != nil })
        // Without an application object the menu itself sends nothing.
        _ = (item.target as? NSObject)?.perform(item.action, with: item)
        #expect(chosen == [.remove])
    }
    #endif
}
