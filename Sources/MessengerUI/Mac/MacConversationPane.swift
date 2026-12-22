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
                ContactDetailView(model: model, destination: destination, onMessage: nil, openHistory: openHistory)
                    .macRouteDestinations(model: model, path: $path, openConversation: openHistory)
            }
        }
        .background(MagHopSurface.background)
        // The inspector stands on the side surface, like the chats list (UI review, 17).
        .environment(\.usesSideSurface, true)
        .environment(\.isMacInspector, true)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: destination) { _, _ in path = [] }
    }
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
    case newChat, addContact, myCode, connection, activityLog, help, licenses, reportProblem

    /// The sheet itself.
    var id: Self { self }

    /// The first screen of the sheet.
    var route: MainRoute {
        switch self {
        case .newChat: .newChat
        case .addContact: .addContact
        case .myCode: .myCard
        case .connection: .connection
        case .activityLog: .activityLog
        case .help: .help
        case .licenses: .licenses
        case .reportProblem: .reportProblem
        }
    }

    /// Whether the first screen draws its own title (New chat, Add contact, My contact card,
    /// Help, Licenses and Report a problem), so the bar shows no second one.
    var drawsOwnTitle: Bool {
        switch self {
        case .newChat, .addContact, .myCode, .help, .licenses, .reportProblem: true
        case .connection, .activityLog: false
        }
    }

    /// Whether a click outside closes the sheet: not where it would lose what the user typed.
    var closesOnOutsideClick: Bool {
        switch self {
        case .addContact, .reportProblem: false
        case .newChat, .myCode, .help, .licenses, .connection, .activityLog: true
        }
    }

    /// The sheet's size: the contact flows are compact, Connection and Activity log wider.
    var size: CGSize {
        switch self {
        // The boards (audit 03): New chat and Add contact at 440 pt, Connection at 594 pt and
        // the Activity log at 812 pt where the screen allows.
        // New chat scrolls its results in a 440 × 560 panel; Add contact is content-sized,
        // 440 × 346 before results (UI review, 08–09).
        case .newChat: CGSize(width: 440, height: 560)
        case .addContact: CGSize(width: 440, height: 346)
        case .myCode, .help, .licenses, .reportProblem: CGSize(width: 520, height: 600)
        case .connection: CGSize(width: 594, height: 640)
        case .activityLog: CGSize(width: 812, height: 640)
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
    let identityStore: IdentityStore?
    /// Opens a conversation and closes the sheet.
    let openConversation: (Data) -> Void
    /// Replaces this sheet with another one (New chat's Show my code and Add contact).
    var replace: (MacSheet) -> Void = { _ in }
    let close: () -> Void

    @ViewState private var path: [MainRoute] = []

    /// The sheet, which a click outside closes when nothing typed can be lost.
    var body: some View {
        content
            .macClosesOnOutsideClick(sheet.closesOnOutsideClick, action: close)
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
            .frame(width: sheet.size.width, height: sheet.size.height)
            .magHopAppearance()
        case .addContact:
            NavigationStack(path: $path) {
                MacAddContactPanel(model: model, openConversation: openConversation, close: close)
                    .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
            }
            .frame(width: sheet.size.width)
            .magHopAppearance()
        default:
            stack
        }
    }

    /// The first screen in a navigation stack, with Done.
    private var stack: some View {
        NavigationStack(path: $path) {
            MacRouteView(
                route: sheet.route, model: model, path: $path, identityStore: identityStore,
                openConversation: openConversation, closePresentation: close
            )
                .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
                // One title: the screen's own heading, not a second one in the bar (audit 03).
                .toolbar(removing: sheet.drawsOwnTitle ? .title : nil)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", action: close)
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .frame(minWidth: Self.fittingWidth(sheet.size.width), idealWidth: sheet.size.width, minHeight: min(420, sheet.size.height), idealHeight: sheet.size.height)
        .magHopAppearance()
    }
}
#endif
