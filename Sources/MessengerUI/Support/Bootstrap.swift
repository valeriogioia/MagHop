// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit

/// Creates the engine the app runs on.
///
/// This is the single place where the engine plugs in.
enum EngineFactory {
    /// Engine log lines in the unified log (debug builds only, as they describe traffic).
    private static let logger = Logger(subsystem: "com.valeriogioia.maghop", category: "engine")

    #if DEBUG
    /// Message size limit of the mock, the same as the LXMF engine's.
    static let mockContentLimit = MessageLimits.maximumContentLength

    /// Returns the scripted mock engine for `identity`, playing `scenario` (debug builds only:
    /// release builds compile the mock out).
    static func makeMockEngine(identity: Identity, scenario: DemoScenario) -> MockMessengerEngine {
        MockMessengerEngine(identity: identity, maximumContentLength: mockContentLimit, behavior: .demo, scenario: scenario)
    }
    #endif

    /// Returns the LXMF engine for `identity`.
    ///
    /// The LXMF engine gets the announce stamp saved in `directory` by an earlier launch, so it
    /// does not generate it again; a new stamp is saved once the engine has made it.
    ///
    /// The LXMF engine hands its log lines to `activity`, the activity log's handler.
    static func makeEngine(
        identity: Identity,
        directory: URL,
        activity: (@Sendable (ActivityCapture) -> Void)? = nil
    ) -> any MessengerEngine {
        let stampFile = directory.appendingPathComponent("announce-stamp-\(identity.hash.hex).bin")
        let savedStamp = try? Data(contentsOf: stampFile)
        #if DEBUG
        let logHandler: (@Sendable (String) -> Void)? = { line in
            logger.debug("\(line, privacy: .public)")
        }
        #else
        let logHandler: (@Sendable (String) -> Void)? = nil
        #endif
        let engine = LXMFMessengerEngine(
            identity: identity,
            announceStamp: savedStamp,
            logHandler: logHandler,
            activityHandler: activity,
            hubGuard: hubGuardStore
        )
        saveStamp(of: engine, to: stampFile, unlessEqualTo: savedStamp)
        return engine
    }

    /// Returns an engine for one request without an identity of the app, as the removal of a link
    /// after Delete identity. It counts its connection with the others of the process.
    static func makeRequestEngine(identity: Identity, configuration: EngineConfiguration) -> LXMFMessengerEngine {
        LXMFMessengerEngine(identity: identity, configuration: configuration, hubGuard: hubGuardStore)
    }

    /// Keychain service of the hub guard mirror: the app's service (`MessengerBootstrap.keychainService`).
    private static let hubGuardKeychainService = "MagHop"

    /// The record of open sockets, short sessions and hub blocks, shared by every engine of the
    /// process (see `HubGuardStore`). It is about the network, not the identity, so it lives
    /// apart from the identity's data, with a keychain mirror that survives a deletion of the app.
    private static let hubGuardStore: HubGuardStore? = {
        guard let directory = try? MessengerStore.defaultDirectory(name: "HubGuard") else { return nil }
        return HubGuardStore(
            file: directory.appendingPathComponent("hub-guard.json"),
            keychain: MessengerBootstrap.secretStore(service: hubGuardKeychainService)
        )
    }()

    #if DEBUG
    /// The access to Bluetooth radios, one for the process. The system is asked at the first use.
    static let bluetoothRadios = BluetoothRadios()
    /// The airtime of our radio. It is about the air, not the identity, so one store serves every engine.
    static let radioStore = radioDirectory.map { RadioStore(file: $0.appendingPathComponent("airtime.json")) }
    private static let radioDirectory = try? MessengerStore.defaultDirectory(name: "Radio")

    /// The radio of this device for `engine`, not connected yet. Debug builds only, until the
    /// feature ships.
    @MainActor
    static func makeRadio(engine: any MessengerEngine) -> RadioModel? {
        guard let engine = engine as? LXMFMessengerEngine, let radioDirectory, let radioStore else { return nil }
        let radio = RadioModel(engine: engine, directory: radioDirectory, store: radioStore) { way in
            switch way {
            case .bluetooth(let id, _): bluetoothRadios.transport(to: id)
            case .wifi(let host, let port): TCPRadioTransport(host: host, port: port)
            }
        }
        bluetoothRadios.onAvailability = { [weak radio] availability in
            guard availability == .on else { return }
            Task { @MainActor in radio?.bluetoothReturned() }
        }
        radio.search = { bluetoothRadios.search() }
        return radio
    }
    #endif

    /// Waits until the engine has its announce stamp (for up to an hour) and saves it when it
    /// differs from the saved one.
    private static func saveStamp(of engine: LXMFMessengerEngine, to file: URL, unlessEqualTo saved: Data?) {
        Task { [weak engine] in
            for _ in 0..<720 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let engine else { return }
                guard let stamp = await engine.announceStamp() else { continue }
                if stamp != saved {
                    try? stamp.write(to: file, options: .atomic)
                }
                return
            }
        }
    }
}

/// Builds the app model at launch: identity from the Keychain, store, engine. The identity is
/// only loaded here; it is created or restored by the first-launch setup.
@MainActor
enum MessengerBootstrap {
    /// Keychain service of the app's items.
    static let keychainService = "MagHop"
    /// Keychain account of the identity used with the mock engine, kept apart from the real one.
    static let mockIdentityAccount = "lxmf.identity.mock.private-key"

    /// The model for the screens: the one Background App Refresh already built in this process
    /// (it may be launched), else a new one, not launched yet. See `MessengerSession`.
    static func makeModel(options: MessengerLaunchOptions) throws -> MessengerModel {
        try MessengerSession.shared.modelForScene(options: options).model
    }

    /// The Keychain item of the identity used with these options: the mock engine's own, or the
    /// real one.
    static func identityStore(options: MessengerLaunchOptions) -> IdentityStore {
        let account = options.useMockEngine ? mockIdentityAccount : IdentityStore.defaultAccount
        return IdentityStore(secrets: secretStore(service: keychainService), account: account)
    }

    /// Whether the identity of these options is in the Keychain. Background work never
    /// creates an identity: without one (first launch, or a deleted identity) it does nothing.
    static func hasIdentity(options: MessengerLaunchOptions) -> Bool {
        (try? identityStore(options: options).hasKey()) == true
    }

    /// Loads everything the model needs and returns a new model, not launched yet.
    ///
    /// The identity must exist: this never creates one (see `MessengerRootView`, where the user
    /// chooses between a new identity and a backup). Throws `MessengerSessionError.noIdentity`
    /// without one.
    static func buildModel(options: MessengerLaunchOptions) throws -> MessengerModel {
        guard let identity = try identityStore(options: options).loadExisting() else {
            throw MessengerSessionError.noIdentity
        }

        let directory = try MessengerStore.defaultDirectory(name: options.useMockEngine ? "Messenger-Mock" : "Messenger")
        if options.resetData, options.useMockEngine, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        // Include chats in device backups: decided before the store creates its directory, so a
        // new installation starts off and an earlier one keeps what it backed up (RM-089).
        let backupLocations = DeviceBackupLocations.standard(storeDirectory: directory)
        DeviceBackupSettings.resolve(defaults: .standard, locations: backupLocations)
        let store = try MessengerStore(directory: directory)
        // Demo data shows what its boards show.
        if !options.useMockEngine {
            StartingStatus(directory: directory).apply(to: store, destination: identity.destinationHash(for: .lxmfDelivery))
        }
        // The flags are set again at every launch, covering stores and folders created since.
        Task.detached(priority: .utility) {
            await DeviceBackupSettings.reapply(locations: backupLocations)
        }
        #if DEBUG
        if options.useMockEngine, store.peers.isEmpty {
            // A fresh mock store starts with what the scenario shows before connecting.
            DemoNetwork.seed(store, for: options.mockScenario, now: Date())
            DemoNetwork.seedRelays(
                store, for: options.mockScenario, identity: identity.destinationHash(for: .lxmfDelivery), now: Date()
            )
            try store.flush()
        }
        // The photo viewer over the latest photo of the open chat (`--screen photo-viewer`).
        PhotoViewerScreenshot.isRequested = options.useMockEngine && options.screen == "photo-viewer"
        VoiceMenuScreenshot.isRequested = options.useMockEngine && options.screen == "voice-menu"
        // A server row held in the middle of a drag (`--screen server-order`).
        ServerOrderScreenshot.isRequested = options.useMockEngine && options.screen?.hasPrefix("server-order") == true
        // The active peer boards (`--screen peers-…`), played by the list on screen.
        ActivePeerScreenshot.request(options.useMockEngine ? ActivePeerScreenshot(screen: options.screen) : nil)
        // The boards of its search (`--screen peer-search-…`), played by the list on screen.
        PeerSearchBoard.requested = options.useMockEngine ? PeerSearchBoard(screen: options.screen) : nil
        // The boards of Contacts (`--screen contacts…`), played by its screen.
        SavedContactBoard.requested = options.useMockEngine ? SavedContactBoard(screen: options.screen) : nil
        // The boards of contact cards (`--screen contact-share…` and `contact-card…`).
        let cardBoard = options.useMockEngine ? SharedContactBoard(screen: options.screen) : nil
        SharedContactBoard.requested = cardBoard?.isPicker == true ? cardBoard : nil
        if let cardBoard {
            cardBoard.seed(store, own: identity.destinationHash(for: .lxmfDelivery), now: Date())
            try store.flush()
        }
        let safetyScreenshot = options.useMockEngine ? SafetyScreenshot(screen: options.screen) : nil
        if safetyScreenshot != nil {
            // Luca, the unsaved sender of the block and report boards.
            SafetyScreenshot.seed(store, now: Date())
            try store.flush()
        }
        let referenceScreenshot = options.useMockEngine ? ReferenceScreenshot(screen: options.screen) : nil
        if let referenceScreenshot {
            // Maya Chen, the conversation of the reply and reaction boards.
            referenceScreenshot.seed(store, own: identity.destinationHash(for: .lxmfDelivery), now: Date())
            try store.flush()
        }
        if options.useMockEngine, SharedScreenshot(screen: options.screen) != nil {
            // Maya Chen's photos, files, voice notes and links (Shared in chat boards).
            DemoSharedItems.seed(store, now: Date())
            SharedScreenshot.seedEmpty(store, now: Date())
            FileScreenshot.action = SharedScreenshot(screen: options.screen)?.fileAction
            try store.flush()
        }
        if options.useMockEngine, let board = RadioSendBoard(screen: options.screen) {
            // Maya Chen's conversation of the boards about files and our radio.
            RadioSendBoard.seed(store, now: board.chatTime(now: Date()))
            RadioSendScreenshot.requested = board
            try store.flush()
        }
        if options.useMockEngine, let screenshot = FileScreenshot(screen: options.screen) {
            // One message with files from Maya Chen or Alex Rivera (File details boards).
            screenshot.seed(store, now: Date())
            try store.flush()
        }
        if options.useMockEngine, VideoScreenshot(screen: options.screen) != nil {
            // Maya Chen's conversation of the video boards.
            DemoVideos.seed(store, now: Date())
            try store.flush()
        }
        if options.useMockEngine, let story = DemoPathStory(screen: options.screen), story.hasHistory {
            // Three recorded deliveries to Alice, for Recent deliveries (RM-082).
            DemoPathStory.seedDeliveries(store, now: Date())
            try store.flush()
        }
        #endif
        #if DEBUG
        let radioBoard = options.useMockEngine ? RadioBoard(screen: options.screen) : nil
        if let servers = radioBoard?.servers,
           store.settings.servers.count != servers.count, store.settings.hasName {
            // A board of the last connection, shown before, had others.
            var settings = store.settings
            settings.servers = servers
            store.updateSettings(settings)
        }
        #endif
        if let name = options.displayName, store.settings.displayName.isEmpty {
            // No server is saved before the user chooses one: a mock run uses the demo server,
            // while a real run keeps the name and opens the setup at Choose a server.
            var base = store.settings
            #if DEBUG
            if let servers = radioBoard?.servers {
                base.servers = servers
            } else if options.useMockEngine, options.mockScenario.hasBoardServers, let servers = DemoNetwork.boardServers {
                base.servers = servers
            } else if options.useMockEngine, base.endpoint.host.isEmpty {
                base.endpoint = DemoNetwork.serverEndpoint
                base.nodeName = DemoNetwork.serverName
            }
            #endif
            var form = SettingsForm(settings: base)
            form.displayName = name
            if let settings = form.settings(basedOn: base) {
                store.updateSettings(settings)
                try store.flush()
            } else if form.displayNameError == nil {
                base.displayName = form.trimmedDisplayName
                store.updateSettings(base)
                try store.flush()
            }
        }
        // The activity log of this data directory, read again for every model so a new
        // identity starts from what is on disk.
        let activity = ActivityLog.open(directory: directory)
        #if DEBUG
        let engine: any MessengerEngine
        if options.useMockEngine {
            let mock = EngineFactory.makeMockEngine(identity: identity, scenario: options.mockScenario)
            if RefreshScreenshot(screen: options.screen) == .checking {
                mock.holdChecks()
            }
            engine = mock
        } else {
            engine = EngineFactory.makeEngine(identity: identity, directory: directory, activity: activity.handler)
        }
        #else
        let engine = EngineFactory.makeEngine(identity: identity, directory: directory, activity: activity.handler)
        #endif
        let model = MessengerModel(engine: engine, store: store)
        #if DEBUG
        if options.useMockEngine, let board = RadioSendBoard(screen: options.screen) {
            RadioSendBoard.addRadio(to: model, for: board)
        } else {
            model.radio = EngineFactory.makeRadio(engine: engine)
            // Not for a demo model, whose deletion must not touch what the real identity left.
            if model.radio != nil { model.radioStore = EngineFactory.radioStore }
            model.radio?.connectSaved()
        }
        // The radio boards (`--screen radio-…`), with a radio that exists only on the screen.
        if let radioBoard { model.radio = radioBoard.radio() }
        #endif
        // Reports go to the report service, signed with the identity; the mock never sends.
        #if DEBUG
        model.reportSubmitter = options.useMockEngine
            ? (safetyScreenshot?.reportSubmitter ?? MockReportSubmitter()) : HTTPSReportSubmitter(identity: identity)
        #else
        model.reportSubmitter = HTTPSReportSubmitter(identity: identity)
        #endif
        model.videoTools = VideoTools(inspector: VideoInspector(), preparer: VideoPreparer(report: { [weak activity] line in
            Task { @MainActor in activity?.record(line: line) }
        }))
        activity.attach(model)
        // A voice note that can't be played logs its audio mode, size and reason.
        VoiceNotePlayer.shared.report = { [weak activity] line in activity?.record(line: line) }
        #if DEBUG
        if options.useMockEngine {
            // The demo network writes no engine lines; a sample shows the log.
            if let rate = options.activityRate {
                DemoActivity.flood(activity, server: store.settings.servers.primary, rate: rate)
            } else {
                DemoActivity.seed(activity, server: store.settings.servers.primary)
            }
        }
        referenceScreenshot?.prepare(model)
        if options.useMockEngine {
            SharedScreenshot(screen: options.screen)?.prepare(model)
            FileScreenshot(screen: options.screen)?.prepare(model)
            VideoScreenshot(screen: options.screen)?.prepare(model)
            if let screen = options.screen, screen.hasPrefix("privacy-media") {
                PrivacySettingsView.opensAtEnd = true
                model.setRemovesMediaMetadata(screen == "privacy-media-on")
            }
        }
        #endif
        if let draft = options.draft, let destination = options.openChat {
            model.setDraft(draft, for: destination)
        }
        #if DEBUG
        if let sample = options.attachSample, sample != "none", let destination = options.openChat {
            var draft = DemoAttachments.draft()
            switch sample {
            case "photo":
                draft.removeFile(id: draft.files[1].id)
                draft.removeFile(id: draft.files[0].id)
                model.setDraft("This is the cabin by the lake.", for: destination)
            case "medium", "original":
                draft.removeFile(id: draft.files[1].id)
                draft.removeFile(id: draft.files[0].id)
                try? draft.setPhotoQuality(sample == "medium" ? .medium : .original)
                model.setDraft("This is the cabin by the lake.", for: destination)
            default:
                model.setDraft("The cabin and the route.", for: destination)
            }
            model.setAttachmentDraft(draft, for: destination)
        }
        #endif
        return model
    }
}

#if DEBUG
/// Actions run once after launch, on request of the launch arguments (debug builds only).
@MainActor
enum LaunchActions {
    /// Texts of the scripted demo conversation, one ending in each delivery state: delivered,
    /// sent, waiting for a path, queued, stored for delivery, not delivered (see
    /// `DemoNetwork.scriptedDeliveries`).
    static let demoMessages = [
        "At the trailhead.",
        "I have the map.",
        "Are you still on this route?",
        "I can send the coordinates.",
        "The key is in the lockbox.",
        "Trying the ridge again.",
    ]

    /// Runs the requested actions: the demo conversation, or the single send, then the
    /// automatic Try again.
    static func run(_ options: MessengerLaunchOptions, model: MessengerModel) async {
        if options.useMockEngine, ActivePeerScreenshot(screen: options.screen) != nil {
            await ActivePeerScreenshot.prepare(model)
        }
        if options.useMockEngine, let board = RadioBoard(screen: options.screen) {
            await board.prepare(model)
        }
        if options.useMockEngine, [.peerSearch, .peerSearchQuiet].contains(options.mockScenario) {
            await PeerSearchBoard.prepare(model)
        }
        if options.useMockEngine, let board = SavedContactBoard(screen: options.screen) {
            await board.prepare(model)
        }
        if options.useMockEngine, let board = SharedContactBoard(screen: options.screen) {
            await board.prepare(model)
        }
        if options.useMockEngine, let board = RadioSendBoard(screen: options.screen) {
            await board.prepare(model)
        }
        if options.useMockEngine, let screenshot = SafetyScreenshot(screen: options.screen) {
            await screenshot.prepare(model)
        }
        if options.useMockEngine, let story = DemoPathStory(screen: options.screen) {
            await playPathStory(story, model: model)
        }
        await runSends(options, model: model)
        if let seconds = options.autoRetryAfter {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await pressTryAgain(options, model: model)
        }
        if options.useMockEngine, options.screen == "message-deleted" {
            await deleteFirstFailedMessage(options, model: model)
        }
        if options.useMockEngine, RefreshScreenshot(screen: options.screen) != nil {
            await refreshInbox(model: model)
        }
    }

    /// Pulls Chats to refresh once, as the user would, after the engine's own first check
    /// (`--screen refresh-checking` and `refresh-up-to-date`). Waits up to a minute for the
    /// connection.
    private static func refreshInbox(model: MessengerModel) async {
        let start = Date()
        while Date().timeIntervalSince(start) < 60 {
            let settled = Date().timeIntervalSince(start) > RefreshScreenshot.delay
            if settled, model.connection == .connected, !model.inboxSync.isActive {
                await model.retryInboxSync()
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Plays a delivery path story (`--screen path-…`) once the demo network is up: Alice's
    /// path, then Find a new path or the block when the story has one.
    private static func playPathStory(_ story: DemoPathStory, model: MessengerModel) async {
        guard let engine = model.demoEngine else { return }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        story.configure(engine, server: model.engineServers.first)
        let alice = DemoPathStory.alice
        if story.looksUpPath {
            let finder = DeliveryPathFinder.shared(for: model)
            finder.answerTimeout = story.answerTimeout
            try? await Task.sleep(nanoseconds: 500_000_000)
            await finder.findPath(to: alice)
        } else if story == .blocked {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            _ = await model.block(alice)
        }
    }

    /// Deletes the first failed message of the open chat, as Delete for me would, once one
    /// shows (`--screen message-deleted`). Waits up to a minute for the scripted failure.
    private static func deleteFirstFailedMessage(_ options: MessengerLaunchOptions, model: MessengerModel) async {
        guard let destination = options.openChat else { return }
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let message = model.messages(with: destination).first(where: \.isLocallyDeletable) {
                // Leave the failed message on screen for a moment, as before a real tap.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await model.deleteMessage(messageID: message.id)
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Presses Try again once, as the user would: under the first message of the open chat that
    /// offers it, otherwise in Chats when the check for messages failed. Waits up to a minute
    /// for one of them to offer it, since the scripted failure may come after the delay.
    private static func pressTryAgain(_ options: MessengerLaunchOptions, model: MessengerModel) async {
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let destination = options.openChat,
               let message = model.messages(with: destination).first(where: { $0.delivery?.isRetryable == true }) {
                await model.retry(messageID: message.id)
                return
            }
            if case .failed = model.inboxSync {
                await model.retryInboxSync()
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Sends the demo conversation or the single message asked by the launch arguments.
    private static func runSends(_ options: MessengerLaunchOptions, model: MessengerModel) async {
        if options.mockScenario == .attachments, options.attachSample == nil, let alice = options.openChat {
            guard await waitUntilReady(to: alice, model: model, timeout: 30) else { return }
            guard !model.messages(with: alice).contains(where: { $0.direction == .outbound && $0.hasAttachments }) else { return }
            var photo = AttachmentDraft()
            try? photo.setPhoto(DemoAttachments.photo(), name: "Lake cabin.jpg")
            await model.send("This is the cabin by the lake.", attachments: photo, sendDirectly: false, to: alice)
            var files = AttachmentDraft()
            _ = files.addFile(name: "Trail notes.txt", data: DemoAttachments.trailNotes())
            _ = files.addFile(name: "North ridge.gpx", data: DemoAttachments.northRidge())
            await model.send("Here’s the route.", attachments: files, sendDirectly: false, to: alice)
            var large = AttachmentDraft()
            try? large.setPhoto(DemoAttachments.photo(), name: "Lake cabin.jpg")
            try? large.setPhotoQuality(.medium)
            await model.send("This one is too large to send.", attachments: large, sendDirectly: true, to: alice)
        } else if options.mockScenario == .photoPanorama, let alice = options.openChat {
            guard await waitUntilReady(to: alice, model: model, timeout: 30) else { return }
            guard !model.messages(with: alice).contains(where: { $0.direction == .outbound && $0.hasAttachments }) else { return }
            await model.send("I still have the postcard.", attachments: DemoAttachments.panoramaDraft(), sendDirectly: false, to: alice)
        } else if options.demoConversation, let alice = options.openChat {
            guard await waitUntilReady(to: alice, model: model, timeout: 30) else { return }
            for text in demoMessages where !alreadySent(text, to: alice, model: model) {
                await model.send(text, to: alice)
            }
        } else if let text = options.sendOnce, let destination = options.openChat {
            guard await waitUntilReady(to: destination, model: model, timeout: 900) else { return }
            if !alreadySent(text, to: destination, model: model) {
                await model.send(text, to: destination)
            }
        }
    }

    /// Whether the conversation already holds an outbound message with this text.
    private static func alreadySent(_ text: String, to destination: Data, model: MessengerModel) -> Bool {
        model.messages(with: destination).contains { $0.direction == .outbound && $0.text == text }
    }

    /// Waits until the engine is connected and the peer was heard; false after `timeout` seconds.
    private static func waitUntilReady(to destination: Data, model: MessengerModel, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if model.connection == .connected, model.peer(destination).lastHeard != nil {
                return true
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }
}

/// The board about files and our radio that the open chat plays (`--screen radio-send-…`).
@MainActor
enum RadioSendScreenshot {
    /// The board, until the chat played it.
    static var requested: RadioSendBoard?
}

/// The pull to refresh states that `--screen` opens in Chats with the mock engine, for
/// screenshots (`mvp-offline-refresh-*` boards): the app pulls to refresh once, `delay`
/// seconds after launch.
enum RefreshScreenshot: String {
    /// The check keeps running: "Connected, checking for messages…" from the pull on.
    case checking = "refresh-checking"
    /// The check finds nothing new: "Up to date" over the list for 2.6 seconds.
    case upToDate = "refresh-up-to-date"

    /// Seconds after launch before the pull, past the mock engine's own first check.
    static let delay: TimeInterval = 8

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = RefreshScreenshot(rawValue: screen) else { return nil }
        self = value
    }
}
#endif
