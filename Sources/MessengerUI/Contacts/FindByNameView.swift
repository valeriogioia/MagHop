// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "Find by name" (`mvp-add`, third screen): searches saved contacts and peers heard on this
/// device. Peers with the same name are told apart by their address and last announce. A choice
/// leads to Review contact. Without a match it offers scanning or entering the address, since a
/// name alone cannot reach a peer that was never heard.
struct FindByNameView: View {
    let contacts: ContactsModel
    /// Opens the conversation with a destination.
    let onOpenConversation: (Data) -> Void

    @ViewState private var query = ""
    @ViewState private var reviewing: Data?

    /// The search field and the matches, refreshed every 30 seconds for the times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .navigationDestination(item: $reviewing) { destination in
            ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: onOpenConversation)
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let found = contacts.candidates(matching: query)
        return ContactScreen(title: "Find by name", message: "Search contacts and peers you’ve heard before.") {
            ContactSearchField(label: "Search names", prompt: "Peer name", text: $query)
            if found.isEmpty {
                noMatch
            } else {
                ContactSection(title: "Matching peers") {
                    RowGroup {
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, candidate in
                            if index > 0 {
                                ContactRowDivider()
                            }
                            Button {
                                reviewing = candidate.destination
                            } label: {
                                CandidateRow(candidate: candidate, now: now, status: contacts.messenger.personalStatus(for: candidate.destination, at: now))
                            }
                            .buttonStyle(.plain)
                            // A blocked match stays visible and cannot be selected (`bcFind`).
                            .disabled(candidate.isBlocked)
                        }
                    }
                }
                if found.contains(where: \.isBlocked) {
                    ReportHint("Unblock a contact in Settings → Privacy to select them.")
                }
            }
        }
    }

    /// The empty result with the two other ways to add a contact.
    private var noMatch: some View {
        VStack(spacing: 4) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContactEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No peers heard yet",
                    message: "Peers appear here after they announce. Scan a code or enter an LXMF address."
                )
            } else {
                ContactEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching peers",
                    message: "Try a different name, scan a code or enter an LXMF address."
                )
            }
            NavigationLink {
                EnterAddressView(contacts: contacts, purpose: .reviewContact, onOpenConversation: onOpenConversation)
            } label: {
                QuietButtonLabel(title: "Enter LXMF address")
            }
            .buttonStyle(.plain)
            NavigationLink {
                ScanQRCodeView(contacts: contacts, onOpenConversation: onOpenConversation)
            } label: {
                QuietButtonLabel(title: "Scan QR code")
            }
            .buttonStyle(.plain)
        }
    }
}
