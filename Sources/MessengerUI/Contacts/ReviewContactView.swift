// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "Review contact" (`mvp-save`, first screen): the full decoded, typed, or chosen address, the
/// announced name when the peer was heard, and an optional local name, before saving. When the
/// address is already saved it shows "Already in contacts" and opens the saved contact instead.
///
/// Reviewing an address does not verify who uses it; the screen says so and claims nothing more.
struct ReviewContactView: View {
    let contacts: ContactsModel
    /// The address under review.
    let destination: Data
    /// Opens the conversation with a destination.
    let onOpenConversation: (Data) -> Void

    @ViewState private var alias = ""
    @ViewState private var showingContact: Data?

    /// The review, or the existing contact's summary.
    var body: some View {
        let saved = contacts.contact(destination)
        let announced = contacts.announcedName(destination)
        ContactScreen(
            title: saved == nil ? "Review contact" : "Already in contacts",
            message: saved == nil
                ? "Check the destination before saving it on this device."
                : "A contact with this LXMF address is already saved."
        ) {
            ContactSection(title: "LXMF address") {
                AddressCopyCard(address: destination)
                if saved == nil {
                    hint("Saving an address does not verify who uses it.")
                }
            }
            if let saved {
                ContactSection(title: "Saved name") {
                    RowGroup {
                        ContactRow(
                            title: saved.alias ?? announced ?? ContactFormatting.unnamedLabel(destination),
                            showsChevron: false
                        ) {
                            EmptyView()
                        }
                    }
                }
            } else {
                if let announced {
                    ContactSection(title: "Announced name") {
                        RowGroup {
                            ContactRow(title: announced, subtitle: announceLine, showsChevron: false) {
                                EmptyView()
                            }
                        }
                    }
                }
                aliasField(placeholder: announced)
            }
            if let error = contacts.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
            }
        } footer: {
            MagHopPrimaryButton(title: saved == nil ? "Save contact" : "Open contact") {
                save()
            }
        }
        .navigationDestination(item: $showingContact) { destination in
            ContactDetailView(model: contacts.messenger, destination: destination, onMessage: onOpenConversation)
        }
    }

    /// When the announced name was heard, for the announced-name row.
    private var announceLine: String {
        let heard = contacts.detail(for: destination).lastHeard
        return "Last announce \(ContactFormatting.lastAnnounce(heard, now: Date()).lowercasedFirst)"
    }

    /// The optional local name with its explanation.
    private func aliasField(placeholder: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Contact name (optional)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            TextField("Contact name (optional)", text: $alias, prompt: Text(placeholder ?? "Local contact name"))
                .font(.body)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .frame(minHeight: MagHopStyle.fieldHeight)
                .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
                }
                .accessibilityLabel("Contact name, optional")
                .accessibilityHint("This name is only for your contact list.")
            hint("This name is only for your contact list.")
                .accessibilityHidden(true)
        }
    }

    /// A line of help under a control.
    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Saves the contact, or reuses the saved one, and shows it.
    private func save() {
        switch contacts.save(destination, alias: alias) {
        case .saved:
            AccessibilityNotification.Announcement("Contact saved.").post()
            showingContact = destination
        case .alreadySaved:
            showingContact = destination
        case .rejected:
            break
        }
    }
}

private extension String {
    /// The string with its first character lowercased ("Never heard" → "never heard").
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
