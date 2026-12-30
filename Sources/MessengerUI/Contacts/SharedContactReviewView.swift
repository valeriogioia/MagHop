// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The message with a card, from which its review reads everything again.
struct SharedContactSource: Hashable, Identifiable {
    /// The chat with the message.
    let peer: Data
    /// The message with the card.
    let message: UUID

    /// The message.
    var id: UUID { message }
}

/// What the review of a card holds and does, for the screens of every platform. The card is read
/// from its message each time, so nothing is saved from one that is gone or no longer trusted.
@MainActor
@Observable
final class SharedContactReview {
    /// The local name in the field, first the public name of the card.
    var name: String
    /// Whether the last Save contact could not write the file.
    private(set) var failed = false

    private let contacts: ContactsModel
    private let source: SharedContactSource

    /// Starts the review of the card in a message.
    init(source: SharedContactSource, contacts: ContactsModel) {
        self.source = source
        self.contacts = contacts
        name = contacts.messenger.message(source.message, with: source.peer)?.sharedContact.flatMap { ActivePeerText.visibleName($0.name) } ?? ""
    }

    /// The message, while it is there.
    private var message: StoredMessage? { contacts.messenger.message(source.message, with: source.peer) }

    /// The card, while it can be trusted.
    var card: SharedContact? {
        guard let message, state != .unverified else { return nil }
        return message.sharedContact
    }

    /// What the card offers now.
    var state: SharedContactState? { message.flatMap(contacts.sharedContactState) }

    /// Whether the form shows: the address can be saved, or was just saved elsewhere.
    var canSave: Bool { state == .new || state == .saved }

    /// "Shared by Alex Morgan", or "Shared by you" for our own card.
    var sharedBy: String {
        ContactShareText.sharedBy(message?.direction == .outbound ? nil : contacts.messenger.titleName(source.peer))
    }

    /// The words of the button of the form.
    var saveTitle: String { failed ? "Try again" : ContactShareText.save }

    /// Save contact.
    ///
    /// - Returns: Whether the person is a contact now. A card that stopped offering it, for example
    ///   because the address was blocked meanwhile, changes the screen instead.
    func save() -> Bool {
        guard let message else { return false }
        switch contacts.saveSharedContact(from: message, label: name) {
        case .saved, .alreadySaved: return true
        case .refused: return false
        case .failed:
            failed = true
            AccessibilityNotification.Announcement(ContactShareText.saveFailed).post()
            return false
        }
    }
}

/// Review contact for a card of a chat, on iPhone, iPad and iPhone Duo (`mvp-contact-receive`,
/// `contacts-review`): who shared it, the whole address and an optional local name. Only Save contact
/// saves, and nothing is sent.
struct SharedContactReviewView: View {
    /// Goes back to the chat after Save contact.
    let saved: () -> Void
    /// Goes back to the chat without saving.
    let close: () -> Void

    @ViewState private var review: SharedContactReview
    @FocusState private var isTyping: Bool
    @Environment(\.isDuo) private var isDuo
    @Environment(\.activePeerSplit) private var split
    @Environment(\.magHopTheme) private var theme

    /// Creates the review of the card in a message.
    init(source: SharedContactSource, contacts: ContactsModel, saved: @escaping () -> Void, close: @escaping () -> Void) {
        self.saved = saved
        self.close = close
        _review = ViewState(initialValue: SharedContactReview(source: source, contacts: contacts))
    }

    /// The device.
    private var surface: ActivePeerSurface { ActivePeerSurface(isDuo: isDuo) }

    /// The card over the form, or on the opened iPhone Duo beside it.
    var body: some View {
        Group {
            if surface == .duo, let card = review.card {
                panes(card)
            } else {
                page
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ContactTaskBar(title: ContactShareText.review, surface: surface, hasOwnHeader: split != nil && review.card != nil, close: close))
    }

    /// One scrolling page with Save contact at its end; on iPhone Duo only for a card that is gone.
    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                if surface == .phone {
                    Text(ContactShareText.review)
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                if let card = review.card {
                    person(card)
                    ContactSection(title: "LXMF address") { AddressCopyCard(address: card.destination) }
                        .environment(\.isContactPane, surface == .wide)
                    form(card)
                    if review.canSave { advice(card) }
                } else {
                    unavailable
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        // Not around Save contact, whose label has the colour of the button.
        .duoTextColors()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actions
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 8)
                .background(MagHopSurface.background.ignoresSafeArea(edges: .bottom))
        }
    }

    /// The card and the form on iPhone Duo: on one page while it is closed, beside each other on the
    /// opened display, or on the two sides of the fold with the advice above.
    private func panes(_ card: SharedContact) -> some View {
        ContactTaskPanes(split: split, isTyping: isTyping) { split in
            VStack(spacing: 0) {
                ContactTaskHeader(title: ContactShareText.review, close: close)
                    .padding(.top, split.isSeated ? 6 : 24)
                ScrollView {
                    VStack(spacing: 14) {
                        DuoContactCard(card: card, isStacked: !split.isSeated, detail: review.sharedBy)
                        if split.isSeated, review.canSave { advice(card) }
                    }
                    .padding(.top, split.isSeated ? 10 : 36)
                    .padding(.bottom, 12)
                    .frame(maxWidth: split.isSeated ? 420 : 360)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, split.isSeated ? 32 : 24)
            .duoTextColors()
        } task: {
            duoForm(card)
        }
    }

    /// The name with Save contact, on the closed iPhone Duo under the card. The button is right under
    /// the name while seated, else at the lower edge. It keeps its own colors.
    private func duoForm(_ card: SharedContact) -> some View {
        let isSeated = split?.isSeated == true
        return ScrollView {
            VStack(alignment: .leading, spacing: split == nil ? MagHopStyle.groupGap : isSeated ? 18 : 22) {
                if split == nil {
                    DuoContactCard(card: card, isStacked: false, detail: review.sharedBy).duoTextColors()
                }
                form(card).duoTextColors()
                if isSeated {
                    actions
                } else if review.canSave {
                    advice(card).duoTextColors()
                }
            }
            .frame(maxWidth: split == nil ? .infinity : 420)
            .padding(.horizontal, split == nil ? MagHopStyle.screenInset : isSeated ? 32 : 24)
            .padding(.vertical, split == nil ? 12 : 18)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(split == nil || isSeated ? .top : .center, for: .alignment)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isSeated {
                actions
                    .frame(maxWidth: split == nil ? .infinity : 420)
                    .padding(.horizontal, split == nil ? MagHopStyle.screenInset : 24)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(MagHopSurface.background.ignoresSafeArea(edges: .bottom))
            }
        }
    }

    /// The initials, the public name and who shared them.
    private func person(_ card: SharedContact) -> some View {
        VStack(spacing: 6) {
            SharedContactAvatar(card: card, size: surface == .phone ? 74 : 76)
                .padding(.bottom, 6)
            Text(verbatim: card.title)
                .font(.title2.weight(theme.titleWeight))
                .accessibilityAddTraits(.isHeader)
            Text(review.sharedBy)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The local name, or that the address is blocked.
    @ViewBuilder
    private func form(_ card: SharedContact) -> some View {
        if review.canSave {
            ContactNameField(text: $review.name, prompt: "Contact name")
                .focused($isTyping)
        } else {
            Label(review.state == .blocked ? ContactShareText.blocked : ContactShareText.unavailable, systemImage: "nosign")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The sender cannot say who a third person is.
    private func advice(_ card: SharedContact) -> some View {
        ContactCallout(systemImage: "info.circle", text: ContactShareText.advice(card))
    }

    /// The message is gone, or its signature is not good any more.
    private var unavailable: some View {
        ContactEmptyState(systemImage: "person.crop.circle.badge.questionmark", title: ContactShareText.unavailable, message: "")
    }

    /// Save contact, with why it failed; Done where there is nothing to save.
    private var actions: some View {
        VStack(spacing: 6) {
            if review.failed {
                Label(ContactShareText.saveFailed, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
            }
            if review.canSave {
                MagHopPrimaryButton(title: "\(review.saveTitle)") {
                    isTyping = false
                    if review.save() { saved() }
                }
            } else {
                MagHopPrimaryButton(title: "Done", action: close)
            }
        }
    }
}
