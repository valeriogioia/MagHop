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
/// `contacts-received`): initials, the public name and the short address, the text the sender added,
/// and under a line what it offers. All of it is one button. The name is always the one in the card,
/// never a local label. A card that offers nothing is no button and ends after its text; one that is
/// not verified says only that.
struct SharedContactBubble: View {
    let card: SharedContact
    let isOutgoing: Bool
    /// What the card offers now, by its address.
    let state: SharedContactState?
    /// Why the card says nothing yet; nil shows it.
    let withheld: String?
    /// The text the sender added.
    let note: String?
    /// Carries the action out; nil where the chat offers none.
    let open: (() -> Void)?

    @Environment(\.conversationColors) private var colors
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.isDuo) private var isDuo
    @ScaledMetric(relativeTo: .callout) private var actionSpacing: CGFloat = 7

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

    /// The card, pressed as a whole when it offers something.
    var body: some View {
        if let withheld {
            SharedContactPlaceholder(reason: withheld)
                .padding(EdgeInsets(top: 14, leading: 15, bottom: 14, trailing: 15))
        } else if let action = SharedContactAction(state), let open {
            Button(action: open) {
                VStack(spacing: 0) {
                    content
                    SharedContactRule(isOutgoing: isOutgoing)
                        // On iPhone Duo as wide as the words over it.
                        .padding(.horizontal, isDuo ? Self.insets.leading : 0)
                    HStack(spacing: actionSpacing) {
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
            content
        }
    }

    /// The person, and the text the sender added.
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            SharedContactIdentity(card: card, isOutgoing: isOutgoing, isOwn: state == .ownAddress)
                .padding(Self.insets)
            if let note {
                ProseWithAddresses(note)
                    .font(ConversationType.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 0, leading: 15, bottom: 13, trailing: 15))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The space around the name and the address.
    static let insets = EdgeInsets(top: 15, leading: 15, bottom: 14, trailing: 15)
}

/// Makes a message with a card that offers something a button for VoiceOver, and leaves every other
/// message as it is.
struct SharedContactButtonRole: ViewModifier {
    /// What the card does; nil for no button.
    let open: (() -> Void)?

    /// The message, with the action when there is one.
    func body(content: Content) -> some View {
        if let open {
            content
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }
        } else {
            content
        }
    }
}

/// In place of a card whose signature is not verified: what it is and why it says no more.
struct SharedContactPlaceholder: View {
    /// "Message not verified yet", or that no check can follow.
    let reason: String

    #if os(macOS)
    private static let titleFont = Font.system(size: 14, weight: .semibold)
    private static let reasonFont = Font.system(size: 13)
    #else
    private static let titleFont = Font.callout.weight(.semibold)
    private static let reasonFont = Font.subheadline
    #endif

    /// The symbol of Contacts beside the words.
    var body: some View {
        HStack(spacing: 12) {
            ContactsSymbol(size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(SharedContact.withheldTitle).font(Self.titleFont)
                Text(reason).font(Self.reasonFont)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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
    /// Whether the address is ours: it then stands under "This is your address".
    var isOwn = false

    @Environment(\.conversationColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            SharedContactAvatar(card: card, size: Self.avatar, isOutlined: isOutgoing)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: isOwn ? ContactShareText.ownAddress : card.title)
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
}
