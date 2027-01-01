// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The Mac main window after launch (design/macos/README.md): the first-launch setup until it
/// is finished, then one split view with the collapsible chats list, one selected thread and an
/// optional trailing inspector with the contact details.
///
/// Sizes follow the handoff: a 310 pt resizable list (260 to 400), a conversation of at least
/// 482 pt whose reading column is centered up to 820 pt, and a 282 pt inspector. Below 1,025 pt
/// with the list visible the details float over the conversation; below 745 pt the list
/// collapses and a toggle reveals it for a while. Each conversation keeps its own view state
/// (draft, focus, scroll anchor, playback) in the model and in its view identity, so switching
/// chats and coming back restores it.
struct MacHomeView: View {
    @Bindable var model: MessengerModel
    let options: MessengerLaunchOptions
    /// The Keychain item of the identity, which the backup reads; nil hides the backup.
    let identityStore: IdentityStore?
    /// Where the setup continues after the identity was chosen at first launch.
    let onboardingStart: OnboardingStart?

    @ViewState private var isOnboarding: Bool
    @ViewState private var selection: Data?
    /// The screens pushed over the selected conversation (Message info, a delivery path).
    @ViewState private var detailPath: [MainRoute] = []
    /// A message to open at, from a search result: (destination, message, words).
    @ViewState private var focus: MacMessageFocus?
    /// The destinations whose inspector is open: the choice is kept per conversation.
    @ViewState private var inspecting: Set<Data> = []
    @ViewState private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Whether the user asked for the list while the window is too narrow for it.
    @ViewState private var revealsNarrowSidebar = false
    @ViewState private var sheet: MacSheet?
    /// The saved contact of a card, at whose details the Contacts sheet opens.
    @ViewState private var shownContact: Data?
    /// The screen at which the Connection sheet opens after the first setup.
    @ViewState private var connectionRoute: MainRoute?
    @ViewState private var chatsQuery = ""
    /// The window of the first setup, whose close button ends it.
    @ViewState private var setupWindow = MacSheetWindow()
    @ViewState private var announcedPhase: ConnectionPhase = .off
    @FocusState private var searchFocused: Bool
    @SceneStorage("reticulum.openConversation") private var savedConversation = ""
    @Environment(\.openSettings) private var openSettingsAction
    @Environment(AppLockController.self) private var appLock: AppLockController?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let state = MacAppState.shared

    /// The inspector's 10 pt travel with a fade, or an immediate change with Reduce Motion.
    private var inspectorTransition: AnyTransition {
        reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity)
    }

    /// Creates the view; the setup is shown when the settings are incomplete at launch.
    init(
        model: MessengerModel,
        options: MessengerLaunchOptions,
        identityStore: IdentityStore? = nil,
        onboardingStart: OnboardingStart? = nil
    ) {
        self.model = model
        self.options = options
        self.identityStore = identityStore
        self.onboardingStart = onboardingStart
        _isOnboarding = ViewState(initialValue: model.needsSetup || options.opensSetup)
    }

    /// The setup or the split view, published to the other scenes.
    var body: some View {
        Group {
            if isOnboarding || model.needsSetup {
                MacOnboardingContainer {
                    OnboardingFlow(model: model, screen: options.screen, start: onboardingStart) { peer in
                        isOnboarding = false
                        selection = peer
                    } openRoute: { route in
                        // As on iPhone: over Connection, which the Mac shows as a sheet over the chats.
                        isOnboarding = false
                        connectionRoute = route
                        sheet = .connection
                    }
                }
                .readsMacSheetWindow(setupWindow)
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                    // Closing the window does what Open chats does: the setup ends once a server is saved.
                    guard let window = note.object as? NSWindow, window === setupWindow.window, !model.needsSetup else { return }
                    isOnboarding = false
                    state.isOnboarding = false
                }
            } else {
                GeometryReader { geometry in
                    split(width: geometry.size.width)
                }
            }
        }
        .onAppear(perform: publish)
        .onChange(of: isOnboarding || model.needsSetup) { _, onboarding in
            state.isOnboarding = onboarding
        }
        .onChange(of: sheet != nil) { _, presented in
            state.isSheetPresented = presented
        }
        .onChange(of: state.command?.sequence) { _, _ in
            if let command = state.command?.kind { handle(command) }
        }
        .onChange(of: state.messageRequest?.sequence) { _, _ in
            // Show in chat from Shared in chat or another window: the exact message (audit 10).
            guard let request = state.messageRequest else { return }
            showMessage(request.messageID, in: request.destination, query: "")
        }
        .onChange(of: state.contactRequest?.sequence) { _, _ in
            // Contact details of an active peer, in Settings or the Connection sheet.
            guard let request = state.contactRequest else { return }
            select(request.destination)
            inspecting.insert(request.destination)
        }
        .onChange(of: appLock?.pendingDestination, initial: true) { _, destination in
            // Forgot your PIN? → unlock with Touch ID opens Settings → Identity → Back up
            // identity, once, after the unlock (audit 18).
            guard destination == .backUpIdentity else { return }
            appLock?.clearPendingDestination()
            state.settingsPane = .identity
            state.settingsPathRequest = state.identityStore == nil ? [] : [.backup]
            openSettings()
        }
        .onChange(of: model.requestedConversation, initial: true) { _, destination in
            // A clicked notification opens its chat.
            guard let destination else { return }
            model.clearRequestedConversation()
            select(destination)
        }
        .announcesRadioLimit(model)
        .onChange(of: model.overallPhase) { _, phase in
            let previous = announcedPhase
            announcedPhase = phase
            if let text = model.overallAnnouncement(of: phase, from: previous) {
                AccessibilityNotification.Announcement(text).post()
            }
        }
        .onChange(of: model.announcement) { _, announcement in
            if let announcement {
                AccessibilityNotification.Announcement(announcement.text).post()
            }
        }
        .sheet(item: $sheet, onDismiss: { shownContact = nil; connectionRoute = nil }) { sheet in
            MacSheetView(
                sheet: sheet, model: model, contact: shownContact, connectionRoute: connectionRoute, identityStore: identityStore
            ) { destination in
                self.sheet = nil
                select(destination)
            } replace: { next in
                self.sheet = next
            } close: {
                self.sheet = nil
            }
        }
    }

    #if DEBUG
    /// The path from Connection to a relay screen of `--screen`, as on iPhone.
    private static func relayPath(screen: String?) -> [MainRoute]? {
        switch screen {
        case "offline-delivery": [.offlineDelivery]
        case "choose-relay": [.offlineDelivery, .chooseRelay]
        case "relay-automatic": [.offlineDelivery, .useAutomaticRelay]
        default: nil
        }
    }
    #endif

    /// Publishes the model and the launch state to the Settings window and the menus.
    private func publish() {
        state.model = model
        // Whether the window opened in sight, minimized or behind another app (audit 02).
        DispatchQueue.main.async { MacAppState.shared.updateConversationVisibility() }
        state.options = options
        state.identityStore = identityStore
        state.isOnboarding = isOnboarding || model.needsSetup
        if selection == nil {
            selection = initialSelection()
        }
        #if DEBUG
        // `--screen mac-settings-PANE` (for example mac-settings-appearance) opens Settings.
        if options.useMockEngine, let screen = options.screen, screen.hasPrefix("mac-settings") {
            state.settingsPane = MacSettingsPane(rawValue: String(screen.dropFirst("mac-settings-".count))) ?? .profile
            openSettings()
        }
        // `--screen status-…` opens Settings → Profile at a board of Personal status.
        if options.useMockEngine, let board = ProfileScreenshot(rawValue: options.screen ?? ""), board.savedStatus != nil {
            MyProfileView.macScreenshot = board
            state.settingsPane = .profile
            openSettings()
        }
        // `--screen privacy-media` and `privacy-media-on` open Settings → Privacy.
        if options.useMockEngine, options.screen?.hasPrefix("privacy-media") == true {
            state.settingsPane = .privacy
            openSettings()
        }
        // `--screen offline-delivery`, `choose-relay` and `relay-automatic` open Settings →
        // Connection at that relay screen.
        if options.useMockEngine, let path = Self.relayPath(screen: options.screen) {
            state.settingsPane = .connection
            openSettings()
            // The first layout of a new Settings window resets a path it starts with.
            Task {
                try? await Task.sleep(for: .seconds(2))
                state.settingsPathRequest = path
            }
        }
        // `--screen settings-import-STATE` (source, paste, replace, duplicate, invalid, …) opens
        // Settings → Identity → Import identity at that state.
        if options.useMockEngine, ImportScreenshot(screen: options.screen) != nil {
            state.settingsPane = .identity
            state.settingsPathRequest = [.importIdentity(pinVerified: false)]
            openSettings()
        }
        // `--screen mac-sheet-NAME` (newChat, addContact, myCode, connection, activityLog).
        if options.useMockEngine, let screen = options.screen, screen.hasPrefix("mac-sheet-") {
            sheet = MacSheet(rawValue: String(screen.dropFirst("mac-sheet-".count)))
        }
        // `--screen server-order` and `server-order-connection`: a server row in the middle of a
        // drag, in Settings → Connection and in the Connection sheet.
        if ServerOrderScreenshot.isRequested {
            if options.screen == "server-order" {
                state.settingsPane = .connection
                openSettings()
            } else {
                sheet = .connection
            }
        }
        // `--screen radio-*`: Connection, or Radio settings, in Settings.
        if options.useMockEngine, let board = RadioBoard(screen: options.screen) {
            state.settingsPane = .connection
            openSettings()
            let routes = board.routes(server: model.settings.servers.primary.id)
            if !routes.isEmpty {
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    state.settingsPathRequest = routes
                }
            }
        }
        // `--screen peers-*`: a server's details, or Connection, in Settings.
        if options.useMockEngine, let screenshot = ActivePeerScreenshot(screen: options.screen) {
            state.settingsPane = .connection
            openSettings()
            if screenshot.isServer {
                let server = model.settings.servers.primary.id
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    state.settingsPathRequest = [.serverDetail(server)]
                }
            }
        }
        // `--screen peer-search-*`: the search in the Connection sheet, or in a server's details.
        if options.useMockEngine, let board = PeerSearchBoard(screen: options.screen) {
            if board.isServer {
                state.settingsPane = .connection
                openSettings()
                let server = model.settings.servers.primary.id
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    state.settingsPathRequest = [.serverDetail(server)]
                }
            } else {
                sheet = .connection
            }
        }
        // `--screen contacts*`: Contacts, with its search or somebody's details.
        if options.useMockEngine, SavedContactBoard(screen: options.screen) != nil {
            sheet = .contacts
        }
        // `--screen contact-share*`: Contacts with Share contact for Eli Brooks.
        if options.useMockEngine, SharedContactBoard(screen: options.screen)?.isPicker == true {
            sheet = .contacts
        }
        // `--screen mac-review-contact`: Add contact with Review contact open on a heard peer.
        if options.useMockEngine, options.screen == "mac-review-contact" {
            sheet = .addContact
        }
        #endif
    }

    /// The conversation to show at launch: the one asked by the launch arguments, else the one
    /// on screen when the window was last closed.
    private func initialSelection() -> Data? {
        if let destination = options.openChat {
            if options.screen == "contact" { inspecting.insert(destination) }
            return destination
        }
        #if DEBUG
        // `--screen shared-*`: the chat of the shared items with its inspector, which opens
        // Shared in chat at the state (see `MacInspector`).
        if options.useMockEngine, let shared = SharedScreenshot(screen: options.screen),
           case .chat(let destination)? = shared.path(model: model).first {
            inspecting.insert(destination)
            return destination
        }
        if options.useMockEngine, let peer = SharedContactBoard(screen: options.screen)?.peer {
            return peer
        }
        if options.useMockEngine, ReferenceScreenshot(screen: options.screen) != nil {
            return DemoReferences.maya
        }
        if options.useMockEngine, let files = FileScreenshot(screen: options.screen) {
            return files.peer
        }
        if options.useMockEngine, VideoScreenshot(screen: options.screen) != nil {
            return DemoVideos.maya
        }
        if options.useMockEngine, let board = RadioSendBoard(screen: options.screen), board != .connection {
            return RadioSendBoard.peer
        }
        #endif
        if !options.resetData, let destination = Data(hex: savedConversation), destination.count == 16 {
            return destination
        }
        return nil
    }

    // MARK: Split view

    /// The list, the conversation and the inspector at a window width.
    private func split(width: CGFloat) -> some View {
        let narrow = width < MacLayout.collapseSidebarBelow
        let visibility = Binding<NavigationSplitViewVisibility>(
            get: { narrow && !revealsNarrowSidebar ? .detailOnly : columnVisibility },
            set: { newValue in
                if narrow {
                    revealsNarrowSidebar = newValue != .detailOnly
                } else {
                    columnVisibility = newValue
                }
            }
        )
        let sidebarShown = visibility.wrappedValue != .detailOnly
        let overlaysInspector = sidebarShown && width < MacLayout.overlayInspectorBelow
        if MacAppState.shared.isSidebarShown != sidebarShown {
            // The View menu says Hide Sidebar or Show Sidebar (audit 01); deferred out of the body.
            DispatchQueue.main.async { MacAppState.shared.isSidebarShown = sidebarShown }
        }
        return NavigationSplitView(columnVisibility: visibility) {
            MacChatsSidebar(
                model: model,
                selection: Binding(get: { selection }, set: { select($0) }),
                query: $chatsQuery,
                searchFocused: $searchFocused,
                perform: handle,
                openMessage: { destination, message, words in
                    showMessage(message, in: destination, query: words)
                },
                openSettings: openSettings
            )
            .toolbar(removing: .sidebarToggle)
            // Last: a toolbar modifier around it hides the width from the split view, which then
            // allows 140 pt.
            .navigationSplitViewColumnWidth(
                min: MacLayout.sidebarMinimum, ideal: MacLayout.sidebarIdeal, max: MacLayout.sidebarMaximum
            )
        } detail: {
            detail(overlaysInspector: overlaysInspector)
                .frame(minWidth: narrow ? 0 : MacLayout.conversationMinimum)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .environment(\.macLeadingInset, sidebarShown ? 0 : 84)
        .overlay(alignment: .topLeading) {
            // The one sidebar toggle, beside the window controls, in both states.
            if !sidebarShown {
                MacSidebarToggle(isSidebarShown: false, onHeader: selection != nil, action: toggleSidebar)
                    .padding(.leading, 76)
                    .padding(.top, 6)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onChange(of: narrow) { _, isNarrow in
            if !isNarrow { revealsNarrowSidebar = false }
        }
        .onChange(of: selection) { _, destination in
            savedConversation = destination?.hex ?? ""
            state.hasSelection = destination != nil
            if narrow { revealsNarrowSidebar = false }
        }
    }

    /// The selected conversation with its header, and the inspector beside it or over it.
    @ViewBuilder
    private func detail(overlaysInspector: Bool) -> some View {
        if let destination = selection {
            let showsInspector = inspecting.contains(destination)
            HStack(spacing: 0) {
                MacConversationPane(
                    model: model,
                    destination: destination,
                    focus: focus?.destination == destination ? focus : nil,
                    path: $detailPath,
                    isInspectorShown: showsInspector,
                    toggleInspector: { toggleInspector(for: destination) },
                    toggleSidebar: toggleSidebar,
                    showContact: { contact in
                        shownContact = contact
                        sheet = .contacts
                    }
                )
                // One identity per destination: its scroll anchor, draft and focus stay its own.
                .id(destination)
                .frame(maxWidth: .infinity)
                if showsInspector, !overlaysInspector {
                    Divider()
                    inspector(destination)
                        .frame(width: MacLayout.inspector)
                        .transition(inspectorTransition)
                }
            }
            .overlay(alignment: .trailing) {
                if showsInspector, overlaysInspector {
                    inspector(destination)
                        .frame(width: MacLayout.inspector)
                        .background(MagHopSurface.background)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
                        .padding(.top, 64)
                        .padding([.trailing, .bottom], 10)
                        .transition(inspectorTransition)
                }
            }
            // Reduce Motion: the inspector appears and goes at once (audit 03 and 21).
            .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: showsInspector)
        } else {
            MacEmptyConversation(perform: handle)
        }
    }

    /// The contact details of `destination`, with the inspector's title and close button.
    private func inspector(_ destination: Data) -> some View {
        MacInspector(model: model, destination: destination) {
            toggleInspector(for: destination)
        } openHistory: { history in
            select(history)
        }
    }

    // MARK: Actions

    /// Selects a conversation; an open stack of details over the previous one closes.
    private func select(_ destination: Data?, keepsFocus: Bool = false) {
        guard destination != selection || keepsFocus else { return }
        if !keepsFocus { focus = nil }
        detailPath = []
        selection = destination
    }

    /// Shows or hides the inspector of `destination`.
    private func toggleInspector(for destination: Data) {
        if inspecting.contains(destination) {
            inspecting.remove(destination)
        } else {
            inspecting.insert(destination)
        }
    }

    /// Shows or hides the chats list; the selection stays.
    /// Selects `destination` and centers, outlines and highlights `messageID` in it, also when
    /// the chat is already open or the same message is asked for twice.
    private func showMessage(_ messageID: UUID, in destination: Data, query: String) {
        focus = MacMessageFocus(destination: destination, messageID: messageID, query: query, sequence: (focus?.sequence ?? 0) + 1)
        select(destination, keepsFocus: true)
    }

    private func toggleSidebar() {
        if columnVisibility == .detailOnly || revealsNarrowSidebar == false && columnVisibility != .all {
            columnVisibility = .all
            revealsNarrowSidebar = true
        } else {
            columnVisibility = .detailOnly
            revealsNarrowSidebar = false
        }
    }

    /// Opens the Settings window.
    private func openSettings() {
        openSettingsAction()
    }

    /// Runs a menu command or a control of the window.
    private func handle(_ command: MacCommand) {
        switch command {
        case .newChat: sheet = .newChat
        case .addContact: sheet = .addContact
        case .showMyCode: sheet = .myCode
        case .contacts: sheet = .contacts
        case .connection: sheet = model.connectionIssue == nil ? .connection : .connectionIssue
        case .activityLog: sheet = .activityLog
        case .help: sheet = .help
        case .licenses: sheet = .licenses
        case .reportProblem: sheet = .reportProblem
        case .toggleSidebar: toggleSidebar()
        case .toggleInspector:
            if let selection { toggleInspector(for: selection) }
        case .searchChats:
            if columnVisibility == .detailOnly { columnVisibility = .all }
            revealsNarrowSidebar = true
            searchFocused = true
        case .checkForMessages:
            Task { await model.retryInboxSync() }
        case .attach, .findInThread:
            // Handled by the conversation, which observes the same command.
            break
        }
    }
}

/// The sidebar toggle of the window: beside the traffic lights over the header while the list
/// is hidden. While the list shows, the list's own header carries it.
struct MacSidebarToggle: View {
    let isSidebarShown: Bool
    /// Whether it sits on the conversation header, where Pop's header needs white.
    let onHeader: Bool
    let action: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The symbol in a 28 pt target.
    var body: some View {
        let palette = theme.palette(for: scheme)
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15))
                .foregroundStyle(onHeader && theme == .pop ? palette.headerText : palette.muted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isSidebarShown ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)")
        .accessibilityLabel(isSidebarShown ? "Hide sidebar" : "Show sidebar")
    }
}

/// A message to open at from a search result.
struct MacMessageFocus: Equatable {
    let destination: Data
    let messageID: UUID
    let query: String
    /// The request number: a second request for the same message scrolls to it again.
    var sequence = 0
}

/// The window without a selected conversation (`empty` board).
private struct MacEmptyConversation: View {
    let perform: (MacCommand) -> Void

    /// The mark, a hint and the two ways to start.
    var body: some View {
        VStack(spacing: 14) {
            MagHopMark()
                .frame(width: 64, height: 64)
            Text("Select a chat")
                .font(.title3.weight(.semibold))
            Text("Choose a conversation, or start a new one.")
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("New Chat") { perform(.newChat) }
                    .buttonStyle(.borderedProminent)
                Button("Show My Code") { perform(.showMyCode) }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MagHopSurface.background)
    }
}

/// The first-launch setup in the main window: a centered column on the canvas.
private struct MacOnboardingContainer<Content: View>: View {
    @ViewBuilder let content: Content

    /// The setup, at most 560 pt wide.
    var body: some View {
        content
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MagHopSurface.background)
    }
}
#endif
