// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// One person of the address book under **Contacts**.
public struct SavedContactRow: Equatable, Identifiable, Sendable {
    /// The full `lxmf.delivery` destination hash, which identifies the row.
    public let destination: Data
    /// The saved name, else the announced one; nil without either.
    public let name: String?
    /// The letter of the section, or `SavedContactText.otherSection`.
    public let section: String
    /// Whether the contact is blocked. Show initials instead of the photo then.
    public let isBlocked: Bool
    /// The personal status, when it is the line under the name; nil for a blocked person and
    /// for one whose address has to be there.
    public let status: String?
    /// The short address, for example `8d4901…9a6c`, of a person who is blocked, has no name, or
    /// shares the name with another contact. A search never takes it away.
    public let shortAddress: String?

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - status: The personal status in effect, if any.
    ///   - isAmbiguous: Whether another contact has the same name.
    public init(
        destination: Data, name: String?, section: String, isBlocked: Bool = false, status: String? = nil,
        isAmbiguous: Bool = false
    ) {
        let showsAddress = isBlocked || isAmbiguous || name == nil
        self.destination = destination
        self.name = name
        self.section = section
        self.isBlocked = isBlocked
        self.status = showsAddress || status?.isEmpty == true ? nil : status
        shortAddress = showsAddress ? ActivePeerText.shortAddress(destination) : nil
    }

    /// The full address, never the position in the list.
    public var id: Data { destination }

    /// The name, or "Unnamed · " and the last four address digits.
    public var title: String { name ?? ContactFormatting.unnamedLabel(destination) }

    /// What VoiceOver reads for the single button of the row: name, block or status, and the
    /// last four address digits.
    public var accessibilityLabel: String {
        [
            name ?? ActivePeerText.unnamed, isBlocked ? ActivePeerState.blocked.label : status,
            "Address ending in \(ActivePeerText.spelled(destination.hex.suffix(4)))",
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The people under one letter.
public struct SavedContactSection: Equatable, Identifiable, Sendable {
    /// The letter, or `SavedContactText.otherSection`.
    public let letter: String
    /// The people, by name.
    public let rows: [SavedContactRow]

    /// The letter, which no other section has.
    public var id: String { letter }
}

/// What **Contacts** shows.
public enum SavedContactListState: Equatable, Sendable {
    /// The sections: everybody, or those who match.
    case people
    /// Nobody saved matches. Offers Clear search.
    case noMatch
    /// Nobody is saved. Offers Add contact, and there is no search field.
    case noContacts
}

/// **Contacts** at one moment: the people by letter, the count, and the words of an empty list.
public struct SavedContactResults: Equatable, Sendable {
    /// The words searched.
    public let query: PeerSearchQuery
    /// The people to show, by letter.
    public let sections: [SavedContactSection]
    /// How many contacts are saved.
    public let total: Int
    /// What the list shows.
    public let state: SavedContactListState
    /// The addresses shown, in order across the sections.
    public let destinations: [Data]
    /// Everybody saved, also while a search hides them.
    private let everybody: [SavedContactRow]

    /// Searches the address book.
    ///
    /// - Parameters:
    ///   - rows: Everybody saved, with the people of a section next to each other.
    ///   - query: The words typed. They are looked for in the name shown and the full address,
    ///     and never in the announced name of somebody saved under another one.
    public init(rows: [SavedContactRow], query: PeerSearchQuery) {
        self.query = query
        everybody = rows
        total = rows.count
        let matches = query.isBlank ? rows : rows.filter { row in
            query.matches(name: row.name) || query.matches(address: row.destination)
        }
        destinations = matches.map(\.destination)
        var sections: [SavedContactSection] = []
        var start = matches.startIndex
        while start < matches.endIndex {
            let letter = matches[start].section
            let end = matches[start...].firstIndex { $0.section != letter } ?? matches.endIndex
            sections.append(SavedContactSection(letter: letter, rows: Array(matches[start..<end])))
            start = end
        }
        self.sections = sections
        state = rows.isEmpty ? .noContacts : matches.isEmpty ? .noMatch : .people
    }

    /// The contact of an address, also when the search hides it; nil when it is not saved.
    public func contact(_ destination: Data) -> SavedContactRow? {
        everybody.first { $0.destination == destination }
    }

    /// Whether the search field and the + of the title are shown: somebody is saved.
    public var showsField: Bool { state != .noContacts }

    // MARK: - Words

    /// The count beside the title: "12 contacts", or "2 of 12 contacts" while searching; nil
    /// when nobody is saved.
    public var countText: String? {
        guard total > 0 else { return nil }
        let people = total == 1 ? "1 contact" : "\(total) contacts"
        return query.isBlank ? people : "\(destinations.count) of \(people)"
    }

    /// What VoiceOver says after an edit.
    public func spokenCount(on surface: ActivePeerSurface) -> String {
        guard let countText else { return "No contacts yet." }
        return state == .noMatch && surface == .phone ? "No matching contacts." : countText
    }

    /// The title shown in place of the people; nil while there are some.
    public var title: String? {
        switch state {
        case .people: nil
        case .noMatch: "No matching contacts"
        case .noContacts: "No contacts yet"
        }
    }

    /// The line under `title`; nil while there are people.
    public func message(on surface: ActivePeerSurface) -> String? {
        switch (state, surface) {
        case (.people, _): nil
        case (.noMatch, _): "Try a different name or address."
        case (.noContacts, .phone): "Save a contact to find them here, even before your first chat."
        case (.noContacts, .duo): "Save a contact to find them here."
        case (.noContacts, .wide): "Save a name and LXMF address to find them here."
        }
    }

    /// The button under `message(on:)`: Clear search or Add contact. It has the focus `.offer`.
    public var offerTitle: String? {
        switch state {
        case .people: nil
        case .noMatch: SavedContactText.clearLabel
        case .noContacts: SavedContactText.add
        }
    }

    // MARK: - Focus

    /// Where the focus belongs after the list changed: a row keeps it by address. When the row
    /// left, the field has it, or Add contact when nobody is saved.
    public func focus(keeping focus: ActivePeerFocus?) -> ActivePeerFocus? {
        switch focus {
        case nil, .section, .screen: return focus
        case .row(let destination) where destinations.contains(destination): return focus
        case .offer where offerTitle != nil: return focus
        case .field, .offer, .row: return showsField ? .field : .offer
        }
    }
}

/// The fixed words of **Contacts**.
public enum SavedContactText {
    /// The title, the label of the button in Chats, and its VoiceOver label when only the symbol
    /// fits.
    public static let title = "Contacts"
    /// The prompt of the field.
    public static let prompt = "Name or address"
    /// The VoiceOver label of the field.
    public static let fieldLabel = "Search contacts"
    /// The clear button, and the offer when nobody matches.
    public static let clearLabel = "Clear search"
    /// The + of the title, and the offer when nobody is saved.
    public static let add = "Add contact"
    /// The VoiceOver hint of a row.
    public static let rowHint = "Show contact details"
    /// The title of a contact's details.
    public static let details = "Contact details"
    /// The VoiceOver label of Back in the details.
    public static let back = "Back to Contacts"
    /// Shown beside the list on iPhone Duo while nobody is chosen, under `details`.
    public static let choose = "Choose a saved contact to see their address."
    /// Shown after Add contact returned to the list.
    public static let saved = "Contact saved."
    /// The command that opens the question, in the menu of a row and at the end of the details.
    public static let remove = "Remove from Contacts"
    /// The menu command that copies the full address.
    public static let copyAddress = "Copy address"
    /// Shown after `copyAddress`.
    public static let addressCopied = "Address copied to clipboard"
    /// Shown when the contact is still saved because the change could not be written.
    public static let removeFailed = "Couldn’t remove contact."
    /// The section of names that do not start with a letter, and of people without a name.
    public static let otherSection = "#"
}

/// The question before **Remove from Contacts**, and what is said once the contact is gone.
public struct ContactRemovalQuestion: Equatable, Identifiable, Sendable {
    /// The full address of the contact.
    public let destination: Data
    /// "Remove Eli Brooks from Contacts?", with the last four address digits of a namesake.
    public let title: String
    /// What stays and what ends.
    public let message: String
    /// "Eli Brooks removed from Contacts".
    public let done: String

    /// The address: there is one question about a contact.
    public var id: Data { destination }

    /// Writes the question.
    ///
    /// - Parameters:
    ///   - name: The name shown; nil without one, where the address digits stand in.
    ///   - isAmbiguous: Whether another contact has the same name.
    init(destination: Data, name: String?, isAmbiguous: Bool, isBlocked: Bool) {
        self.destination = destination
        // The name is untrusted text, so its direction stays its own.
        let shown = "\u{2068}\(name ?? ContactFormatting.unnamedLabel(destination))\u{2069}"
        let ending = isAmbiguous ? " · \(destination.hex.suffix(4))" : ""
        title = "Remove \(shown)\(ending) from Contacts?"
        message = isBlocked
            ? "Your messages will stay. This address will stay blocked."
            : "Your messages will stay. This person can still write to you but won’t receive updates you share only with contacts."
        done = "\(shown) removed from Contacts"
    }
}

/// The order of the address book in one language: by name, then by address, and by letter.
struct SavedContactOrder: Equatable, Sendable {
    /// A contact and the name it shows.
    struct Entry: Equatable, Sendable {
        /// The full address.
        let destination: Data
        /// The name shown; nil without one that can be seen.
        let name: String?
    }

    /// Where a contact is in the list.
    struct Place: Equatable, Sendable {
        /// The contact.
        let entry: Entry
        /// The letter of its section.
        let section: String
        /// Whether another contact has a name that looks the same.
        let isAmbiguous: Bool
    }

    /// What was ordered.
    let entries: [Entry]
    /// The places, with those of one section next to each other and `otherSection` last.
    let places: [Place]

    /// The language of the device, whose alphabet orders the names. The app itself is in English,
    /// so `Locale.current` would order Swedish or Spanish names as in English.
    static var deviceLocale: Locale {
        Locale.preferredLanguages.first.map(Locale.init(identifier:)) ?? .current
    }

    /// Orders `entries`, which have one entry per address.
    init(_ entries: [Entry], locale: Locale) {
        self.entries = entries
        var owners: [String: Int] = [:]
        for entry in entries {
            if let name = entry.name { owners[ActivePeerText.nameKey(name), default: 0] += 1 }
        }
        let sorted = entries.map { (entry: $0, hex: $0.destination.hex) }.sorted { lhs, rhs in
            let order = Self.compare(lhs.entry.name ?? "", rhs.entry.name ?? "", locale)
            return order == .orderedSame ? lhs.hex < rhs.hex : order == .orderedAscending
        }
        // A letter's people may be apart in the order of the language, for example names in
        // hiragana and katakana: they come together where the letter appears first.
        var letters: [String] = []
        var groups: [String: [Place]] = [:]
        for (entry, _) in sorted {
            let letter = entry.name.flatMap { Self.letter(of: $0, locale: locale) } ?? SavedContactText.otherSection
            if groups[letter] == nil, letter != SavedContactText.otherSection { letters.append(letter) }
            groups[letter, default: []].append(Place(
                entry: entry, section: letter,
                isAmbiguous: entry.name.map { (owners[ActivePeerText.nameKey($0)] ?? 0) > 1 } ?? false
            ))
        }
        places = (letters + [SavedContactText.otherSection]).flatMap { groups[$0] ?? [] }
    }

    /// Compares two names as a reader of the language expects, with numbers by their value.
    private static func compare(_ lhs: String, _ rhs: String, _ locale: Locale) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric, .widthInsensitive], range: nil, locale: locale)
    }

    /// The letter a name is filed under: É under E, but Å under Å in Swedish, where it is a
    /// letter of its own. Korean syllables are filed under their first consonant. Nil when the
    /// name starts with something else than a letter.
    static func letter(of name: String, locale: Locale) -> String? {
        guard let first = name.first(where: { !$0.isWhitespace && !ActivePeerText.nameKey(String($0)).isEmpty }) else {
            return nil
        }
        let plain = String(first).lowercased(with: locale).folding(options: .widthInsensitive, locale: nil)
        let scalars = Array(plain.decomposedStringWithCanonicalMapping.unicodeScalars)
        guard let base = scalars.first(where: { !$0.properties.isDefaultIgnorableCodePoint }),
              base.properties.generalCategory.isLetter else { return nil }
        if let consonant = hangulConsonant(base) { return consonant }
        let bare = String(Character(base))
        let marks = scalars.dropFirst().filter { $0.properties.canonicalCombiningClass != .notReordered }
        // With an accent, a name of the same letter comes before that letter and a second one.
        // A letter of its own comes after it.
        let whole = String(String.UnicodeScalarView([base] + marks))
        let candidates = [bare] + marks.map { bare + String(Character($0)) }
        let letter = candidates.first { compare(whole, $0 + "z", locale) == .orderedAscending } ?? whole
        let title = letter.precomposedStringWithCanonicalMapping.uppercased(with: locale)
        return title.first.map(String.init)
    }

    /// The first consonant of a decomposed Korean syllable, as a letter that stands on its own.
    private static func hangulConsonant(_ scalar: Unicode.Scalar) -> String? {
        guard (0x1100...0x1112).contains(scalar.value) else { return nil }
        return String(Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")[Int(scalar.value - 0x1100)])
    }
}

private extension Unicode.GeneralCategory {
    /// Whether the category is one of letters.
    var isLetter: Bool {
        switch self {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }
}
