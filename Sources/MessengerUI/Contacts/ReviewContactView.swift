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
    /// Opens the conversation with a destination, after Save on the Mac.
    let onOpenConversation: (Data) -> Void

    @ViewState private var alias = ""
    @Environment(\.pushRoute) private var pushRoute
    /// Goes back to Contacts, when Add contact was opened there.
    @Environment(\.savedContactReturn) private var savedContactReturn
    /// Opens the conversation, when the guided setup adds a friend.
    @Environment(\.savedContactChat) private var savedContactChat
    #if os(macOS)
    @ViewState private var copied = false
    @FocusState private var aliasFocused: Bool
    @Environment(\.dismiss) private var dismiss
    #endif

    /// The review, or the existing contact's summary: a Mac panel on the Mac, the shared
    /// contact screen elsewhere.
    var body: some View {
        #if os(macOS)
        macBody
        #else
        touchBody
        #endif
    }

    /// The review on iPhone and iPad.
    @ViewBuilder
    private var touchBody: some View {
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
                ContactNameField(text: $alias, prompt: announced ?? "Local contact name")
            }
            if let error = contacts.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
            }
        } footer: {
            MagHopPrimaryButton(title: saved == nil ? "Save contact" : savedContactChat == nil ? "Open contact" : "Open chat") {
                save()
            }
        }
    }

    #if os(macOS)
    /// Review contact on the Mac, in the Add contact sheet (no board of its own; built from
    /// the `add` and `new` panels): one title, the explanation, the full address with Copy
    /// address, the announced or saved name, the optional contact name, and **Cancel** and
    /// **Save** in the footer. Cancel goes back to Add contact with the entry as it was;
    /// Save keeps the contact and opens the chat, which closes the sheet. A saved address
    /// shows Already in contacts with **Open chat**.
    private var macBody: some View {
        let saved = contacts.contact(destination)
        let announced = contacts.announcedName(destination)
        return MacPanel(title: saved == nil ? "Review contact" : "Already in contacts") {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(saved == nil
                         ? "Check the destination before saving it on this device."
                         : "A contact with this LXMF address is already saved.")
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 13)
                    macAddress(showsHint: saved == nil)
                    if let saved {
                        macNameBlock(
                            heading: "Saved name",
                            name: saved.alias ?? announced ?? ContactFormatting.unnamedLabel(destination),
                            detail: nil
                        )
                    } else {
                        if let announced {
                            macNameBlock(heading: "Announced name", name: announced, detail: announceLine)
                        }
                        MacContactNameField(text: $alias, prompt: announced ?? "Local contact name", focused: $aliasFocused, submit: macSave)
                    }
                    if let error = contacts.storageError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(MagHopStyle.error)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 21)
                .padding(.vertical, 19)
            }
        } footer: {
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
                .help("Back to Add contact")
            Button(saved == nil ? macSaveTitle : macOpenTitle, action: macSave)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(saved == nil ? "Save contact" : macOpenTitle)
        }
        // The panel's title is the only one; Cancel replaces the bar's back button.
        .navigationBarBackButtonHidden(true)
        .toolbar(removing: .title)
        .onAppear { if saved == nil { aliasFocused = true } }
    }

    /// "LXMF address", the full address in a field-like box with Copy address, and the
    /// caution that saving does not verify who uses it.
    private func macAddress(showsHint: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("LXMF address")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: destination.hex)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(Text("LXMF address, \(Text(verbatim: destination.hex).speechSpellsOutCharacters())"))
                Spacer(minLength: 0)
                Button(copied ? "Copied" : "Copy address", action: copyAddress)
                    .buttonStyle(.macPanel(.link))
                    .accessibilityLabel(copied ? "Address copied" : "Copy full LXMF address")
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(minHeight: 33)
            .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
            }
            if showsHint {
                macHint("Saving an address does not verify who uses it.")
            }
        }
    }

    /// A heading over a name, with an optional secondary line (the last announce).
    private func macNameBlock(heading: String, name: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(heading)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(name)
                .font(.system(size: 13.5))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.top, 15)
    }

    /// A line of help under a control, at the panels' 12 pt.
    private func macHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Save, which says what it saves where it does not open the chat.
    private var macSaveTitle: String { savedContactReturn == nil ? "Save" : "Save contact" }

    /// What the main button does with an address saved before.
    private var macOpenTitle: String { savedContactReturn == nil ? "Open chat" : "Show contact" }

    /// Saves the contact, or reuses the saved one, and opens the chat with it; a rejected
    /// save stays here with the storage error. Opened from Contacts it goes back there and
    /// starts no chat.
    private func macSave() {
        let result = contacts.save(destination, alias: alias)
        if let savedContactReturn {
            if result != .rejected { savedContactReturn.show(destination) }
            return
        }
        switch result {
        case .saved:
            AccessibilityNotification.Announcement("Contact saved.").post()
            onOpenConversation(contacts.startConversation(with: destination))
        case .alreadySaved:
            onOpenConversation(contacts.startConversation(with: destination))
        case .rejected:
            break
        }
    }

    /// Writes the address to the clipboard, then confirms it for 2.6 seconds.
    private func copyAddress() {
        guard Clipboard.copy(destination.hex) else {
            AccessibilityNotification.Announcement("The address could not be copied.").post()
            return
        }
        copied = true
        AccessibilityNotification.Announcement("Address copied to clipboard.").post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            copied = false
        }
    }
    #endif

    /// When the announced name was heard, for the announced-name row.
    private var announceLine: String {
        let heard = contacts.detail(for: destination).lastHeard
        return "Last announce \(ContactFormatting.lastAnnounce(heard, now: Date()).lowercasedFirst)"
    }

    /// A line of help under a control.
    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Where the review leads on iPhone and iPad.
    enum Next {
        /// The review stays, with the reason.
        case stay
        /// The conversation with the contact.
        case chat
        /// The list of Contacts.
        case contacts
        /// The contact.
        case contact
    }

    /// Where Save leads.
    ///
    /// - Parameters:
    ///   - opensChat: Whether it ends Add a friend (`SavedContactChat`).
    ///   - returns: Whether it was opened in Contacts (`SavedContactReturn`).
    static func next(after result: ContactsModel.SaveOutcome, opensChat: Bool, returns: Bool) -> Next {
        switch result {
        case .rejected: .stay
        case .saved where !opensChat && returns: .contacts
        case .saved, .alreadySaved: opensChat ? .chat : .contact
        }
    }

    /// Saves the contact, or reuses the saved one, and goes on.
    private func save() {
        let result = contacts.save(destination, alias: alias)
        if case .saved = result { AccessibilityNotification.Announcement("Contact saved.").post() }
        switch Self.next(after: result, opensChat: savedContactChat != nil, returns: savedContactReturn != nil) {
        case .stay: break
        case .chat: savedContactChat?.open(destination)
        case .contacts: savedContactReturn?.show(destination)
        case .contact: pushRoute?(.contact(destination, offersMessage: true))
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
