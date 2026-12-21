// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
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

    /// The conversation and the screens pushed over it.
    var body: some View {
        NavigationStack(path: $path) {
            ChatView(
                model: model,
                destination: destination,
                openContact: toggleInspector,
                openMessageInfo: { path.append(.messageInfo(destination, $0)) },
                focusMessageID: focus?.messageID,
                focusQuery: focus?.query ?? ""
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

    /// The title row and the details.
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Contact details")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close contact details (⌘I)")
                .accessibilityLabel("Close contact details")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            NavigationStack(path: $path) {
                ContactDetailView(model: model, destination: destination, onMessage: nil, openHistory: openHistory)
                    .macRouteDestinations(model: model, path: $path, openConversation: openHistory)
            }
        }
        .background(MagHopSurface.background)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: destination) { _, _ in path = [] }
    }
}

/// A sheet of the main window.
enum MacSheet: String, Identifiable {
    case newChat, addContact, myCode, connection, activityLog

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
        }
    }

    /// The sheet's size: the contact flows are compact, Connection and Activity log wider.
    var size: CGSize {
        switch self {
        case .newChat, .addContact, .myCode: CGSize(width: 520, height: 600)
        case .connection, .activityLog: CGSize(width: 640, height: 640)
        }
    }
}

/// The content of a sheet: its first screen in a navigation stack, with Done.
struct MacSheetView: View {
    let sheet: MacSheet
    @Bindable var model: MessengerModel
    let identityStore: IdentityStore?
    /// Opens a conversation and closes the sheet.
    let openConversation: (Data) -> Void
    let close: () -> Void

    @ViewState private var path: [MainRoute] = []

    /// The stack and the Done button.
    var body: some View {
        NavigationStack(path: $path) {
            MacRouteView(route: sheet.route, model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
                .macRouteDestinations(model: model, path: $path, identityStore: identityStore, openConversation: openConversation)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", action: close)
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .frame(minWidth: sheet.size.width, idealWidth: sheet.size.width, minHeight: 420, idealHeight: sheet.size.height)
        .magHopAppearance()
    }
}
#endif
