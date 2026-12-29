// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// One saved contact: photo or initials, the name, and under it the short address of a namesake,
/// "Blocked" with the address, or the personal status. The whole row opens the details.
///
/// Each row draws its own part of the section's card, so a long list builds only the rows in view.
struct ContactsRow: View {
    let row: SavedContactRow
    /// Whether the row begins the card of its section.
    let isFirst: Bool
    /// Whether the row ends the card of its section.
    let isLast: Bool
    let model: MessengerModel
    let surface: ActivePeerSurface
    /// Whether the details of this person stand beside the list.
    let isChosen: Bool
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    /// Whether the arrows of a hardware keyboard reached this row while the field keeps the focus.
    var isMarked = false
    let open: () -> Void
    /// Answers a key; false leaves it to the system.
    let press: (ActivePeerKey) -> Bool
    /// Carries out a command of the menu.
    let perform: (SavedContactCommand) -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.activePeerSplit) private var split

    /// What the menu and VoiceOver offer.
    private var commands: [SavedContactCommand] { SavedContactCommand.menu(isBlocked: row.isBlocked) }

    /// The row as one button.
    var body: some View {
        Button(action: open) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(ContactsRowStyle(
            fill: fill, stroke: MagHopThemedStyle.groupStroke, shape: ContactsCardPart(isFirst: isFirst, isLast: isLast, radius: radius),
            isFocused: isMarked || keyboard.wrappedValue == .row(row.id)
        ))
        .overlay(alignment: .bottom) {
            if !isLast {
                Divider().padding(.leading, surface == .phone ? 0 : ContactsRowMetrics.dividerInset)
            }
        }
        #if os(iOS)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            ForEach(commands, id: \.self) { command in
                if command.isDestructive { Divider() }
                Button(role: command.isDestructive ? .destructive : nil) {
                    perform(command)
                } label: {
                    Label(command.title, systemImage: command.systemImage)
                }
                .tint(command.isDestructive ? .red : nil)
            }
        }
        #endif
        .modifier(ActivePeerRowKeyboard(isOn: !MagHopDevice.isPhone || split != nil, open: open, press: press))
        .focused(keyboard, equals: .row(row.id))
        #if os(macOS)
        .macContactMenu(commands, focus: { keyboard.wrappedValue = .row(row.id) }, perform: perform)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityHint(SavedContactText.rowHint)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open() }
        .accessibilityActions {
            ForEach(commands, id: \.self) { command in
                Button(command.title) { perform(command) }
            }
        }
    }

    /// The corners of the card.
    private var radius: CGFloat { surface == .wide ? 14 : MagHopStyle.groupRadius }

    /// The card, or the fill of the chosen chat in Chats.
    private var fill: AnyShapeStyle {
        isChosen ? AnyShapeStyle(PadSelection.fill(theme: theme, scheme: scheme)) : AnyShapeStyle(MagHopSurface.group)
    }

    /// The name and the details beside the avatar; with the largest text the details have the
    /// whole width below.
    @ViewBuilder
    private var content: some View {
        if dynamicTypeSize.isAccessibilitySize {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        avatar(size: 52)
                        name
                    }
                    details
                }
                Spacer(minLength: 0)
                chevron
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .duoTextColors(isSelected: isChosen)
        } else {
            HStack(spacing: ContactsRowMetrics.gap) {
                avatar(size: surface == .wide ? ContactsRowMetrics.avatar : 42)
                VStack(alignment: .leading, spacing: ContactsRowMetrics.lineGap) {
                    name.lineLimit(2)
                    details.lineLimit(1)
                }
                Spacer(minLength: 8)
                chevron
            }
            .padding(.horizontal, ContactsRowMetrics.inset)
            .padding(.vertical, 8)
            .frame(minHeight: ContactsRowMetrics.minimumHeight)
            .duoTextColors(isSelected: isChosen)
        }
    }

    /// The photo with the badge of an open link, or only the initials of a blocked person.
    @ViewBuilder
    private func avatar(size: CGFloat) -> some View {
        let peer = StoredPeer(destination: row.id, displayName: row.name)
        if row.isBlocked {
            PeerAvatar(peer: peer, size: size, tones: .candidates)
        } else {
            LinkedPeerAvatar(peer: peer, size: size, isLinkOpen: model.isDirectLinkOpen(row.id), tones: .candidates)
        }
    }

    /// The saved name.
    private var name: some View {
        Text(verbatim: row.title)
            .font(surface == .wide ? ContactsRowMetrics.name : .body.weight(.semibold))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "Blocked · aa3c01…8217", the short address of a namesake, or the person's own words.
    @ViewBuilder
    private var details: some View {
        if row.shortAddress != nil || row.status != nil {
            HStack(spacing: 5) {
                if row.isBlocked, surface != .duo { Image(systemName: "nosign") }
                if let address = row.shortAddress {
                    let digits: Text = Text(verbatim: address).font(surface == .phone ? .system(.subheadline, design: .monospaced) : ContactsRowMetrics.details)
                    Text("\(Text(verbatim: row.isBlocked ? "Blocked · " : ""))\(digits)")
                } else if let status = row.status {
                    Text(verbatim: FileNameText.isolated(status))
                }
            }
            .font(surface == .phone ? .subheadline : ContactsRowMetrics.details)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
        }
    }

    /// The chevron of a row that opens something.
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
    }
}

/// The measures of a row beside the touch text styles: the denser list of the Mac panel
/// (`.mac-panel .directory-row` in design/shared/contacts-wide.css), and iPad and iPhone Duo.
enum ContactsRowMetrics {
    #if os(macOS)
    static let avatar: CGFloat = 34
    static let gap: CGFloat = 11
    static let lineGap: CGFloat = 1
    static let inset: CGFloat = 11
    static let dividerInset: CGFloat = 56
    static let minimumHeight: CGFloat = 50
    static let name = Font.system(size: 14, weight: .semibold)
    static let details = Font.system(size: 12)
    #else
    static let avatar: CGFloat = 40
    static let gap: CGFloat = 12
    static let lineGap: CGFloat = 2
    static let inset: CGFloat = 13
    static let dividerInset: CGFloat = 65
    static let minimumHeight: CGFloat = 60
    static let name = Font.callout.weight(.semibold)
    static let details = Font.subheadline
    #endif
}

/// The part of a section's card behind one row. The first and the last row have its corners.
struct ContactsCardPart: Shape {
    let isFirst: Bool
    let isLast: Bool
    let radius: CGFloat

    /// The filled part.
    func path(in rect: CGRect) -> Path {
        let top = isFirst ? radius : 0
        let bottom = isLast ? radius : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous
        ).path(in: rect)
    }

}

/// The outline of a section's card in one row, without the edges toward the rows around it. It ends
/// at the row, so the frame VoiceOver draws does too.
private struct ContactsCardOutline: Shape {
    let part: ContactsCardPart

    /// The line, one point wide, as a filled shape.
    func path(in rect: CGRect) -> Path {
        let radius = part.radius
        let top = part.isFirst ? 0.5 : -radius * 2
        let bottom = part.isLast ? 0.5 : -radius * 2
        let card = CGRect(x: rect.minX + 0.5, y: rect.minY + top, width: rect.width - 1, height: rect.height - top - bottom)
        return Path(roundedRect: card, cornerRadius: radius, style: .continuous)
            .strokedPath(StrokeStyle(lineWidth: 1))
            .intersection(Path(rect))
    }
}

/// The part of the card under a row, its pressed tint and the ring of the keyboard focus.
struct ContactsRowStyle<Stroke: ShapeStyle>: ButtonStyle {
    let fill: AnyShapeStyle
    let stroke: Stroke
    let shape: ContactsCardPart
    let isFocused: Bool
    /// Whether the row keeps the pressed tint, as the chosen recipient of a card.
    var isTinted = false

    /// The row on its part of the card.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                shape.fill(fill)
                if configuration.isPressed || isTinted { shape.fill(MagHopThemedStyle.infoFill) }
            }
            .overlay { ContactsCardOutline(part: shape).fill(stroke) }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(MagHopThemedStyle.accent, lineWidth: 2.5)
                        .padding(2)
                }
            }
    }
}

/// In place of the list: No contacts yet with Add contact, or No matching contacts with Clear
/// search (`mvp-contacts-states`, `contacts-empty`, `contacts-none`).
struct ContactsEmptyView: View {
    let results: SavedContactResults
    let surface: ActivePeerSurface
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    /// Whether the arrows of a hardware keyboard reached the button while the field keeps the focus.
    var isMarked = false
    /// Opens Add contact.
    let add: () -> Void
    /// Shows everybody again.
    let clear: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The symbol, the words and the button in the middle of the free space.
    var body: some View {
        VStack(spacing: 0) {
            symbol
                .padding(.bottom, surface == .phone ? 18 : 12)
            VStack(spacing: 6) {
                Text(results.title ?? "")
                    .font(Self.titleFont)
                    .accessibilityAddTraits(.isHeader)
                Text(results.message(on: surface) ?? "")
                    .font(surface == .wide ? Self.wideMessageFont : .subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 290)
            action
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, MagHopStyle.screenInset)
        .padding(.vertical, 20)
        .duoTextColors()
    }

    #if os(macOS)
    private static let titleFont = Font.system(size: 20, weight: .bold)
    private static let wideMessageFont = Font.system(size: 13)
    private static let bookSize: CGFloat = 40
    private static let searchSize: CGFloat = 33
    #else
    private static let titleFont = Font.title3.weight(.bold)
    private static let wideMessageFont = Font.callout
    private static let bookSize: CGFloat = 32
    private static let searchSize: CGFloat = 26
    #endif

    /// Whether nobody is saved at all.
    private var hasNobody: Bool { results.state == .noContacts }

    /// The address book or the magnifying glass, on iPhone in the tile of a step.
    @ViewBuilder
    private var symbol: some View {
        if surface == .phone {
            if hasNobody {
                ContactHero { ContactsSymbol(size: 34, relativeTo: .title) }
            } else {
                ContactHero(systemImage: "magnifyingglass")
            }
        } else {
            Group {
                if hasNobody {
                    ContactsSymbol(size: surface == .duo ? 44 : Self.bookSize, relativeTo: .title)
                } else {
                    Image(systemName: "magnifyingglass").font(.system(size: Self.searchSize, weight: .medium))
                }
            }
            .foregroundStyle(MagHopThemedStyle.accent)
            .accessibilityHidden(true)
        }
    }

    #if os(macOS)
    /// Add contact, or Clear search, which ↓ from the field reaches.
    @ViewBuilder
    private var action: some View {
        let title = results.offerTitle ?? ""
        let press = hasNobody ? add : clear
        Button(title, action: press)
            .buttonStyle(.macPanel(hasNobody ? .main : .link))
            .modifier(MacPeerOfferKeyboard(keyboard: keyboard, open: press))
            .focused(keyboard, equals: .offer)
            .padding(.top, 15)
    }
    #else
    /// Add contact, or Clear search.
    @ViewBuilder
    private var action: some View {
        let title = results.offerTitle ?? ""
        if hasNobody {
            Button(action: add) {
                if surface == .duo { Label(title, systemImage: "plus") } else { Text(title) }
            }
            .buttonStyle(ActivePeerCommandStyle(isMain: true))
            .fixedSize(horizontal: surface != .phone && !dynamicTypeSize.isAccessibilitySize, vertical: false)
            .focused(keyboard, equals: .offer)
            .padding(.top, surface == .phone ? 24 : 16)
        } else {
            Button(action: clear) { QuietButtonLabel(title: title).padding(.horizontal, 14) }
                .buttonStyle(.plain)
                .fixedSize(horizontal: surface != .phone && !dynamicTypeSize.isAccessibilitySize, vertical: false)
                .focused(keyboard, equals: .offer)
                .overlay {
                    if isMarked { Capsule().strokeBorder(MagHopThemedStyle.accent, lineWidth: 2.5) }
                }
                .padding(.top, 6)
        }
    }
    #endif
}
