// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Observation
import SwiftUI

/// What the user did in Chats: the search, the Unread filter and the place in the list.
///
/// Chats is built again when it moves between the first screen of the stack and the column beside
/// the conversation (iPhone Duo, an iPad window that changes width). Kept here by the main
/// screens, these survive the move, so Back finds the list as it was left.
@MainActor
@Observable
final class ChatsListState {
    /// The words in Search chats.
    var query = ""
    /// Whether only the unread chats show.
    var unreadOnly = false
    /// The messages of all chats matching `hitsQuery` (Chats search in message text).
    var messageHits: [MessageSearchHit] = []
    /// The trimmed words `messageHits` belong to; differs from the field while a search waits.
    var hitsQuery = ""
    /// How far the list is scrolled. Not observed: scrolling never renders Chats again.
    @ObservationIgnored var offset: CGFloat = 0
    /// Whether Search chats has the keyboard. Not observed: it is read only when Chats moves.
    @ObservationIgnored var isSearchFocused = false
}

/// Opens the list of Chats where it was left, and follows it from there. Only while a window
/// layout is set (iPad and iPhone Duo), where Chats can move: on other iPhones it stays built.
struct ChatsListPlace: ViewModifier {
    let list: ChatsListState
    @ViewState private var position: ScrollPosition
    @Environment(\.windowLayout) private var windowLayout

    /// Creates the modifier at the place left in `list`.
    init(list: ChatsListState) {
        self.list = list
        _position = ViewState(initialValue: ScrollPosition(y: list.offset))
    }

    /// The scroll view, at its place.
    @ViewBuilder
    func body(content: Content) -> some View {
        if windowLayout != nil {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    // Pulled down to refresh, the list is still at its top.
                    list.offset = max(0, offset)
                }
        } else {
            content
        }
    }
}
