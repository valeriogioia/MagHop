// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// Share contact on the Mac (`contacts-share`): the public card exactly as it is sent over the saved
/// contacts who can get it, with **Cancel** and **Send** in the footer. Nobody is chosen at first; a
/// second click on the chosen row takes the choice back.
struct MacShareContactPanel: View {
    let contacts: ContactsModel
    /// The contact to share.
    let destination: Data
    /// Opens the chat with the recipient, once the card is in its queue.
    let sent: (Data) -> Void
    /// Goes back to where Share contact was chosen.
    let close: () -> Void

    @ViewState private var share: ContactShareModel?

    /// The panel; a contact that cannot be shared any more goes back at once.
    var body: some View {
        ZStack {
            if let share {
                MacShareContactForm(share: share, sent: sent, close: close)
            } else {
                Color.clear
            }
        }
        .onAppear {
            guard share == nil else { return }
            share = ContactShareModel(sharing: destination, contacts: contacts)
            if share == nil { close() }
        }
    }
}

/// The card, the recipients and the footer of `MacShareContactPanel`.
private struct MacShareContactForm: View {
    @Bindable var share: ContactShareModel
    let sent: (Data) -> Void
    let close: () -> Void

    /// Why the last Send sent nothing.
    @ViewState private var problem: String?
    /// The width of the list with its scroll bar; nil before it is laid out.
    @ViewState private var listWidth: CGFloat?
    @FocusState private var focus: ActivePeerFocus?

    /// The panel.
    var body: some View {
        let results = share.results()
        MacPanel(title: ContactShareText.share) {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    heading(results, proxy: proxy)
                    list(results, proxy: proxy)
                }
                .macPeerSearchKeys(isEnabled: true) { press($0, in: proxy) }
            }
        } footer: {
            if let problem {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundStyle(MagHopStyle.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Cancel", action: leave)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button(action: send) {
                HStack(spacing: 6) {
                    Image(systemName: "paperplane.fill")
                    Text(verbatim: share.sendTitle(on: .wide)).truncationMode(.middle)
                }
            }
            .buttonStyle(.macPanel(.main))
            .disabled(share.recipient == nil || share.isSending)
            // Return chooses the recipient, so Send takes Command-Return.
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(share.spokenSendTitle)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .screen)
        .onKeyPress(.tab) {
            // The first Tab goes to the search, also while Tab moves between all controls.
            guard focus == .screen else { return .ignored }
            focus = results.showsField ? .field : .offer
            return .handled
        }
        .onAppear {
            share.open()
            focus = .screen
        }
        .onChange(of: results.focus(keeping: focus)) { _, kept in
            if focus != kept { focus = kept }
        }
        .onChange(of: share.recipient) { _, recipient in
            if recipient != nil {
                problem = nil
            } else if share.dropUnavailableRecipient() {
                report(.recipientUnavailable)
            }
        }
        .onChange(of: share.announcement) { _, announcement in
            guard let announcement else { return }
            var words = AttributedString(announcement.text)
            words.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(words).post()
        }
        .onChange(of: results.destinations) {
            if share.dropUnavailableRecipient() { report(.recipientUnavailable) }
        }
        .onDisappear { share.close() }
        #if DEBUG
        .task {
            if await SharedContactBoard.play(share) { focus = .field }
        }
        #endif
    }

    /// The card, its note, Send to and the field, in place over the list.
    private func heading(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SharedContactPreview(card: share.offer.card, splitsAddress: false)
            Text(ContactShareText.note(share.offer.card))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 3)
                .padding(.top, 7)
                .padding(.bottom, 14)
            Text(ContactShareText.sendTo)
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)
            if results.showsField {
                MacPanelField(
                    label: ContactShareText.fieldLabel, prompt: SavedContactText.prompt, text: $share.text,
                    systemImage: "magnifyingglass", fill: MagHopThemedStyle.mutedFill,
                    clearLabel: SavedContactText.clearLabel, focused: $focus, place: .field
                ) {
                    _ = press(.confirm, in: proxy)
                }
                .padding(.top, 5)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    /// The people by section, or why there is nobody.
    @ViewBuilder
    private func list(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        if results.state == .people {
            ScrollView {
                RecipientList(
                    results: results, share: share, surface: .wide, keyboard: $focus, marked: focus,
                    choose: { share.choose($0, on: .wide) }, press: { press($0, in: proxy) }
                )
                // As wide as the card and the field, also beside a scroll bar that always shows (with a
                // mouse): the bar takes the space at the side.
                .frame(width: listWidth.map { max(0, $0 - 36) })
                .padding(.leading, 18)
                .padding(.trailing, listWidth == nil ? 18 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 15)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
            .onChange(of: share.text) {
                if let first = share.results().destinations.first { proxy.scrollTo(first, anchor: .bottom) }
            }
        } else {
            RecipientsEmptyView(results: results, surface: .wide, keyboard: $focus) {
                share.text = ""
                focus = .field
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// Goes back without sending; a Send under way opens no chat.
    private func leave() {
        share.close()
        close()
    }

    /// Hands the card over and opens the chat with the recipient, or says why it could not.
    private func send() {
        guard let recipient = share.recipient else { return }
        Task { @MainActor in
            switch await share.send() {
            case .success?: sent(recipient)
            case .failure(let refusal)?: report(refusal)
            case nil: break
            }
        }
    }

    /// Says beside Send why the card cannot go out, also to VoiceOver.
    private func report(_ refusal: ContactShareRefusal) {
        problem = ContactShareText.refusal(refusal)
        AccessibilityNotification.Announcement(ContactShareText.refusal(refusal)).post()
    }

    /// Carries out a key with the people listed now; false leaves it to the system.
    private func press(_ key: ActivePeerKey, in proxy: ScrollViewProxy) -> Bool {
        switch share.press(key, focus: focus, on: .wide, in: share.results()) {
        case .ignored: return false
        case .focus(let target):
            // A row out of view is not built, so it cannot take the focus yet.
            if case .row(let destination) = target { proxy.scrollTo(destination) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                focus = target
            }
        // Only chooses: a key held or pressed again does not take the choice back.
        case .open(let destination): share.select(destination)
        case .close: leave()
        case .handled, .cancelConfirmation, .addContact, .back: break
        }
        return true
    }
}

/// Review contact for a card of a chat on the Mac (`contacts-review`): who shared it, the whole
/// address and an optional local name, with **Cancel** and **Save contact** in the footer. Return in
/// the field saves. A blocked address has only **Done**.
struct MacSharedContactReviewPanel: View {
    /// Goes back to the chat after Save contact.
    let saved: () -> Void
    /// Goes back to the chat without saving.
    let close: () -> Void

    @ViewState private var review: SharedContactReview
    @FocusState private var isTyping: Bool
    @Environment(\.magHopTheme) private var theme

    /// Creates the review of the card in a message.
    init(source: SharedContactSource, contacts: ContactsModel, saved: @escaping () -> Void, close: @escaping () -> Void) {
        self.saved = saved
        self.close = close
        _review = ViewState(initialValue: SharedContactReview(source: source, contacts: contacts))
    }

    /// The panel.
    var body: some View {
        MacPanel(title: ContactShareText.review) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let card = review.card {
                        form(card)
                    } else {
                        ContactEmptyState(
                            systemImage: "person.crop.circle.badge.questionmark", title: ContactShareText.unavailable, message: ""
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
        } footer: {
            if review.failed {
                Text(ContactShareText.saveFailed)
                    .font(.system(size: 12))
                    .foregroundStyle(MagHopStyle.error)
            }
            Spacer(minLength: 0)
            if review.card != nil, review.canSave {
                Button("Cancel", action: close)
                    .buttonStyle(.macPanel(.plain))
                    .keyboardShortcut(.cancelAction)
                Button(review.saveTitle, action: save)
                    .buttonStyle(.macPanel(.main))
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Done", action: close)
                    .buttonStyle(.macPanel(.main))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    /// The person, the address, and the name with the advice, or that the address is blocked.
    @ViewBuilder
    private func form(_ card: SharedContact) -> some View {
        VStack(spacing: 4) {
            SharedContactAvatar(card: card, size: 66)
                .padding(.bottom, 8)
            Text(verbatim: card.title)
                .font(.system(size: 21, weight: theme.titleWeight))
                .accessibilityAddTraits(.isHeader)
            Text(review.sharedBy)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        VStack(alignment: .leading, spacing: 8) {
            MacPanelHeading(title: "LXMF address")
                .padding(.leading, 4)
            AddressCopyCard(address: card.destination)
                .environment(\.isContactPane, true)
        }
        .padding(.top, 20)
        if review.canSave {
            MacContactNameField(text: $review.name, prompt: "Contact name", focused: $isTyping, submit: save)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .accessibilityHidden(true)
                Text(ContactShareText.advice(card))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .padding(.top, 14)
        } else {
            Text(review.state == .blocked ? ContactShareText.blocked : ContactShareText.unavailable)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 18)
        }
    }

    /// Save contact.
    private func save() {
        if review.save() { saved() }
    }
}
#endif
