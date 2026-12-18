// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// Manual announce (`mvp-manual-announce-*` boards): Announce now in the context menu of the
// Chats connection row and in Connection → More (…), with the inline receipt
// "Announce requested." Opening or dismissing a menu sends nothing.

/// The Announce now command for a menu: enabled when connected (also with zero peers),
/// disabled with "Connect to announce." otherwise.
struct AnnounceNowButton: View {
    let model: MessengerModel

    var body: some View {
        Button {
            Task { await model.announceNow() }
        } label: {
            Label {
                Text("Announce now")
                Text(model.canAnnounce ? "Broadcast your address and public name." : "Connect to announce.")
            } icon: {
                Image(systemName: "dot.radiowaves.left.and.right")
            }
        }
        .disabled(!model.canAnnounce)
    }
}

/// The receipt shown in place for a short while after Announce now. It is spoken once by
/// the model's announcement, so it is hidden from VoiceOver here.
struct AnnounceReceiptLine: View {
    let model: MessengerModel
    let now: Date

    var body: some View {
        if model.showsAnnounceReceipt(now: now) {
            Label(MessengerModel.announceReceipt, systemImage: "dot.radiowaves.left.and.right")
                .font(.footnote)
                .foregroundStyle(MagHopThemedStyle.accent)
                .accessibilityHidden(true)
        }
    }
}

/// The More (…) button of the Connection screen: a 44 pt target that opens the connection
/// actions.
struct ConnectionActionsMenu: View {
    let model: MessengerModel

    var body: some View {
        Menu {
            AnnounceNowButton(model: model)
        } label: {
            Image(systemName: "ellipsis")
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More connection actions")
    }
}
