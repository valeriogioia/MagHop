// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "New chat" (`mvp-inbox`, third screen): saved contacts, peers active in the last 30 minutes,
/// and peers heard earlier, searchable by name or address, plus "chat by address", which opens a
/// thread with an address before its first announce. A destination with a conversation reuses it.
///
/// Push it on a `NavigationStack`; Enter LXMF address and Scan QR code push on the same stack.
struct NewChatView: View {
    /// The app model.
    let model: MessengerModel
    /// Opens the conversation with a destination.
    let onOpenConversation: (Data) -> Void

    private let contacts: ContactsModel

    @ViewState private var query = ""

    /// Creates the screen, with the words carried from a search of the active peers, if any.
    init(model: MessengerModel, search: NewChatSearch? = nil, onOpenConversation: @escaping (Data) -> Void) {
        _query = ViewState(initialValue: search?.fieldText ?? "")
        self.model = model
        self.onOpenConversation = onOpenConversation
        contacts = ContactsModel.shared(for: model)
    }

    /// The search field, the address entry, and the groups, refreshed every 30 seconds.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let sections = contacts.newChatSections(matching: query, now: now)
        return ContactScreen(title: "New chat") {
            ContactSearchField(label: "Search peers", prompt: "Name or address", text: $query)
            ContactSection(title: "Start with an address") {
                RowGroup {
                    NavigationLink {
                        EnterAddressView(contacts: contacts, purpose: .openChat, onOpenConversation: onOpenConversation)
                    } label: {
                        ContactRow(systemImage: "at", title: "Enter LXMF address")
                    }
                    .buttonStyle(.plain)
                }
            }
            if let review = contacts.newChatAddressReview(for: query, in: sections) {
                addressReview(review)
            } else if sections.isEmpty {
                noMatch
            } else {
                group("Saved contacts", sections.saved, now: now)
                group("Active · Last 30 min", sections.active, hidden: sections.activeHiddenCount, now: now)
                group("Heard earlier", sections.earlier, hidden: sections.earlierHiddenCount, now: now)
            }
        } footer: {
            footer
        }
    }

    /// The Mac sheet's footer: Show my code and Add contact (UI review, 08); none on iPhone
    /// and iPad, which reach both from the plus menu.
    @ViewBuilder
    private var footer: some View {
        #if os(macOS)
        HStack(spacing: 12) {
            NavigationLink(value: MainRoute.myCard) {
                QuietButtonLabel(title: "Show my code")
            }
            .buttonStyle(.plain)
            NavigationLink(value: MainRoute.addContact) {
                QuietButtonLabel(title: "Add contact")
            }
            .buttonStyle(.plain)
        }
        #endif
    }

    /// One titled group of rows; nothing when it is empty. The heard groups show their newest
    /// rows only (`ContactsModel.newChatHeardLimit`); `hidden` counts the others, which a note
    /// under the group points to the search for. Rows are built as they scroll into view, so
    /// thousands of announced peers never load at once.
    @ViewBuilder
    private func group(_ title: String, _ candidates: [ContactCandidate], hidden: Int = 0, now: Date) -> some View {
        if !candidates.isEmpty {
            ContactSection(title: title) {
                RowGroup(isLazy: true) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                        if index > 0 {
                            ContactRowDivider()
                        }
                        if candidate.isBlocked {
                            blockedRow(candidate, now: now)
                        } else {
                            Button {
                                onOpenConversation(contacts.startConversation(with: candidate.destination))
                            } label: {
                                CandidateRow(candidate: candidate, now: now, status: model.personalStatus(for: candidate.destination, at: now))
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the conversation")
                        }
                    }
                }
                if hidden > 0 {
                    Text(hiddenNote(hidden))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The note under a capped group: how many matching peers are left out and how to reach them.
    private func hiddenNote(_ hidden: Int) -> String {
        let shown = ContactsModel.newChatHeardLimit
        let others = hidden == 1 ? "1 more peer" : "\(hidden) more peers"
        return "Showing the \(shown) most recent. Search by name or address to find \(others)."
    }

    /// A blocked match (`bcNew`): it stays visible and marked. It opens the read-only history
    /// when there is one, else the blocked contact details; it never starts a chat.
    @ViewBuilder
    private func blockedRow(_ candidate: ContactCandidate, now: Date) -> some View {
        if model.messages(with: candidate.destination).isEmpty {
            NavigationLink {
                ContactDetailView(model: model, destination: candidate.destination)
            } label: {
                CandidateRow(candidate: candidate, now: now)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens contact details")
        } else {
            Button {
                onOpenConversation(candidate.destination)
            } label: {
                CandidateRow(candidate: candidate, now: now)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the read-only chat history")
        }
    }

    /// A complete address that belongs to nobody listed: all of it, to compare before a
    /// conversation opens. Nothing is sent or saved.
    private func addressReview(_ review: NewChatAddressReview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            RowGroup {
                VStack(alignment: .leading, spacing: 6) {
                    Text(NewChatAddressReview.label)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(AddressCard.wrappable(review.fullAddress))
                        .font(.system(.body, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.layoutDirection, .leftToRight)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(NewChatAddressReview.label), \(ActivePeerText.spokenAddress(review.destination))")
            }
            Text(review.note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            if review.canMessage {
                MagHopPrimaryButton(title: LocalizedStringKey(NewChatAddressReview.actionTitle)) {
                    if let destination = contacts.openReviewedAddress(review) { onOpenConversation(destination) }
                }
            }
        }
    }

    /// The empty result with the address entry and the scanner.
    private var noMatch: some View {
        VStack(spacing: 4) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContactEmptyState(
                    systemImage: "person.2",
                    title: "No peers yet",
                    message: "Peers appear here after they announce. You can still write to an address you know."
                )
            } else {
                ContactEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching peers",
                    message: "Try a different name, scan a code or enter an LXMF address."
                )
            }
            NavigationLink {
                ScanQRCodeView(contacts: contacts, onOpenConversation: onOpenConversation)
            } label: {
                QuietButtonLabel(title: QRText.entry)
            }
            .buttonStyle(.plain)
        }
    }
}
