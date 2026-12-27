// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

/// "Active peers" in Connection and in a server's details on the Mac (`peer-search-*` boards of
/// design/macos): the search field, the heading with the count, then the people or why there are
/// none. Only the rows scroll, so the field stays where it is while people come and go.
///
/// Edit → Search Active Peers (⌘F) focuses the field of the screen in the key window.
struct MacActivePeersSection: View {
    /// The height of the rows before they scroll: four people in Connection, whose groups below
    /// stay in sight, and a little more in a server's details.
    enum RowsHeight {
        static let connection: CGFloat = 180
        static let server: CGFloat = 188
    }

    @Bindable var search: ActivePeerSearchModel
    let results: ActivePeerResults
    let now: Date
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    let rowsHeight: CGFloat

    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.macNewChatReturn) private var newChatReturn
    @Environment(\.controlActiveState) private var windowState
    /// Tells this screen's search from another one for ⌘F.
    @ViewState private var id = UUID()
    /// Whether the screen is the visible one of its stack: the first screen of a stack stays
    /// alive below a pushed one.
    @ViewState private var isShown = false
    /// Whether New chat opened over this screen, where the search waits.
    @ViewState private var isUnderNewChat = false
    /// What is selected in the field.
    @ViewState private var selection = MacSearchSelection()
    /// The window of the screen.
    @ViewState private var window = MacSheetWindow()

    /// The field, the heading and the list.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if results.showsField {
                MacPanelField(
                    label: ActivePeerSearchText.fieldLabel, prompt: ActivePeerSearchText.prompt, text: $search.text,
                    systemImage: "magnifyingglass", fill: MagHopThemedStyle.mutedFill,
                    clearLabel: ActivePeerSearchText.clearLabel, focused: focus.keyboard, place: .field
                ) {
                    _ = keys.press(.confirm)
                }
            }
            ActivePeersHeading(results: results, focus: focus)
            if results.state == .people {
                ActivePeersGroup(
                    results: results, now: now, peers: peers, focus: focus, maxHeight: rowsHeight, press: keys.press
                )
            } else {
                ActivePeersEmptyCard(results: results, focus: focus, openNewChat: openNewChat)
            }
        }
        .macPeerSearchKeys(isEnabled: isShown && !isUnderNewChat, handle: answer)
        .background(MacUnfocusedOpening())
        .readsMacSheetWindow(window)
        .preference(key: MacSheetKeepsHeight.self, value: search.isEditing || !search.text.isEmpty)
        .onAppear { isShown = true }
        .onChange(of: newChatReturn?.isOpen) { _, isOpen in
            if isOpen == false { returnFromNewChat() }
        }
        .onDisappear {
            isShown = false
            search.cancelAnnouncement()
            MacAppState.shared.withdrawPeerSearch(id)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { change in
            if isShown, !isUnderNewChat, focus.keyboard.wrappedValue == .field {
                selection.note(change.object as? NSTextView, in: window.window)
            }
        }
        .onChange(of: focus.keyboard.wrappedValue) { previous, current in
            follow(from: previous, to: current)
        }
        .onChange(of: results.focus(keeping: focus.keyboard.wrappedValue)) { _, kept in
            // The row or the offer with the focus left the list.
            if peers.selection == nil, focus.keyboard.wrappedValue != kept { focus.keyboard.wrappedValue = kept }
        }
        .onChange(of: search.announcement) { _, announcement in
            if let announcement { speak(announcement.text) }
        }
        #if DEBUG
        .task {
            let opensNewChat = PeerSearchBoard.requested == .newFromPeers
            guard await PeerSearchBoard.play(search) else { return }
            focus.keyboard.wrappedValue = .field
            guard opensNewChat else { return }
            try? await Task.sleep(for: .seconds(1))
            openNewChat(NewChatSearch(search.text))
        }
        #endif
        .onChange(of: offersFind, initial: true) { _, offers in
            if offers {
                MacAppState.shared.offerPeerSearch(MacPeerSearchTarget(id: id, focus: focusField))
            } else {
                MacAppState.shared.withdrawPeerSearch(id)
            }
        }
    }

    /// Follows the focus: the field starts the search; leaving the list ends it, unless a choice
    /// or New chat opened over it.
    private func follow(from previous: ActivePeerFocus?, to current: ActivePeerFocus?) {
        if current == .field {
            search.isEditing = true
        } else if current == nil, previous != nil, peers.selection == nil, !isUnderNewChat {
            search.endEditing()
        }
    }

    /// Speaks the count after what VoiceOver is saying.
    private func speak(_ text: String) {
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }

    /// Answers a key of the window; ⌘F also selects the text of the field.
    private func answer(_ key: ActivePeerKey) -> Bool {
        guard key == .find else { return keys.press(key) }
        guard offersFind else { return false }
        focusField()
        return true
    }

    /// Carries out the keys of the list.
    private var keys: ActivePeerSearchKeys {
        ActivePeerSearchKeys(search: search, peers: peers, focus: focus, openNewChat: openNewChat)
    }

    /// Whether ⌘F belongs to this field now: it is on the visible screen of the key window, and
    /// no choice is open.
    private var offersFind: Bool {
        isShown && !isUnderNewChat && windowState == .key && results.showsField && peers.selection == nil
    }

    /// Focuses the field with its text selected, also when it had the focus already.
    private func focusField() {
        focus.keyboard.wrappedValue = .field
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            editor.selectAll(nil)
        }
    }

    /// Opens New chat with the words as the next step of this stack, over the search, which waits
    /// as it is. Nothing is sent or saved.
    private func openNewChat(_ words: NewChatSearch) {
        guard let pushRoute else { return }
        isUnderNewChat = true
        pushRoute(.newChatSearch(words))
    }

    /// Goes on with the search after Back from New chat: the keyboard is in the field again, with
    /// the same text selected. A conversation opened there has ended the search.
    private func returnFromNewChat() {
        guard isUnderNewChat else { return }
        if newChatReturn?.takeOpenedConversation() == true {
            isUnderNewChat = false
            search.clear()
            search.endEditing()
            focus.keyboard.wrappedValue = nil
            return
        }
        Task { @MainActor in
            // The window gives the focus away while New chat leaves, so it is asked for until the
            // field has it.
            for _ in 0..<20 where isShown {
                focus.keyboard.wrappedValue = .field
                try? await Task.sleep(for: .milliseconds(50))
                if focus.keyboard.wrappedValue == .field, selection.restore(in: window.window) { break }
            }
            isUnderNewChat = false
        }
    }
}

/// Opens the window of a search without the focus in its field (`peer-search-empty`), so that the
/// first Escape closes the sheet: macOS would give the focus to the only text field there. Tab
/// still reaches the field in its place.
private struct MacUnfocusedOpening: NSViewRepresentable {
    /// The invisible view in the window that opens.
    func makeNSView(context: Context) -> MacUnfocusedOpeningView {
        MacUnfocusedOpeningView()
    }

    /// Nothing changes while the window is open.
    func updateNSView(_ view: MacUnfocusedOpeningView, context: Context) {}
}

/// Names the content of its window as the first responder before the window opens.
final class MacUnfocusedOpeningView: NSView {
    /// The content takes no keys itself, so the focus stays with the window. A window that is
    /// already open, or that chose a view of its own, is left alone.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !window.isVisible, window.initialFirstResponder == nil else { return }
        window.initialFirstResponder = window.contentView
        // macOS builds the order of Tab only when it looks for that view itself.
        DispatchQueue.main.async { [weak window] in window?.recalculateKeyViewLoop() }
    }
}

/// The keyboard of Search in New chat: ↓ from the field reaches it as it reaches a row, also
/// while the Mac moves the focus only between text fields; ↑ goes back to the field.
struct MacPeerOfferKeyboard: ViewModifier {
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    let open: () -> Void

    /// The button with the ring of the focused commands.
    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .overlay {
                if keyboard.wrappedValue == .offer {
                    Capsule().stroke(MagHopThemedStyle.accent, lineWidth: 2).padding(-3)
                }
            }
            .onKeyPress(.upArrow) {
                keyboard.wrappedValue = .field
                return .handled
            }
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                open()
                return .handled
            }
    }
}

/// Whether the screen keeps the height of its Mac sheet: results that become fewer while the user
/// types leave the sheet as it is.
struct MacSheetKeepsHeight: PreferenceKey {
    static let defaultValue = false

    /// One searching section is enough.
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
#endif
