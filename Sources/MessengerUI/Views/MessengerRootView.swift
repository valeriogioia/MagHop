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
        if let directory = try? dataDirectory(), IdentityRemoval.isAwaitingSetup(directory: directory),
           !(options.useMockEngine && options.resetData) {
            state = .awaitingSetup
            return
        }
        if setupScreenshot != nil {
            // Screenshots of the restore path use a throwaway store and never touch the mock key.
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
                guard activeOptions.createsMockIdentity else {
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
    /// The server address, from the settings.
    case server
    /// The connection status and the active peers.
    case connection
    /// Add contact: scan, find by name, or enter an address.
    case addContact
    /// New chat: saved contacts, active and earlier peers, or an address.
    case newChat
    /// The details of a contact, opened from the conversation header.
    case contact(Data)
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
    case sharedInChat(Data, SharedCategory = .photos)
    /// One item of Shared in chat: its message and index.
    case sharedItem(Data, SharedItemID)
    /// A step of the contact flows opened directly by a `--screen` launch argument, for
    /// screenshots: `find-name`, `enter-address`, or `review-contact`.
    case contactStep(String, Data?)
    /// Settings → Connection → Activity log.
    case activityLog
    /// The details of an activity event, by its id; `expanded` opens Learn more.
    case activityEvent(UInt64, expanded: Bool)
    /// The detail of a saved server, by its stable id.
    case serverDetail(UUID)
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
    /// Whether the setup is on screen; it stays until the user opens the chats.
    @ViewState private var isOnboarding: Bool
    /// The connection phase last announced to VoiceOver.
    @ViewState private var announcedPhase: ConnectionPhase = .off
    /// The conversation on screen when the app was last left, restored at the next launch.
    @SceneStorage("reticulum.openConversation") private var savedConversation = ""
    /// The app lock, which can ask for Back up identity after a Face ID unlock.
    @Environment(AppLockController.self) private var appLock: AppLockController?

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
        _isOnboarding = ViewState(initialValue: model.needsSetup || options.screen?.hasPrefix("setup") == true)
    }

    /// The setup flow or the chats.
    var body: some View {
        Group {
            content
        }
        .onChange(of: model.connectionPhase) { _, phase in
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
            OnboardingFlow(model: model, screen: options.screen, start: onboardingStart) { peer in
                isOnboarding = false
                path = peer.map { [.chat($0)] } ?? []
            }
        } else {
            NavigationStack(path: $path) {
                ChatsView(model: model) { route in
                    path.append(route)
                }
                .navigationDestination(for: MainRoute.self) { route in
                    destination(route)
                }
            }
            .onAppear {
                guard path.isEmpty else { return }
                path = initialPath()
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
            .onChange(of: path) { _, newPath in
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
        #endif
        case "connection": return [.connection]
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
        case "privacy": return [.settings, .privacy]
        case "device-backups": return [.settings, .privacy, .deviceBackups]
        case "profile", "profile-crop", "profile-edit", "profile-remove", "status-edit", "status-over": return [.settings, .myProfile]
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
        case let screen? where AppLockEnvironment.Screenshot(rawValue: screen)?.settingsPath != nil:
            return AppLockEnvironment.Screenshot(rawValue: screen)?.settingsPath ?? []
        case "activity-detail":
            let log = ActivityLog.shared(for: model)
            let event = log.events.last { $0.hint != nil } ?? log.events.last
            return [.settings, .activityLog] + (event.map { [.activityEvent($0.id, expanded: false)] } ?? [])
        case "new-chat": return [.newChat]
        case "add-contact": return [.addContact]
        case "find-name", "enter-address": return [.addContact, .contactStep(options.screen ?? "", nil)]
        case "review-contact":
            return [.addContact, .contactStep("review-contact", Data(hex: "e3d185ed67fd403da17679540299474e"))]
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

    /// A step of the contact flows, opened directly for screenshots.
    @ViewBuilder
    private func contactStep(_ step: String, destination: Data?) -> some View {
        let contacts = ContactsModel.shared(for: model)
        switch step {
        case "find-name":
            FindByNameView(contacts: contacts, onOpenConversation: openConversation)
        case "review-contact":
            if let destination {
                ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: openConversation)
            }
        default:
            EnterAddressView(contacts: contacts, purpose: .reviewContact, onOpenConversation: openConversation)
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
                openContact: { path.append(.contact(destination)) },
                openMessageInfo: { path.append(.messageInfo(destination, $0)) },
                promptsDeletionAtLaunch: options.screen == "delete-message" && destination == options.openChat,
                safetyScreenshot: safetyScreenshot(for: destination),
                referenceScreenshot: referenceScreenshot(for: destination)
            )
        case .chatMessage(let destination, let messageID, let query):
            ChatView(
                model: model,
                destination: destination,
                openContact: { path.append(.contact(destination)) },
                openMessageInfo: { path.append(.messageInfo(destination, $0)) },
                focusMessageID: messageID,
                focusQuery: query
            )
        case .messageInfo(let destination, let id):
            MessageInfoView(model: model, destination: destination, messageID: id)
        case .addContact:
            AddContactView(model: model, onOpenConversation: openConversation)
        case .newChat:
            NewChatView(model: model, onOpenConversation: openConversation)
        case .contact(let destination):
            ContactDetailView(
                model: model,
                destination: destination,
                onMessage: nil,
                openHistory: { openHistory($0) }
            )
        case .contactStep(let step, let destination):
            contactStep(step, destination: destination)
        case .settings:
            SettingsView(model: model, screenshot: identityScreenshot, backUp: backUp)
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
            DisplayNameSettingsView(model: model)
        case .appearance:
            AppearanceSettingsView()
        case .voiceNotes:
            VoiceNoteSettingsView(model: model)
        case .privacy:
            PrivacySettingsView(model: model)
        case .deviceBackups:
            DeviceBackupsView()
        case .notifications:
            NotificationSettingsView(previews: NotificationPreviewEnvironment.settings)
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
            MyProfileView(model: model, open: { path.append($0) }, screenshot: ProfileScreenshot(rawValue: options.screen ?? ""))
        case .profilePhotoPrivacy:
            ProfilePhotoPrivacyView(model: model)
        case .appLock:
            AppLockSettingsView(
                initialFlow: AppLockEnvironment.screenshot(options: options)?.initialFlow,
                initialStep: AppLockEnvironment.screenshot(options: options) == .delay ? .delay : nil
            )
        case .server:
            ServerSettingsView(model: model)
        case .activityLog:
            ActivityLogView(model: model) { path.append($0) }
        case .activityEvent(let id, let expanded):
            ActivityEventDetailView(model: model, eventID: id, expanded: expanded) { path.append($0) }
        case .serverDetail(let id):
            ServerDetailView(servers: ServersModel(model: model), serverID: id)
        case .offlineDelivery:
            OfflineDeliveryView(model: model, navigation: relayNavigation)
        case .chooseRelay:
            ChooseRelayView(model: model)
        case .relayDetail(let destination):
            RelayDetailView(model: model, destination: destination, navigation: relayNavigation)
        case .sharedInChat(let destination, let category):
            SharedInChatView(model: model, destination: destination, category: category)
        case .sharedItem(let destination, let item):
            SharedItemDetailView(model: model, destination: destination, item: item) { messageID in
                path.append(.chatMessage(destination, messageID, query: ""))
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
            ConnectionOverviewView(
                model: model,
                openChats: { path.removeAll() },
                editServer: { path.append(.server) },
                openPeer: { path = [.chat($0)] }
            )
            .magHopNavigationTitle()
        }
    }
}
