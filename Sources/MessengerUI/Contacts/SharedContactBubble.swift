// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// What the button of a card in a chat does.
enum SharedContactAction: Equatable {
    /// Opens Review contact.
    case add
    /// Opens the details of a saved contact, or says that the address is blocked.
    case view

    /// The action a card offers in its state; nil for our own address and for a card that cannot be
    /// trusted.
    init?(_ state: SharedContactState?) {
        switch state {
        case .new: self = .add
        case .saved, .blocked: self = .view
        case .ownAddress, .unverified, nil: return nil
        }
    }

    /// The words of the button.
    var title: String { self == .add ? ContactShareText.add : ContactShareText.view }
}

/// A contact card in a bubble (`mvp-contact-share`, `mvp-contact-receive`, `contacts-sent`,
/// `contacts-received`): initials, the public name and the short address, and under a line what it
/// offers. All of it is one button. The name is always the one in the card, never a local label.
struct SharedContactBubble: View {
    let card: SharedContact
    let isOutgoing: Bool
    /// What the card offers; nil leaves the line out.
    let action: SharedContactAction?
    /// Carries the action out.
    let open: () -> Void

    @Environment(\.conversationColors) private var colors
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.isDuo) private var isDuo

    /// The widest the bubble gets, which it fills: `.mv-message[data-contacts-card]` on iPhone, and
    /// the wide and Duo boards.
    static func width(for layout: WindowLayout?) -> CGFloat {
        #if os(macOS)
        220
        #else
        layout == nil ? 269 : 240
        #endif
    }

    #if os(macOS)
    private static let actionFont = Font.system(size: 14, weight: .semibold)
    private static let actionHeight: CGFloat = 38
    private static let showsChevron = true
    #else
    private static let actionFont = Font.callout.weight(.semibold)
    private static let actionHeight: CGFloat = 46
    private static var showsChevron: Bool { !MagHopDevice.isPhone }
    #endif

    /// The card, pressed as a whole.
    var body: some View {
        if let action {
            Button(action: open) {
                VStack(spacing: 0) {
                    SharedContactIdentity(card: card, isOutgoing: isOutgoing)
                        .padding(Self.insets)
                    SharedContactRule(isOutgoing: isOutgoing)
                        // On iPhone Duo as wide as the words over it.
                        .padding(.horizontal, isDuo ? Self.insets.leading : 0)
                    HStack(spacing: 7) {
                        if action == .add { Image(systemName: "person.badge.plus") }
                        Text(action.title)
                            .fixedSize(horizontal: false, vertical: true)
                        if action == .view, Self.showsChevron {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                    }
                    .font(Self.actionFont)
                    .foregroundStyle(isOutgoing ? colors.outgoingText : colors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: Self.actionHeight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            SharedContactIdentity(card: card, isOutgoing: isOutgoing)
                .padding(Self.insets)
        }
    }

    /// The space around the name and the address.
    static let insets = EdgeInsets(top: 15, leading: 15, bottom: 14, trailing: 15)
}

/// The line between the parts of a card in a bubble.
struct SharedContactRule: View {
    let isOutgoing: Bool

    @Environment(\.conversationColors) private var colors

    /// A hairline in the colour of the bubble.
    var body: some View {
        Rectangle()
            .fill(isOutgoing ? AnyShapeStyle(colors.outgoingText.opacity(0.22)) : AnyShapeStyle(colors.hairline))
            .frame(height: 1)
    }
}

/// The initials, the public name and the short address of a card, with the largest text over each
/// other.
struct SharedContactIdentity: View {
    let card: SharedContact
    let isOutgoing: Bool

    @Environment(\.conversationColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isDuo) private var isDuo

    #if os(macOS)
    private static let avatar: CGFloat = 42
    private static let nameFont = Font.system(size: 15.5, weight: .bold)
    private static let addressFont = Font.system(size: 13, design: .monospaced)
    #else
    private static var avatar: CGFloat { MagHopDevice.isPhone ? 51 : 46 }
    private static let nameFont = Font.title3.weight(.bold)
    private static let addressFont = Font.system(.subheadline, design: .monospaced)
    #endif

    /// The parts beside each other.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            avatar
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: card.title)
                    .font(Self.nameFont)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: ActivePeerText.shortAddress(card.destination))
                    .font(Self.addressFont)
                    .foregroundStyle(isOutgoing ? AnyShapeStyle(colors.outgoingText.opacity(0.92)) : AnyShapeStyle(.secondary))
                    .environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Whether the initials on our bubble have colours of their own: on iPhone and iPhone Duo.
    private var hasOutgoingAvatar: Bool {
        #if os(macOS)
        false
        #else
        isOutgoing && (MagHopDevice.isPhone || isDuo)
        #endif
    }

    /// The initials: on our bubble white on cobalt, and on iPhone Duo in the accent on the surface.
    @ViewBuilder
    private var avatar: some View {
        if hasOutgoingAvatar {
            Text(Formatting.initials(StoredPeer(destination: card.destination, displayName: ActivePeerText.visibleName(card.name))))
                .font(.system(size: Self.avatar * 0.36, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(isDuo ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.white))
                .frame(width: Self.avatar, height: Self.avatar)
                .background(isDuo ? AnyShapeStyle(MagHopSurface.group) : AnyShapeStyle(MagHopPalette.color(0x0D34E5)), in: Circle())
        } else {
            SharedContactAvatar(card: card, size: Self.avatar)
        }
    }
}
