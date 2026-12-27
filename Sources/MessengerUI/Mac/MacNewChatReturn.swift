// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

/// The text selected in the field of a search, or its caret, for the return from New chat. The
/// words and the place in the list stay in the screen itself, which waits below New chat.
///
/// Not observed: it is only read when New chat goes away. It is noted while the field is being
/// edited, since a click on Search in New chat already takes the keyboard from the field.
@MainActor
final class MacSearchSelection {
    private var range = NSRange(location: 0, length: 0)

    /// Notes the selection of `editor` when it is the one that edits a field of `window`.
    func note(_ editor: NSTextView?, in window: NSWindow?) {
        guard let editor, editor === Self.editor(in: window) else { return }
        range = editor.selectedRange()
    }

    /// Selects the same text again once a field of `window` is being edited.
    ///
    /// - Returns: Whether a field is being edited.
    func restore(in window: NSWindow?) -> Bool {
        guard let editor = Self.editor(in: window) else { return false }
        let length = (editor.string as NSString).length
        let start = min(range.location, length)
        editor.setSelectedRange(NSRange(location: start, length: min(range.length, length - start)))
        return true
    }

    /// The text editor of the field with the focus.
    private static func editor(in window: NSWindow?) -> NSTextView? {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }
}

/// New chat over a search of the active peers in one navigation stack of the Mac: whether it is
/// open, and how it ended. The search goes on after Back, and is over after a conversation opened.
///
/// The stack keeps the screen of the search alive below New chat and tells it nothing on the
/// return, so the owner of the stack follows its path here.
@MainActor
@Observable
final class MacNewChatReturn {
    /// Whether New chat is open over a search.
    private(set) var isOpen = false
    /// Whether a conversation opened from New chat.
    @ObservationIgnored private var hasOpenedConversation = false

    /// Follows the path of the stack.
    func follow(_ path: [MainRoute]) {
        let isOpen = path.contains(where: \.isNewChatSearch)
        if self.isOpen != isOpen { self.isOpen = isOpen }
    }

    /// Notes that a conversation opened.
    func openedConversation() {
        hasOpenedConversation = true
    }

    /// Whether a conversation opened since the last call.
    func takeOpenedConversation() -> Bool {
        defer { hasOpenedConversation = false }
        return hasOpenedConversation
    }
}

/// The Back of New chat, which names the screen it goes to.
struct MacNewChatBack {
    /// What VoiceOver and the tooltip say.
    let title: String
    let action: () -> Void
}

extension [MainRoute] {
    /// What the Back of New chat says: "Back to Connection", or "Back to Server details" when a
    /// search there opened it.
    var newChatBackTitle: String {
        guard let index = lastIndex(where: \.isNewChatSearch), index > startIndex,
              case .serverDetail = self[index - 1] else { return "Back to Connection" }
        return "Back to Server details"
    }

    /// Leaves New chat, opened over a search, and what is over it.
    mutating func removeNewChatSearch() {
        if let index = lastIndex(where: \.isNewChatSearch) { removeSubrange(index...) }
    }
}

extension MainRoute {
    /// Whether the route is New chat opened over a search of the active peers.
    fileprivate var isNewChatSearch: Bool {
        if case .newChatSearch = self { return true }
        return false
    }
}

extension EnvironmentValues {
    /// New chat over a search in this navigation stack; nil in a stack without such a search.
    @Entry var macNewChatReturn: MacNewChatReturn?
}

/// New chat over a search of the active peers (`new-from-peers` board of design/macos), in the
/// stack of the Connection sheet or of a Settings pane. Back and Escape go to the search as it
/// was. Show my code and Add contact are sheets of the main window.
struct MacNewChatStep: View {
    let model: MessengerModel
    let search: NewChatSearch
    @Binding var path: [MainRoute]
    let openConversation: (Data) -> Void

    @Environment(\.macNewChatReturn) private var newChatReturn
    /// Set in a sheet, which a conversation closes.
    @Environment(\.reportMacSheetContent) private var reportSheetContent

    /// The panel with Back in the place of Close.
    var body: some View {
        MacNewChatPanel(
            model: model, search: search,
            openConversation: { destination in
                if reportSheetContent == nil {
                    // A Settings pane stays open, without the search.
                    newChatReturn?.openedConversation()
                    path.removeNewChatSearch()
                }
                openConversation(destination)
            },
            showMyCode: { showInMainWindow(.showMyCode) },
            addContact: { showInMainWindow(.addContact) },
            back: MacNewChatBack(title: path.newChatBackTitle) { path.removeNewChatSearch() },
            close: { path.removeNewChatSearch() }
        )
        .navigationBarBackButtonHidden(true)
    }

    /// Opens a sheet of the main window, in place of the one that shows this step.
    private func showInMainWindow(_ command: MacCommand) {
        if reportSheetContent == nil { MacAppState.shared.bringMainWindowForward() }
        MacAppState.shared.send(command)
    }
}
#endif
