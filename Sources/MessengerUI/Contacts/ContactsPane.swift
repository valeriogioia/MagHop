// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The details beside the list of Contacts on the opened iPhone Duo, or above the fold while it
/// is half open (`contacts-open`, `contacts-seated`), and what to do while nobody is chosen.
struct ContactsPane: View {
    let contacts: ContactsModel
    /// The person chosen in the list.
    let destination: Data?
    let split: ActivePeerSplit
    /// Opens the conversation with an address.
    let openChat: (Data) -> Void
    /// Removes a contact; false when the change could not be saved.
    let remove: (Data) -> Bool
    /// Opens Share contact over the display.
    let share: (Data) -> Void
    /// Closes the details.
    let close: () -> Void

    @AccessibilityFocusState private var isTitleFocused: Bool

    /// The title with Close over the details, which scroll.
    var body: some View {
        VStack(spacing: 0) {
            if let destination {
                Text(SavedContactText.details)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                    .padding(.horizontal, MagHopStyle.minimumTarget + 8)
                    .overlay(alignment: .trailing) {
                        ContactsCloseButton(label: "Close details", action: close)
                    }
                    .padding(.horizontal, split.isSeated ? 20 : 28)
                    .padding(.top, split.isSeated ? 6 : 24)
                    .padding(.bottom, 8)
                ContactDetailView(
                    model: contacts.messenger, destination: destination, onMessage: openChat, isFromContacts: true, removeFromList: remove,
                    share: share
                )
                .id(destination)
            } else {
                guide
            }
        }
        .duoTextColors()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MagHopSurface.background.ignoresSafeArea())
        .overlay(alignment: .leading) {
            if case .columns(_, let gap) = split, gap == 0 {
                ColumnRule().ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
        .onChange(of: destination, initial: true) { _, destination in
            guard destination != nil else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                isTitleFocused = true
            }
        }
    }

    /// While nobody is chosen.
    private var guide: some View {
        ScrollView {
            VStack(spacing: 9) {
                ContactsSymbol(size: 38, relativeTo: .title)
                    .foregroundStyle(MagHopThemedStyle.accent)
                Text(SavedContactText.details)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(SavedContactText.choose)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 275)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
    }
}
