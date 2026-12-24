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
    /// The chat that VoiceOver was on, on iPhone Duo. Not observed: it is read only when Chats moves.
    @ObservationIgnored var spokenChat = SpokenPlace<Data>()

    /// Whether Chats takes the keyboard back in its new place, where `isShown` says whether it is
    /// on screen. Asked once for each move: from then on the keyboard belongs to whatever has it.
    func takesSearchBack(isShown: Bool) -> Bool {
        defer { isSearchFocused = false }
        return isSearchFocused && isShown
    }
}

/// Opens the list of Chats where it was left, and follows it from there. Only while a window
/// layout is set (iPad and iPhone Duo), where Chats can move: on other iPhones it stays built.
struct ChatsListPlace: ViewModifier {
    let list: ChatsListState
    /// The fold that the rows keep clear of while iPhone Duo is seated.
    let fold: DuoListFold?
    @ViewState private var position: ScrollPosition
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.isDuo) private var isDuo

    /// Creates the modifier at the place left in `list`.
    init(list: ChatsListState, fold: DuoListFold? = nil) {
        self.list = list
        self.fold = fold
        _position = ViewState(initialValue: ScrollPosition(y: list.offset))
    }

    /// The scroll view, at its place.
    @ViewBuilder
    func body(content: Content) -> some View {
        if isDuo, windowLayout != nil {
            followed(content)
                .scrollTargetBehavior(DuoListSnap(fold: fold))
                .onChange(of: fold, initial: true) { _, fold in
                    // Opened here, or moved here from another pose: the nearest whole row.
                    guard let fold else { return }
                    let resting = fold.resting(at: list.offset)
                    if abs(resting - list.offset) > 0.5 { position.scrollTo(y: resting) }
                }
        } else if windowLayout != nil {
            followed(content)
        } else {
            content
        }
    }

    /// The scroll view at the place left in `list`, which follows it from there.
    private func followed(_ content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                // Pulled down to refresh, the list is still at its top.
                list.offset = max(0, offset)
            }
    }
}
