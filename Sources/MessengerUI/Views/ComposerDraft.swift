// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Observation
import SwiftUI

/// The text of a conversation's composer, kept apart from the conversation's own state: only
/// the views that read `text` re-render while the user types, so the message list above stays
/// as it is. Each change is handed to `persist`, which keeps the draft per chat in the model.
@MainActor
@Observable
final class ComposerDraft {
    /// The unsent text.
    var text: String {
        didSet {
            if text != oldValue { persist(text) }
        }
    }

    /// Saves the text, such as `MessengerModel.setDraft(_:for:)`.
    @ObservationIgnored private let persist: (String) -> Void

    /// Creates the draft with `text`, saving each later change with `persist`.
    init(text: String, persist: @escaping (String) -> Void) {
        self.text = text
        self.persist = persist
    }
}

/// Reads the composer's text in its own body, so a view that depends on it (the attachment
/// tray's size decision) re-renders without the conversation around it.
struct ComposerDraftReader<Content: View>: View {
    let draft: ComposerDraft
    @ViewBuilder let content: (String) -> Content

    /// The content for the current text.
    var body: some View {
        content(draft.text)
    }
}
