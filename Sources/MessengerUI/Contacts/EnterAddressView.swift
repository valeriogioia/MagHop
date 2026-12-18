// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// "Enter LXMF address" (`mvp-add` fourth screen, `mvp-inbox` chat by address): a field for a
/// typed or pasted address. The entry is kept as typed; it is trimmed and lowercased when used.
/// A wrong entry shows why below the field, and the primary action stays disabled.
struct EnterAddressView: View {
    /// Where a valid address leads.
    enum Purpose {
        /// Review contact, then save (Add contact).
        case reviewContact
        /// The conversation, saved or not (New chat).
        case openChat
    }

    let contacts: ContactsModel
    let purpose: Purpose
    /// Opens the conversation with a destination.
    let onOpenConversation: (Data) -> Void

    @ViewState private var text = ""
    @ViewState private var reviewing: Data?
    @FocusState private var focused: Bool

    /// The hero, the field with its feedback, and the primary action.
    var body: some View {
        let result = contacts.parseAddress(text)
        ContactScreen(
            title: "Enter LXMF address",
            message: "Paste or type the 32 hexadecimal characters from their LXMF address.",
            hero: "at"
        ) {
            field(result: result)
        } footer: {
            MagHopPrimaryButton(title: purpose == .openChat ? "Open chat" : "Review contact") {
                submit()
            }
            .disabled(destination(of: result) == nil)
        }
        .navigationDestination(item: $reviewing) { destination in
            ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: onOpenConversation)
        }
    }

    /// The label, the monospaced field, and the feedback line.
    private func field(result: Result<Data, ContactAddressError>) -> some View {
        let feedback = feedback(for: result)
        return VStack(alignment: .leading, spacing: 7) {
            Text("LXMF address")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                TextField("LXMF address", text: $text, prompt: Text("32 hexadecimal digits"), axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .addressKeyboard()
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .onChange(of: text) { _, newValue in
                        // The field wraps, so Return inserts a line break: treat it as Go.
                        guard newValue.contains(where: \.isNewline) else { return }
                        text = newValue.filter { !$0.isNewline }
                        submit()
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("LXMF address")
                    .accessibilityHint(feedback?.text ?? "")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear LXMF address")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .padding(.vertical, 6)
            .frame(minHeight: MagHopStyle.fieldHeight)
            .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(feedback?.isError == true ? MagHopStyle.error : Color.secondary.opacity(0.18), lineWidth: 1)
            }
            if let feedback {
                Label(feedback.text, systemImage: feedback.isError ? "exclamationmark.circle" : "number")
                    .font(.footnote)
                    .foregroundStyle(feedback.isError ? MagHopStyle.error : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The line under the field: a neutral digit count while a short address is being typed,
    /// otherwise the reason the entry is rejected; nil when the field is empty or valid.
    private func feedback(for result: Result<Data, ContactAddressError>) -> (text: String, isError: Bool)? {
        switch result {
        case .success, .failure(.empty):
            return nil
        case .failure(.wrongLength(let digits)) where digits < ContactAddress.digitCount:
            return ("\(digits) of \(ContactAddress.digitCount) digits", false)
        case .failure(let error):
            return (error.message, true)
        }
    }

    /// The destination of a valid entry.
    private func destination(of result: Result<Data, ContactAddressError>) -> Data? {
        try? result.get()
    }

    /// Opens the review or the conversation for a valid entry; does nothing otherwise.
    private func submit() {
        guard let destination = destination(of: contacts.parseAddress(text)) else { return }
        focused = false
        switch purpose {
        case .reviewContact:
            reviewing = destination
        case .openChat:
            onOpenConversation(contacts.startConversation(with: destination))
        }
    }
}

private extension View {
    /// An ASCII keyboard without capitalization, for hexadecimal entry on iOS.
    @ViewBuilder
    func addressKeyboard() -> some View {
        #if os(iOS)
        self
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
