// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Entry point of the messenger screens: loads the identity and the data, then shows the
/// first-launch setup or the chats. Applies the appearance preference and the accent color.
/// While loading it shows the launch canvas, identical to the static launch screen.
///
/// Without an identity (first launch, or after Set up MagHop) it shows the start of the setup,
/// where the user chooses between a new identity and restoring a backup; no identity is created
/// before that choice. After the identity was deleted it shows "Identity deleted", also after a
/// relaunch, until the user chooses Set up MagHop.
public struct MessengerRootView: View {
    /// Where the launch stands.
    private enum LaunchState {
        case loading
        case ready(MessengerModel)
        /// The identity was deleted; nothing is loaded until the user chooses Set up MagHop.
        case awaitingSetup
        /// No identity: the user chooses a new one or restores a backup into this key store.
        case choosingIdentity(IdentityStore)
        case failed(String)
    }

    @ViewState private var state: LaunchState = .loading
    @Environment(\.scenePhase) private var scenePhase
    /// The conversation restored at launch (see `HomeView`); cleared with a deleted identity.
    @SceneStorage("reticulum.openConversation") private var savedConversation = ""
    /// The options after Set up MagHop: only the engine choice, so that the launch
    /// arguments' screens and actions do not apply to the new identity.
    @ViewState private var setupOptions: MessengerLaunchOptions?
    /// Where the first-launch setup continues after the identity was chosen.
    @ViewState private var onboardingStart: OnboardingStart?
    /// Whether the device is an iPhone Duo, for the setup before `HomeView`.
    @ViewState private var isDuo = DuoDevice.isKnown()
    /// When this view first loaded.
    @ViewState private var startedAt: Date?

    /// The launch arguments in effect.
    private let options: MessengerLaunchOptions

    /// Creates the root view.
    ///
    /// - Parameter options: The launch arguments; by default those of the running process.
    public init(options: MessengerLaunchOptions = .current) {
        self.options = options
    }

    /// The screen that matches the launch state.
    public var body: some View {
        Group {
            switch state {
            case .loading:
                LaunchCanvas(frozenTime: options.launchFrame)
            case .ready(let model):
                if model.identityDeletion == .deleted {
                    IdentityDeletedView { setUpNewIdentity() }
                        .onAppear { savedConversation = "" }
                } else if model.identityDeletion == .replaced {
                    LaunchCanvas()
                        .task { await loadReplacedIdentity() }
                } else {
                    // A new model (a new identity) starts with fresh navigation and setup state.
                    Group {
                        #if os(macOS)
                        MacHomeView(
                            model: model,
                            options: activeOptions,
                            identityStore: MessengerBootstrap.identityStore(options: activeOptions),
                            onboardingStart: onboardingStart
                        )
                        #else
                        HomeView(
                            model: model,
                            options: activeOptions,
                            identityStore: MessengerBootstrap.identityStore(options: activeOptions),
                            onboardingStart: onboardingStart
                        )
                        #endif
                    }
                    .id(ObjectIdentifier(model))
                    .environment(\.profilePhotoModel, model)
                    .onChange(of: model.profilePhotos, initial: true) { _, photos in
                        // Withdrawn and replaced photos leave the thumbnail cache at once.
                        ProfilePhotoThumbnails.shared.retain(only: Set(photos.map {
                            ProfilePhotoThumbnails.key(owner: $0.key.hex, revision: $0.value.revision)
                        }))
                    }
                }
            case .awaitingSetup:
                IdentityDeletedView { setUpNewIdentity() }
            case .choosingIdentity(let store):
                IdentitySetupFlow(
                    keyStore: store,
                    blockListFile: setupScreenshot == nil ? (try? dataDirectory()).map(BlockListStore.defaultFile(in:)) : nil,
                    startingStatus: options.useMockEngine ? nil : (try? dataDirectory()).map(StartingStatus.init(directory:)),
                    setupName: isGuided && setupScreenshot == nil ? (try? dataDirectory()).map(SetupName.init(directory:)) : nil,
                    isGuided: isGuided,
                    screenshot: setupScreenshot
                ) { start in
                    onboardingStart = start
                    state = .loading
                    Task { await load(runsLaunchActions: false) }
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label("Can't start", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                }
            }
        }
        .appLock(options: options, eraseLocalData: { await eraseLocalData() }, setUp: { setUpNewIdentity() })
        // The theme, the color scheme and the tint, once for the window.
        .magHopAppearance()
        .onDuoFound {
            guard !isDuo else { return }
            DuoDevice.remember()
            isDuo = true
        }
        .task {
            await start()
        }
        .onChange(of: scenePhase) { _, phase in
            guard case .ready(let model) = state else { return }
            switch phase {
            case .active:
                ActivityLog.shared(for: model).record(line: "BACKGROUND app returned to the foreground")
                Task { await model.sceneDidBecomeActive() }
            case .background:
                ActivityLog.shared(for: model).record(line: "BACKGROUND app moved to the background")
                model.sceneDidEnterBackground()
            default:
                break
            }
        }
    }

    /// Builds and launches the model once, unless a deleted identity awaits Set up MagHop or
    /// there is no identity yet.
    private func start() async {
        guard case .loading = state, options.launchFrame == nil else { return }
        if startedAt == nil { startedAt = Date() }
        if let directory = try? dataDirectory(), IdentityRemoval.isAwaitingSetup(directory: directory),
           !(options.useMockEngine && options.resetData) {
            InstantNotificationEnvironment.shared.useNoIdentity()
            state = .awaitingSetup
            return
        }
        if setupScreenshot != nil {
            // Screenshots of the restore path use a throwaway store and never touch the mock key.
            await identifyDevice()
            state = .choosingIdentity(IdentityStore(secrets: InMemoryKeychain()))
            return
        }
        await loadOrChooseIdentity()
    }

    /// The restore screen asked by `--screen` with the mock engine, if any.
    private var setupScreenshot: IdentitySetupScreenshot? {
        options.useMockEngine ? IdentitySetupScreenshot(screen: options.screen) : nil
    }

    /// Loads the model when the identity exists; otherwise shows the choice between a new
    /// identity and a backup. A Keychain that cannot be read is an error, never a missing
    /// identity. Automated mock runs create their identity at once (`createsMockIdentity`).
    private func loadOrChooseIdentity() async {
        let store = MessengerBootstrap.identityStore(options: activeOptions)
        do {
            if try !store.hasKey() {
                InstantNotificationEnvironment.shared.useNoIdentity()
                guard activeOptions.createsMockIdentity else {
                    await identifyDevice()
                    state = .choosingIdentity(store)
                    return
                }
                _ = try store.createNew()
            }
        } catch {
            state = .failed("The identity could not be read. \(error)")
            return
        }
        await load()
    }

    /// Whether the first setup is the guided one of iPhone.
    private var isGuided: Bool {
        GuidedSetup.isUsed(isPhone: MagHopDevice.isPhone, isDuo: isDuo || options.duoPoses?.isEmpty == false)
    }

    /// Gives the system the time to report a fold before the first setup opens: iPhone Duo has another
    /// one, and closed it looks like any iPhone. Only the first launch without an identity waits, on a
    /// system that knows such a device, and hardly longer than the launch animation takes. A report that
    /// comes later still changes the setup (`IdentitySetupFlow`).
    private func identifyDevice() async {
        guard DuoDevice.mayBeFound else { return }
        let end = (startedAt ?? Date()).addingTimeInterval(DuoDevice.reportTime)
        while !isDuo, Date() < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// The launch options in effect: the launch arguments, or `setupOptions` after Set up
    /// Messenger.
    private var activeOptions: MessengerLaunchOptions {
        setupOptions ?? options
    }

    /// Set up MagHop after a deletion: opens the start of the setup, where the user chooses a
    /// new identity or a backup. Nothing is created yet.
    private func setUpNewIdentity() {
        savedConversation = ""
        var fresh = MessengerLaunchOptions()
        fresh.useMockEngine = options.useMockEngine
        #if DEBUG
        fresh.mockScenario = options.mockScenario
        #endif
        setupOptions = fresh
        onboardingStart = nil
        if let directory = try? dataDirectory() {
            IdentityRemoval.finishSetup(directory: directory)
        }
        state = .loading
        Task {
            await loadOrChooseIdentity()
        }
    }

    /// Erase local data… from Forgot your PIN?: removes the identity and its data like Delete
    /// identity. Without an identity there is nothing to remove.
    private func eraseLocalData() async -> Bool {
        switch state {
        case .ready(let model):
            return model.identityDeletion == .deleted ? true : await model.deleteIdentity()
        case .awaitingSetup, .choosingIdentity:
            return true
        case .loading, .failed:
            return false
        }
    }

    /// After Import identity replaced the identity from Settings: builds the model of the new
    /// identity, which starts at the name step (the key file has no public name).
    private func loadReplacedIdentity() async {
        savedConversation = ""
        var fresh = MessengerLaunchOptions()
        fresh.useMockEngine = options.useMockEngine
        #if DEBUG
        fresh.mockScenario = options.mockScenario
        #endif
        setupOptions = fresh
        onboardingStart = OnboardingStart(name: "", startsAtServer: false, importedIdentity: true)
        state = .loading
        await load(runsLaunchActions: false)
    }

    /// Builds the model of the existing identity, makes deletion available, and launches it.
    private func load(runsLaunchActions: Bool = true) async {
        do {
            let model = try MessengerBootstrap.makeModel(options: activeOptions)
            let directory = model.storeDirectory
            IdentityRemoval.finishSetup(directory: directory)
            IdentityRemoval.removeLeftovers(of: directory)
            model.enableIdentityDeletion(identityRemoval(for: model))
            state = .ready(model)
            await model.launch()
            #if DEBUG
            if runsLaunchActions, setupOptions == nil {
                await LaunchActions.run(options, model: model)
            }
            #endif
        } catch {
            state = .failed("The identity or the saved data could not be loaded. \(error)")
        }
    }

    /// The data directory `MessengerBootstrap` uses with these options.
    private func dataDirectory() throws -> URL {
        try MessengerStore.defaultDirectory(name: options.useMockEngine ? "Messenger-Mock" : "Messenger")
    }

    /// How to remove the model's identity: the Keychain item `MessengerBootstrap` loaded it
    /// from, the data directory, and the contacts file of earlier versions.
    private func identityRemoval(for model: MessengerModel) -> IdentityRemoval {
        var secrets: any SecretStore = MessengerBootstrap.secretStore(service: MessengerBootstrap.keychainService)
        if options.useMockEngine, IdentityScreenshot(screen: activeOptions.screen) == .deleteFailed {
            secrets = FailingDeletionKeychain(base: secrets)
        }
        let account = options.useMockEngine ? MessengerBootstrap.mockIdentityAccount : IdentityStore.defaultAccount
        let legacyContacts = (try? ContactStore.defaultFile(ownDestination: model.ownDestination)).map { [$0] } ?? []
        return IdentityRemoval(
            identity: IdentityStore(secrets: secrets, account: account),
            directory: model.storeDirectory,
            extraFiles: legacyContacts
        )
    }
}

/// A screen of the main navigation stack.
enum MainRoute: Hashable {
    /// The conversation with a peer.
    case chat(Data)
    /// The conversation with a peer, scrolled to one message and highlighting it (a result of
    /// Chats search in message text).
    case chatMessage(Data, UUID, query: String)
    /// The settings.
    case settings
    /// The Identity pane of Settings on iPad: the iPhone settings' Identity section on its own.
    case identitySettings
    /// The server list, from the settings and as a pane of Settings on iPad.
    case servers
    /// Settings → Appearance: the theme and the color scheme.
    case appearance
    /// Settings → Voice notes: Skip pause at the start.
    case voiceNotes
    /// My contact card (Show my code).
    case myCard
    /// The display name, from the settings.
    case displayName
    /// Privacy (Send delivery receipts), from the settings.
    case privacy
    /// Privacy → How backups work: what device backups include (`cbDetails`).
    case deviceBackups
    /// The server that failed, from its connection.
    case server
    /// Choose another server, from a connection without local network access.
    case chooseServer
    /// The connection status and the active peers.
    case connection
    /// Contacts: everybody saved by this identity, from Chats.
    case contacts
    /// Add contact: scan, find by name, or enter an address.
    case addContact
    /// New chat: saved contacts, active and earlier peers, or an address.
    case newChat
    /// New chat with the words of a search of active peers, over the screen with that search.
    case newChatSearch(NewChatSearch)
    /// The details of a contact. `offersMessage` adds Message, where they were not opened from
    /// the conversation: from an active peer or a contact just saved.
    case contact(Data, offersMessage: Bool = false)
    /// Share contact, for a saved contact. `inOwnSheet` opens it over the window instead of the
    /// narrow inspector of iPad, from which it was chosen.
    case shareContact(Data, inOwnSheet: Bool = false)
    /// Review contact for the contact card of a message.
    case reviewSharedContact(SharedContactSource)
    /// Back up identity, from the settings or from Back up first in the deletion alert.
    case backup
    /// Import identity, from the settings: replaces the identity with a private key.
    /// `pinVerified` skips Enter current PIN after Back up first in the same import.
    case importIdentity(pinVerified: Bool)
    /// Back up identity, from Back up first in the import: ends with Identity backed up and
    /// Select new key.
    case backupBeforeImport
    /// Message info of a message in the conversation with a peer; nil shows the first late
    /// message (for screenshots).
    case messageInfo(Data, UUID?)
    /// Shared in chat of a conversation, from the contact details, opening at a category.
    case sharedInChat(Data, SharedCategory = .media)
    /// One item of Shared in chat: its message and index.
    case sharedItem(Data, SharedItemID)
    /// Find by name, from Add contact.
    case findByName
    /// Enter LXMF address, from Add contact or New chat.
    case enterAddress(EnterAddressView.Purpose)
    /// Scan QR code, from Add contact or New chat.
    case scanContact
    /// Review contact, before an address is saved.
    case reviewContact(Data)
    /// Settings → Connection → Activity log.
    case activityLog
    /// The details of an activity event, by its id; `expanded` opens Learn more.
    case activityEvent(UInt64, expanded: Bool)
    /// The detail of a saved server, by its stable id.
    case serverDetail(UUID)
    /// Radio settings, from Connection.
    case radio
    /// A step of the setup of a radio, from Connection or Radio settings.
    case radioSetup(RadioSetupModel.Step)
    /// My profile: the photo, the display name and the photo audience, from the settings.
    case myProfile
    /// Who can see my profile photo, from Privacy or My profile.
    case profilePhotoPrivacy
    /// Settings → Privacy → App Lock: the PIN, Face ID and Lock after.
    case appLock
    /// Settings → Privacy → Blocked contacts.
    case blockedContacts
    /// Settings → Notifications: the permission and the link to Notification previews.
    case notifications
    /// Settings → Notifications → What our server sees.
    case instantNotificationDetails
    /// Settings → Notifications → Add MagHop server, on iPhone.
    case addMagHopServer
    /// Settings → Privacy → Notification previews, also linked from Settings → Notifications.
    case notificationPreviews
    /// Blocked contacts → Block by address.
    case blockByAddress
    /// Settings → Help.
    case help
    /// Settings → Licenses and its individual documents.
    case licenses
    case license(LicenseDocument)
    /// Settings → Help → Report a problem: the checklist before the contact form.
    case reportProblem
    /// Offline delivery: the relay choice, from Settings › Connection or from Connection.
    case offlineDelivery
    /// Choose a relay: address entry and the heard relays.
    case chooseRelay
    /// The details of a relay, by its full propagation address.
    case relayDetail(Data)
    /// Relay address: a typed or pasted address.
    case relayAddress
    /// Scan relay code.
    case scanRelay
    /// Use this relay?, for a full propagation address.
    case confirmRelay(Data)
    /// Use Automatic?
    case useAutomaticRelay
    /// Stop checking the previous relay?
    case stopPreviousRelay
    /// Delivery path of a contact, from its details (RM-082).
    case deliveryPath(Data)
    /// The relay that accepted one of our messages, by its full propagation address, read only:
    /// it never changes the relay choice.
    case recordedRelay(Data)
}

/// The first-launch setup until it is finished, then the main navigation stack.
struct HomeView: View {
    @Bindable var model: MessengerModel
    let options: MessengerLaunchOptions
    /// The Keychain item of the identity, which the backup reads; nil hides the backup.
    let identityStore: IdentityStore?
    /// Where the setup continues after the identity was chosen at first launch.
    let onboardingStart: OnboardingStart?

    @ViewState private var path: [MainRoute] = []
    /// What was changed in Get messages sooner, kept while the notice moves between displays.
    @ViewState private var noticeDraft = InstantNoticeDraft()
    /// The Personal status editor of My profile, kept while the profile moves between the layouts of iPad.
    @ViewState private var statusEditing = PersonalStatusEditing()
    /// The public name being typed, for the same reason.
    @ViewState private var nameEditing = DisplayNameEditing()
    /// Whether the setup is on screen; it stays until the user opens the chats.
    @ViewState private var isOnboarding: Bool
    /// Whether Connection is open as the end of the first setup, with a server and a radio saved.
    @ViewState private var endsSetup = false
    /// The connection phase last announced to VoiceOver.
    @ViewState private var announcedPhase: ConnectionPhase = .off
    /// The conversation on screen when the app was last left, restored at the next launch.
    @SceneStorage("reticulum.openConversation") private var savedConversation = ""
    /// The app lock, which can ask for Back up identity after a Face ID unlock.
    @Environment(AppLockController.self) private var appLock: AppLockController?
    /// The iPad window layout last measured; nil on iPhone and on the Mac.
    @ViewState private var windowLayout: WindowLayout?
    /// Whether Connection was opened from Chats with a problem of the only server.
    @ViewState private var reviewsIssue = false
    /// Whether the device is an iPhone Duo: known from an earlier launch, or found in this one.
    @ViewState private var isDuo = DuoDevice.isKnown()
    /// Whether the first seconds of a start may still find an iPhone Duo. Its screens then take
    /// the place of the stack, and the open conversation comes back where it was being read.
    @ViewState private var mayBecomeDuo = DuoDevice.mayBeFound
    /// Whether the sidebar toggle hid Chats beside the conversation.
    @ViewState private var isSidebarHidden = false
    /// Whether the screens over the conversation are pushed or in a sheet, on iPhone Duo.
    @ViewState private var overlays = DuoOverlayPlace()
    /// Where each conversation was being read, kept across iPad layout changes.
    @ViewState private var anchors = ConversationAnchors()
    /// Counts Show in chat and Chats search results opened beside Chats: each one rebuilds the
    /// conversation at its message with a fresh highlight, also when it was already selected.
    @ViewState private var messageRequest = 0
    /// Where VoiceOver focus goes back after a sheet or the contact details closed beside Chats.
    @ViewState private var focusReturn: PadFocusReturn?
    /// Whether Search chats takes the keyboard once Chats shows again (Shift-Command-F while
    /// the sidebar toggle hid it).
    @ViewState private var searchesChats = false
    /// The search, the filter and the place in Chats, kept while it moves beside the conversation
    /// and back.
    @ViewState private var chats = ChatsListState()
    /// The search and the chosen person of Contacts, kept while its screen moves between the
    /// layouts of iPad and the poses of iPhone Duo.
    @ViewState private var contacts = ContactsPlace()
    /// What the chat confirms after the contact of a card was saved.
    @ViewState private var sharedContactNotice: ContactNotice?
    /// Whether Contacts shows the details beside its list or above the fold, on iPhone Duo.
    @ViewState private var hasContactPanes = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// The setup flow or the chats.
    var body: some View {
        Group {
            content
        }
        .environment(\.isDuo, isDuo)
        .onDuoFound {
            guard !isDuo else { return }
            DuoDevice.remember()
            if let destination = path.first?.conversationDestination {
                anchors.armRestore(for: destination)
            }
            isDuo = true
            mayBecomeDuo = false
        }
        .task {
            // The system reports the fold about a second after the start.
            guard mayBecomeDuo else { return }
            try? await Task.sleep(for: .seconds(4))
            mayBecomeDuo = false
        }
        .announcesRadioLimit(model)
        .onChange(of: model.overallPhase) { _, phase in
            announce(phase)
        }
        .onChange(of: model.announcement) { _, announcement in
            // Offline delivery and inbox results ("12 new messages in 3 chats."), once each.
            if let announcement {
                AccessibilityNotification.Announcement(announcement.text).post()
            }
        }
    }

    /// The setup flow or the chats.
    @ViewBuilder
    private var content: some View {
        if isOnboarding || model.needsSetup {
            OnboardingFlow(
                model: model, screen: options.screen, start: onboardingStart,
                isGuided: GuidedSetup.isUsed(isPhone: MagHopDevice.isPhone, isDuo: isOnDuo)
            ) { peer in
                isOnboarding = false
                path = peer.map { [.chat($0)] } ?? []
            } openRoute: { route in
                isOnboarding = false
                endsSetup = route == .connection
                path = endsSetup ? [.connection] : [.connection, route]
            }
            .standsAboveMeasuredFold()
        } else {
            mainScreens
            .modifier(InstantNoticePresenter(
                instant: model.instantNotifications, style: isOnDuo ? nil : Self.isPad ? .pad : .phone, draft: $noticeDraft
            ))
            .environment(\.pushRoute, PushRoute(leavingIn: $path, push: push))
            .onChange(of: path.first) { _, first in
                if first != .connection { endsSetup = false }
            }
            .environment(\.savedContactReturn, path.contains(.contacts) ? SavedContactReturn(show: showSavedContact) : nil)
            .onAppear {
                guard path.isEmpty else { return }
                path = initialPath()
                #if DEBUG
                if options.useMockEngine, SharedContactBoard(screen: options.screen) == .saved {
                    sharedContactNotice = ContactNotice(text: ContactShareText.saved)
                }
                #endif
            }
            .onChange(of: model.requestedConversation, initial: true) { _, destination in
                // A tapped notification opens its chat on top of the chats.
                guard let destination else { return }
                model.clearRequestedConversation()
                path = [.chat(destination)]
            }
            .onChange(of: appLock?.pendingDestination, initial: true) { _, destination in
                // Forgot your PIN? → Unlock with Face ID opens Back up identity after the unlock.
                guard destination == .backUpIdentity else { return }
                appLock?.clearPendingDestination()
                path = [.settings, .backup]
            }
            .onChange(of: model.overallPhase == .connected) { _, isConnected in
                // The problem is solved: back to the chats, unless a form is open over it.
                guard isConnected, reviewsIssue else { return }
                if windowLayout?.isSplit == true, Self.isPad, path.last == .connection { closeSheet() }
                reviewsIssue = false
            }
            .onChange(of: contacts.book?.selection) { settleContacts(from: path) }
            .onChange(of: path) { oldPath, newPath in
                settleContacts(from: oldPath)
                // A tapped notification leaves the profile with the editor open: it does not come back.
                if !newPath.contains(.myProfile) { statusEditing.close() }
                if !newPath.contains(.displayName) { nameEditing.text = nil }
                overlays.follow(newPath, isSplit: windowLayout?.isSplit == true)
                if case .chat(let destination)? = newPath.last {
                    savedConversation = destination.hex
                } else if case .chatMessage(let destination, _, _)? = newPath.last {
                    savedConversation = destination.hex
                } else {
                    savedConversation = ""
                }
            }
        }
    }

    /// The chats and what they open: one navigation stack on iPhone; on iPad, the layout of
    /// the window's available width (see `WindowLayout`); on iPhone Duo, that of its displays
    /// and poses (see `DuoArrangement`).
    @ViewBuilder
    private var mainScreens: some View {
        if Self.isPad {
            GeometryReader { proxy in
                if let size = options.windowSize {
                    // Debug screenshots: laid out at the asked size, scaled to fit the window.
                    let scale = min(proxy.size.width / size.width, proxy.size.height / size.height, 1)
                    padScreens(width: size.width)
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(scale)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    padScreens(width: proxy.size.width)
                }
            }
            // Over every width of the window, so a resized window keeps the sheet as it is.
            .sheet(isPresented: Binding(
                get: { contactsSheet != nil && !isNoticeDue },
                set: { if !$0 { closeContacts() } }
            )) {
                contactsStack
            }
        } else if let poses = options.duoPoses, !poses.isEmpty {
            // Debug: the poses of iPhone Duo one after the other, on any iPhone.
            DuoPoseCycle(poses: poses, interval: options.duoPoseInterval) { arrangement in
                duoScreens(arrangement)
            }
        } else if isDuo, #available(iOS 27.1, macOS 27.1, *) {
            DuoReader { arrangement in
                duoScreens(arrangement)
            }
        } else {
            stackScreens
                .environment(\.activePeerNavigation, ActivePeerNavigation(openChat: openConversation))
                .environment(\.conversationAnchors, mayBecomeDuo ? anchors : nil)
        }
    }

    /// The iPhone Duo screens for an arrangement: Chats beside the conversation, or the stack.
    /// Seated shows the stack too; the conversation divides itself at the fold (`duoSeating`).
    ///
    /// All of them are one view with the conversation in one place (`keptConversation`), so
    /// opening, closing and folding the device never build it again.
    private func duoScreens(_ arrangement: DuoArrangement) -> some View {
        let layout = arrangement.windowLayout
        var listWidth: CGFloat = 0
        var gap: CGFloat = 0
        if case .columns(let width, let fold) = arrangement {
            listWidth = width
            gap = fold
        }
        return splitScreens(layout: layout, listWidth: listWidth, gap: gap, keepsConversation: true)
        // Behind the fold.
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(InstantNoticePresenter(instant: model.instantNotifications, style: .duo, draft: $noticeDraft))
        .environment(\.windowLayout, layout)
        .environment(\.conversationAnchors, anchors)
        .onChange(of: ActivePeerSplit(arrangement: arrangement, seating: nil) != nil, initial: true) { _, hasPanes in
            hasContactPanes = hasPanes
            settleContacts(from: path)
        }
        .environment(\.activePeerNavigation, ActivePeerNavigation(
            openChat: openConversation,
            // Beside Chats the details open over the conversation, as from its header.
            openDetails: layout.isSplit ? { destination in
                overlays = DuoOverlayPlace()
                path = [.chat(destination), .contact(destination)]
            } : nil
        ))
        .onChange(of: layout, initial: true) { previous, current in
            changeLayout(from: windowLayout == nil ? current : previous, to: current)
        }
    }

    /// The iPad screens for an available width: Chats beside the conversation, or the stack.
    private func padScreens(width: CGFloat) -> some View {
        let layout = WindowLayout.resolve(width: width, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return Group {
            if layout.isSplit {
                splitScreens(layout: layout, listWidth: WindowLayout.sidebarWidth(in: width))
            } else {
                stackScreens
                    .environment(\.padFocusReturn, focusReturn)
            }
        }
        .environment(\.windowLayout, layout)
        .environment(\.conversationAnchors, anchors)
        .environment(\.activePeerNavigation, ActivePeerNavigation(
            openChat: openConversation,
            // Beside the conversation the details are its inspector.
            openDetails: layout.isSplit ? { path = [.chat($0), .contact($0)] } : nil
        ))
        .onChange(of: layout, initial: true) { previous, current in
            changeLayout(from: windowLayout == nil ? current : previous, to: current)
        }
    }

    /// Whether Get messages sooner is over the chats: the other sheets wait until Continue.
    private var isNoticeDue: Bool {
        model.instantNotifications?.isNoticeDue == true
    }

    /// Whether the single column, with the Personal status editor open over it, is being replaced by Chats
    /// beside the conversation: the sheet of Settings waits for the next update, or it would take over
    /// the sheet of the editor with its size. iPhone Duo keeps its sheet and the profile in it.
    private var leavesStatusEditor: Bool {
        !isOnDuo && statusEditing.page != nil && windowLayout == .stack
    }

    /// Whether the main screens are those of iPhone Duo, which keep their conversation built.
    private var isOnDuo: Bool {
        isDuo || options.duoPoses?.isEmpty == false
    }

    /// Whether the app runs on iPad, where the window layout follows the available width.
    private static var isPad: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    /// The iPhone navigation: Chats at the root, every screen pushed over it.
    private var stackScreens: some View {
        NavigationStack(path: stackRoutes) {
            ChatsView(model: model, searchFocusRequest: $searchesChats, keptList: chats) { route in
                openFromChats(route)
            }
            .navigationDestination(for: MainRoute.self) { route in
                destination(route)
            }
        }
    }

    /// The path of the single stack; on iPad without Contacts, which is always in a sheet.
    private var stackRoutes: Binding<[MainRoute]> {
        guard let sheet = contactsSheet else { return $path }
        return Binding(
            get: { Array(path.prefix(sheet.lowerBound)) },
            set: { path.replaceSubrange(0..<min(sheet.lowerBound, path.count), with: $0) }
        )
    }

    /// The conversation on iPhone Duo, the same view in every arrangement: a stack that holds
    /// everything in the single column, and beside Chats only the conversation with the screens
    /// pushed over it, in front of Select a chat.
    ///
    /// The conversation is a pushed screen in both, so SwiftUI keeps it when the device opens,
    /// closes or folds, with all that saving and restoring would lose: the selection in the
    /// composer, a recording, the search, the count of new messages and the VoiceOver focus. The
    /// iPad's conversation is the first screen of its own column, and keeps its anchors instead.
    private func keptConversation(_ layout: WindowLayout) -> some View {
        NavigationStack(path: keptRoutes(layout)) {
            Group {
                if layout.isSplit {
                    selectAChat
                        .toolbar(removing: .title)
                } else {
                    ChatsView(model: model, searchFocusRequest: $searchesChats, keptList: chats) { route in
                        openFromChats(route)
                    }
                }
            }
            .navigationDestination(for: MainRoute.self) { route in
                if route.conversationDestination != nil {
                    destination(route)
                        // Another chat, or another Show in chat, is another conversation.
                        .id(ConversationColumnID(route: route, request: messageRequest))
                        // Beside Chats there is nothing to go back to.
                        .navigationBarBackButtonHidden(
                            layout.isSplit && SplitRoutes(path: path).detail.isEmpty
                                && !overlays.fillsDisplay(path, isSplit: true)
                        )
                } else {
                    destination(route)
                        .clearOfDuoFold(route.duoPagePlace)
                }
            }
        }
    }

    /// The path of the stack that keeps the conversation: all of it in the single column and
    /// while a pushed screen has the whole display; without what is in a sheet; and beside Chats
    /// the conversation and what is pushed over it.
    private func keptRoutes(_ layout: WindowLayout) -> Binding<[MainRoute]> {
        let isInSheet = overlays.usesSheet(path, isSplit: layout.isSplit)
        guard isInSheet || (layout.isSplit && !overlays.fillsDisplay(path, isSplit: true)) else { return $path }
        return Binding(
            get: { Array(path[SplitRoutes(path: path).stacked]) },
            set: { routes in
                // A swipe back must not leave the conversation, which has no Back here.
                guard !routes.isEmpty else { return }
                path.replaceSubrange(SplitRoutes(path: path).stacked, with: routes)
            }
        )
    }

    /// Chats beside the conversation, with the contact details in the trailing inspector
    /// (`inspector`) or a sheet (`columns`), and the screens opened from Chats in a sheet.
    ///
    /// - Parameters:
    ///   - listWidth: The width of Chats.
    ///   - gap: The width of the fold between the columns on iPhone Duo; 0 elsewhere.
    ///   - keepsConversation: Whether the conversation stays built in every layout, the stack
    ///     included, which then shows here without Chats beside it: iPhone Duo.
    private func splitScreens(
        layout: WindowLayout, listWidth: CGFloat, gap: CGFloat = 0, keepsConversation: Bool = false
    ) -> some View {
        let routes = SplitRoutes(path: path)
        // On the opened iPhone Duo pushed screens take the place of Chats and the conversation.
        let fillsDuo = keepsConversation && overlays.fillsDisplay(path, isSplit: layout.isSplit)
        // iPhone Duo keeps a sheet open when the device closes.
        let usesSheets = keepsConversation ? overlays.usesSheet(path, isSplit: layout.isSplit) : layout.isSplit
        return HStack(spacing: 0) {
            if layout.isSplit, !fillsDuo, !isSidebarHidden || routes.conversation == nil {
                NavigationStack {
                    ChatsView(
                        model: model, selection: routes.selectedDestination, searchFocusRequest: $searchesChats, keptList: chats
                    ) { route in
                        openFromChats(route)
                    }
                }
                .frame(width: listWidth)
                .transition(reduceMotion ? .identity : .move(edge: .leading))
                Divider()
                    .frame(width: gap > 0 ? gap : nil)
                    .ignoresSafeArea()
            }
            shownConversation(layout, routes: routes, isKept: keepsConversation)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.isContactPaneOpen, layout.isSplit && usesSheets && routes.contact != nil)
                .environment(\.isConversationCovered, keepsConversation && usesSheets)
                .environment(\.toggleSidebar, fillsDuo ? nil : sidebarToggle(in: layout))
                .sheet(isPresented: Binding(
                    get: { usesSheets && !isNoticeDue && layout != .inspector && SplitRoutes(path: path).contact != nil },
                    set: { if !$0, usesSheets, layout != .inspector { closeContact() } }
                )) {
                    contactStack(showsClose: true)
                        .presentationSizing(.form)
                        .presentationDragIndicator(.visible)
                }
            if layout == .inspector, routes.contact != nil {
                Divider()
                    .ignoresSafeArea()
                contactStack(showsClose: true)
                    .frame(width: WindowLayout.inspectorColumnWidth)
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: routes.contact != nil)
        .environment(\.padFocusReturn, layout.isSplit ? focusReturn : nil)
        .background {
            if layout.isSplit, isSidebarHidden, routes.conversation != nil {
                // Shift-Command-F brings Chats back with its search field focused.
                Button("Search chats") {
                    searchesChats = true
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        isSidebarHidden = false
                    }
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            }
        }
        .sheet(isPresented: Binding(
            get: {
                usesSheets && !isNoticeDue && contactsSheet == nil && SplitRoutes(path: path).sheet != nil && !leavesStatusEditor
            },
            set: { if !$0, usesSheets, contactsSheet == nil { closeSheet() } }
        )) {
            sheetStack
        }
    }

    /// The conversation of a split window: built once for every layout on iPhone Duo, or in its
    /// own column.
    @ViewBuilder
    private func shownConversation(_ layout: WindowLayout, routes: SplitRoutes, isKept: Bool) -> some View {
        if isKept {
            keptConversation(layout)
                .environment(\.offersActivePeerPanes, true)
        } else {
            conversationColumn(routes)
        }
    }

    /// Shows or hides Chats beside the conversation; nil in the stack.
    private func sidebarToggle(in layout: WindowLayout) -> (@MainActor () -> Void)? {
        guard layout.isSplit else { return nil }
        return {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                isSidebarHidden.toggle()
                // Hidden while searching, Chats must not take the keyboard later.
                chats.isSearchFocused = false
            }
        }
    }

    /// The selected conversation with the screens pushed over it, or Select a chat.
    @ViewBuilder
    private func conversationColumn(_ routes: SplitRoutes) -> some View {
        if let conversation = routes.conversation {
            NavigationStack(path: pushedRoutes { $0.detail }) {
                destination(conversation)
                    .navigationDestination(for: MainRoute.self) { route in
                        destination(route)
                    }
            }
            // Another chat is another conversation: its draft, anchor and focus are its own.
            // Each Show in chat opens it again at its message.
            .id(ConversationColumnID(route: conversation, request: messageRequest))
        } else {
            selectAChat
        }
    }

    /// Beside Chats with no conversation selected.
    private var selectAChat: some View {
        EmptyStateView(
            systemImage: "bubble.left.and.bubble.right",
            title: "Select a chat",
            message: "Choose a conversation in Chats, or start a new chat with the plus."
        )
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// The contact details of the selected chat, in the inspector or a sheet: the same view
    /// as on iPhone, with what it pushes in its own stack.
    @ViewBuilder
    private func contactStack(showsClose: Bool) -> some View {
        let routes = SplitRoutes(path: path)
        if let range = routes.contact {
            NavigationStack(path: pushedRoutes { $0.contact.map { ($0.lowerBound + 1)..<$0.upperBound } }) {
                destination(path[range.lowerBound])
                    .navigationTitle("Contact details")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .navigationDestination(for: MainRoute.self) { route in
                        destination(route)
                    }
                    .toolbar {
                        // The pane's title and a plain close glyph, as on the boards.
                        ToolbarItem(placement: Self.paneTitlePlacement) {
                            Text("Contact details")
                                .font(.title3.weight(.bold))
                                .fixedSize()
                                .accessibilityAddTraits(.isHeader)
                        }
                        .sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                closeContact()
                            } label: {
                                Image(systemName: "xmark")
                                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                                    .contentShape(Rectangle())
                            }
                            .tint(.primary)
                            .accessibilityLabel("Close details")
                            .keyboardShortcut(.cancelAction)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
            }
            .environment(\.isContactPane, true)
        }
    }

    /// Where the contact pane's title sits: leading, as on the iPad boards.
    private static var paneTitlePlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    /// Settings, New chat, Add contact, Connection or Show my code over the split window, with
    /// the screens they push inside the sheet.
    @ViewBuilder
    private var sheetStack: some View {
        let routes = SplitRoutes(path: path)
        if let range = routes.sheet {
            let root = path[range.lowerBound]
            let pushed = pushedRoutes { $0.sheet.map { ($0.lowerBound + 1)..<$0.upperBound } }
            if root == .settings {
                // Two panes from 740 pt of sheet width, the iPhone list below (README). iPhone
                // Duo keeps the panes when it closes, one at a time.
                GeometryReader { proxy in
                    if proxy.size.width >= 740 || isOnDuo {
                        PadSettingsView(pushed: pushed, isNarrow: proxy.size.width < 740, close: closeSheet) {
                            AnyView(destination($0))
                        }
                    } else {
                        sheetNavigation(root: root, pushed: pushed)
                    }
                }
                .frame(idealWidth: 876, idealHeight: 728)
                .presentationSizing(.fitted)
            } else {
                sheetNavigation(root: root, pushed: pushed)
                    .presentationSizing(.form)
            }
        }
    }

    /// One screen opened from Chats in its own stack, with Done (Escape). New chat has a
    /// leading Close and a bottom bar with Show my code and Add contact (README).
    private func sheetNavigation(root: MainRoute, pushed: Binding<[MainRoute]>) -> some View {
        NavigationStack(path: pushed) {
            destination(root)
                .navigationDestination(for: MainRoute.self) { route in
                    destination(route)
                }
                .toolbar {
                    if root == .newChat || (root == .connection && showsConnectionIssue) {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                closeSheet()
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("Close")
                            .keyboardShortcut(.cancelAction)
                        }
                    } else if !root.hasOwnClose, !(root == .connection && connectionEndsWithChats) {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                closeSheet()
                            }
                            .keyboardShortcut(.cancelAction)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if root == .newChat {
                        newChatBar
                    }
                }
        }
    }

    /// The bottom bar of New chat on iPad: Show my code leading, Add contact trailing.
    private var newChatBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Button("Show my code") {
                    path.append(.myCard)
                }
                .font(.headline)
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(minHeight: MagHopStyle.minimumTarget)
                Spacer(minLength: 8)
                MagHopPrimaryButton(title: "Add contact") {
                    path.append(.addContact)
                }
                .frame(maxWidth: 200)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .background(MagHopSurface.background)
    }

    /// A binding to the routes pushed in one part of the split window, read from and written
    /// back into the single path.
    private func pushedRoutes(_ part: @escaping (SplitRoutes) -> Range<Int>?) -> Binding<[MainRoute]> {
        Binding(
            get: {
                guard let range = part(SplitRoutes(path: path)), range.upperBound <= path.count else { return [] }
                return Array(path[range])
            },
            set: { routes in
                guard let range = part(SplitRoutes(path: path)), range.upperBound <= path.count else { return }
                path.replaceSubrange(range, with: routes)
            }
        )
    }

    /// Opens a screen from Chats beside the conversation: a chat replaces the selection, any
    /// other screen opens in a sheet over the selected chat. In the stack it is pushed.
    private func openFromChats(_ route: MainRoute) {
        if route == .contacts {
            contacts.start(contacts: .shared(for: model), isDuo: isOnDuo)
        }
        if route == .connection {
            reviewsIssue = model.connectionIssue != nil
        }
        guard windowLayout?.isSplit == true else {
            path.append(route)
            return
        }
        if route.conversationDestination != nil {
            if case .chatMessage = route {
                messageRequest += 1
            }
            var transaction = Transaction()
            // On iPhone Duo another conversation takes the place of this one, without a push.
            transaction.disablesAnimations = isOnDuo
            withTransaction(transaction) {
                path = [route]
            }
        } else {
            path = Array(path.prefix(SplitRoutes(path: path).conversation == nil ? 0 : 1)) + [route]
        }
    }

    /// Closes the sheet over the split window, back to the selected chat; VoiceOver focus goes
    /// back to the control in Chats that opened it.
    private func closeSheet() {
        guard let range = SplitRoutes(path: path).sheet else { return }
        let opener = PadFocusReturn.opener(ofSheet: path[range.lowerBound])
        path.removeSubrange(range)
        if let opener {
            focusReturn = PadFocusReturn(target: opener)
        }
    }

    // MARK: - Contacts

    /// The routes of Contacts and of what it opened, on iPad, where they are in a sheet at every
    /// width of the window; nil elsewhere and while Contacts is closed.
    private var contactsSheet: Range<Int>? {
        guard Self.isPad, let start = path.firstIndex(of: .contacts) else { return nil }
        return start..<path.count
    }

    /// Contacts in its sheet, with the details and Add contact pushed inside it.
    @ViewBuilder
    private var contactsStack: some View {
        if contactsSheet != nil {
            NavigationStack(path: Binding(
                get: { contactsSheet.map { Array(path[($0.lowerBound + 1)..<$0.upperBound]) } ?? [] },
                set: { routes in
                    guard let sheet = contactsSheet else { return }
                    path.replaceSubrange((sheet.lowerBound + 1)..<sheet.upperBound, with: routes)
                }
            )) {
                destination(.contacts)
                    .navigationDestination(for: MainRoute.self) { route in
                        destination(route)
                    }
            }
            .environment(\.windowLayout, windowLayout)
            .environment(\.isContactPane, true)
            .background {
                Button("Close", action: escapeContacts)
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .frame(idealWidth: 506, idealHeight: 656)
            .presentationSizing(.fitted)
        }
    }

    /// Escape in the sheet: back from a pushed screen, then an empty search, then out.
    private func escapeContacts() {
        guard let sheet = contactsSheet else { return }
        if sheet.count > 1 {
            path.removeLast()
        } else if let book = contacts.book, !book.text.isEmpty {
            book.clear()
        } else {
            closeContacts()
        }
    }

    /// Leaves Contacts for the chats; on iPad VoiceOver focus goes back to its button.
    private func closeContacts() {
        guard let start = path.firstIndex(of: .contacts) else { return }
        path.removeSubrange(start...)
        focusReturn = PadFocusReturn(target: .contacts)
    }

    /// Pushes a screen, once for a second tap during the push. The details of an address that
    /// was already saved replace the steps of Add contact in Contacts.
    private func push(_ route: MainRoute) {
        guard path.last != route else { return }
        if case .contact = route, let start = path.firstIndex(of: .contacts), path.dropFirst(start + 1).first == .addContact {
            path = Array(path.prefix(through: start)) + [route]
        } else {
            path.append(route)
        }
    }

    /// Goes back to Contacts after Save contact, where the new row shows. On iPhone the saved
    /// contact opens over the list, and one Back leads to it.
    private func showSavedContact(_ destination: Data) {
        guard let start = path.firstIndex(of: .contacts) else { return }
        let list = Array(path.prefix(through: start))
        if Self.isPad || isOnDuo {
            path = list
            contacts.reveal(destination)
        } else {
            path = list + [.contact(destination, offersMessage: true)]
        }
    }

    /// Removes a contact from its details in Contacts and goes back to the list.
    ///
    /// - Returns: False when the change could not be saved; the details stay open then.
    private func removeFromContacts(_ destination: Data) -> Bool {
        guard let start = path.firstIndex(of: .contacts), contacts.remove(destination) else { return false }
        path = Array(path.prefix(through: start))
        return true
    }

    /// Keeps the chosen contact on screen when iPhone Duo opens, closes or folds: beside the list
    /// it is a pane, in one column a pushed screen.
    private func settleContacts(from previous: [MainRoute]) {
        let settled = ContactsRoutes(path: path, selection: contacts.book?.selection)
            .settled(hasPanes: hasContactPanes, previous: previous)
        contacts.choose(settled.selection)
        guard path != settled.path else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { path = settled.path }
    }

    /// Closes the contact details beside the conversation; VoiceOver focus goes back to the
    /// conversation header that opened them.
    private func closeContact() {
        let routes = SplitRoutes(path: path)
        guard let range = routes.contact else { return }
        path.removeSubrange(range)
        if let destination = routes.selectedDestination {
            focusReturn = PadFocusReturn(target: .header(destination))
        }
    }

    /// Show in chat, from Shared in chat: pushed over the details on iPhone and in the stack.
    /// Beside Chats the conversation opens at the message with a fresh highlight, also when
    /// it is already selected; the inspector keeps the details open, the contact sheet closes.
    private func showMessage(_ destination: Data, _ messageID: UUID) {
        let route = MainRoute.chatMessage(destination, messageID, query: "")
        // From a sheet the conversation behind it shows the message, not a second one inside.
        let isInSheet = isOnDuo && overlays.usesSheet(path, isSplit: windowLayout?.isSplit == true)
        guard windowLayout?.isSplit == true || isInSheet else {
            path.append(route)
            return
        }
        let routes = SplitRoutes(path: path)
        var details: [MainRoute] = []
        if windowLayout == .inspector, routes.selectedDestination == destination, let contact = routes.contact {
            details = Array(path[contact])
        }
        messageRequest += 1
        path = [route] + details
    }

    /// Contact details from the conversation header: pushed on iPhone and in the stack; beside
    /// the conversation, the same control opens and closes the inspector or the sheet.
    private func openContact(_ destination: Data) {
        guard windowLayout?.isSplit == true,
              let index = path.lastIndex(where: { $0.conversationDestination == destination }) else {
            path.append(.contact(destination))
            return
        }
        let isOpen = path.indices.contains(index + 1) && path[index + 1] == .contact(destination)
        path = Array(path.prefix(through: index)) + (isOpen ? [] : [.contact(destination)])
        if isOpen {
            focusReturn = PadFocusReturn(target: .header(destination))
        }
    }

    /// Share contact: pushed over the list or the details it was chosen from. The inspector beside a
    /// conversation is too narrow for it, so there it opens in a sheet.
    private func shareContact(_ destination: Data) {
        push(.shareContact(destination, inOwnSheet: windowLayout == .inspector && !path.contains(.contacts)))
    }

    /// Leaves Share contact or Review contact for the screen it was opened from.
    private func closeContactTask() {
        guard let index = path.lastIndex(where: \.hasOwnClose) else { return }
        path.removeSubrange(index...)
    }

    /// Add contact or View contact, on a card in the conversation with `peer`. A new address opens
    /// its review; a saved contact opens in Contacts, on iPhone over the conversation. A blocked
    /// address that is not saved has only the review, which says so. A contact removed since the card
    /// was drawn opens nothing.
    private func openSharedContact(_ peer: Data, _ message: UUID, _ shown: SharedContactAction) {
        let book = ContactsModel.shared(for: model)
        guard let stored = model.message(message, with: peer), let card = stored.sharedContact else { return }
        let conversation = Array(path.prefix(through: path.lastIndex { $0.conversationDestination == peer } ?? path.count - 1))
        let action = SharedContactAction(book.sharedContactState(of: stored))
        guard shown == .add || action != .add else { return sharedContactNotice = .unavailable }
        switch action {
        case .view? where book.isSaved(card.destination):
            guard Self.isPad || isOnDuo else {
                push(.contact(card.destination, offersMessage: true))
                return
            }
            contacts.start(contacts: book, isDuo: isOnDuo)
            path = conversation + [.contacts, .contact(card.destination, offersMessage: true)]
        case .add?, .view?:
            path = conversation + [.reviewSharedContact(SharedContactSource(peer: peer, message: message))]
        case nil:
            break
        }
    }

    /// Goes back to the conversation after Save contact, which the chat confirms.
    private func finishReview() {
        closeContactTask()
        sharedContactNotice = ContactNotice(text: ContactShareText.saved)
    }

    /// Message info from the conversation: pushed over it, in its own column beside Chats.
    private func openMessageInfo(_ destination: Data, _ id: UUID?) {
        guard windowLayout?.isSplit == true,
              let index = path.lastIndex(where: { $0.conversationDestination == destination }) else {
            path.append(.messageInfo(destination, id))
            return
        }
        path = Array(path.prefix(through: index)) + [.messageInfo(destination, id)]
    }

    /// Records the new layout; when Chats collapses into the stack or expands beside the
    /// conversation, a conversation built again reopens at the message being read, and Chats
    /// takes the keyboard back if it was searching.
    private func changeLayout(from previous: WindowLayout, to current: WindowLayout) {
        windowLayout = current
        overlays.follow(path, isSplit: current.isSplit)
        if previous.isSplit != current.isSplit, chats.takesSearchBack(isShown: current.isSplit || path.isEmpty) {
            searchesChats = true
        }
        guard !isOnDuo, previous.isSplit != current.isSplit, let destination = path.first?.conversationDestination else { return }
        anchors.armRestore(for: destination)
    }

    /// The screens to show at launch: those asked by the launch arguments, else the
    /// conversation that was on screen when the app was last left, else the chats.
    private func initialPath() -> [MainRoute] {
        if let destination = options.openChat {
            switch options.screen {
            case "contact": return [.chat(destination), .contact(destination)]
            case "message-info", "sent-info": return [.chat(destination), .messageInfo(destination, nil)]
            default: return [.chat(destination)]
            }
        }
        switch options.screen {
        #if DEBUG
        case let screen? where options.useMockEngine && DemoPathStory(screen: screen) != nil:
            let alice = DemoPathStory.alice
            let contact: [MainRoute] = [.chat(alice), .contact(alice)]
            switch DemoPathStory(screen: screen) {
            case .contact?: return contact
            case .relayDetail?: return contact + [.deliveryPath(alice), .recordedRelay(DemoNetwork.northRidge.destination)]
            default: return contact + [.deliveryPath(alice)]
            }
        case let screen? where options.useMockEngine && SafetyScreenshot(screen: screen) != nil:
            return SafetyScreenshot(screen: screen)?.path ?? []
        case let screen? where options.useMockEngine && ReferenceScreenshot(screen: screen) != nil:
            return [.chat(DemoReferences.maya)]
        case let screen? where options.useMockEngine && SharedScreenshot(screen: screen) != nil:
            return SharedScreenshot(screen: screen)?.path(model: model) ?? []
        case let screen? where options.useMockEngine && FileScreenshot(screen: screen) != nil:
            return FileScreenshot(screen: screen).map { [.chat($0.peer)] } ?? []
        case let screen? where options.useMockEngine && VideoScreenshot(screen: screen) != nil:
            return VideoScreenshot(screen: screen)?.path ?? []
        case let screen? where options.useMockEngine && RadioSendBoard(screen: screen) != nil:
            guard let board = RadioSendBoard(screen: screen), board != .connection else { return [.connection] }
            return [.chat(RadioSendBoard.peer)] + (board.isInfo ? [.messageInfo(RadioSendBoard.peer, nil)] : [])
        #endif
        case "connection", "server-order-connection": return [.connection]
        #if DEBUG
        case let screen? where options.useMockEngine && ActivePeerScreenshot(screen: screen) != nil:
            guard ActivePeerScreenshot(screen: screen)?.isServer == true else { return [.connection] }
            return [.connection, .serverDetail(model.settings.servers.primary.id)]
        case let screen? where options.useMockEngine && RadioBoard(screen: screen) != nil:
            return [.connection] + (RadioBoard(screen: screen)?.routes(server: model.settings.servers.primary.id) ?? [])
        case let screen? where options.useMockEngine && PeerSearchBoard(screen: screen) != nil:
            guard PeerSearchBoard(screen: screen)?.isServer == true else { return [.connection] }
            return [.connection, .serverDetail(model.settings.servers.primary.id)]
        case let screen? where options.useMockEngine && SavedContactBoard(screen: screen) != nil: return [.contacts]
        case let screen? where options.useMockEngine && SharedContactBoard(screen: screen) != nil:
            guard let board = SharedContactBoard(screen: screen), let peer = board.peer else { return [.contacts] }
            let card = board.isReview ? model.messages(with: peer).last { $0.sharedContact != nil } : nil
            return [.chat(peer)] + (card.map { [.reviewSharedContact(SharedContactSource(peer: peer, message: $0.id))] } ?? [])
        #endif
        case "servers", "server-order": return [.settings, .servers]
        case "settings": return [.settings]
        case "licenses": return [.settings, .licenses]
        case "license-gpl": return [.settings, .licenses, .license(.gpl)]
        case "license-exception": return [.settings, .licenses, .license(.appStore)]
        case "license-notice": return [.settings, .licenses, .license(.notice)]
        case "appearance": return [.settings, .appearance]
        case "voice-notes": return [.settings, .voiceNotes]
        case let screen? where IdentityScreenshot(screen: screen)?.opensCard == true: return [.settings, .myCard]
        case let screen? where IdentityScreenshot(screen: screen) != nil: return [.settings]
        case let screen? where BackupScreenshot(screen: screen) != nil: return [.settings, .backup]
        case let screen? where ImportScreenshot(screen: screen) != nil: return [.settings, .importIdentity(pinVerified: false)]
        case "edit-name": return [.settings, .displayName]
        case "privacy", "privacy-media", "privacy-media-on": return [.settings, .privacy]
        case "device-backups": return [.settings, .privacy, .deviceBackups]
        case "profile": return [.settings, .myProfile]
        case let screen? where ProfileScreenshot(rawValue: screen) != nil: return [.settings, .myProfile]
        case "profile-privacy": return [.settings, .privacy, .profilePhotoPrivacy]
        case "activity-log": return [.settings, .activityLog]
        case "offline-delivery": return [.settings, .offlineDelivery]
        case "choose-relay": return [.settings, .offlineDelivery, .chooseRelay]
        case "relay-address": return [.settings, .offlineDelivery, .chooseRelay, .relayAddress]
        case "relay-detail", "relay-confirm":
            let relays = model.heardRelays(now: Date())
            let target = relays.first { $0.destination != model.currentRelayDestination } ?? relays.first
            guard let target else { return [.settings, .offlineDelivery, .chooseRelay] }
            let detail: [MainRoute] = [.settings, .offlineDelivery, .chooseRelay, .relayDetail(target.destination)]
            return options.screen == "relay-confirm" ? detail + [.confirmRelay(target.destination)] : detail
        case "relay-automatic": return [.settings, .offlineDelivery, .useAutomaticRelay]
        case "relay-stop-previous": return [.settings, .offlineDelivery, .stopPreviousRelay]
        case let screen? where NotificationPreviewEnvironment.screenshot(options: options) != nil:
            return NotificationPreviewEnvironment.Screenshot(rawValue: screen)?.settingsPath ?? []
        case "instant-details": return [.settings, .notifications, .instantNotificationDetails]
        case "instant-server": return [.settings, .notifications, .addMagHopServer]
        case let screen? where AppLockEnvironment.Screenshot(rawValue: screen)?.settingsPath != nil:
            return AppLockEnvironment.Screenshot(rawValue: screen)?.settingsPath ?? []
        case "activity-detail":
            let log = ActivityLog.shared(for: model)
            let event = log.events.last { $0.hint != nil } ?? log.events.last
            return [.settings, .activityLog] + (event.map { [.activityEvent($0.id, expanded: false)] } ?? [])
        case "new-chat": return [.newChat]
        case "add-contact": return [.addContact]
        case "find-name": return [.addContact, .findByName]
        case "enter-address": return [.addContact, .enterAddress(.reviewContact)]
        case "review-contact":
            return [.addContact] + (Data(hex: "e3d185ed67fd403da17679540299474e").map { [.reviewContact($0)] } ?? [])
        default: break
        }
        // Fresh mock data has no conversation to come back to.
        if !options.resetData, let destination = Data(hex: savedConversation), destination.count == 16 {
            return [.chat(destination)]
        }
        return []
    }

    /// The identity state asked by `--screen`, if any.
    private var identityScreenshot: IdentityScreenshot? {
        IdentityScreenshot(screen: options.screen)
    }

    /// Announces a lost or restored connection once to VoiceOver, never at each retry tick.
    private func announce(_ phase: ConnectionPhase) {
        let previous = announcedPhase
        announcedPhase = phase
        if let text = phase.announcement(from: previous) {
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Opens Back up identity over the settings, when the identity's key store is known.
    private var backUp: (() -> Void)? {
        guard identityStore != nil else { return nil }
        return { path.append(.backup) }
    }

    /// Back up first from Replace your identity?: the backup in place of the import, whose
    /// pending key was already dropped.
    private var backUpInsteadOfImport: (() -> Void)? {
        guard identityStore != nil else { return nil }
        return {
            closeImport()
            path.append(.backupBeforeImport)
        }
    }

    /// Leaves the import: back to the settings it was opened from.
    private func closeImport() {
        if let index = path.lastIndex(where: { if case .importIdentity = $0 { true } else { false } }) {
            path.removeSubrange(index...)
        }
    }

    /// Leaves the backup made before an import: back to the settings.
    private func closeBackupBeforeImport() {
        if let index = path.lastIndex(of: .backupBeforeImport) {
            path.removeSubrange(index...)
        }
    }

    /// Select new key after Identity backed up: a fresh import, which needs the key selected
    /// and reviewed again.
    private func selectNewKeyAfterBackup() {
        closeBackupBeforeImport()
        path.append(.importIdentity(pinVerified: true))
    }

    /// Leaves Back up identity: back to the settings it was opened from.
    private func closeBackup() {
        if let index = path.lastIndex(of: .backup) {
            path.removeSubrange(index...)
        }
    }

    /// How the relay screens push their steps and return to Offline delivery after a change.
    private var relayNavigation: RelayNavigation {
        RelayNavigation(
            open: { path.append($0) },
            finish: {
                if let index = path.lastIndex(of: .offlineDelivery) {
                    path.removeSubrange((index + 1)...)
                } else {
                    path.append(.offlineDelivery)
                }
            }
        )
    }

    /// The block and report state asked by `--screen` with the mock engine, if any.
    private var safetyScreenshot: SafetyScreenshot? {
        options.useMockEngine ? SafetyScreenshot(screen: options.screen) : nil
    }

    /// The reply or reaction state asked by `--screen` with the mock engine, if any.
    private var referenceScreenshot: ReferenceScreenshot? {
        options.useMockEngine ? ReferenceScreenshot(screen: options.screen) : nil
    }

    /// The block and report state for the conversation with `destination`: Luca's only.
    private func safetyScreenshot(for destination: Data) -> SafetyScreenshot? {
        destination == SafetyScreenshot.luca ? safetyScreenshot : nil
    }

    /// The reply or reaction state for the conversation with `destination`: Maya Chen's only,
    /// in debug builds (release builds carry no demo conversation).
    private func referenceScreenshot(for destination: Data) -> ReferenceScreenshot? {
        #if DEBUG
        return destination == DemoReferences.maya ? referenceScreenshot : nil
        #else
        return nil
        #endif
    }

    /// Whether `--screen` asks for the large text delivery path story (debug builds only).
    private var showsLargePathStory: Bool {
        #if DEBUG
        return options.screen == DemoPathStory.large.rawValue
        #else
        return false
        #endif
    }

    /// View chat history from blocked contact details: the conversation under the details is
    /// reused when it is the one below on the stack.
    private func openHistory(_ destination: Data) {
        if path.count >= 2, path[path.count - 2] == .chat(destination) {
            path.removeLast()
        } else {
            path.append(.chat(destination))
        }
    }

    /// Manage blocked contacts, from a blocked contact's details in the iPad contact pane. Beside
    /// the inspector it opens Settings → Privacy → Blocked contacts in the sheet over the window
    /// and keeps the details open, as on the iPad boards; in the contact sheet, which cannot
    /// hold a second sheet, and in the stack it pushes Blocked contacts over the details.
    private func openBlockedContacts() {
        let routes = SplitRoutes(path: path)
        guard windowLayout == .inspector, let contact = routes.contact else {
            path.append(.blockedContacts)
            return
        }
        path = Array(path.prefix(upTo: contact.upperBound)) + [.settings, .privacy, .blockedContacts]
    }

    /// Opens a conversation from the contact flows, replacing them on the stack.
    private func openConversation(_ destination: Data) {
        path = [.chat(destination)]
    }

    /// The screen of a route.
    @ViewBuilder
    private func destination(_ route: MainRoute) -> some View {
        switch route {
        case .chat(let destination):
            ChatView(
                model: model,
                destination: destination,
                openContact: { openContact(destination) },
                openMessageInfo: { openMessageInfo(destination, $0) },
                openSharedContact: { openSharedContact(destination, $0, $1) },
                contactNotice: $sharedContactNotice,
                promptsDeletionAtLaunch: options.screen == "delete-message" && destination == options.openChat,
                safetyScreenshot: safetyScreenshot(for: destination),
                referenceScreenshot: referenceScreenshot(for: destination)
            )
        case .chatMessage(let destination, let messageID, let query):
            ChatView(
                model: model,
                destination: destination,
                openContact: { openContact(destination) },
                openMessageInfo: { openMessageInfo(destination, $0) },
                openSharedContact: { openSharedContact(destination, $0, $1) },
                contactNotice: $sharedContactNotice,
                focusMessageID: messageID,
                focusQuery: query
            )
        case .messageInfo(let destination, let id):
            MessageInfoView(model: model, destination: destination, messageID: id)
        case .contacts:
            if let book = contacts.book {
                ContactsView(
                    book: book, place: contacts, isCovered: path.last != .contacts,
                    open: { push($0) }, openChat: openConversation, close: closeContacts
                )
            } else {
                // Contacts at launch, from the launch arguments.
                Color.clear.onAppear { contacts.start(contacts: .shared(for: model), isDuo: isOnDuo) }
            }
        case .addContact:
            AddContactView(model: model)
        case .newChat:
            NewChatView(model: model, onOpenConversation: openConversation)
        case .newChatSearch(let words):
            NewChatView(model: model, search: words, onOpenConversation: openConversation)
        case .contact(let destination, let offersMessage):
            ContactDetailView(
                model: model,
                destination: destination,
                onMessage: offersMessage ? { openConversation($0) } : nil,
                openHistory: { if offersMessage { openConversation($0) } else { openHistory($0) } },
                openBlockedContacts: { openBlockedContacts() },
                isFromContacts: offersMessage && path.contains(.contacts),
                removeFromList: offersMessage && path.contains(.contacts) ? { removeFromContacts($0) } : nil,
                share: shareContact
            )
        case .shareContact(let destination, _):
            ShareContactView(
                contacts: .shared(for: model), destination: destination, sent: openConversation, close: closeContactTask
            )
        case .reviewSharedContact(let source):
            SharedContactReviewView(
                source: source, contacts: .shared(for: model), saved: finishReview, close: closeContactTask
            )
        case .findByName:
            FindByNameView(contacts: .shared(for: model))
        case .enterAddress(let purpose):
            EnterAddressView(contacts: .shared(for: model), purpose: purpose, onOpenConversation: openConversation)
        case .scanContact:
            ScanQRCodeView(contacts: .shared(for: model))
        case .reviewContact(let destination):
            ReviewContactView(contacts: .shared(for: model), destination: destination, onOpenConversation: openConversation)
        case .settings:
            SettingsView(model: model, screenshot: identityScreenshot, backUp: backUp)
        case .identitySettings:
            ScrollView {
                IdentitySettingsSection(model: model, backUp: backUp, screenshot: identityScreenshot)
                    .padding(20)
            }
            .background(MagHopSurface.background.ignoresSafeArea())
            .magHopSettingsTitle("Identity")
        case .servers:
            ServerListView(model: model)
        case .backup:
            if let identityStore {
                IdentityBackupFlow(
                    model: model,
                    keyStore: identityStore,
                    screenshot: BackupScreenshot(screen: options.screen),
                    close: closeBackup
                )
            }
        case .importIdentity(let pinVerified):
            SettingsIdentityImportFlow(
                model: model,
                backUp: backUpInsteadOfImport,
                close: closeImport,
                pinVerified: pinVerified,
                screenshot: ImportScreenshot(screen: options.screen),
                screenshotOwnKey: ImportScreenshot(screen: options.screen) == .duplicate
                    ? (try? identityStore?.loadExisting())??.privateKey
                    : nil
            )
        case .backupBeforeImport:
            if let identityStore {
                IdentityBackupFlow(
                    model: model,
                    keyStore: identityStore,
                    close: closeBackupBeforeImport,
                    selectNewKey: selectNewKeyAfterBackup
                )
            }
        case .myCard:
            MyContactCardView(model: model, screenshot: identityScreenshot)
        case .displayName:
            DisplayNameSettingsView(model: model, editing: nameEditing)
        case .appearance:
            AppearanceSettingsView()
        case .voiceNotes:
            VoiceNoteSettingsView(model: model)
        case .privacy:
            PrivacySettingsView(model: model)
        case .deviceBackups:
            DeviceBackupsView()
        case .notifications:
            NotificationSettingsView(previews: NotificationPreviewEnvironment.settings, model: model)
        case .instantNotificationDetails:
            InstantNotificationExplanation(isPad: Self.isPad)
        case .addMagHopServer:
            AddMagHopServerView(model: model, style: isOnDuo ? .duo : .phone) { _ in
                if path.last == .addMagHopServer { path.removeLast() }
            }
            .magHopNavigationTitle()
        case .notificationPreviews:
            NotificationPreviewsView(settings: NotificationPreviewEnvironment.settings)
        case .blockedContacts:
            BlockedContactsView(model: model) { path.append($0) }
        case .blockByAddress:
            BlockByAddressView(
                model: model,
                initialText: safetyScreenshot?.addressText ?? "",
                confirmsAtOnce: safetyScreenshot == .blockAddressConfirm
            )
        case .help:
            HelpView(
                openBlockedContacts: { path.append(.blockedContacts) },
                openReportProblem: { path.append(.reportProblem) }
            )
        case .licenses:
            LicensesView()
        case .license(let document):
            LicenseDocumentView(document: document)
        case .reportProblem:
            ReportProblemView()
        case .myProfile:
            MyProfileView(
                model: model, open: { path.append($0) }, statusEditing: statusEditing,
                screenshot: ProfileScreenshot(rawValue: options.screen ?? "")
            )
        case .profilePhotoPrivacy:
            ProfilePhotoPrivacyView(model: model)
        case .appLock:
            AppLockSettingsView(
                initialFlow: AppLockEnvironment.screenshot(options: options)?.initialFlow,
                initialStep: AppLockEnvironment.screenshot(options: options) == .delay ? .delay : nil
            )
        case .server:
            ServerSettingsView(model: model, saved: returnToConnection)
        case .chooseServer:
            ChooseServerView(model: model, editServer: { path.append(.server) }, saved: returnToConnection)
        case .activityLog:
            ActivityLogView(model: model) { path.append($0) }
        case .activityEvent(let id, let expanded):
            ActivityEventDetailView(model: model, eventID: id, expanded: expanded) { path.append($0) }
        case .serverDetail(let id):
            ServerDetailView(
                servers: ServersModel(model: model), serverID: id, parent: path.contains(.connection) ? "Connection" : "Servers"
            )
        case .radio:
            if let setup = model.radioSetup { RadioSettingsView(setup: setup, hasServers: !model.settings.servers.isEmpty) }
        case .radioSetup(let step):
            if let setup = model.radioSetup { RadioSetupView(setup: setup, step: step) }
        case .offlineDelivery:
            OfflineDeliveryView(model: model, navigation: relayNavigation)
        case .chooseRelay:
            ChooseRelayView(model: model)
        case .relayDetail(let destination):
            RelayDetailView(model: model, destination: destination, navigation: relayNavigation)
        case .sharedInChat(let destination, let category):
            SharedInChatView(model: model, destination: destination, category: category) { messageID in
                showMessage(destination, messageID)
            }
        case .sharedItem(let destination, let item):
            SharedItemDetailView(model: model, destination: destination, item: item) { messageID in
                showMessage(destination, messageID)
            }
        case .deliveryPath(let destination):
            if showsLargePathStory {
                // The large text board, whatever the simulator's text size.
                DeliveryPathView(model: model, destination: destination)
                    .dynamicTypeSize(.accessibility2)
            } else {
                DeliveryPathView(model: model, destination: destination)
            }
        case .recordedRelay(let destination):
            RelayDetailView(model: model, destination: destination, navigation: relayNavigation, isReadOnly: true)
        case .relayAddress:
            RelayAddressView(model: model, navigation: relayNavigation)
        case .scanRelay:
            RelayScanView(model: model, navigation: relayNavigation)
        case .confirmRelay(let destination):
            ConfirmRelayView(model: model, destination: destination, navigation: relayNavigation)
        case .useAutomaticRelay:
            ConfirmRelayView(model: model, destination: nil, navigation: relayNavigation)
        case .stopPreviousRelay:
            StopPreviousRelayView(model: model, navigation: relayNavigation)
        case .connection:
            if showsConnectionIssue {
                ConnectionIssuePanel(
                    model: model, isFirstSetup: false,
                    editServer: { path.append(.server) }, chooseServer: { path.append(.chooseServer) }
                )
            } else {
                ConnectionOverviewView(
                    model: model,
                    openChats: {
                        if windowLayout?.isSplit == true {
                            closeSheet()
                        } else {
                            path.removeAll()
                        }
                    },
                    editServer: { path.append(.server) },
                    chooseServer: { path.append(.chooseServer) },
                    isFirstSetup: endsSetup && model.hasBothRoutes,
                    endsSheet: windowLayout?.isSplit == true && connectionEndsWithChats
                )
                .magHopNavigationTitle()
            }
        }
    }

    /// Whether the sheet of Connection has only Open chats, without Done: at the end of the first setup, and
    /// while no server is saved (`first-both`, `no-servers` and `no-routes` in design/radio), where Open
    /// chats is there in every state.
    private var connectionEndsWithChats: Bool {
        endsSetup && model.hasBothRoutes || model.radioSetup != nil && model.settings.servers.isEmpty
    }

    /// Whether the sheet of Connection shows the problem of the only server instead: on iPad, when
    /// Disconnected was tapped in Chats while it stood (`setup-unreachable` and `setup-denied`).
    private var showsConnectionIssue: Bool {
        guard reviewsIssue, Self.isPad, windowLayout?.isSplit == true,
              SplitRoutes(path: path).sheet.map({ path[$0.lowerBound] }) == .connection else { return false }
        return ConnectionIssuePanel.isShown(issue: model.connectionIssue, phase: model.connectionPhase, wasShown: true)
    }

    /// Leaves the form of a server for the connection it was opened from.
    private func returnToConnection() {
        guard let index = path.lastIndex(of: .connection) else {
            if !path.isEmpty { path.removeLast() }
            return
        }
        path.removeSubrange((index + 1)...)
    }
}

/// The identity of the conversation column beside Chats: the selected route and the count of
/// Show in chat requests, so a new request rebuilds the conversation at its message.
private struct ConversationColumnID: Hashable {
    let route: MainRoute
    let request: Int
}
