// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import RNSKit
import SwiftUI

/// Contacts on the Mac, opened beside All and Unread: the address book, and Add contact in its
/// place until Cancel or Save contact. The search and the place in the list outlive both.
struct MacContactsSheet: View {
    /// The height of the panel on the boards.
    static let height: CGFloat = 592

    let model: MessengerModel
    /// Opens the conversation with a destination and closes the sheet.
    let openConversation: (Data) -> Void
    let close: () -> Void

    @ViewState private var book: SavedContactsModel
    @ViewState private var isAdding = false
    /// The contact whose card is being shared, in place of the list.
    @ViewState private var sharing: Data?
    /// Where the list starts when it takes the place of Add contact.
    @ViewState private var start: MacContactsStart?
    /// Who was saved when Add contact opened, to say "Contact saved." only for somebody new.
    @ViewState private var savedBefore: Set<Data> = []

    /// Creates the sheet with nothing typed, at the details of `contact` or with nobody chosen.
    init(
        model: MessengerModel, contact: Data? = nil, openConversation: @escaping (Data) -> Void, close: @escaping () -> Void
    ) {
        self.model = model
        self.openConversation = openConversation
        self.close = close
        let book = SavedContactsModel(contacts: .shared(for: model), surface: .wide)
        if let contact { book.open(contact) }
        _book = ViewState(initialValue: book)
    }

    /// The address book, or Add contact. A click outside closes only the address book, since Add
    /// contact has text to lose.
    var body: some View {
        Group {
            if isAdding {
                NavigationStack {
                    MacAddContactPanel(model: model, openConversation: openConversation) {
                        isAdding = false
                    }
                }
                .environment(\.savedContactReturn, SavedContactReturn { destination in
                    start = MacContactsStart(
                        row: destination, focus: book.reveal(destination), isNew: !savedBefore.contains(destination)
                    )
                    isAdding = false
                })
            } else {
                Group {
                    if let sharing {
                        MacShareContactPanel(
                            contacts: book.contacts, destination: sharing, sent: openConversation, close: stopSharing
                        )
                    } else {
                        MacContactsPanel(
                            book: book, start: start, openConversation: openConversation, add: add, share: share, close: close
                        )
                    }
                }
                .frame(height: Self.fittingHeight)
            }
        }
        .frame(width: 440)
        .macClosesOnOutsideClick(!isAdding && sharing == nil, action: close)
        // Escape in Add contact and Share contact presses their Cancel instead of closing the sheet.
        .interactiveDismissDisabled(isAdding || sharing != nil)
        .magHopAppearance()
    }

    /// Opens Add contact; Cancel comes back to the same rows.
    private func add() {
        start = MacContactsStart(row: book.topRow, focus: nil)
        savedBefore = Set(book.contacts.contacts.map(\.destination))
        isAdding = true
    }

    /// The height of the list and of the panels for a card, or less on a short display.
    static var fittingHeight: CGFloat {
        MacSheetHeight.fitting(content: height, current: nil, tallest: MacSheetHeight.tallest(for: nil))
    }

    /// Opens Share contact for a contact, from its row or its details.
    private func share(_ destination: Data) {
        start = MacContactsStart(row: book.topRow, focus: .row(destination))
        sharing = destination
    }

    /// Cancel in Share contact: comes back to the row or the details it was opened from.
    private func stopSharing() {
        sharing = nil
    }
}

/// Where Contacts starts after Add contact.
struct MacContactsStart: Equatable {
    /// The row to show: the contact just saved, or the first one seen before.
    let row: Data?
    /// Where the focus goes; nil for the button that opened Add contact.
    let focus: ActivePeerFocus?
    /// Whether the row was just saved.
    var isNew = false
}

/// A control of the panel around the list, with the keyboard focus.
enum MacContactsControl: Hashable {
    case add, back, message, unblock, share, remove, cancel, confirm

    /// The controls of the details in the order of Tab.
    static func details(isBlocked: Bool, isConfirming: Bool) -> [MacContactsControl] {
        if isConfirming { return [.back, .cancel, .confirm] }
        return isBlocked ? [.back, .unblock, .remove] : [.back, .message, .share, .remove]
    }

    /// The control that Tab goes to from this one, around the ends.
    ///
    /// - Parameters:
    ///   - controls: The controls on screen, in order.
    ///   - isBackward: Whether Shift is held.
    static func next(after current: MacContactsControl?, in controls: [MacContactsControl], isBackward: Bool) -> MacContactsControl? {
        guard let index = current.flatMap(controls.firstIndex) else { return isBackward ? controls.last : controls.first }
        return controls[(index + (isBackward ? controls.count - 1 : 1)) % controls.count]
    }
}

/// The address book on the Mac (`contacts*` boards of design/macos): everybody saved by this
/// identity in sections by name, with a search by name or address, and over it the details of the
/// chosen person. Only **Message** there opens the chat. Unblock… asks in the same place.
///
/// The list stays alive under the details, so Back finds the same words, rows and focus. Escape
/// takes one step back: the question, the details, the words, then the panel.
struct MacContactsPanel: View {
    @Bindable var book: SavedContactsModel
    /// Where the list starts after Add contact; nil when Contacts opens.
    let start: MacContactsStart?
    /// Opens the conversation with a destination and closes the sheet.
    let openConversation: (Data) -> Void
    /// Opens Add contact.
    let add: () -> Void
    /// Opens Share contact.
    let share: (Data) -> Void
    let close: () -> Void

    /// The field, the row or the offer with the keyboard, or the panel itself.
    @FocusState private var focus: ActivePeerFocus?
    @FocusState private var control: MacContactsControl?
    /// Whether Unblock… waits for an answer.
    @ViewState private var isConfirming = false
    @ViewState private var isUnblocking = false
    /// Why the last Unblock did not apply.
    @ViewState private var failure: String?
    /// The question about the contact to remove.
    @ViewState private var removal: ContactRemovalQuestion?
    /// Where the keyboard goes when that question has gone.
    @ViewState private var afterRemoval: ActivePeerFocus?
    /// What the panel confirms for a moment.
    @ViewState private var notice: ContactNotice?
    /// Whether the focus of the controls shows: not after a click.
    @ViewState private var showsControlFocus = false
    /// Tells this field from the one of another screen for ⌘F.
    @ViewState private var id = UUID()
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.magHopTheme) private var theme

    /// The app model.
    private var model: MessengerModel { book.contacts.messenger }

    /// The panel, refreshed for statuses that expire.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollViewReader { proxy in
                panel(book.results(now: context.date), now: context.date, proxy: proxy)
            }
        }
        .background(MagHopSurface.background)
        .contactRemoval($removal, remove: remove, closed: removalClosed)
        .contactNotice($notice)
        .onChange(of: focus) { _, current in
            if current == .field { book.isEditing = true } else { book.endEditing() }
        }
        .onChange(of: book.announcement) { _, announcement in
            if let announcement { Self.speak(announcement.text) }
        }
        .onDisappear {
            book.cancelAnnouncement()
            MacAppState.shared.withdrawPeerSearch(id)
        }
    }

    /// The title row over the list and, when somebody is chosen, the details.
    private func panel(_ results: SavedContactResults, now: Date, proxy: ScrollViewProxy) -> some View {
        let chosen = book.selection.flatMap { book.contacts.isSaved($0) ? book.contacts.detail(for: $0) : nil }
        let offersFind = chosen == nil && results.showsField && windowState == .key
        return VStack(spacing: 0) {
            titleRow(results, isDetail: chosen != nil)
            Divider()
            ZStack {
                list(results, proxy: proxy)
                    .opacity(chosen == nil ? 1 : 0)
                    .disabled(chosen != nil)
                    .accessibilityHidden(chosen != nil)
                if let chosen {
                    details(chosen, now: now)
                }
            }
        }
        // The panel itself takes the focus first, so nothing is chosen or typed by itself.
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .screen)
        .onKeyPress(phases: .down) { press in
            // Shift-Tab types the back tab.
            guard press.key == .tab || press.characters == "\u{19}" else { return .ignored }
            return tab(isBackward: press.modifiers.contains(.shift), chosen: chosen, results: results) ? .handled : .ignored
        }
        .macPeerSearchKeys(isEnabled: !isUnblocking) { answer($0, in: proxy) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SavedContactText.title)
        .accessibilityAction(.escape) { _ = press(.escape, in: proxy) }
        .onAppear { appear(in: proxy) }
        .onChange(of: results.focus(keeping: focus)) { _, kept in
            // The row or the offer with the focus left the list.
            if chosen == nil, focus != kept { focus = kept }
        }
        .onChange(of: book.selection != nil && chosen == nil) { _, isGone in
            if isGone { returnToList() }
        }
        .onChange(of: chosen?.isBlocked) { _, isBlocked in
            // Unblocked somewhere else, for example in Settings: nothing is left to ask.
            if isBlocked != true { isConfirming = false }
        }
        .onChange(of: offersFind, initial: true) { _, offers in
            if offers {
                MacAppState.shared.offerPeerSearch(MacPeerSearchTarget(
                    id: id, title: SavedContactText.fieldLabel, focus: focusField
                ))
            } else {
                MacAppState.shared.withdrawPeerSearch(id)
            }
        }
        #if DEBUG
        .task {
            if await SavedContactBoard.play(book) { focus = .field }
            if let person = await SharedContactBoard.sharedPerson(in: book.contacts) { share(person) }
        }
        #endif
    }

    // MARK: - Title

    /// Close, the title with the count, and the plus; in the details Back, and no count.
    private func titleRow(_ results: SavedContactResults, isDetail: Bool) -> some View {
        MacPanelTitle(
            title: isConfirming ? "Unblock contact?" : isDetail ? SavedContactText.details : SavedContactText.title,
            detail: isDetail ? nil : results.countText, minHeight: 60, close: close
        ) {
            if isDetail {
                roundButton(SavedContactText.back, systemImage: "chevron.left", control: .back) {
                    if isConfirming { cancelUnblock() } else { returnToList() }
                }
            }
        } trailing: {
            if !isDetail, results.showsField {
                roundButton(SavedContactText.add, systemImage: "plus", control: .add, isFilled: true, action: add)
            }
        }
    }

    /// A 28 pt round button of the title row.
    private func roundButton(
        _ title: String, systemImage: String, control place: MacContactsControl, isFilled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 28, height: 28)
        }
        .buttonStyle(MacSoftButtonStyle(radius: 14, isFilled: isFilled))
        .help(title)
        .accessibilityLabel(title)
        .modifier(keyboard(place, action: action))
    }

    // MARK: - List

    /// The field in place over the people, or why nobody is listed.
    private func list(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            if results.showsField {
                MacPanelField(
                    label: SavedContactText.fieldLabel, prompt: SavedContactText.prompt, text: $book.text,
                    systemImage: "magnifyingglass", fill: MagHopThemedStyle.mutedFill,
                    clearLabel: SavedContactText.clearLabel, focused: $focus, place: .field
                ) {
                    _ = press(.confirm, in: proxy)
                }
                .padding(.top, 14)
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
            }
            if results.state == .people {
                people(results, proxy: proxy)
            } else {
                ContactsEmptyView(results: results, surface: .wide, keyboard: $focus, add: add) {
                    book.clear()
                    focus = .field
                }
                .frame(maxHeight: .infinity)
            }
        }
        .onChange(of: book.text) {
            if let first = book.results(now: Date()).sections.first { proxy.scrollTo(first.id, anchor: .top) }
        }
    }

    /// The people by letter, built as they scroll into view.
    private func people(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(results.sections) { section in
                    Text(verbatim: section.letter)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.top, 11)
                        .padding(.bottom, 5)
                        .accessibilityAddTraits(.isHeader)
                        .id(section.id)
                    ForEach(section.rows) { row in
                        ContactsRow(
                            row: row, isFirst: row.id == section.rows.first?.id, isLast: row.id == section.rows.last?.id,
                            model: model, surface: .wide, isChosen: false, keyboard: $focus,
                            open: { open(row.id) }, press: { press($0, in: proxy) },
                            perform: { perform($0, on: row.id) }
                        )
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .onScrollTargetVisibilityChange(idType: Data.self, threshold: 0.5) { visible in
            let seen = Set(visible)
            book.topRow = book.results(now: Date()).destinations.first { seen.contains($0) }
        }
    }

    // MARK: - Details

    /// The chosen person: who it is, the full address to copy, and Message or Unblock….
    private func details(_ contact: ContactDetail, now: Date) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                person(contact, status: contact.isBlocked ? nil : model.personalStatus(for: contact.destination, at: now))
                if !contact.isBlocked, let announced = contact.announcedNameIfDifferent {
                    RowGroup(style: .muted) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Announced name")
                            Spacer(minLength: 8)
                            Text(verbatim: announced)
                                .fontWeight(.semibold)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 39)
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.top, 20)
                }
                VStack(alignment: .leading, spacing: 8) {
                    MacPanelHeading(title: "LXMF address")
                        .padding(.leading, 4)
                    AddressCopyCard(address: contact.destination)
                        .environment(\.isContactPane, true)
                }
                .padding(.top, 20)
                actions(contact)
                    .padding(.top, 24)
                if !isConfirming {
                    let ask = { perform(.remove, on: contact.destination) }
                    RowGroup {
                        if !contact.isBlocked {
                            let share = { perform(.share, on: contact.destination) }
                            SavedContactActionRow(command: .share, label: ContactShareText.share, action: share)
                                .modifier(keyboard(.share, action: share))
                            Divider()
                        }
                        SavedContactActionRow(command: .remove, label: "Remove \(contact.title) from Contacts", action: ask)
                            .modifier(keyboard(.remove, action: ask))
                    }
                    .environment(\.isContactPane, true)
                    .padding(.top, 24)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 22)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .id(contact.destination)
    }

    /// The photo, the name, and the status with the activity; for a blocked contact the initials
    /// and that it is blocked, or what Unblock does.
    private func person(_ contact: ContactDetail, status: PeerPersonalStatus?) -> some View {
        let peer = StoredPeer(destination: contact.destination, displayName: contact.name)
        return VStack(spacing: 4) {
            Group {
                if contact.isBlocked {
                    PeerAvatar(peer: peer, size: 72)
                } else {
                    LinkedPeerAvatar(peer: peer, size: 72, isLinkOpen: model.isDirectLinkOpen(contact.destination))
                }
            }
            .padding(.bottom, 9)
            Text(verbatim: contact.title)
                .font(.system(size: 21, weight: theme.titleWeight))
                .accessibilityAddTraits(.isHeader)
            if contact.isBlocked {
                Text(isConfirming ? "You’ll be able to exchange messages and calls again." : "You’ve blocked this contact.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                if let failure {
                    Text(failure)
                        .font(.system(size: 12))
                        .foregroundStyle(MagHopStyle.error)
                }
            } else {
                if let status {
                    // The contact's own words, inert and direction-isolated.
                    Text(verbatim: status.isolatedText)
                        .font(.system(size: 15))
                        .accessibilityLabel(Text(verbatim: status.noteAccessibilityLabel))
                }
                ContactStatusText(model: model, destination: contact.destination, font: .system(size: 13), source: status)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    /// Message, or Unblock… and its question. Cancel is the main answer.
    private func actions(_ contact: ContactDetail) -> some View {
        HStack(spacing: 12) {
            if isConfirming {
                command("Cancel", control: .cancel, kind: .main, action: cancelUnblock)
                command(failure == nil ? "Unblock" : "Try again", control: .confirm, kind: .plain) {
                    Task { await unblock(contact.destination) }
                }
            } else if contact.isBlocked {
                command("Unblock…", control: .unblock, kind: .plain, action: askToUnblock)
                    .accessibilityLabel("Unblock \(contact.title)")
            } else {
                let message = { openConversation(book.contacts.startConversation(with: contact.destination)) }
                command("Message", systemImage: "text.bubble", control: .message, kind: .main, action: message)
                    .accessibilityHint("Opens the conversation")
            }
        }
        .disabled(isUnblocking)
    }

    /// A button of the details, at least 124 pt wide.
    private func command(
        _ title: String, systemImage: String? = nil, control place: MacContactsControl, kind: MacPanelButtonStyle.Kind,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .frame(minWidth: 94)
        }
        .buttonStyle(.macPanel(kind))
        .modifier(keyboard(place, action: action))
    }

    // MARK: - Menu and removal

    /// Carries out a command of a row's menu or of the details.
    private func perform(_ command: SavedContactCommand, on destination: Data) {
        switch command {
        case .message: openConversation(book.contacts.startConversation(with: destination))
        case .share:
            guard book.contacts.shareOffer(for: destination) != nil else { return notice = .notShareable }
            share(destination)
        case .copyAddress:
            if Clipboard.copy(destination.hex) { notice = ContactNotice(text: SavedContactText.addressCopied) }
        case .remove:
            afterRemoval = book.selection == nil ? .row(destination) : nil
            removal = book.contacts.removalQuestion(for: destination)
        }
    }

    /// Removes a contact after the question and goes back to the list.
    ///
    /// - Returns: False when the change could not be saved; the question then stays open.
    private func remove(_ destination: Data) -> Bool {
        let done = removal?.done
        guard let next = book.remove(destination) else { return false }
        afterRemoval = next
        focus = next
        notice = done.map { ContactNotice(text: $0) }
        return true
    }

    /// Gives the keyboard back when the question has gone: to the next row, or to the row or the
    /// command that asked.
    private func removalClosed() {
        if let afterRemoval {
            move(to: afterRemoval)
        } else {
            moveControl(to: .remove, showsFocus: showsControlFocus)
        }
        afterRemoval = nil
    }

    // MARK: - Unblock

    /// Asks before unblocking, with the focus on Cancel.
    private func askToUnblock() {
        failure = nil
        isConfirming = true
        moveControl(to: .cancel)
    }

    /// Leaves the block as it is.
    private func cancelUnblock() {
        isConfirming = false
        failure = nil
        moveControl(to: .unblock)
    }

    /// Unblocks after the question and stays in the details. A change that could not be saved
    /// leaves the question open with the reason.
    private func unblock(_ destination: Data) async {
        guard isConfirming, !isUnblocking else { return }
        isUnblocking = true
        let result = await model.unblock(destination)
        isUnblocking = false
        guard result.isInEffect else {
            failure = SafetyConfirmationSheet.failureText(result, verb: "unblock")
            Self.speak(failure ?? "")
            moveControl(to: .confirm, showsFocus: showsControlFocus)
            return
        }
        isConfirming = false
        failure = nil
        Self.speak("Contact unblocked.")
        moveControl(to: .message, showsFocus: showsControlFocus)
    }

    // MARK: - Keyboard

    /// Puts the list and the focus where they start: on the panel when Contacts opens, else on the
    /// contact just saved or on the plus, with the rows seen before.
    private func appear(in proxy: ScrollViewProxy) {
        guard book.selection == nil else {
            // The details, asked for by a card, or again after Share contact.
            moveControl(to: start == nil ? .back : .share)
            return
        }
        guard let start else {
            focus = .screen
            return
        }
        if let row = start.row {
            if start.focus != nil {
                proxy.scrollTo(row, anchor: .center)
            } else if let section = book.results(now: Date()).sections.first(where: { $0.rows.first?.id == row }) {
                // With the letter over the first row of a section.
                proxy.scrollTo(section.id, anchor: .top)
            } else {
                proxy.scrollTo(row, anchor: .top)
            }
        }
        if let target = start.focus {
            move(to: target)
            if start.isNew { Self.speak(SavedContactText.saved) }
        } else {
            let isEmpty = !book.results(now: Date()).showsField
            if isEmpty { move(to: .offer) } else { moveControl(to: .add) }
        }
    }

    /// Answers a key of the window; ⌘F also selects the text of the field.
    private func answer(_ key: ActivePeerKey, in proxy: ScrollViewProxy) -> Bool {
        guard key == .find else { return press(key, in: proxy) }
        guard book.selection == nil, book.results(now: Date()).showsField else { return false }
        focusField()
        return true
    }

    /// Carries out a key with the people listed now.
    ///
    /// - Returns: Whether the key was for the panel; false leaves it to the system.
    private func press(_ key: ActivePeerKey, in proxy: ScrollViewProxy) -> Bool {
        switch book.press(key, focus: focus, isConfirming: isConfirming, in: book.results(now: Date())) {
        case .ignored: return false
        case .handled: break
        case .focus(let target):
            // A row out of view is not built, so it cannot take the focus yet.
            if case .row(let destination) = target { proxy.scrollTo(destination) }
            move(to: target)
        case .open(let destination): open(destination)
        case .addContact: add()
        case .cancelConfirmation: cancelUnblock()
        case .back: returnToList()
        case .close: close()
        }
        return true
    }

    /// Tab from the panel to the field, and between the controls of the details, while the Mac
    /// moves the focus only between text fields. With Keyboard navigation on in System Settings
    /// the Mac goes through every control itself.
    ///
    /// - Returns: Whether the focus moved; false leaves the key to the system.
    private func tab(isBackward: Bool, chosen: ContactDetail?, results: SavedContactResults) -> Bool {
        guard !NSApp.isFullKeyboardAccessEnabled else { return false }
        if let chosen {
            showsControlFocus = true
            control = MacContactsControl.next(
                after: control, in: MacContactsControl.details(isBlocked: chosen.isBlocked, isConfirming: isConfirming),
                isBackward: isBackward
            )
            return true
        }
        guard focus == .screen || control == .add else { return false }
        focus = results.showsField ? .field : .offer
        return true
    }

    /// Opens the details over the list, with the focus on Back.
    private func open(_ destination: Data) {
        guard book.contacts.isSaved(destination) else { return notice = .unavailable }
        book.open(destination)
        moveControl(to: .back)
    }

    /// Goes back to the list, which did not move, and to the row.
    private func returnToList() {
        isConfirming = false
        failure = nil
        move(to: book.back())
    }

    /// Moves the focus in the list once the views of the change are there.
    private func move(to target: ActivePeerFocus) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard book.selection == nil else { return }
            focus = target
        }
    }

    /// Moves the focus to a control once the views of the change are there. Its ring shows after
    /// a key, unless `showsFocus` says otherwise.
    private func moveControl(to target: MacContactsControl, showsFocus: Bool? = nil) {
        showsControlFocus = showsFocus ?? (NSApp.currentEvent?.type == .keyDown)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            control = target
        }
    }

    /// Focuses the field with its text selected, also when it had the focus already.
    private func focusField() {
        focus = .field
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            editor.selectAll(nil)
        }
    }

    /// Lets the keyboard reach a control and press it with Return or Space, also while the Mac
    /// moves the focus only between text fields.
    private func keyboard(_ place: MacContactsControl, action: @escaping () -> Void) -> MacContactsControlKeyboard {
        MacContactsControlKeyboard(place: place, focus: $control, showsFocus: $showsControlFocus, action: action)
    }

    /// Speaks after what VoiceOver is saying.
    private static func speak(_ text: String) {
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }
}

/// The keyboard focus of a control of Contacts, with the ring of the focused commands.
struct MacContactsControlKeyboard: ViewModifier {
    let place: MacContactsControl
    let focus: FocusState<MacContactsControl?>.Binding
    /// Whether the ring shows; Tab turns it on.
    @Binding var showsFocus: Bool
    let action: () -> Void

    /// The control.
    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused(focus, equals: place)
            .overlay {
                if showsFocus, focus.wrappedValue == place {
                    Capsule().strokeBorder(MagHopThemedStyle.accent, lineWidth: 2).padding(-4)
                }
            }
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                action()
                return .handled
            }
            .onChange(of: focus.wrappedValue == place) { _, isFocused in
                if isFocused, NSApp.currentEvent?.type == .keyDown { showsFocus = true }
            }
    }
}

/// A quiet button with a soft fill under the pointer (`.directory-open`, Back and the plus in
/// design/shared/contacts-wide.css).
struct MacSoftButtonStyle: ButtonStyle {
    /// The corners of the fill.
    let radius: CGFloat
    /// Whether the fill always shows.
    var isFilled = false

    /// The label on its fill.
    func makeBody(configuration: Configuration) -> some View {
        MacSoftButtonLabel(configuration: configuration, radius: radius, isFilled: isFilled)
    }
}

/// The label of a quiet button, which follows the pointer.
private struct MacSoftButtonLabel: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let isFilled: Bool

    @ViewState private var isHovered = false

    /// The label, dimmed while pressed.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(MagHopThemedStyle.infoFill.opacity(isFilled || isHovered ? 1 : 0), in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .onHover { isHovered = $0 }
    }
}
#endif
