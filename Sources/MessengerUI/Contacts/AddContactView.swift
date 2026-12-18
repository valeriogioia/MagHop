// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "Add contact" (`mvp-add`, first screen): the three ways to identify a destination, which all
/// lead to Review contact and then to the saved contact, and Show my code for the other way round.
///
/// Push it on a `NavigationStack`; its steps push further screens on the same stack.
struct AddContactView: View {
    /// The app model.
    let model: MessengerModel
    /// Opens the conversation with a destination (from the saved contact's Message button).
    let onOpenConversation: (Data) -> Void

    private let contacts: ContactsModel

    /// Creates the screen.
    init(model: MessengerModel, onOpenConversation: @escaping (Data) -> Void) {
        self.model = model
        self.onOpenConversation = onOpenConversation
        contacts = ContactsModel.shared(for: model)
    }

    /// The method picker.
    var body: some View {
        ContactScreen(title: "Add contact", message: "Choose how to find their LXMF address.") {
            RowGroup {
                NavigationLink {
                    ScanQRCodeView(contacts: contacts, onOpenConversation: onOpenConversation)
                } label: {
                    ContactRow(systemImage: "qrcode.viewfinder", title: "Scan QR code", subtitle: "Use your device’s camera")
                }
                .buttonStyle(.plain)
                ContactRowDivider()
                NavigationLink {
                    FindByNameView(contacts: contacts, onOpenConversation: onOpenConversation)
                } label: {
                    ContactRow(systemImage: "magnifyingglass", title: "Find by name", subtitle: "Search known peers")
                }
                .buttonStyle(.plain)
                ContactRowDivider()
                NavigationLink {
                    EnterAddressView(contacts: contacts, purpose: .reviewContact, onOpenConversation: onOpenConversation)
                } label: {
                    ContactRow(systemImage: "at", title: "Enter LXMF address", subtitle: "Type or paste an address")
                }
                .buttonStyle(.plain)
            }
            NavigationLink(value: MainRoute.myCard) {
                QuietButtonLabel(title: "Show my code")
            }
            .buttonStyle(.plain)
            if let error = contacts.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
            }
        }
    }
}
