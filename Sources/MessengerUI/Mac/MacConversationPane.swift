// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import MessengerCore
import SwiftUI

/// The selected conversation of the Mac window: the shared conversation screen (bubbles,
/// receipts, replies, reactions, attachments and the composer) in its own navigation stack, so
/// Message info and other steps push over it and Escape returns.
struct MacConversationPane: View {
    @Bindable var model: MessengerModel
    let destination: Data
    /// A message to open at, from a search result.
    let focus: MacMessageFocus?
    @Binding var path: [MainRoute]
    let isInspectorShown: Bool
    let toggleInspector: () -> Void
    let toggleSidebar: () -> Void
    /// Opens Contacts at the details of a saved contact.
    let showContact: (Data) -> Void

    /// The card being reviewed, in its sheet.
    @ViewState private var reviewing: SharedContactSource?
    /// What the chat confirms after the contact of a card was saved.
    @ViewState private var notice: ContactNotice?

    /// The reply or reaction state of `--screen` for Maya Chen's demo chat (debug builds with
    /// the mock engine only), so the Mac menu can be captured like the iPhone one.
    private var referenceScreenshot: ReferenceScreenshot? {
        #if DEBUG
        let options = MacAppState.shared.options
        guard options.useMockEngine, destination == DemoReferences.maya else { return nil }
        return ReferenceScreenshot(screen: options.screen)
        #else
        return nil
        #endif
    }

    /// The block and report state of `--screen` for Luca's demo chat (mock engine only).
    private var safetyScreenshot: SafetyScreenshot? {
        let options = MacAppState.shared.options
        guard options.useMockEngine, destination == SafetyScreenshot.luca else { return nil }
        return SafetyScreenshot(screen: options.screen)
    }

    /// The conversation and the screens pushed over it.
    var body: some View {
        NavigationStack(path: $path) {
            ChatView(
                model: model,
                destination: destination,
                openContact: toggleInspector,
                openMessageInfo: { path.append(.messageInfo(destination, $0)) },
                openSharedContact: openSharedContact,
                contactNotice: $notice,
                safetyScreenshot: safetyScreenshot,
                referenceScreenshot: referenceScreenshot,
                focusMessageID: focus?.messageID,
                focusQuery: focus?.query ?? "",
                focusSequence: focus?.sequence ?? 0
            )
            .macRouteDestinations(model: model, path: $path)
        }
        // The header reaches the top of the window, under the title bar.
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $reviewing) { source in
            MacSharedContactReviewPanel(source: source, contacts: .shared(for: model)) {
                reviewing = nil
                notice = ContactNotice(text: ContactShareText.saved)
            } close: {
                reviewing = nil
            }
            .frame(width: 440, height: MacContactsSheet.fittingHeight)
            .magHopAppearance()
        }
        #if DEBUG
        .task {
            // `--screen contact-card-review` and `contact-card-blocked`.
            let options = MacAppState.shared.options
            guard options.useMockEngine, SharedContactBoard(screen: options.screen)?.isReview == true,
                  let card = model.messages(with: destination).last(where: { $0.sharedContact != nil }) else { return }
            reviewing = SharedContactSource(peer: destination, message: card.id)
        }
        #endif
    }

    /// Add contact or View contact on the card of a message: the review of a new address, or the
    /// details of a saved contact. A blocked address that is not saved has only the review, which
    /// says so. A contact removed since the card was drawn opens nothing.
    private func openSharedContact(_ message: UUID, _ shown: SharedContactAction) {
        let contacts = ContactsModel.shared(for: model)
        guard let stored = model.message(message, with: destination), let card = stored.sharedContact,
              let action = SharedContactAction(contacts.sharedContactState(of: stored)) else { return }
        guard shown == .add || action == .view else { return notice = .unavailable }
        if action == .view, contacts.isSaved(card.destination) {
            showContact(card.destination)
        } else {
            reviewing = SharedContactSource(peer: destination, message: message)
        }
    }
}

/// The trailing inspector (`contact` board): Contact details with a close button above the
/// shared contact details, in its own navigation stack for the delivery path and relays.
struct MacInspector: View {
    @Bindable var model: MessengerModel
    let destination: Data
    let close: () -> Void
    /// View chat history of a blocked contact.
    let openHistory: (Data) -> Void

    @ViewState private var path: [MainRoute] = []
    /// Shared in chat, in its own sheet: the 282 pt inspector can't hold the collection.
    @ViewState private var collection: MacSharedCollection?
    /// Share contact, in its own sheet for the same reason.
    @ViewState private var sharing: MacSharedSubject?
    @Environment(\.magHopTheme) private var theme

    /// The title row and the details.
    var body: some View {
        content
            .onChange(of: path) { _, routes in
                // Audit 12: Shared in chat opens as a resizable sheet on the window, the
                // contact details stay behind it.
                if case .sharedInChat(let destination, let category)? = routes.last {
                    path.removeLast()
                    collection = MacSharedCollection(destination: destination, category: category)
                }
            }
            .sheet(item: $collection) { collection in
                MacSharedCollectionSheet(model: model, collection: collection) { self.collection = nil }
            }
            .sheet(item: $sharing) { subject in
                MacShareContactPanel(contacts: .shared(for: model), destination: subject.id) { recipient in
                    sharing = nil
                    openHistory(recipient)
                } close: {
                    sharing = nil
                }
                .frame(width: 440, height: MacContactsSheet.fittingHeight)
                .magHopAppearance()
            }
        #if DEBUG
            .task { openSharedScreenshot() }
        #endif
    }

    #if DEBUG
    /// `--screen shared-*` (mock engine): opens Shared in chat at the state, past the chat and
    /// the contact that the inspector already shows.
    private func openSharedScreenshot() {
        let options = MessengerLaunchOptions.current
        guard options.useMockEngine, path.isEmpty, let shared = SharedScreenshot(screen: options.screen) else { return }
        let route = shared.path(model: model)
        guard route.count > 2 else { return }
        let rest = Array(route.dropFirst(2))
        if case .sharedInChat(let destination, let category)? = rest.first {
            collection = MacSharedCollection(destination: destination, category: category, initialPath: Array(rest.dropFirst()))
        }
    }
    #endif

    /// The title row and the details, in their navigation stack.
    private var content: some View {
        VStack(spacing: 0) {
            // The kit's inspector title row: 16 pt title, a 34 pt close button, 60 pt tall.
            HStack {
                Text("Contact details")
                    .font(.system(size: 16, weight: theme == .pop ? .bold : .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MacHeaderButton(title: "Close contact details", systemImage: "xmark", tint: .secondary, action: close)
                    .help("Close contact details (⌘I)")
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 60)
            NavigationStack(path: $path) {
                ContactDetailView(
                    model: model, destination: destination, onMessage: nil, openHistory: openHistory,
                    share: { sharing = MacSharedSubject(id: $0) }
                )
                    .macRouteDestinations(model: model, path: $path, openConversation: openHistory)
            }
            // Connection, from the delivery path: the details of its peers stay in the inspector.
            .environment(\.activePeerNavigation, ActivePeerNavigation(openChat: openHistory))
        }
        .background(MagHopSurface.background)
        // The inspector stands on the side surface, like the chats list (UI review, 17).
        .environment(\.usesSideSurface, true)
        .environment(\.isMacInspector, true)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: destination) { _, _ in path = [] }
    }
}

/// The contact whose card the inspector shares, by its address.
struct MacSharedSubject: Identifiable {
    let id: Data
}

/// Shared in chat of one contact, opened from the contact details.
struct MacSharedCollection: Identifiable {
    let destination: Data
    let category: SharedCategory
    /// The screens already open over the collection (a screenshot state).
    var initialPath: [MainRoute] = []
    /// One sheet per contact.
    var id: Data { destination }
}

/// Shared in chat in a resizable sheet: the category sidebar from 660 pt, the top selector
/// below. Escape goes back one step (preview, item), then closes the collection.
struct MacSharedCollectionSheet: View {
    @Bindable var model: MessengerModel
    let collection: MacSharedCollection
    let close: () -> Void

    @ViewState private var path: [MainRoute]

    /// Creates the sheet of `collection`; `close` dismisses it.
    init(model: MessengerModel, collection: MacSharedCollection, close: @escaping () -> Void) {
        self.model = model
        self.collection = collection
        self.close = close
        _path = ViewState(initialValue: collection.initialPath)
    }

    /// The collection's stack and Done.
    var body: some View {
        NavigationStack(path: $path) {
            MacRouteView(
                route: .sharedInChat(collection.destination, collection.category), model: model, path: $path,
                closePresentation: close
            )
                .macRouteDestinations(model: model, path: $path, closePresentation: close)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", action: close)
                    }
                }
        }
        .onExitCommand {
            if path.isEmpty { close() } else { path.removeLast() }
        }
        .frame(minWidth: 440, idealWidth: MacSheetView.fittingWidth(810), maxWidth: 810, minHeight: 460, idealHeight: 690, maxHeight: 690)
        .magHopAppearance()
    }
}

/// A sheet of the main window.
enum MacSheet: String, Identifiable {
    case newChat, addContact, contacts, myCode, connection, activityLog, help, licenses, reportProblem
    /// The problem of the only server, which Disconnected opens in place of Connection.
    case connectionIssue

    /// The sheet itself.
    var id: Self { self }

    /// The first screen of the sheet.
    var route: MainRoute {
        switch self {
        case .newChat: .newChat
        case .addContact: .addContact
        case .contacts: .contacts
        case .myCode: .myCard
        case .connection, .connectionIssue: .connection
        case .activityLog: .activityLog
        case .help: .help
        case .licenses: .licenses
        case .reportProblem: .reportProblem
        }
    }

    /// Whether the sheet shows its screens on the Mac Settings grid, as their panes do.
    var usesSettingsGrid: Bool { self == .connection || self == .connectionIssue || self == .activityLog }

    /// Whether a click outside closes the sheet: not where it would lose what the user typed.
    /// Contacts decides itself, since it also shows Add contact.
    var closesOnOutsideClick: Bool {
        switch self {
        case .addContact, .contacts, .reportProblem: false
        case .newChat, .myCode, .help, .licenses, .connection, .connectionIssue, .activityLog: true
        }
    }

    /// The sheet's width: the contact flows are compact, Connection and Activity log wider
    /// (the boards, audit 03: 440, 594 and 812 pt where the screen allows).
    var width: CGFloat {
        switch self {
        case .newChat, .addContact, .contacts: 440
        case .myCode, .help, .licenses, .reportProblem: 520
        case .connection: 594
        case .connectionIssue: SetupPanelMetrics.width
        case .activityLog: 812
        }
    }

    /// The height of a sheet with a long list that searches and filters change: it scrolls at a
    /// steady height. nil for a sheet as tall as its content (`MacSheetHeight`).
    var listHeight: CGFloat? {
        switch self {
        // New chat scrolls its results in a 440 × 560 panel (UI review, 08–09).
        case .newChat: 560
        case .activityLog: 760
        case .addContact, .contacts, .myCode, .connection, .connectionIssue, .help, .licenses, .reportProblem: nil
        }
    }
}

/// The content of a sheet: its first screen in a navigation stack, with Done.
struct MacSheetView: View {
    /// A sheet opens at its designed `width`, or narrower on a small display (audit 03).
    static func fittingWidth(_ width: CGFloat) -> CGFloat {
        let available = (NSScreen.main?.visibleFrame.width ?? width) - 80
        return max(min(width, available), 440)
    }

    let sheet: MacSheet
    @Bindable var model: MessengerModel
    /// The saved contact at whose details Contacts opens; nil for its list.
    var contact: Data?
    /// The screen over Connection at which its sheet opens; nil for Connection itself.
    var connectionRoute: MainRoute?
    let identityStore: IdentityStore?
    /// Opens a conversation and closes the sheet.
    let openConversation: (Data) -> Void
    /// Replaces this sheet with another one (New chat's Show my code and Add contact).
    var replace: (MacSheet) -> Void = { _ in }
    let close: () -> Void

    @ViewState private var path: [MainRoute] = []
    /// New chat over the search of Connection or of a server's details.
    @ViewState private var newChatReturn = MacNewChatReturn()
    /// The height of a sheet as tall as its content, set when its screen reports it.
    @ViewState private var contentHeight = MacSheetHeight.minimum
    /// Whether a screen pushed on the first one shows, also by a link that skips `path`.
    @ViewState private var showsPushedScreen = false
    /// The sheet's window, for the room below it.
    @ViewState private var sheetWindow = MacSheetWindow()

    /// The sheet, which a click outside closes when nothing typed can be lost: only from its
    /// first screen, since the pushed ones include forms (Add server, Edit server).
    var body: some View {
        content
            .macClosesOnOutsideClick(sheet.closesOnOutsideClick && path.isEmpty && !showsPushedScreen, action: close)
    }

    /// The contact panels, or the stack with the Done button.
    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .newChat:
            NavigationStack(path: $path) {
                MacNewChatPanel(
                    model: model, openConversation: openConversation,
                    showMyCode: { replace(.myCode) }, addContact: { replace(.addContact) }, close: close
                )
                .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
            }
            .frame(width: sheet.width, height: sheet.listHeight)
            .magHopAppearance()
        case .addContact:
            NavigationStack(path: $path) {
                MacAddContactPanel(model: model, openConversation: openConversation, close: close)
                    .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
            }
            .frame(width: sheet.width)
            .magHopAppearance()
        case .contacts:
            MacContactsSheet(model: model, contact: contact, openConversation: openConversation, close: close)
        default:
            stack
        }
    }

    /// The first screen in a navigation stack, with Done.
    private var stack: some View {
        NavigationStack(path: $path) {
            root
                .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
                // One title: the screen's own heading, not a second one in the bar (audit 03).
                .toolbar(removing: .title)
                .toolbar {
                    // Connection has Disconnect in the cancellation place, before its Done.
                    ToolbarItem(placement: sheet == .connection ? .confirmationAction : .cancellationAction) {
                        Button("Done", action: close)
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .environment(\.magHopSettingsPane, sheet.usesSettingsGrid)
        .environment(\.activePeerNavigation, ActivePeerNavigation(openChat: openConversation, openDetails: { destination in
            openConversation(destination)
            MacAppState.shared.showContact(destination)
        }))
        .modifier(MacSettingsSwitches(isOn: sheet.usesSettingsGrid))
        .environment(\.macNewChatReturn, newChatReturn)
        .onChange(of: path) { _, path in newChatReturn.follow(path) }
        .onAppear {
            if sheet == .connection, path.isEmpty, let connectionRoute { path = [connectionRoute] }
        }
        .environment(\.reportMacSheetContent) { resize(to: $0) }
        .frame(width: Self.fittingWidth(sheet.width), height: stackHeight)
        .readsMacSheetWindow(sheetWindow)
        .magHopAppearance()
    }

    /// The first screen.
    @ViewBuilder
    private var root: some View {
        if sheet == .connectionIssue {
            ConnectionIssuePanel(
                model: model, isFirstSetup: false,
                editServer: { path.append(.server) }, chooseServer: { path.append(.chooseServer) }
            )
            .reportsMacSheetContent()
            // Not while a form is open over it.
            .onChange(of: path.isEmpty ? model.connectionPhase : nil, initial: true) { _, phase in
                guard let phase, !ConnectionIssuePanel.isShown(issue: model.connectionIssue, phase: phase, wasShown: true) else { return }
                // Solved: back to the chats. Anything else is told by Connection itself.
                if model.overallPhase == .connected { close() } else { replace(.connection) }
            }
        } else {
            MacRouteView(
                route: sheet.route, model: model, path: $path, identityStore: identityStore,
                openConversation: openConversation, closePresentation: close
            )
        }
    }

    /// The steady height of a list where the display allows it, else the content's height.
    private var stackHeight: CGFloat {
        guard let listHeight = sheet.listHeight else { return contentHeight }
        return MacSheetHeight.fitting(content: listHeight, current: nil, tallest: MacSheetHeight.tallest(for: nil))
    }

    /// Follows the content of the current screen, up to what the display allows, and notes
    /// whether it is a pushed one.
    private func resize(to content: MacSheetContent) {
        if content.isPushed != showsPushedScreen { showsPushedScreen = content.isPushed }
        guard sheet.listHeight == nil else { return }
        let height = MacSheetHeight.fitting(
            content: content.height, current: contentHeight, tallest: MacSheetHeight.tallest(for: sheetWindow.window),
            keepsHeight: content.isPushed || content.keepsHeight
        )
        if height != contentHeight { contentHeight = height }
    }
}
#endif
