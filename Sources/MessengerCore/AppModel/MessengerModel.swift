// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The text of a message being written, checked against the engine's size limit.
///
/// The text is sent exactly as written, whitespace and line breaks included, and its exact
/// UTF-8 size is checked; a blank draft cannot be sent.
public struct MessageDraft: Equatable, Sendable {
    /// The text as typed, which is also the text that will be sent.
    public var text: String
    /// Largest text the engine accepts, in UTF-8 bytes.
    public var limit: Int

    /// Creates a draft.
    public init(text: String, limit: Int) {
        self.text = text
        self.limit = limit
    }

    /// Size of the text that will be sent, in UTF-8 bytes.
    public var byteCount: Int {
        text.utf8.count
    }

    /// Whether the text holds nothing but whitespace and line breaks.
    public var isBlank: Bool {
        text.allSatisfy { $0.isWhitespace || $0.isNewline }
    }

    /// Whether the text is larger than the engine accepts.
    public var isTooLong: Bool {
        byteCount > limit
    }

    /// Whether the draft can be sent: not blank and not too long.
    public var canSend: Bool {
        !isBlank && !isTooLong
    }
}

/// One row of the chat list: a peer and its latest message.
public struct ChatSummary: Equatable, Identifiable, Sendable {
    /// The peer.
    public var peer: StoredPeer
    /// The latest message exchanged with the peer.
    public var lastMessage: StoredMessage?

    /// Creates a row.
    public init(peer: StoredPeer, lastMessage: StoredMessage?) {
        self.peer = peer
        self.lastMessage = lastMessage
    }

    /// The peer's destination hash.
    public var id: Data {
        peer.destination
    }

    /// The time shown in the row: the latest arrival on this device, which the Chats list is
    /// sorted by, or the latest message's time when the peer has none recorded.
    public var time: Date? {
        lastMessage == nil ? nil : (peer.lastMessageAt ?? lastMessage?.date)
    }

    /// The text shown under the name: the latest message, prefixed with "You: " when we sent it.
    /// The body of a message with an invalid signature is never shown here: it is replaced by
    /// "Message with invalid signature". A received photo shows its visible text, without an
    /// automatic file name label; an attachment without text shows a short label ("Photo"), and a
    /// contact card "Contact · " with the public name.
    public var preview: String {
        guard let lastMessage else { return "No messages yet" }
        if SignatureNotice(lastMessage) == .invalid {
            return SignatureNotice.invalidPreview
        }
        var text = lastMessage.previewText
        if lastMessage.hasAttachments && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = PhotoCaption.previewSummary(of: lastMessage)
        }
        return lastMessage.direction == .outbound ? "You: \(text)" : text
    }
}

/// The outcome of Delete for me (see `MessengerModel.deleteMessage(messageID:)`).
public enum MessageDeletionResult: Equatable, Sendable {
    /// The message was removed from this device and the removal was saved.
    case deleted
    /// The message stays: it is unknown, or a retry or delivery evidence changed its state.
    case kept
    /// Saving the removal failed; the message stays.
    case failed
}

/// One message removed from this device, reported once to the conversation on screen.
public struct MessageDeletion: Equatable, Sendable {
    /// Increases with each deletion, so two deletions never compare equal.
    public let sequence: Int
    /// The id of the removed message.
    public let messageID: UUID
    /// The peer of its conversation.
    public let peer: Data
    /// The message to focus afterwards: the next surviving one, else the previous one; nil when
    /// the conversation is empty, so the chat header takes the focus.
    public let focusMessageID: UUID?

    /// Creates the report of a deletion.
    public init(sequence: Int, messageID: UUID, peer: Data, focusMessageID: UUID?) {
        self.sequence = sequence
        self.messageID = messageID
        self.peer = peer
        self.focusMessageID = focusMessageID
    }
}

/// The app's state and logic: owns the engine and the store, applies the engine's events, and
/// exposes what the screens show. It has no UI dependency, so tests drive it with a mock engine.
@MainActor
@Observable
public final class MessengerModel {
    /// The saved settings.
    public internal(set) var settings: AppSettings
    /// The latest connection state reported by the engine.
    public private(set) var connection: ConnectionStatus = .disconnected {
        didSet {
            followServers()
            if connection != .connected {
                instantNotifications?.connectionLost()
            } else if oldValue != .connected {
                instantNotifications?.connectionReturned()
            }
        }
    }
    /// Whether no server was connected for a while, so that our radio stands in for them (see
    /// `radioDecision(for:)`).
    public internal(set) var isWithoutServer = false
    /// Waits before `isWithoutServer`: a short interruption asks nobody anything.
    @ObservationIgnored var serverGrace: Task<Void, Never>?
    /// Seconds before `isWithoutServer`.
    @ObservationIgnored var serverGraceTime = EngineCore.radioServerGrace
    /// Known peers in display order (see `PeerOrdering`).
    public private(set) var peers: [StoredPeer] = []
    /// The position of each destination in `peers`, built on first use after `peers` changes:
    /// screens look peers up many times per render, and a phone can know thousands of them.
    @ObservationIgnored private var peerIndexCache: [Data: Int]?
    /// The same list as `peers`, read without being observed (`peerWithoutObserving(_:)`).
    @ObservationIgnored private var peersSnapshot: [StoredPeer] = []
    /// Counts the replacements of `peers`, so derived caches (`ContactsModel`'s shown names)
    /// know when to rebuild.
    @ObservationIgnored public private(set) var peersRevision = 0
    /// The peer whose conversation is on screen; its messages do not count as unread.
    public private(set) var activeConversation: Data? {
        didSet {
            if activeConversation != oldValue { shareContactPathNeeds() }
        }
    }
    /// When a path last arrived with a stored announce, by contact.
    private var pathsFound: [Data: Date] = [:]
    /// Whether the contacts for `ContactPathPreparing` are about to be handed to the engine.
    @ObservationIgnored var isSharingContactPathNeeds = false
    /// Conversations opened at a search result and not yet read to the end: the messages the
    /// reader skipped over, and those arriving meanwhile, stay unread.
    @ObservationIgnored private var partiallyReadConversations: Set<Data> = []
    /// The last error of the storage, shown to the user; nil when saving works.
    public internal(set) var storageError: String?
    /// Whether this run connected to the current server at least once; tells a first failed
    /// attempt from a lost connection.
    public private(set) var hasConnectedToServer = false
    /// The reason of the latest failed or dropped connection since the last successful one.
    public private(set) var lastConnectionFailure: String?
    /// The propagation node the engine selected for offline delivery; nil when none is eligible.
    public internal(set) var relay: RelaySelection?
    /// The owner's choice of relay for this identity on this device, with the observations of
    /// each relay (see `MessengerModel+RelayChoice`).
    public internal(set) var relayChoice: RelayChoiceRecord
    /// When the engine last ended a check of the MagHop inbox in this launch, whatever its result.
    @ObservationIgnored var magHopInboxCheckEndedAt: Date?
    /// Where the latest check for messages on the relay stands.
    public private(set) var inboxSync: InboxSyncProgress = .idle
    /// The latest sentence to announce to VoiceOver about offline delivery or the inbox check.
    /// Each new announcement gets a new `id`; the screens post it once.
    public private(set) var announcement: ModelAnnouncement?
    /// When the latest check for messages on a relay completed, from this or an earlier launch.
    public private(set) var lastInboxSyncAt: Date?
    /// The failure of the latest check that Chats on iPhone and iPad offers to recover from. It
    /// stays while the next check runs, so the chats keep their place until its result; nil after
    /// a success, and after a download cut off with the connection, which resumes by itself.
    public private(set) var inboxFailure: InboxSyncProgress?
    /// When `inboxFailure` was set.
    @ObservationIgnored private var inboxFailedAt: Date?
    /// When the latest check completed with new messages, on the present connection; nil once
    /// another check starts and when the connection is lost.
    public private(set) var inboxBatchSettledAt: Date?
    /// The latest connection state of each server the engine uses, by `ServerEntry.id`.
    public private(set) var serverStatuses: [UUID: ConnectionStatus] = [:]
    /// The servers with a "Retry now" of the user that has not finished yet: from the request
    /// until the attempt connects or fails (see `retryServer(_:)`).
    public private(set) var retryingServers: Set<UUID> = []
    /// The servers in `retryingServers` whose attempt was seen connecting.
    @ObservationIgnored private var startedServerRetries: Set<UUID> = []
    /// The timers that end a server retry that never reported its end.
    @ObservationIgnored private var serverRetryTimeouts: [UUID: Task<Void, Never>] = [:]
    /// Longest time a server retry counts as running when the engine reports no end.
    @ObservationIgnored var serverRetryTimeout: TimeInterval = 45
    /// Whether each server connected at least once since the engine started on it.
    public private(set) var serverHasConnected: [UUID: Bool] = [:]
    /// The latest failure reason of each server since its last successful connection.
    public private(set) var serverLastFailure: [UUID: String] = [:]
    /// When each destination's announce was last heard through each server, by
    /// `ServerEntry.id`. Entries inside `activePeerWindow` are saved in batches (see
    /// `saveHeardPeers()`) and restored at launch with their original times, so the active peer
    /// counts survive a relaunch and age out when the window passes.
    public private(set) var heardOn: [UUID: [Data: Date]] = [:]
    /// Whether a manual announce is being handed to the engine; a second request meanwhile is
    /// merged into it.
    public private(set) var isAnnouncing = false
    /// When the latest Announce now was handed to the engine; the screens show the receipt
    /// "Announce requested." for a short while after it.
    public private(set) var announceReceiptAt: Date?
    /// Where the deletion of the identity stands (see `deleteIdentity()`).
    public private(set) var identityDeletion: IdentityDeletionState = .idle
    /// The latest message deleted from this device (see `deleteMessage(messageID:)`); the
    /// conversation shows "Message deleted." and moves focus once for each new value.
    public private(set) var lastDeletion: MessageDeletion?
    /// The contacts with an established, usable direct link, as the engine reports them. Never
    /// persisted: it starts empty at every launch and is reconciled with the engine on
    /// foreground (`reconcileReachability()`).
    public private(set) var openDirectLinks: Set<Data> = []
    /// When the reachability was last reconciled (on foreground); the screens re-evaluate their
    /// last-heard tiers when it changes.
    public private(set) var reachabilityRefreshedAt = Date.distantPast

    /// The messages of every conversation that was loaded, keyed by peer destination.
    private var conversations: [Data: [StoredMessage]] = [:]
    /// Counts the reloads of any conversation, so Chats search in message text runs again
    /// when a message arrives, is sent, changes or is deleted.
    public private(set) var messagesRevision = 0
    /// The in-memory index of Chats search in message text, fed by every conversation reload.
    @ObservationIgnored public let messageSearchIndex = MessageSearchIndex()
    /// Unsent text per conversation, kept while the app runs. Not observed: the composer
    /// saves it on every keystroke, and observing it would re-render the screens that read it
    /// (the conversation reads it when it opens) on each key press.
    @ObservationIgnored private var drafts: [Data: String] = [:]
    /// The attachments of each conversation's unsent message, kept while the app runs (see
    /// `MessengerModel+Attachments.swift`).
    public internal(set) var attachmentDrafts: [Data: AttachmentDraft] = [:]
    /// The video of each conversation's unsent message, apart from its other attachments: its
    /// preparation changes it while the composer edits the rest (see `MessengerModel+Videos`).
    public internal(set) var videoDrafts: [Data: VideoDraft] = [:]
    /// The running preparations and checks of videos.
    @ObservationIgnored var videoWork = VideoWork()
    /// What checks and prepares videos; nil treats them as plain files.
    @ObservationIgnored public var videoTools: VideoTools?
    /// The photos being encoded, for drafts and for messages that were sent before they were ready.
    @ObservationIgnored var photoWork = PhotoWork()
    /// What waits for the end of the 24 hours of a message that is still being prepared.
    @ObservationIgnored var preparationExpiry: Task<Void, Never>?
    /// What waits for the end of the 24 hours of a message while the engine does not run.
    @ObservationIgnored var waitExpiry: Task<Void, Never>?
    /// The reply target of each conversation's draft, by message id, kept while the app runs
    /// (see `MessengerModel+Replies`).
    public internal(set) var replyTargets: [Data: UUID] = [:]
    /// What each conversation's composer explains about its reply target.
    public internal(set) var replyNotices: [Data: ReplyDraftNotice] = [:]
    /// The accepted reactions of each loaded conversation, removals included (see
    /// `MessengerModel+Reactions`).
    public internal(set) var conversationReactions: [Data: [StoredReaction]] = [:]
    /// The owner's pending or failed reaction changes of each loaded conversation.
    public internal(set) var conversationPendingReactions: [Data: [PendingReaction]] = [:]
    /// The transfer of each outbound message with attachments in flight: progress, or an
    /// interruption. Not persisted.
    public internal(set) var outboundTransfers: [UUID: OutboundTransferState] = [:]
    /// What the engine does next for each outbound message still in progress: an attempt now,
    /// one at a set time, or none until a server is connected. Not persisted.
    public internal(set) var outboundAttempts: [UUID: OutboundAttemptState] = [:]
    /// Incoming transfers of identified senders, by sender: in progress, refused for size, or
    /// interrupted. Not persisted.
    public internal(set) var inboundTransfers: [Data: [InboundTransfer]] = [:]
    /// The newest inbound-message observation of each loaded conversation (see
    /// `ContactEvidence.lastInbound(in:)`); a missing key is computed on demand.
    @ObservationIgnored private var inboundEvidence: [Data: Date?] = [:]

    /// The radio of this device; nil where none can be used.
    @ObservationIgnored public var radio: RadioModel? {
        didSet {
            radio?.onChoice = { [weak self] in Task { await self?.radioChoiceChanged() } }
            radioSetup = radio.map(RadioSetupModel.init)
            noteRadioDecisions()
        }
    }
    /// The setup of another radio, or of the first one.
    @ObservationIgnored public private(set) var radioSetup: RadioSetupModel?

    /// What the radio keeps across restarts; the part of the identity goes with it.
    @ObservationIgnored public var radioStore: RadioStore?

    @ObservationIgnored let engine: any MessengerEngine
    @ObservationIgnored let store: MessengerStore
    /// On-device voice note transcription of this identity (RM-088): its transcripts live
    /// in this store's directory, beside the recordings.
    @ObservationIgnored public private(set) lazy var voiceTranscription = VoiceTranscriptionController(
        model: self, storeDirectory: store.directory, preferences: .shared, engine: Self.makeTranscriptionEngine()
    )
    /// Builds the recogniser of new models; the app replaces it in Debug runs on the simulator.
    @ObservationIgnored public static var makeTranscriptionEngine: @MainActor () -> (any VoiceTranscriptionEngine)? = {
        SystemVoiceTranscription.makeEngine()
    }
    @ObservationIgnored let now: () -> Date
    /// Delivery receipt work that does not persist (see `MessengerModel+Receipts`).
    @ObservationIgnored var receiptWork = ReceiptWork()
    /// The contacts seen to support delivery receipts, with the time the marker was first seen
    /// (see `receiptSupport(of:)`).
    public internal(set) var receiptSupportSeen: [Data: Date] = [:]
    /// Who may receive the owner's profile photo (Settings → Privacy → Profile Photo).
    public internal(set) var profilePhotoAudience: ProfilePhotoAudience = .contacts
    /// The owner's profile photo (the shared derivative), shown on this device whatever the
    /// audience; nil shows the initials.
    public internal(set) var ownProfilePhoto: Data?
    /// The photos accepted from peers, by destination (see `profilePhoto(for:)`).
    public internal(set) var profilePhotos: [Data: PeerProfilePhoto] = [:]
    /// Profile photo work that does not persist (see `MessengerModel+ProfilePhotos`).
    @ObservationIgnored var profileWork = ProfileWork()
    /// The owner's saved personal status and its audience (see `MessengerModel+PersonalStatus`).
    public internal(set) var ownStatus = OwnPersonalStatus()
    /// The private statuses accepted from peers, by destination (see `personalStatus(for:at:)`).
    public internal(set) var privateStatuses: [Data: PeerPersonalStatus] = [:]
    /// The public statuses heard in announces, by destination, expired ones included until the
    /// next prune (see `personalStatus(for:at:)`).
    public internal(set) var publicStatuses: [Data: PeerPersonalStatus] = [:]
    /// Personal status work that does not persist.
    @ObservationIgnored var statusWork = StatusWork()
    /// The saved contacts, as `ContactsModel` reports them; nil until it loaded them.
    @ObservationIgnored var savedContactDestinations: Set<Data>?
    /// The blocked destinations of this identity (see `MessengerModel+Blocking`).
    public internal(set) var blockedDestinations: Set<Data> = []
    /// The durable block list behind `blockedDestinations`.
    @ObservationIgnored let blockList: BlockListStore
    /// The muted conversations and when each mute ends (nil: until unmuted); see
    /// `MessengerModel+Muting`.
    public internal(set) var mutedConversations: [Data: Date?] = [:]
    /// The durable list behind `mutedConversations`.
    @ObservationIgnored let muteList: MuteListStore
    /// The unsent reports, by reported destination, kept while the app runs (see
    /// `MessengerModel+Reporting`).
    public internal(set) var reportDrafts: [Data: ReportDraft] = [:]
    /// Where the submission of each report stands, by reported destination.
    public internal(set) var reportStates: [Data: ReportSubmissionState] = [:]
    /// Sends confirmed reports; the app replaces the default, which refuses every report.
    @ObservationIgnored public var reportSubmitter: any ReportSubmitting = UnconfiguredReportSubmitter()
    /// Receives the lines the model writes to the activity log itself (BLOCK, UNBLOCK, DROP);
    /// set by `ActivityLog.attach(_:)`.
    @ObservationIgnored public var activityLineHandler: (@MainActor (String) -> Void)?
    /// Holds a background activity while short network work runs; nil does nothing. The Mac app
    /// sets it, so App Nap never delays a send, a transfer, an inbox check or a reconnect. The iOS
    /// app sets one that keeps the screen on while a lock would cut the work off.
    @ObservationIgnored public var backgroundActivity: BackgroundActivityPolicy?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// New messages saved during the current inbox check, per conversation.
    @ObservationIgnored private var syncBatch: [Data: Int] = [:]
    /// Until when a new relay is announced after a change of Prefer MagHop inboxes; nil when no
    /// change waits for one.
    @ObservationIgnored var relayChangeAnnouncedUntil: Date?
    /// The inbox check in progress, so the messages it downloads are ordered as one batch per
    /// conversation (`MessengerStore.addInbound(_:batch:)`); nil between checks.
    @ObservationIgnored var inboxCheckID: UUID?
    /// Whether the current inbox check was asked for by the user (Try again, pull to refresh or
    /// Refresh messages).
    private var syncRequestedByUser = false
    /// When the user's latest check was handed to the engine, until the engine reports a step
    /// of it: a second request meanwhile joins it instead of asking again.
    private var manualSyncDispatchedAt: Date?
    /// When the latest check the user asked for completed or failed; nil once another check
    /// starts and when the connection is lost (see `ChatsSyncStatus`).
    private var manualSyncSettledAt: Date?
    /// Whether the check in `inboxSync` was running when the connection was lost: its progress
    /// no longer counts, until the engine starts a check again (see `ChatsSyncStatus`).
    public private(set) var inboxSyncLostTransport = false
    /// Counter of the announcements, so that the same sentence can be announced twice.
    @ObservationIgnored private var announcementCount = 0
    /// Counter of the message deletions, so that each one is reported once.
    @ObservationIgnored private var deletionCount = 0
    /// Whether the engine was started and not stopped since. Observed: `canAnnounce` looks at it
    /// before the connection, so a screen drawn while the engine is stopped follows nothing else.
    public private(set) var isEngineRunning = false
    /// The servers the engine was last started or updated with.
    @ObservationIgnored private var startedServers: [ServerEndpoint]?
    /// Most destinations remembered per server in `heardOn`, as many as `heard.json` keeps.
    @ObservationIgnored private let heardCapacityPerServer = HeardPeersFile.capacityPerServer
    /// Longest time a change of `heardOn` waits before it is saved: announces arriving
    /// meanwhile are written together.
    @ObservationIgnored var heardSaveInterval: TimeInterval = 30
    /// The pending save of `heardOn`, if one is scheduled.
    @ObservationIgnored private var heardSaveTask: Task<Void, Never>?
    /// How to remove the identity from this device; nil until the app provides it.
    @ObservationIgnored private var identityRemoval: IdentityRemoval?
    /// Instant notifications of this device, told about the connection and about an identity
    /// that goes; nil without the feature (see `enableInstantNotifications(_:)`).
    public internal(set) var instantNotifications: InstantNotifications?
    /// When strangers were last forgotten (`pruneStrangers()`); nil before the first time.
    @ObservationIgnored private(set) var lastStrangerPrune: Date?
    /// Seconds between two passes that forget strangers while the app runs: hourly, checked on
    /// each announce and each return to the foreground.
    @ObservationIgnored var strangerPruneInterval: TimeInterval = 3600

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - engine: The messaging engine. The model is its only consumer of `events()`.
    ///   - store: The persistent data.
    ///   - now: The clock, replaceable in tests.
    ///   - blockList: The identity's block list; by default `blocked.json` in the store's directory.
    public init(
        engine: any MessengerEngine, store: MessengerStore, now: @escaping () -> Date = Date.init, blockList: BlockListStore? = nil
    ) {
        self.engine = engine
        self.store = store
        self.now = now
        let blocks = blockList ?? BlockListStore(file: BlockListStore.defaultFile(in: store.directory), owner: engine.ownDestination)
        self.blockList = blocks
        self.blockedDestinations = blocks.destinations
        self.muteList = MuteListStore(file: MuteListStore.defaultFile(in: store.directory), owner: engine.ownDestination)
        self.settings = store.settings
        self.peers = store.sortedPeers
        self.peersSnapshot = store.sortedPeers
        self.lastInboxSyncAt = store.lastInboxSyncAt
        self.relayChoice = store.relayChoice(for: engine.ownDestination)
        self.receiptSupportSeen = store.receiptSupport
        self.heardOn = Self.restoredHeard(store.heardPeers, servers: store.settings.servers, now: now())
        self.lastOwnAnnounceAt = store.enginePacing.flatMap { $0.identity == engine.ownDestination ? $0.lastAnnounce : nil }
        loadProfilePhotos()
        loadStatuses()
        reloadMutes()
    }

    // MARK: - Exposed state

    /// The directory of the app's data; the saved contacts sit next to it, so resetting the
    /// data also clears them.
    public var storeDirectory: URL {
        store.directory
    }

    /// Our own address: the `lxmf.delivery` destination hash peers write to.
    public var ownDestination: Data {
        engine.ownDestination
    }

    /// Largest message text, in UTF-8 bytes, that can be sent.
    public var maximumContentLength: Int {
        engine.maximumContentLength
    }

    /// Whether the user still has to complete the settings (the display name, at first launch).
    ///
    /// Where a radio can be used, having no server is a choice that was made, also after the radio was
    /// removed. Elsewhere, as after a change to an earlier version, it asks for a server.
    public var needsSetup: Bool {
        settings.servers.isEmpty && radio != nil ? !settings.hasName : !settings.isComplete
    }

    /// The connection as the screens present it (see `ConnectionPhase`).
    public var connectionPhase: ConnectionPhase {
        ConnectionPhase.classify(status: connection, hasConnected: hasConnectedToServer, lastFailure: lastConnectionFailure)
    }

    /// Sum of the unread counts of every peer.
    public var totalUnreadCount: Int {
        peers.reduce(0) { $0 + (isBlocked($1.destination) ? 0 : $1.unreadCount) }
    }

    /// The servers the engine should use: the enabled ones, or the primary server when every
    /// server is off (see `ServersModel.isActive(_:)`). None when no server is saved.
    public var engineServers: [ServerEndpoint] {
        let list = settings.servers
        guard !list.isEmpty else { return [] }
        let entries = list.hasEnabledServer ? list.enabledServers : [list.primary]
        return entries.map { ServerEndpoint(id: $0.id, endpoint: $0.endpoint) }
    }

    /// The connection of one server as the screens present it.
    public func connectionPhase(of server: UUID) -> ConnectionPhase {
        ConnectionPhase.classify(
            status: serverStatuses[server] ?? .connecting,
            hasConnected: serverHasConnected[server] ?? false,
            lastFailure: serverLastFailure[server]
        )
    }

    /// How many of the servers in use are connected now, and how many are in use.
    public var connectedServerCount: (connected: Int, total: Int) {
        let ids = engineServers.map(\.id)
        return (ids.filter { serverStatuses[$0] == .connected }.count, ids.count)
    }

    /// Peers whose announce was heard through `server` within `activePeerWindow` before `now`,
    /// most recently heard first. Only known delivery peers count: propagation nodes, unknown
    /// destinations, and our own destination are left out. Every per-server count and list
    /// (the server rows and the server details) uses this, so they always agree.
    public func activePeers(on server: UUID, now: Date) -> [StoredPeer] {
        activePeers(onAnyOf: [server], now: now)
    }

    /// The union of `activePeers(on:now:)` over `servers`: each peer once, however many of
    /// the servers heard it, most recently heard first. The Connection summary and its
    /// "Active peers" section use this, so their count is the union of the server rows.
    ///
    /// Only announces heard through a server count (`heardOn`, restored at launch with the
    /// time each was heard there); the saved last-heard time of a peer never does.
    ///
    /// - Parameters:
    ///   - servers: The servers whose announces count, by `ServerEntry.id`.
    ///   - now: The end of the active window.
    public func activePeers(onAnyOf servers: some Sequence<UUID>, now: Date) -> [StoredPeer] {
        let own = ownDestination
        var latest: [Data: Date] = [:]
        for server in servers {
            for (destination, date) in heardOn[server] ?? [:]
            where destination != own && now.timeIntervalSince(date) <= Self.activePeerWindow {
                latest[destination] = max(date, latest[destination] ?? .distantPast)
            }
        }
        return peers
            .filter { latest[$0.destination] != nil }
            .sorted { (latest[$0.destination] ?? .distantPast) > (latest[$1.destination] ?? .distantPast) }
    }

    /// When an announce of `destination` was last heard through any of `servers`, if one was
    /// (see `heardOn`).
    ///
    /// - Parameters:
    ///   - destination: The peer's destination hash.
    ///   - servers: The servers to look at, by `ServerEntry.id`.
    public func lastHeard(_ destination: Data, onAnyOf servers: some Sequence<UUID>) -> Date? {
        servers.compactMap { heardOn[$0]?[destination] }.max()
    }

    /// When an announce was last heard through `server`, if one is remembered (see `heardOn`).
    public func lastAnnounce(on server: UUID) -> Date? {
        heardOn[server]?.values.max()
    }

    /// Whether Announce now can be used: some server is connected, or our radio is on and may send.
    public var canAnnounce: Bool {
        isEngineRunning && (connection == .connected || radio?.canSend == true)
    }

    /// How recently a peer must have announced to count as active. It also bounds what
    /// `heardOn` keeps across a relaunch.
    public static let activePeerWindow: TimeInterval = 30 * 60

    /// The entries of `heard` still inside `activePeerWindow` at `now`, for the servers that
    /// are in `servers` and for our radio: what a launch restores into `heardOn`.
    ///
    /// - Parameters:
    ///   - heard: The saved destinations per server (`MessengerStore.heardPeers`).
    ///   - servers: The saved server list; entries of other servers are dropped.
    ///   - now: The end of the active window.
    static func restoredHeard(_ heard: [UUID: [Data: Date]], servers: ServerList, now: Date) -> [UUID: [Data: Date]] {
        let known = Set(servers.servers.map(\.id) + [RadioModel.route])
        return heard
            .filter { known.contains($0.key) }
            .mapValues { Self.activeEntries($0, now: now) }
            .filter { !$0.value.isEmpty }
    }

    /// The entries heard within `activePeerWindow` before `now`. Entries in the future, from a
    /// clock that moved back, are kept: they age out once the clock passes them.
    private static func activeEntries(_ heard: [Data: Date], now: Date) -> [Data: Date] {
        heard.filter { now.timeIntervalSince($0.value) <= activePeerWindow }
    }

    /// When the most recent announce of any peer was received; nil when none was heard.
    public var lastAnnounceAt: Date? {
        peers.compactMap(\.lastHeard).max()
    }

    /// The peer with the given destination, or an empty entry when it is not known.
    public func peer(_ destination: Data) -> StoredPeer {
        knownPeer(destination) ?? StoredPeer(destination: destination)
    }

    /// The known peer with the given destination, or nil, through an index of `peers` (no scan).
    public func knownPeer(_ destination: Data) -> StoredPeer? {
        // Read `peers` so a screen that asks is updated when the list changes.
        _ = peers
        return peerWithoutObserving(destination)
    }

    /// The known peer with the given destination, or nil, without observing the peer list: for
    /// values captured once, such as a screen's initial state, where reading `peers` would make
    /// the view that builds the screen re-render on every announce heard.
    public func peerWithoutObserving(_ destination: Data) -> StoredPeer? {
        let list = peersSnapshot
        let index: [Data: Int]
        if let cached = peerIndexCache {
            index = cached
        } else {
            var built: [Data: Int] = [:]
            built.reserveCapacity(list.count)
            for (position, peer) in list.enumerated() where built[peer.destination] == nil {
                built[peer.destination] = position
            }
            peerIndexCache = built
            index = built
        }
        guard let position = index[destination], position < list.count, list[position].destination == destination else {
            return nil
        }
        return list[position]
    }

    /// The messages exchanged with a peer, oldest first.
    public func messages(with destination: Data) -> [StoredMessage] {
        if let messages = conversations[destination] {
            return messages
        }
        return store.messages(with: destination)
    }

    /// The latest message exchanged with a peer, if any.
    public func lastMessage(with destination: Data) -> StoredMessage? {
        messages(with: destination).last
    }

    /// The conversations for the chat list, most recent first: peers with at least one message,
    /// optionally only those with unread messages, whose name or latest message contains `query`
    /// (ignoring case and diacritics; an empty query matches everything).
    public func chats(matching query: String = "", unreadOnly: Bool = false) -> [ChatSummary] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return peers.compactMap { peer -> ChatSummary? in
            guard peer.hasConversation, !unreadOnly || peer.unreadCount > 0, !isBlocked(peer.destination) else { return nil }
            let summary = ChatSummary(peer: peer, lastMessage: lastMessage(with: peer.destination))
            guard !term.isEmpty else { return summary }
            // Search the preview, not the raw text, so an invalidly signed body never matches.
            let fields = [peer.trimmedName ?? "", summary.lastMessage == nil ? "" : summary.preview]
            let matches = fields.contains {
                $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            return matches ? summary : nil
        }
    }

    /// Chats search in message text: the messages of every conversation whose visible text
    /// contains `query`, newest first, folded and scanned off the main thread
    /// (`MessageSearchIndex`). Blocked contacts are left out; their history is searched only
    /// from inside it. Voice transcripts are never included.
    public func searchMessages(_ query: String) async -> [MessageSearchHit] {
        let index = preparedMessageSearchIndex()
        let excluded = blockedDestinations
        return await Task.detached(priority: .userInitiated) {
            index.search(query, excluding: excluded)
        }.value
    }

    /// The search index with every conversation handed over, including those not reloaded
    /// since launch.
    func preparedMessageSearchIndex() -> MessageSearchIndex {
        for peer in peers where peer.hasConversation && !messageSearchIndex.contains(peer.destination) {
            messageSearchIndex.update(peer.destination, messages: messages(with: peer.destination))
        }
        return messageSearchIndex
    }

    /// Number of conversations with unread messages.
    public var unreadChatCount: Int {
        peers.filter { $0.hasConversation && $0.unreadCount > 0 && !isBlocked($0.destination) }.count
    }

    /// The unsent text of a conversation.
    public func draft(for destination: Data) -> String {
        drafts[destination] ?? ""
    }

    /// Keeps the unsent text of a conversation while the app runs.
    public func setDraft(_ text: String, for destination: Data) {
        drafts[destination] = text.isEmpty ? nil : text
    }

    // MARK: - Contact reachability

    /// Whether an established, usable direct link to the contact is open now.
    public func isDirectLinkOpen(_ destination: Data) -> Bool {
        openDirectLinks.contains(destination)
    }

    /// The newest time the engine may have learned a path to `destination`: an announce heard
    /// through any server while the app runs, a path that came with a stored announce, or the contact's
    /// last-heard time. Screens that show the cached path read it again whenever this changes.
    public func lastPathEvidence(_ destination: Data) -> Date? {
        let heard = heardOn.values.compactMap { $0[destination] }.max()
        return [heard, pathsFound[destination], lastHeard(destination)].compactMap { $0 }.max()
    }

    /// The newest attributable observation of a contact: its latest valid announce or a
    /// received message with a valid signature (see `ContactEvidence`). Outgoing messages,
    /// paths, and relay download times never count.
    public func lastHeard(_ destination: Data) -> Date? {
        ContactEvidence.lastHeard(announce: peer(destination).lastHeard, inbound: lastInboundObservation(destination))
    }

    /// The status under the contact's name at `now`: Connected, or its last-heard tier.
    public func activity(of destination: Data, now: Date) -> ContactActivity {
        ContactActivity(isLinkOpen: isDirectLinkOpen(destination), lastHeard: lastHeard(destination), now: now)
    }

    /// Brings the open direct links in line with the engine, and lets the screens re-evaluate
    /// their last-heard tiers. Called when the app returns to the foreground. Reads the engine's
    /// state only: no packet is sent.
    public func reconcileReachability() async {
        reachabilityRefreshedAt = now()
        guard isEngineRunning, let engine = engine as? any ContactReachabilityReporting else {
            openDirectLinks = []
            return
        }
        let links = await engine.openDirectLinks()
        if links != openDirectLinks {
            openDirectLinks = links
        }
    }

    /// The cached path to a contact, read from the engine's path table without any network
    /// traffic; `.unavailable` when the engine does not report paths or is not running.
    public func deliveryPath(to destination: Data) async -> DeliveryPathLookup {
        guard isEngineRunning, let engine = engine as? any ContactReachabilityReporting else { return .unavailable }
        return await engine.deliveryPath(to: destination)
    }

    /// The newest inbound-message observation of a contact, cached per loaded conversation.
    func lastInboundObservation(_ destination: Data) -> Date? {
        if let cached = inboundEvidence[destination] {
            return cached
        }
        let observed = ContactEvidence.lastInbound(in: messages(with: destination))
        if conversations[destination] != nil {
            inboundEvidence[destination] = .some(observed)
        }
        return observed
    }

    // MARK: - Lifecycle

    /// Starts consuming the engine's events and, when the settings are complete and the user
    /// did not disconnect, starts the engine. Calling it again does nothing.
    public func launch() async {
        guard eventTask == nil, identityDeletion.isIdentityActive else { return }
        // Messages whose 24-hour window ended while the app was closed fail now; the others are
        // handed to the engine again when it starts.
        _ = store.resumeOutbound(now: now(), hasRadio: radio != nil)
        pruneStrangers()
        // Unchecked messages with no bytes left to check (stored by earlier versions, expired or
        // dropped) can never be verified, whether or not the sender's key is known: they show
        // "Couldn’t verify message" right away.
        if engine is any SenderKeyWaitPersisting {
            store.endSignatureChecks(from: nil)
        }
        saveNow()
        reloadAll()
        let events = engine.events()
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
        // Only after the events have their one reader: this waits, and a second call must do nothing.
        if let videoTools {
            PickedVideo.removeLeftovers()
            await videoTools.preparer.removeLeftovers()
            checkRemainingVideos()
        }
        // The messages that were sent before their photo or video was ready.
        resumePreparations()
        await startEngineIfReady()
        expireWithoutEngine()
    }

    /// Called when the app returns to the foreground: restarts the engine when it should be
    /// running but is not connected (the system usually closes sockets in the background), or
    /// checks the relay for messages that arrived meanwhile when it is connected.
    ///
    /// The scene becomes active often (Control Center, notifications, the app switcher), so
    /// this never overrides the engine's own pacing: while the engine waits for a retry that is
    /// still ahead, it is left to it (a restart would reset the delay and reconnect at once,
    /// which turned a server that closes connections into a loop of about 1,700 connections an
    /// hour), and the check for messages is an automatic one, paced by the engine, when it
    /// supports `PacedInboxChecking`. "Retry now" (`retryConnection()`) still connects at once.
    ///
    /// A server refused because local network access is off is the exception: the user may come
    /// back from the system alert or from Settings, so it is tried again now. The system refuses
    /// such an attempt by itself, without reaching the server.
    public func sceneDidBecomeActive() async {
        pruneStrangersIfDue()
        expirePreparations()
        resumeInterruptedVideos()
        expireWithoutEngine()
        restartServerGrace()
        await reconcileReachability()
        guard isEngineRunning, settings.isComplete, settings.connectionEnabled else { return }
        for server in engineServers where connectionPhase(of: server.id) == .localNetworkDenied {
            await retryServer(server.id)
        }
        // They have their one attempt: an overdue retry of theirs must not start everything again.
        if case .waitingToReconnect(_, let reason) = connection, ConnectionPhase.isLocalNetworkDenial(reason) { return }
        switch connection {
        case .connected:
            // In Off no relay is checked.
            guard usesRelays else { return }
            if let engine = engine as? any PacedInboxChecking {
                await engine.checkForMessagesIfDue()
            } else {
                await engine.checkForMessages()
            }
        case .connecting:
            return
        case .waitingToReconnect(let retryAt, _) where retryAt > now():
            return
        case .disconnected, .waitingToReconnect:
            await startEngine()
        }
    }

    /// Whether a server keeps closing the connection right after accepting it, without sending
    /// anything: it accepts TCP connections but refuses this client, for example because it
    /// blocks or limits our address. The engine then waits up to
    /// `EngineConfiguration.refusedReconnectMaximumDelay` between attempts. The screens can
    /// show it as "The server keeps closing the connection" (`ConnectionPhase.shortReason`).
    public func isRefusedByServer(_ id: UUID) -> Bool {
        serverStatuses[id]?.isRefusedByServer ?? false
    }

    /// Whether every server the engine uses is refusing the client (see `isRefusedByServer`).
    public var isRefusedByEveryServer: Bool {
        let servers = engineServers
        return !servers.isEmpty && servers.allSatisfy { isRefusedByServer($0.id) }
    }

    /// How long a request of the user waits for the engine's first step before a new request
    /// asks the engine again.
    static let manualSyncDispatchTimeout: TimeInterval = 15

    /// Checks the relay for messages now, on request of the user: Try again in Chats, pull to
    /// refresh, and the Refresh messages VoiceOver action share it. An empty result shows and
    /// announces "Up to date" once.
    ///
    /// The engine is asked only while connected, and never twice for one check: a request while
    /// a check runs (also an automatic one, or the lookup of the chosen relay) or while the
    /// previous request waits for the engine joins it, and its result counts as the user's.
    /// Nothing else is scheduled: no reconnect, no announce, no queued check while disconnected.
    /// The engine keeps the current relay choice. The call returns once the check is handed
    /// over; the inbox events report its progress and completion.
    ///
    /// - Returns: Whether the check was started, joined, or not asked for while disconnected or
    ///   with relay selection Off.
    @discardableResult
    public func retryInboxSync() async -> InboxRefreshRequest {
        guard usesRelays else { return .disabled }
        guard connection == .connected else { return .offline }
        syncRequestedByUser = true
        let time = now()
        if inboxSync.isActive {
            return .joined
        }
        if let dispatched = manualSyncDispatchedAt, time.timeIntervalSince(dispatched) < Self.manualSyncDispatchTimeout,
           time >= dispatched {
            return .joined
        }
        manualSyncDispatchedAt = time
        await engine.checkForMessages()
        return .started
    }

    /// What is known about a check the user asked for, for the status under Chats.
    var manualInboxCheck: ChatsSyncStatus.ManualCheck {
        ChatsSyncStatus.ManualCheck(
            pendingUntil: manualSyncDispatchedAt?.addingTimeInterval(Self.manualSyncDispatchTimeout),
            ownsRunningCheck: syncRequestedByUser, settledAt: manualSyncSettledAt
        )
    }

    /// Whether Chats offers Refresh messages and pull to refresh starts a check: while connected,
    /// and not with relay selection Off.
    public var canRefreshInbox: Bool {
        connection == .connected && usesRelays
    }

    /// Called when the app moves to the background: writes pending changes, the peers heard
    /// per server included.
    public func sceneDidEnterBackground() {
        saveHeardPeers()
    }

    /// Called when the app is about to end: writes pending changes, the peers heard per server
    /// included.
    public func appWillTerminate() {
        saveHeardPeers()
    }

    // MARK: - Settings and connection

    /// Validates and saves the settings of a form, then brings the engine in line:
    /// - not running yet (for example right after the first-launch setup): starts it;
    /// - endpoint changed: restarts it (it announces the name when it connects);
    /// - only the display name changed: updates the name and announces it at once when the
    ///   engine supports `DisplayNameUpdating`, otherwise restarts it.
    ///
    /// - Returns: false when the form is not valid; nothing is saved then.
    @discardableResult
    public func apply(_ form: SettingsForm) async -> Bool {
        guard let updated = form.settings(basedOn: settings) else { return false }
        let previous = settings
        settings = updated
        store.updateSettings(updated)
        saveNow()

        guard usesServers else {
            // The name was all that was missing for a radio alone.
            if !isEngineRunning {
                await startEngineIfReady()
                return true
            }
            // Our radio alone tells the new name too.
            if updated.displayName != previous.displayName, let engine = engine as? any DisplayNameUpdating {
                await engine.setDisplayName(updated.displayName)
                await engine.announce()
            }
            return true
        }
        if !isEngineRunning {
            await startEngine()
            return true
        }
        if updated.servers != previous.servers {
            await updateEngineServers()
        }
        if updated.displayName != previous.displayName {
            if let engine = engine as? any DisplayNameUpdating {
                await engine.setDisplayName(updated.displayName)
                await engine.announce()
            } else {
                await startEngine()
            }
        }
        return true
    }

    /// Saves that there is no server, for a first setup that ends with a radio. Nothing else changes, and
    /// a server with an address stays.
    func leaveFirstServerOut() {
        guard !settings.servers.isEmpty, !hasSavedServer else { return }
        settings.servers = .none
        settings.connectionEnabled = true
        store.updateSettings(settings)
        saveNow()
    }

    /// Saves a new server list and brings the running engine in line without a restart: new
    /// servers connect, removed or turned-off ones close, and the others keep their
    /// connections. Without any server left, our radio goes on alone. The first server after none
    /// connects at once.
    public func updateServers(_ list: ServerList) async {
        guard list != settings.servers else { return }
        let hadNone = settings.servers.isEmpty
        settings.servers = list
        // A disconnection was about the servers that are gone.
        if list.isEmpty { settings.connectionEnabled = true }
        store.updateSettings(settings)
        saveNow()
        if list.isEmpty {
            noteNewServers([])
            await leaveServers()
        } else if usesServers {
            if isEngineRunning {
                await updateEngineServers()
            } else if hadNone {
                await startEngine()
            }
        }
    }

    /// Moves a server to a position of the server lists and saves the order. Only the display
    /// changes: the engine is not told, and `settings.servers` keeps its order.
    ///
    /// - Returns: false when nothing moved (see `ServerDisplayOrder.move(_:to:in:)`).
    @discardableResult
    public func moveServer(_ id: UUID, to position: Int) -> Bool {
        var updated = settings
        guard updated.serverOrder.move(id, to: position, in: updated.servers) else { return false }
        settings = updated
        store.updateSettings(updated)
        saveNow()
        return true
    }

    /// Hands the engine the current servers when they changed.
    private func updateEngineServers() async {
        let servers = engineServers
        guard servers != startedServers else { return }
        noteNewServers(servers)
        await engine.updateServers(servers)
    }

    /// Records the servers handed to the engine. When the primary server changed, its first
    /// failed attempt is not a lost connection.
    private func noteNewServers(_ servers: [ServerEndpoint]) {
        guard startedServers != servers else { return }
        if startedServers?.first?.endpoint != servers.first?.endpoint {
            hasConnectedToServer = false
            lastConnectionFailure = nil
        }
        forgetServers(notIn: servers, changedFrom: startedServers ?? [])
        startedServers = servers
    }

    /// Drops the per-server state of servers no longer used, and of servers whose address
    /// changed (their first attempt is not a lost connection).
    private func forgetServers(notIn servers: [ServerEndpoint], changedFrom previous: [ServerEndpoint]) {
        var forgotHeard = false
        for old in previous {
            let current = servers.first { $0.id == old.id }
            guard current?.endpoint != old.endpoint else { continue }
            serverHasConnected[old.id] = nil
            serverLastFailure[old.id] = nil
            if current == nil {
                serverStatuses[old.id] = nil
                if heardOn.removeValue(forKey: old.id) != nil {
                    forgotHeard = true
                }
            }
        }
        if forgotHeard {
            // The user removed or turned off a server: its peers leave the saved file at once.
            saveHeardPeers()
        }
    }

    /// Sends our announce now on every connected server (Announce now). Refused while no
    /// server is connected, and merged into a request still being handed to the engine.
    ///
    /// - Returns: true when the request went to the engine; the receipt "Announce requested."
    ///   is then announced once. It does not change the last announce, peer counts, or
    ///   contact evidence.
    @discardableResult
    public func announceNow() async -> Bool {
        guard canAnnounce else { return false }
        guard !isAnnouncing else { return false }
        isAnnouncing = true
        defer { isAnnouncing = false }
        await engine.announce()
        announceReceiptAt = now()
        announce(Self.announceReceipt)
        return true
    }

    /// How long the receipt of Announce now stays on screen, in seconds.
    public static let announceReceiptDuration: TimeInterval = 4

    /// Whether the receipt of Announce now is on screen at `now`.
    public func showsAnnounceReceipt(now: Date) -> Bool {
        guard let at = announceReceiptAt else { return false }
        return now.timeIntervalSince(at) < Self.announceReceiptDuration
    }

    /// The receipt shown and spoken after Announce now.
    public static let announceReceipt = "Announce requested."

    /// Connects to the node and keeps connecting at later launches.
    public func connect() async {
        if !settings.connectionEnabled {
            settings.connectionEnabled = true
            store.updateSettings(settings)
            saveNow()
        }
        guard settings.isComplete else {
            // Without a server there is only our radio, which goes on by itself.
            if !isEngineRunning { await startEngineIfReady() }
            return
        }
        await startEngine()
    }

    /// Connects again now, without waiting for the engine's next retry ("Retry now",
    /// "Try again"). Turns the connection on when the user had turned it off.
    public func retryConnection() async {
        if !settings.connectionEnabled {
            await connect()
            return
        }
        guard settings.isComplete else { return }
        // The user overrides the pauses that protect the address: one attempt per server.
        await (engine as? any PauseOverriding)?.retryPausedServersNow()
        await startEngine()
    }

    /// "Retry now" on one server: gives that server one attempt now, past its pause or block
    /// when it has one, without touching the other servers or restarting the engine. A second
    /// request while the attempt runs is ignored (`retryingServers`), so taps in a row cannot
    /// cause several short sessions toward the hub. An engine without per-server retries
    /// falls back to `retryConnection()`.
    ///
    /// - Parameter id: The server's `ServerEntry.id`.
    public func retryServer(_ id: UUID) async {
        guard settings.connectionEnabled, settings.isComplete, !retryingServers.contains(id),
              engineServers.contains(where: { $0.id == id }) else { return }
        retryingServers.insert(id)
        startedServerRetries.remove(id)
        serverRetryTimeouts[id]?.cancel()
        let timeout = serverRetryTimeout
        serverRetryTimeouts[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.finishServerRetry(id)
        }
        if isEngineRunning, let engine = engine as? any PauseOverriding {
            if !(await engine.retryServerNow(id)) {
                finishServerRetry(id)
            }
        } else {
            await retryConnection()
        }
    }

    /// Gives a server one attempt past its pause or block, if it has one, as the user turned it
    /// on; a server that is not paused is left to its schedule. Does nothing with an engine
    /// that has no pauses to override.
    ///
    /// - Parameter id: The server's `ServerEntry.id`.
    public func grantAttemptIfPaused(_ id: UUID) async {
        guard isEngineRunning, let engine = engine as? any PauseOverriding else { return }
        await engine.grantAttemptIfPaused(id)
    }

    /// Ends the "Retry now" of a server: its button is available again.
    private func finishServerRetry(_ id: UUID) {
        retryingServers.remove(id)
        startedServerRetries.remove(id)
        serverRetryTimeouts.removeValue(forKey: id)?.cancel()
    }

    /// Ends every running server retry (disconnect, reset).
    private func finishAllServerRetries() {
        for id in retryingServers {
            finishServerRetry(id)
        }
    }

    /// Follows a running server retry through the server's statuses: it ends when the attempt
    /// connects, or fails after it was seen connecting. A wait reported before the attempt
    /// started belongs to the earlier schedule and is ignored.
    private func trackServerRetry(_ id: UUID, status: ConnectionStatus) {
        guard retryingServers.contains(id) else { return }
        switch status {
        case .connecting:
            startedServerRetries.insert(id)
        case .connected, .disconnected:
            finishServerRetry(id)
        case .waitingToReconnect:
            if startedServerRetries.contains(id) {
                finishServerRetry(id)
            }
        }
    }

    /// Records that the local network explanation was shown, so it is not shown again.
    public func markLocalNetworkRationaleShown() {
        guard !settings.localNetworkRationaleShown else { return }
        settings.localNetworkRationaleShown = true
        store.updateSettings(settings)
        saveNow()
    }

    /// Whether connecting to the endpoint of `form` should first explain the local network
    /// permission: the host is on the local network and the explanation was not shown before.
    /// Only for the Mac: on iPhone and iPad the system asks by itself during the connection.
    public func needsLocalNetworkRationale(for form: SettingsForm) -> Bool {
        form.isLocalNetworkHost && !settings.localNetworkRationaleShown
    }

    /// Disconnects from the node and stays disconnected at later launches, until `connect()`.
    public func disconnect() async {
        guard !settings.servers.isEmpty else { return }
        if settings.connectionEnabled {
            settings.connectionEnabled = false
            store.updateSettings(settings)
            saveNow()
        }
        await leaveServers()
    }

    /// Closes the connections to the servers. The engine goes on for our radio, and stops without one.
    private func leaveServers() async {
        lastConnectionFailure = nil
        if runsWithoutServers, isEngineRunning {
            // Our radio goes on: only the servers go.
            await engine.updateServers([])
            guard !usesServers else { return }
        } else {
            isEngineRunning = false
            await engine.stop()
            // Connected again while the engine was stopping: the state is that of the new run.
            guard !isEngineRunning else { return }
        }
        connection = .disconnected
        serverStatuses = [:]
        finishAllServerRetries()
        openDirectLinks = []
        expireWithoutEngine()
    }

    // MARK: - Conversations

    /// Marks a conversation as on screen: its messages are read, and stay read as they arrive.
    /// A conversation opened at a search result keeps its later messages unread until the
    /// reader reaches the end (`readConversationToEnd(with:)`).
    public func openConversation(with destination: Data) {
        openConversationViews[destination, default: 0] += 1
        showConversation(destination)
    }

    /// Makes `destination` the conversation on screen and marks it read, unless it was opened
    /// at a search result.
    private func showConversation(_ destination: Data) {
        activeConversation = destination
        if !partiallyReadConversations.contains(destination) {
            store.markRead(destination)
        }
        reloadPeers()
        reloadConversation(destination)
        scheduleSave()
        checkVideosAgain(from: destination)
    }

    /// Opens a conversation at a message found by Chats search (`mvp-csJump` board): only that
    /// message and the earlier ones count as read. Unread messages after it, which the reader
    /// skipped over, stay unread, as do messages arriving before the reader reaches the end.
    ///
    /// - Parameters:
    ///   - destination: The conversation's peer.
    ///   - messageID: The message the conversation opens at. When it no longer exists,
    ///     nothing is marked read.
    public func openConversation(with destination: Data, at messageID: UUID) {
        openConversationViews[destination, default: 0] += 1
        activeConversation = destination
        partiallyReadConversations.insert(destination)
        let messages = store.messages(with: destination)
        if let index = messages.firstIndex(where: { $0.id == messageID }) {
            let unreadAfter = messages[(index + 1)...].filter { $0.direction == .inbound }.count
            store.markRead(destination, keepingUnread: unreadAfter)
        }
        reloadPeers()
        reloadConversation(destination)
        scheduleSave()
    }

    /// Called when the reader of a conversation opened at a search result reaches its end:
    /// every message is read from now on, and new ones stay read as they arrive.
    public func readConversationToEnd(with destination: Data) {
        guard partiallyReadConversations.remove(destination) != nil else { return }
        if activeConversation == destination {
            showConversation(destination)
        }
    }

    /// Marks a conversation as no longer on screen, once every view that opened it closed it.
    ///
    /// A view can appear again before its previous copy disappears (the Mac split view builds
    /// the conversation twice at launch); that late close must not leave the conversation on
    /// screen counted as closed, or its new messages would stay unread.
    public func closeConversation(with destination: Data) {
        let remaining = (openConversationViews[destination] ?? 1) - 1
        if remaining > 0 {
            openConversationViews[destination] = remaining
            return
        }
        openConversationViews[destination] = nil
        if activeConversation == destination {
            activeConversation = nil
        }
        partiallyReadConversations.remove(destination)
    }

    /// Sends a text message exactly as written. The message is stored first, then handed to
    /// the engine.
    ///
    /// - Returns: false when the text is blank or too long; nothing is sent then.
    @discardableResult
    public func send(_ text: String, to destination: Data) async -> Bool {
        let draft = MessageDraft(text: text, limit: maximumContentLength)
        guard draft.canSend, destination.count == 16, !isBlocked(destination) else { return false }
        // The draft's reply target, checked again now: a source that disappeared stops the send.
        let reference = takeReplyReference(for: destination)
        guard !reference.stop else { return false }
        let id = UUID()
        let sentAt = now()
        let stored = store.addOutbound(
            id: id, to: destination, text: draft.text, at: sentAt, reply: reference.reply, requestsReceipt: receiptChoiceOfNewMessages
        )
        finishReply(for: destination)
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        noteStatusConversation(with: destination)
        await dispatchOutbound(stored, resuming: false)
        expireWithoutEngine()
        return true
    }

    /// Sends a message that failed, expired, or was stopped again (Try again). The same message,
    /// with its original text and send time, goes back to the engine with a new 24-hour window
    /// from now.
    ///
    /// - Parameter byRadio: The answer to `radioFileQuestion(retrying:)`; nil when nothing was asked.
    /// - Returns: false when the message is unknown or cannot be retried.
    @discardableResult
    public func retry(messageID: UUID, byRadio: Bool? = nil) async -> Bool {
        if let stored = store.outboundMessage(id: messageID), stored.hasAttachments, !canResendAttachments(of: stored) {
            return false
        }
        if let stored = store.outboundMessage(id: messageID), isBlocked(stored.peer) {
            return false
        }
        guard let message = store.resetForRetry(id: messageID, radioChoice: radioChoice(byRadio: byRadio), now: now()) else { return false }
        saveNow()
        reloadConversation(message.peer)
        outboundTransfers[messageID] = nil
        outboundAttempts[messageID] = nil
        if message.isAwaitingPreparation {
            prepareAgain(message)
            return true
        }
        guard isEngineRunning else {
            expireWithoutEngine()
            return true
        }
        await prepareReceiptChoice(for: message)
        await (engine as? LXMFMessengerEngine)?.renewRadioAttempts(of: messageID, to: message.peer)
        // The same message, its attachments and its reply reference.
        await dispatchOutbound(message, resuming: false)
        return true
    }

    /// Stops the attempts of a message still being sent (Stop sending). The message stays in
    /// the conversation as "Not delivered: Sending stopped." and can be tried again.
    ///
    /// - Returns: false when the message is unknown or has nothing to stop.
    @discardableResult
    public func stopSending(messageID: UUID) async -> Bool {
        guard let message = store.markStopped(id: messageID) else { return false }
        outboundAttempts[messageID] = nil
        saveNow()
        reloadConversation(message.peer)
        // The engine never heard of a message whose photo or video is not ready.
        if message.isAwaitingPreparation {
            endPreparation(of: messageID)
            return true
        }
        await stopEngineSending(id: messageID)
        return true
    }

    /// Removes a failed, expired, or stopped message from this device (Delete for me), after
    /// the user confirmed. Eligibility is checked again on the stored message at this moment:
    /// when a retry or delivery evidence changed its state meanwhile, the message stays and
    /// its current receipt shows. The conversation file is written before success is reported;
    /// then "Message deleted." is announced once, `lastDeletion` names the message to focus,
    /// and the engine's pending attempts for it are cancelled. Later engine reports for the
    /// message are ignored. Nothing is recalled from the network.
    ///
    /// - Parameter messageID: The stable id of the message.
    /// - Returns: Whether the message was deleted, kept, or could not be deleted.
    @discardableResult
    public func deleteMessage(messageID: UUID) async -> MessageDeletionResult {
        guard identityDeletion.isIdentityActive, let current = store.outboundMessage(id: messageID) else {
            return .kept
        }
        // The message to focus afterwards: the next surviving one, else the previous one.
        let thread = store.messages(with: current.peer)
        let focus = thread.firstIndex { $0.id == messageID }.flatMap { index -> UUID? in
            if index + 1 < thread.count { return thread[index + 1].id }
            return index > 0 ? thread[index - 1].id : nil
        }
        let removed: StoredMessage?
        do {
            removed = try store.deleteOutbound(id: messageID) { $0.isLocallyDeletable }
        } catch {
            storageError = "Could not save data: \(error.localizedDescription)"
            reloadConversation(current.peer)
            return .failed
        }
        guard let removed else {
            reloadConversation(current.peer)
            return .kept
        }
        endPreparation(of: messageID)
        saveNow()
        reloadPeers()
        reloadConversation(removed.peer)
        deletionCount += 1
        lastDeletion = MessageDeletion(sequence: deletionCount, messageID: removed.id, peer: removed.peer, focusMessageID: focus)
        announce(LocalMessageDeletion.announcement)
        await stopEngineSending(id: messageID)
        return .deleted
    }

    /// The actions a message offers in its context menu, its VoiceOver actions, and Message
    /// info, in order (see `MessageAction`).
    public func actions(for message: StoredMessage, isRevealed: Bool = false) -> [MessageAction] {
        MessageAction.actions(for: message, isRevealed: isRevealed)
    }

    /// The message with this id in the conversation with `destination`, if it is stored.
    public func message(_ id: UUID, with destination: Data) -> StoredMessage? {
        messages(with: destination).first { $0.id == id }
    }

    /// What the latest check for messages has to say at `now` (see `InboxSyncLine`).
    public func inboxSyncLine(now: Date) -> InboxSyncLine {
        InboxSyncLine.make(progress: inboxSync, lastSuccess: lastInboxSyncAt, now: now)
    }

    // MARK: - Identity

    /// The public contact card of the current identity ("Show my code").
    public var contactCard: ContactCardPresentation {
        ContactCardPresentation(name: settings.displayName, destination: ownDestination)
    }

    /// When the current identity last announced on any server, as the engine reported it
    /// (`MessengerEvent.pacing`), also in earlier launches; nil when no announce is recorded.
    public private(set) var lastOwnAnnounceAt: Date?

    /// What is known about the first announce of the current identity: announced once the
    /// engine reported an announce, pending when the data was created with the identity and
    /// none is recorded, unknown for data of earlier versions, which did not record announces.
    public var firstAnnounce: FirstAnnounceEvidence {
        if lastOwnAnnounceAt != nil {
            return .announced
        }
        return store.isAnnounceHistoryComplete ? .pending : .unknown
    }

    /// The note under the contact card: offline, first announce pending, both, or none.
    public var contactCardNotice: ContactCardNotice? {
        ContactCardNotice(isOnline: connection == .connected, firstAnnounce: firstAnnounce)
    }

    /// Whether "Delete identity…" can be offered: the app provided how to remove the identity.
    public var canDeleteIdentity: Bool {
        identityRemoval != nil
    }

    /// Provides how to remove the identity (its key storage and data directory). The app calls
    /// it once after creating the model; without it, `deleteIdentity()` does nothing.
    public func enableIdentityDeletion(_ removal: IdentityRemoval) {
        identityRemoval = removal
    }

    /// Deletes the identity from this device after the user confirmed it.
    ///
    /// Writes pending changes, stops the engine and ignores its later events, then removes the
    /// private key and every file of the identity (see `IdentityRemoval`). On success the model
    /// forgets the identity's data and reports `.deleted`; it must not be used further: the app
    /// builds a new model when the user chooses "Set up MagHop". On failure the identity is
    /// intact, the engine is started again when it was running, and the state is `.failed`
    /// until `dismissDeletionFailure()`. A request while a deletion runs, or after one
    /// succeeded, is ignored.
    ///
    /// - Returns: Whether the identity was deleted.
    @discardableResult
    public func deleteIdentity() async -> Bool {
        let isDeleted = await removeIdentity(failure: .failed, finished: .deleted) { removal, settings in
            try removal.remove(keeping: settings)
        }
        if isDeleted { instantNotifications?.useNoIdentity() }
        return isDeleted
    }

    /// Replaces the identity with an imported one after the user confirmed it, through the
    /// deletion path (`IdentityRemoval.replace(with:keeping:)`): the old identity's key and data
    /// go, the new key is installed, all or nothing.
    ///
    /// On success the model reports `.replaced` and must not be used further: the app builds a
    /// new model for the new identity. On failure the old identity is intact, the engine is
    /// started again when it was running, and the state goes back to `.idle` (the import screen
    /// explains the failure). Ignored while a deletion runs or after one succeeded.
    ///
    /// - Returns: Whether the identity was replaced.
    @discardableResult
    public func replaceIdentity(with replacement: Identity) async -> Bool {
        let address = replacement.destinationHash(for: .lxmfDelivery)
        guard address != ownDestination else { return false }
        let isReplaced = await removeIdentity(failure: .idle, finished: .replaced) { removal, settings in
            try removal.replace(with: replacement, keeping: settings)
        }
        if isReplaced { instantNotifications?.useIdentity(address) }
        return isReplaced
    }

    /// The shared path of deletion and replacement: writes pending changes, stops the engine and
    /// ignores its later events, runs `operation`, then forgets the old identity's data.
    ///
    /// - Parameters:
    ///   - failure: The state after `operation` failed.
    ///   - finished: The state after it succeeded.
    /// - Returns: Whether `operation` succeeded.
    private func removeIdentity(
        failure: IdentityDeletionState,
        finished: IdentityDeletionState,
        operation: (IdentityRemoval, AppSettings) throws -> Void
    ) async -> Bool {
        guard identityDeletion.isIdentityActive, let removal = identityRemoval else { return false }
        let wasRunning = isEngineRunning
        saveNow()
        identityDeletion = .deleting
        flushTask?.cancel()
        flushTask = nil
        heardSaveTask?.cancel()
        heardSaveTask = nil
        isEngineRunning = false
        endAllPreparations()
        if let backgroundActivity, backgroundActivity.scope == .cutOffByLock {
            // The events of the stop are ignored from here on, so no end would arrive.
            backgroundActivity.endAll()
        }
        await engine.stop()
        connection = .disconnected

        do {
            try operation(removal, settings)
        } catch {
            identityDeletion = failure
            resumePreparations()
            if wasRunning {
                await startEngine()
            }
            return false
        }

        await (engine as? LXMFMessengerEngine)?.retireRadio()
        radioStore?.forgetIdentity()
        eventTask?.cancel()
        eventTask = nil
        settings = IdentityRemoval.settingsKept(from: settings)
        replacePeers([])
        conversations = [:]
        messageSearchIndex.removeAll()
        messagesRevision &+= 1
        drafts = [:]
        for destination in Array(videoDrafts.keys) { removeVideo(for: destination) }
        videoWork.sentChoices = [:]
        attachmentDrafts = [:]
        activeConversation = nil
        openConversationViews = [:]
        partiallyReadConversations = []
        relay = nil
        inboxSync = .idle
        lastInboxSyncAt = nil
        inboxFailure = nil
        inboxBatchSettledAt = nil
        syncRequestedByUser = false
        manualSyncDispatchedAt = nil
        manualSyncSettledAt = nil
        syncBatch = [:]
        hasConnectedToServer = false
        lastConnectionFailure = nil
        serverStatuses = [:]
        finishAllServerRetries()
        serverHasConnected = [:]
        serverLastFailure = [:]
        heardOn = [:]
        pathsFound = [:]
        announceReceiptAt = nil
        profileWork.flushTask?.cancel()
        profileWork = ProfileWork()
        profilePhotos = [:]
        ownProfilePhoto = nil
        statusWork.flushTask?.cancel()
        statusWork = StatusWork()
        ownStatus = OwnPersonalStatus()
        privateStatuses = [:]
        publicStatuses = [:]
        savedContactDestinations = nil
        ContactsModel.discardShared(for: self)
        identityDeletion = finished
        return true
    }

    /// Leaves the "Couldn't delete identity" screen ("Back to Settings"). Another attempt needs
    /// a new confirmation.
    public func dismissDeletionFailure() {
        if identityDeletion == .failed {
            identityDeletion = .idle
        }
    }

    // MARK: - Events

    /// Whether the work an engine event reports may keep the screen of an iPhone or iPad on: the
    /// sending of a chat message, but not of what the app sends by itself (receipts, statuses,
    /// profile photos), and a transfer to us unless its sender is blocked.
    public func mayKeepScreenOn(_ event: MessengerEvent) -> Bool {
        switch event {
        case .outbound(let id, _): store.outboundMessage(id: id) != nil
        case .inboundTransfer(let transfer): !(transfer.sender.map { isBlocked($0) } ?? false)
        default: true
        }
    }

    /// Tells the engine to stop sending a message; its work no longer keeps the screen on.
    func stopEngineSending(id: UUID) async {
        backgroundActivity?.sendingStopped(id)
        await engine.stopSending(id: id)
    }

    /// Applies one engine event to the store and the exposed state. Events that arrive while
    /// the identity is being deleted, or after, are ignored.
    public func handle(_ event: MessengerEvent) {
        guard identityDeletion.isIdentityActive else { return }
        backgroundActivity?.observe(event)
        if dropsBlockedEvent(event) {
            return
        }
        if handleReactionEvent(event) || handleStatusEvent(event) || handleProfileEvent(event) || handleReceiptEvent(event)
            || handleRelayChoiceEvent(event) {
            return
        }
        switch event {
        case .outboundMessage, .deliveryReceipt, .profileMessage, .statusMessage, .olderPublicStatus, .statusClearAnnounced,
             .relayActivity, .reaction:
            break
        case .connection(let reported):
            // A report about a server that was just removed may still arrive.
            let status = settings.servers.isEmpty ? .disconnected : reported
            connection = status
            if status != .connected {
                // No server is connected: every link died with its connection. A check the
                // user asked for ends without reporting success.
                openDirectLinks = []
                releaseManualSync()
                inboxSyncLostTransport = inboxSync.isActive
                inboxBatchSettledAt = nil
                if inboxFailure == .failed(.interrupted) { inboxFailure = nil }
            }
            switch status {
            case .connected:
                endRadioDecisions()
                hasConnectedToServer = true
                lastConnectionFailure = nil
                shareContactPathNeeds()
            case .waitingToReconnect(_, let reason) where !ConnectionStatus.isPublicHubDelayReason(reason):
                lastConnectionFailure = reason
            case .waitingToReconnect, .connecting, .disconnected:
                break
            }
        case .serverStatus(let id, let status):
            guard !settings.servers.isEmpty else { break }
            serverStatuses[id] = status
            trackServerRetry(id, status: status)
            switch status {
            case .connected:
                serverHasConnected[id] = true
                serverLastFailure[id] = nil
            case .waitingToReconnect(_, let reason) where !ConnectionStatus.isPublicHubDelayReason(reason):
                // A public hub that waits on purpose has not failed: its last failure stays.
                serverLastFailure[id] = reason
            case .waitingToReconnect, .connecting, .disconnected:
                break
            }
        case .heard(let destination, let server, let at):
            var heard = heardOn[server] ?? [:]
            // A stored announce can be older than the last one heard here.
            let isOlder = heard[destination].map { at < $0 && $0 <= now() } ?? false
            if !isOlder { heard[destination] = at }
            if heard.count > heardCapacityPerServer, let oldest = heard.min(by: { $0.value < $1.value })?.key {
                heard[oldest] = nil
            }
            heardOn[server] = heard
            scheduleHeardSave()
        case .pathFound(let destination, let at):
            pathsFound[destination] = at
            if pathsFound.count > heardCapacityPerServer, let oldest = pathsFound.min(by: { $0.value < $1.value })?.key {
                pathsFound[oldest] = nil
            }
        case .peer(let announcement):
            if store.recordAnnouncement(announcement) != nil {
                reloadPeers()
                scheduleSave()
            }
            endUnverifiableSignatureChecks(from: [announcement.destination])
            pruneStrangersIfDue()
        case .received(let inbound):
            let isOnScreen = activeConversation == inbound.source && !partiallyReadConversations.contains(inbound.source)
            if inbound.route == .propagated {
                // The node deletes it only once it is written (or was kept already).
                unconfirmedInbox.append(inbound.messageHash)
            }
            if let stored = storeInbound(inbound, read: isOnScreen) {
                checkVideo(of: stored)
                if inbound.route == .propagated {
                    syncBatch[inbound.source, default: 0] += 1
                }
                saveNow()
                reloadPeers()
                reloadConversation(inbound.source)
                transcribeIfAutomatic(stored)
            } else if inbound.route == .propagated {
                saveNow()
            }
        case .signatureUpdated(let messageHash, let signature):
            if let message = store.updateSignature(messageHash: messageHash, signature: signature) {
                saveNow()
                reloadConversation(message.peer)
                transcribeIfAutomatic(message)
            }
        case .outbound(let id, let reported):
            let status = namingRadioExpiry(namingMissedRadioChoice(withoutRelayFailure(reported), of: id), of: id)
            settleOutboundAttempt(id: id, status: status)
            noteSentByServer(id, status: status)
            if let message = store.updateOutbound(id: id, status: status) {
                settleOutboundTransfer(id: id, status: status)
                saveNow()
                reloadConversation(message.peer)
            }
        case .outboundAttempt(let id, let at):
            if let message = store.recordAttempt(id: id, at: at) {
                scheduleSave()
                reloadConversation(message.peer)
            }
        case .outboundSchedule(let id, let state):
            guard outboundAttempts[id] != state, store.outboundMessage(id: id) != nil else { return }
            outboundAttempts[id] = state
            if state == .waitingForContact { noteUnansweredByRadio() }
        case .propagationNode(let node):
            if store.recordRelay(node) != nil {
                scheduleSave()
            }
        case .relay(let selection):
            takeSelectedRelay(selection)
        case .inboxSync(let state):
            // What a check reported before relay selection turned Off is over.
            guard usesRelays else { return }
            handleInboxSync(state)
        case .directLink(let destination, let isOpen):
            if isOpen {
                openDirectLinks.insert(destination)
            } else {
                openDirectLinks.remove(destination)
            }
        case .outboundRoute(let id, let route):
            if let message = store.recordOutboundRoute(id: id, route: route) {
                scheduleSave()
                reloadConversation(message.peer)
            }
        case .outboundTransfer(let id, let state):
            handleOutboundTransfer(id: id, state: state)
        case .inboundTransfer(let transfer):
            handleInboundTransfer(transfer)
        case .messagesAwaitingKey(let change):
            store.applyAwaitingKeyChange(change, at: now()) { self.isBlocked($0) }
            // A message that left the set without a verdict (expired, dropped) never gets one.
            let ended = store.endSignatureChecks(from: nil, messageHashes: Set(change.removed))
            saveNow()
            for peer in ended {
                reloadConversation(peer)
            }
        case .relayCopies(let change):
            store.applyRelayCopiesChange(change, at: now())
            saveNow()
        case .pacing(let pacing):
            guard pacing.identity == engine.ownDestination else { return }
            let announced = pacing.lastAnnounce != lastOwnAnnounceAt
            store.updateEnginePacing(pacing)
            lastOwnAnnounceAt = pacing.lastAnnounce
            // An announce is saved at once: a relaunch right after it must not announce again.
            if announced {
                saveNow()
            } else {
                scheduleSave()
            }
        }
    }

    /// Applies a step of the inbox check: progress, then one summary of what was saved.
    private func handleInboxSync(_ state: InboxSyncState) {
        // The engine took over the user's request, if there was one.
        manualSyncDispatchedAt = nil
        switch state {
        case .checking, .lookingForRelay:
            manualSyncSettledAt = nil
            inboxBatchSettledAt = nil
            // A check that goes on right after it was cut off: there is nothing to recover from.
            if let inboxFailedAt, abs(now().timeIntervalSince(inboxFailedAt)) < InboxSyncLine.checkingDelay {
                inboxFailure = nil
            }
            inboxSyncLostTransport = false
        case .downloading, .transferring:
            break
        case .finished, .failed, .relayUnreachable:
            manualSyncSettledAt = syncRequestedByUser ? now() : nil
        }
        switch state {
        case .checking:
            if !inboxSync.isActive {
                syncBatch = [:]
                inboxCheckID = UUID()
            }
            let started = now()
            inboxSync = .checking(since: started)
        case .lookingForRelay(let until):
            syncBatch = [:]
            inboxCheckID = UUID()
            if case .lookingForRelay(let since, _) = inboxSync {
                inboxSync = .lookingForRelay(since: since, until: until)
            } else {
                inboxSync = .lookingForRelay(since: now(), until: until)
            }
        case .downloading(let completed, let total):
            // Between two transfers nothing is known of the next one.
            inboxSync = .downloading(completed: completed, total: total)
        case .transferring(let completed, let total, _, let fraction):
            // The count stays per message; only the ring moves with the transfer in flight.
            inboxSync = .downloading(completed: completed, total: total, transfer: fraction)
        case .finished(let at, _):
            // Count what the store saved, after its duplicate check, not what the engine sent.
            let messages = syncBatch.values.reduce(0, +)
            let chats = syncBatch.values.filter { $0 > 0 }.count
            syncBatch = [:]
            inboxCheckID = nil
            store.recordInboxSync(at: at)
            lastInboxSyncAt = at
            saveNow()
            inboxSync = .finished(at: at, newMessages: messages, chats: chats)
            inboxFailure = nil
            inboxBatchSettledAt = messages > 0 && connection == .connected && !inboxSyncLostTransport ? at : nil
            if messages > 0 {
                announce(InboxSyncLine.summaryText(messages: messages, chats: chats) + ".")
            } else if syncRequestedByUser {
                announce(InboxSyncLine.upToDateAnnouncement)
            }
            syncRequestedByUser = false
        case .failed(.relayNotFound):
            // The time of the lookup is shown, so every Try again visibly refreshes the callout.
            syncBatch = [:]
            inboxCheckID = nil
            syncRequestedByUser = false
            inboxSync = .relayNotFound(at: now())
            noteInboxFailure()
            announce(InboxSyncLine.relayNotFoundAnnouncement)
        case .failed(let failure):
            syncBatch = [:]
            inboxCheckID = nil
            syncRequestedByUser = false
            inboxSync = .failed(failure)
            noteInboxFailure()
            announce(InboxSyncLine.failureTitle(failure) + ".")
        case .relayUnreachable(let retryAt):
            syncBatch = [:]
            inboxCheckID = nil
            let wasReported: Bool
            if case .relayUnreachable = inboxSync { wasReported = true } else { wasReported = false }
            inboxSync = .relayUnreachable(retryAt: retryAt)
            noteInboxFailure()
            // Automatic retries that fail again stay quiet; a new failure or the user's own
            // retry is announced once.
            if !wasReported || syncRequestedByUser {
                announce(InboxSyncLine.unreachableTitle + ".")
            }
            syncRequestedByUser = false
        }
    }

    /// Keeps the failure in `inboxSync` for the recovery callout of Chats, except a download cut
    /// off by the lost connection.
    private func noteInboxFailure() {
        inboxFailedAt = now()
        inboxFailure = inboxSync == .failed(.interrupted) && connection != .connected ? nil : inboxSync
    }

    /// Forgets the check for messages and its status in Chats, when relay selection turns Off. The
    /// messages it already saved stay.
    func clearInboxSync() {
        releaseManualSync()
        syncBatch = [:]
        inboxCheckID = nil
        inboxFailure = nil
        inboxBatchSettledAt = nil
        inboxSync = .idle
    }

    /// Forgets the user's request for a check, when the connection or the engine stops: its
    /// eventual result is no longer reported as theirs.
    private func releaseManualSync() {
        syncRequestedByUser = false
        manualSyncDispatchedAt = nil
        manualSyncSettledAt = nil
    }

    /// Publishes a sentence for VoiceOver.
    func announce(_ text: String) {
        announcementCount += 1
        announcement = ModelAnnouncement(id: announcementCount, text: text)
    }

    /// Until when the engine's sockets must stay open (see `BackgroundWorkHost`); nil with an
    /// engine that does not hold its sockets.
    public func connectionsHeldUntil() async -> Date? {
        await (engine as? any SessionHolding)?.connectionsHeldUntil()
    }

    /// Writes pending changes now; does nothing once a deletion of the identity started.
    public func saveNow() {
        flushTask?.cancel()
        flushTask = nil
        // The files of a deleted identity are never written again.
        guard identityDeletion.isIdentityActive else { return }
        do {
            try store.flush()
            storageError = nil
            confirmStoredInbox()
        } catch {
            storageError = "Could not save data: \(error.localizedDescription)"
        }
    }

    /// Tells the engine that the messages received from a propagation node since the last
    /// confirmation are written, so the node may delete them (`InboxStorageConfirming`). Call
    /// it only after a successful write.
    private func confirmStoredInbox() {
        guard !unconfirmedInbox.isEmpty else { return }
        let hashes = unconfirmedInbox
        unconfirmedInbox = []
        guard let engine = engine as? any InboxStorageConfirming else { return }
        Task {
            await engine.confirmInboxStored(messageHashes: hashes)
        }
    }

    // MARK: - Private

    /// Starts the engine when the settings are complete and the user did not disconnect.
    private func startEngineIfReady() async {
        guard canRunInBackground else { return }
        await startEngine()
    }

    /// Whether a TCP server is saved, connected or not: neither an empty list, nor the one without an
    /// address that the first setup starts with. A Wi-Fi bridge to a radio is none.
    var hasSavedServer: Bool { settings.hasSavedServer }

    /// Whether the app connects to servers: some are saved, and the user did not disconnect them.
    var usesServers: Bool {
        settings.connectionEnabled && !settings.servers.isEmpty
    }

    /// Whether a radio is in use and the servers are not, because the user disconnected them or saved
    /// none: the engine then runs for the radio alone.
    var runsWithoutServers: Bool {
        !usesServers && radio?.isInUse == true
    }

    /// Starts the engine for a radio that was just chosen, or stops it when the only way into the
    /// network was forgotten.
    private func radioChoiceChanged() async {
        await shareKnownContacts()
        guard !usesServers else { return }
        if runsWithoutServers {
            if !isEngineRunning { await startEngineIfReady() }
        } else if isEngineRunning {
            await leaveServers()
        }
    }

    /// Starts, or restarts, the engine with the current settings and the known peers.
    private func startEngine() async {
        guard identityDeletion.isIdentityActive else { return }
        let servers = runsWithoutServers ? [] : engineServers
        // What is known about the servers stays while they are disconnected.
        if !runsWithoutServers { noteNewServers(servers) }
        isEngineRunning = true
        // Until the engine reports, the connection is on its way: `sceneDidBecomeActive()` right
        // after `launch()` must not take the stale `.disconnected` for a dead socket and start
        // the engine again, which closed the first connection a few milliseconds after the
        // server accepted it (one "fast flap" of the user's address on a Python backbone).
        if connection == .disconnected, !servers.isEmpty {
            connection = .connecting
        }
        await shareKnownContacts()
        // Downloaded messages stay on the relay until they are written (`confirmStoredInbox`).
        await (engine as? any InboxStorageConfirming)?.requireInboxStorageConfirmation()
        if !isPacingRestored, let engine = engine as? any PacingPersisting {
            isPacingRestored = true
            if let pacing = store.enginePacing {
                await engine.restorePacing(pacing)
            }
        }
        // The block list applies before the engine accepts anything.
        await applyBlockListToEngine()
        // After the block list, so that messages of blocked senders are not put back.
        if !isAwaitingKeyRestored, let engine = engine as? any SenderKeyWaitPersisting {
            isAwaitingKeyRestored = true
            let saved = store.messagesAwaitingKey(at: now())
            if !saved.isEmpty {
                await engine.restoreMessagesAwaitingKey(saved)
            }
        }
        if !areRelayCopiesRestored, let engine = engine as? any RelayCopyPersisting {
            areRelayCopiesRestored = true
            let saved = store.relayCopies(at: now())
            if !saved.isEmpty {
                await engine.restoreRelayCopies(saved)
            }
        }
        await prepareReceiptsForStart()
        await pushRelayChoice()
        // Profile messages wait until the engine started and the pending ones went back.
        profileWork.isResumed = false
        await prepareProfilesForStart()
        statusWork.isResumed = false
        await prepareStatusesForStart()
        await (engine as? any LastHeardRestoring)?.restoreLastHeard(store.lastHeardTimes)
        await engine.start(
            servers: servers,
            displayName: settings.displayName,
            knownPeers: store.knownAnnouncePackets
        )
        await resumePendingMessages()
        await resumeReceipts()
        await resumeProfiles()
        await resumeStatuses()
    }

    /// Hands the engine the messages still inside their retry window: after a launch, or after
    /// the engine was stopped. Messages whose window ended fail with their latest reason. The
    /// engine ignores messages it is already sending.
    ///
    /// An engine that supports `PacingPersisting` gets them with `resume` and their last
    /// attempt, so that a resume or a relaunch keeps their retry pacing instead of sending a
    /// path request and a transmission for each of them at once.
    private func resumePendingMessages() async {
        expirePreparations()
        let pending = store.resumeOutbound(now: now(), hasRadio: radio != nil)
        saveNow()
        reloadAll()
        let pacing = engine as? any PacingPersisting
        for message in pending {
            // A message queued before its recipient was blocked is never sent.
            if isBlocked(message.peer) {
                if store.markStopped(id: message.id) != nil {
                    saveNow()
                    reloadConversation(message.peer)
                }
                continue
            }
            if message.hasAttachments || message.reply != nil || message.sharedContact != nil {
                await dispatchOutbound(message, resuming: true)
                continue
            }
            if let pacing {
                await pacing.resume(
                    id: message.id, to: message.peer, content: message.text, sentAt: message.date,
                    retryUntil: message.retryDeadline, lastAttemptAt: message.lastAttemptAt
                )
            } else {
                await engine.send(
                    id: message.id, to: message.peer, content: message.text, sentAt: message.date, retryUntil: message.retryDeadline
                )
            }
        }
        await resumePendingReactions()
    }

    /// Writes pending changes in a moment, so that bursts of announces cause one write.
    func scheduleSave() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.flushTask = nil
            await self.saveDeferringPeers()
        }
    }

    /// Writes pending changes like `saveNow()`, but encodes and writes `peers.json`, the
    /// largest file (about 3 MB with 5000 peers), on the store's background queue, so a burst
    /// of announces does not stall the main actor. `saveNow()`, used at the flush points, waits
    /// for that write and retries it when it failed.
    func saveDeferringPeers() async {
        flushTask?.cancel()
        flushTask = nil
        guard identityDeletion.isIdentityActive else { return }
        do {
            try store.flush(includingPeers: false)
            storageError = nil
            confirmStoredInbox()
        } catch {
            storageError = "Could not save data: \(error.localizedDescription)"
        }
        // Queued before the next suspension, so a later `saveNow()` waits for it.
        guard let peersWrite = store.startPeersWrite(), let error = await peersWrite.finish() else { return }
        storageError = "Could not save data: \(error.localizedDescription)"
    }

    /// Saves `heardOn` within `heardSaveInterval`, unless a save is already scheduled, so that
    /// a burst of announces causes one write of `heard.json`.
    private func scheduleHeardSave() {
        guard heardSaveTask == nil else { return }
        let delay = heardSaveInterval
        heardSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.heardSaveTask = nil
            self.saveHeardPeers()
        }
    }

    /// Hands the store the entries of `heardOn` still inside `activePeerWindow` and writes
    /// every pending change now; does nothing once a deletion of the identity started.
    func saveHeardPeers() {
        heardSaveTask?.cancel()
        heardSaveTask = nil
        guard identityDeletion.isIdentityActive else { return }
        let current = now()
        store.updateHeardPeers(heardOn.mapValues { Self.activeEntries($0, now: current) })
        saveNow()
    }

    /// Forgets the peers heard more than `StoreLimits.strangerRetention` ago (one day) that are
    /// neither saved contacts nor in a conversation (see
    /// `MessengerStore.pruneStrangers(now:)`). The saved contacts are loaded first, so a
    /// contact is never taken for a stranger. Runs at launch and then hourly.
    func pruneStrangers() {
        let current = now()
        lastStrangerPrune = current
        guard identityDeletion.isIdentityActive else { return }
        store.updateProtectedPeers(savedContacts.union(blockedDestinations))
        if !store.pruneStrangers(now: current).isEmpty {
            reloadPeers()
            scheduleSave()
        }
    }

    /// Runs `pruneStrangers()` when `strangerPruneInterval` passed since the last pass, or the
    /// clock moved back before it.
    func pruneStrangersIfDue() {
        let current = now()
        if let last = lastStrangerPrune {
            let elapsed = current.timeIntervalSince(last)
            guard elapsed >= strangerPruneInterval || elapsed < 0 else { return }
        }
        pruneStrangers()
    }

    /// Copies the peer list from the store.
    func reloadPeers() {
        replacePeers(store.sortedPeers)
    }

    /// Replaces the peer list and drops the caches derived from it.
    private func replacePeers(_ updated: [StoredPeer]) {
        peers = updated
        peersSnapshot = updated
        peerIndexCache = nil
        peersRevision &+= 1
    }

    /// Copies one conversation from the store.
    func reloadConversation(_ destination: Data) {
        let messages = store.messages(with: destination)
        conversations[destination] = messages
        messageSearchIndex.update(destination, messages: messages)
        messagesRevision &+= 1
        inboundEvidence[destination] = nil
        reloadReactions(destination)
    }

    /// Copies the peers and every conversation from the store.
    private func reloadAll() {
        reloadPeers()
        conversations = [:]
        inboundEvidence = [:]
        let withMessages = peers.filter(\.hasConversation).map(\.destination)
        messageSearchIndex.retain(only: Set(withMessages))
        for destination in withMessages {
            reloadConversation(destination)
        }
        // Fold the texts now, off the main thread, so the first Chats search only scans.
        let index = messageSearchIndex
        Task.detached(priority: .utility) {
            index.prepare()
        }
    }

    // MARK: Background refresh and notifications

    /// How recently a message waiting for a path or a delivery proof must have been attempted
    /// to count as work in flight (see `hasOutboundWorkInFlight(at:)`).
    public static let recentAttemptWindow: TimeInterval = 120

    /// Whether the app is in the foreground (active or briefly inactive). The app sets it; no
    /// notification is shown while it is true, and background work leaves the engine running.
    @ObservationIgnored public var isInForeground = false
    /// How many views have a conversation open (`openConversation`) and did not close it yet.
    @ObservationIgnored private var openConversationViews: [Data: Int] = [:]
    /// The conversation a tapped notification asked to open. The screens open it, then call
    /// `clearRequestedConversation()`.
    public private(set) var requestedConversation: Data?
    /// Whether the engine was stopped by `suspendEngineForBackground()` and not started since.
    /// `appDidBecomeActive()` or the next background work starts it again.
    @ObservationIgnored public private(set) var isEngineSuspendedForBackground = false

    @ObservationIgnored private var notifier: (any MessageNotifying)?
    @ObservationIgnored private var notificationSenderName: ((Data) -> String?)?
    @ObservationIgnored private var notificationPreview: (() -> NotificationPreview)?
    @ObservationIgnored private var messageSentHandler: (() -> Void)?
    /// Unread count and latest message of every peer, as last seen by the notifications.
    @ObservationIgnored private var notificationSnapshot: [Data: (unread: Int, lastMessage: UUID?)] = [:]
    /// The badge count last set.
    @ObservationIgnored private var notifiedBadgeCount: Int?
    /// The conversation that was on screen when the app moved to the background.
    @ObservationIgnored private var conversationHiddenInBackground: Data?
    /// Whether `suspendEngineForBackground()` is stopping the engine right now.
    @ObservationIgnored private var isSuspendingEngine = false
    /// Whether the saved pacing state was handed to the engine in this launch.
    @ObservationIgnored private var isPacingRestored = false
    /// Stops showing "Waiting for sender identity" on the unchecked messages of `sources` whose
    /// sender just announced but whose bytes are no longer kept for the check (received before
    /// they were kept, or dropped): the announce can never verify them. Messages that still wait
    /// get their verdict from the engine right after the announce.
    private func endUnverifiableSignatureChecks(from sources: Set<Data>) {
        guard engine is any SenderKeyWaitPersisting else { return }
        let ended = store.endSignatureChecks(from: sources)
        guard !ended.isEmpty else { return }
        scheduleSave()
        for peer in ended {
            reloadConversation(peer)
        }
    }

    /// Whether the saved messages waiting for their sender's key went back to the engine
    /// in this launch (`SenderKeyWaitPersisting`).
    @ObservationIgnored private var isAwaitingKeyRestored = false
    /// Whether the saved copies for the MagHop inbox went back to the engine in this launch
    /// (`RelayCopyPersisting`).
    @ObservationIgnored private var areRelayCopiesRestored = false
    /// Hashes of messages received from a propagation node and not yet confirmed written to
    /// the engine (`InboxStorageConfirming`): confirmed after the next successful write.
    @ObservationIgnored private var unconfirmedInbox: [Data] = []
    /// Whether public hubs were closed because the app left the foreground.
    @ObservationIgnored private var isPublicHubAccessClosedForBackground = false
    /// The latest change of the public-hub access handed to the engine; each change waits for
    /// the previous one, so they reach the engine in order.
    @ObservationIgnored private var publicHubAccessTask: Task<Void, Never>?

    /// Tells an engine that supports `PublicHubPacing` when public hubs may connect. Returns the
    /// task of the change, to await it when it must arrive before the next step.
    @discardableResult
    private func requestPublicHubAccess(_ access: PublicHubAccess) -> Task<Void, Never> {
        guard let engine = engine as? any PublicHubPacing else { return Task {} }
        let previous = publicHubAccessTask
        let task = Task {
            await previous?.value
            await engine.setPublicHubAccess(access)
        }
        publicHubAccessTask = task
        return task
    }

    /// Whether the settings are complete and the user did not turn the connection off, so
    /// background work can connect. A chosen radio is a connection too.
    public var canRunInBackground: Bool {
        settings.isComplete && usesServers || settings.hasName && runsWithoutServers
    }

    /// Whether a background refresh has a server to connect to.
    public var canRefreshInBackground: Bool {
        settings.isComplete && usesServers
    }

    /// Whether an outgoing message is being attempted at `now`: while connected, a message
    /// queued, preparing its stamp, or uploading to a relay, or one waiting for a path or a
    /// delivery proof that was attempted within `recentAttemptWindow`. Messages waiting for the
    /// engine's next retry, stored on a relay, or finished do not count. A sent message whose
    /// photo or video is being prepared counts also without a connection; one that waits for an
    /// answer does not.
    public func hasOutboundWorkInFlight(at now: Date) -> Bool {
        if isPreparingMessages { return true }
        guard connection == .connected else { return false }
        for peer in peers where peer.hasConversation {
            for message in messages(with: peer.destination) where message.direction == .outbound && !message.isAwaitingPreparation {
                switch message.delivery {
                case .queued?, .preparing?, .sendingToRelay?:
                    return true
                case .waitingForPath?, .sent?:
                    let attempt = message.lastAttemptAt ?? message.date
                    if now.timeIntervalSince(attempt) <= Self.recentAttemptWindow {
                        return true
                    }
                default:
                    continue
                }
            }
        }
        return false
    }

    /// Starts the engine for background work, unless the settings do not allow it. With
    /// `restart`, or when it is not running, the engine is started (again); its pending
    /// messages are handed back to it.
    public func startEngineForBackgroundWork(restart: Bool) async {
        await startEngineForBackgroundWork(restart: restart, sessionsHeldUntil: nil)
    }

    /// Starts the engine for background work (see `startEngineForBackgroundWork(restart:)`).
    /// Unless the app is in the foreground, public hubs connect only while a socket opened then
    /// can stay open until `sessionsHeldUntil`, the end of the background task; with nil they
    /// do not connect (see `PublicHubAccess`).
    public func startEngineForBackgroundWork(restart: Bool, sessionsHeldUntil: Date?) async {
        guard canRunInBackground else { return }
        if !isInForeground {
            isPublicHubAccessClosedForBackground = true
            await requestPublicHubAccess(sessionsHeldUntil.map { .heldUntil($0) } ?? .closed).value
        }
        isEngineSuspendedForBackground = false
        guard restart || !isEngineRunning else { return }
        // The previous state may be stale (a socket that died while the app was suspended).
        if !runsWithoutServers { connection = .connecting }
        await startEngine()
    }

    /// Stops the engine cleanly before the app is suspended, without changing the settings.
    ///
    /// The engine hands the messages still inside their window back as queued; they are saved
    /// and resumed by the next start. `appDidBecomeActive()` starts the engine again (only it:
    /// `isEngineRunning` is false meanwhile, so `sceneDidBecomeActive()` leaves it alone). A
    /// check for messages cut short by the stop is not reported as a failure: the next start
    /// checks again.
    public func suspendEngineForBackground() async {
        guard isEngineRunning, !isEngineSuspendedForBackground else { return }
        let checkWasRunning = inboxSync.isActive
        isEngineRunning = false
        isEngineSuspendedForBackground = true
        isSuspendingEngine = true
        defer { isSuspendingEngine = false }
        await engine.stop()
        // Let the events of the stop (messages set aside, the disconnection) arrive.
        for _ in 0..<25 where connection != .disconnected {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        // Started again meanwhile: the state is that of the new run.
        guard !isEngineRunning else { return }
        connection = .disconnected
        openDirectLinks = []
        // The pacing state is saved before the app is suspended: it may never run again.
        if let engine = engine as? any PacingPersisting {
            let pacing = await engine.currentPacing()
            if pacing.identity == engine.ownDestination {
                store.updateEnginePacing(pacing)
                lastOwnAnnounceAt = pacing.lastAnnounce
            }
        }
        releaseManualSync()
        if checkWasRunning || inboxSync == .failed(.interrupted) {
            inboxSync = .idle
        }
        if inboxFailure == .failed(.interrupted) { inboxFailure = nil }
        saveNow()
    }

    /// Called when the app moves to the background: notifications are shown from now on, and
    /// the open conversation stops marking new messages as read until the app is active again.
    public func appDidEnterBackground() {
        isInForeground = false
        videoWork.backgroundVisits += 1
        // A socket opened from now on could be cut by the system ending the app: public hubs
        // wait for the foreground (or a background task that can hold the socket).
        isPublicHubAccessClosedForBackground = true
        requestPublicHubAccess(.closed)
        hideConversationOnScreen()
        uncountRunningVideoChecks()
        saveHeardPeers()
    }

    /// The conversation on screen is out of sight (the app went to the background, or on the
    /// Mac another app became active): its new messages stay unread until
    /// `showConversationOnScreenAgain()`.
    public func hideConversationOnScreen() {
        isInForeground = false
        if let destination = activeConversation {
            conversationHiddenInBackground = destination
            activeConversation = nil
        }
        shareContactPathNeeds()
    }

    /// The conversation hidden by `hideConversationOnScreen()` is in sight again: it counts as
    /// open, so what arrived meanwhile is read, and alerts stop.
    public func showConversationOnScreenAgain() {
        isInForeground = true
        if let destination = conversationHiddenInBackground {
            conversationHiddenInBackground = nil
            if activeConversation == nil {
                showConversation(destination)
            }
        }
        checkVideosAgain()
        shareContactPathNeeds()
        updateNotifications()
    }

    /// Called when the app becomes active: no more notifications, the conversation that was on
    /// screen counts as open again (its new messages are read), and an engine suspended by
    /// background work starts again.
    public func appDidBecomeActive() async {
        isInForeground = true
        if isPublicHubAccessClosedForBackground {
            // A return to the foreground starts the delay of public hubs again.
            isPublicHubAccessClosedForBackground = false
            await requestPublicHubAccess(.afterDelay).value
        }
        showConversationOnScreenAgain()
        guard isEngineSuspendedForBackground else { return }
        // A start while the engine is still stopping would be undone by the end of the stop.
        for _ in 0..<100 where isSuspendingEngine {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard isEngineSuspendedForBackground else { return }
        isEngineSuspendedForBackground = false
        guard !isEngineRunning, canRunInBackground else { return }
        // Seen by `sceneDidBecomeActive()`, which then does not start the engine a second time.
        if !runsWithoutServers { connection = .connecting }
        await startEngine()
    }

    /// Asks the screens to open the conversation with `destination` (a tapped notification).
    public func requestConversation(_ destination: Data) {
        guard destination.count == 16 else { return }
        requestedConversation = destination
    }

    /// Clears the request once the screens opened the conversation.
    public func clearRequestedConversation() {
        requestedConversation = nil
    }

    /// Shows notifications for messages received while the app is not in the foreground, keeps
    /// the badge at the unread count, and reports every message the user sends.
    ///
    /// - Parameters:
    ///   - notifier: Shows the notifications and the badge.
    ///   - senderName: The name shown for a sender, or nil when it has none; by default the
    ///     announced name.
    ///   - preview: The device's Notification previews choice, read for each alert; by default
    ///     Name and message.
    ///   - onMessageSent: Called after the user sent a message (for the permission prompt).
    public func enableNotifications(
        _ notifier: any MessageNotifying,
        senderName: ((Data) -> String?)? = nil,
        preview: (() -> NotificationPreview)? = nil,
        onMessageSent: (() -> Void)? = nil
    ) {
        let isFirst = self.notifier == nil
        self.notifier = notifier
        notificationSenderName = senderName
        notificationPreview = preview
        messageSentHandler = onMessageSent
        // Tolerates a duplicate peer record (the first wins) instead of trapping.
        notificationSnapshot = Dictionary(peers.map {
            ($0.destination, (unread: $0.unreadCount, lastMessage: lastMessage(with: $0.destination)?.id))
        }, uniquingKeysWith: { first, _ in first })
        notifiedBadgeCount = nil
        updateNotifications()
        if isFirst {
            trackPeersForNotifications()
        }
    }

    /// The notifier, for the quiet alerts of reactions (see `MessengerModel+Reactions`) and the alert
    /// of MagHop's server.
    var reactionNotifier: (any MessageNotifying)? {
        notifier
    }

    /// The name a reaction alert shows for `peer`, as for message alerts, and the status of a direct
    /// attempt in Message info; nil when it has none.
    func reactionSenderName(_ peer: Data) -> String? {
        notificationSenderName?(peer) ?? self.peer(peer).trimmedName
    }

    /// The device's Notification previews choice, read for each reaction alert.
    var reactionNotificationPreview: NotificationPreview {
        notificationPreview?() ?? .default
    }

    /// Calls `updateNotifications()` after every change of the peer list (new messages, read
    /// conversations), for as long as the model lives.
    private func trackPeersForNotifications() {
        withObservationTracking {
            _ = peers
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateNotifications()
                self.trackPeersForNotifications()
            }
        }
    }

    /// Compares the peers with the last snapshot: notifies new unread messages when the app is
    /// not in the foreground, removes the notification of a chat that was read, reports a
    /// message the user sent, and updates the badge.
    func updateNotifications() {
        guard let notifier else { return }
        var snapshot: [Data: (unread: Int, lastMessage: UUID?)] = [:]
        var sentMessage = false
        for peer in peers {
            let previous = notificationSnapshot[peer.destination]
            let last = lastMessage(with: peer.destination)
            snapshot[peer.destination] = (unread: peer.unreadCount, lastMessage: last?.id)
            // A new latest message that we wrote a moment ago was just sent by the user.
            if let last, last.id != previous?.lastMessage, last.direction == .outbound,
               abs(now().timeIntervalSince(last.date)) < 60 {
                sentMessage = true
            }
            let previousUnread = previous?.unread ?? 0
            if peer.unreadCount > previousUnread, !isInForeground, !isBlocked(peer.destination), !isMuted(peer.destination),
               let message = latestInbound(from: peer.destination) {
                let name = notificationSenderName?(peer.destination) ?? peer.trimmedName
                notifier.deliver(MessageNotification(
                    message: message,
                    senderName: name,
                    badge: badgeUnreadCount,
                    preview: notificationPreview?() ?? .default
                ))
            } else if peer.unreadCount == 0, previousUnread > 0 {
                notifier.removeDelivered(for: peer.destination)
            }
        }
        notificationSnapshot = snapshot
        let badge = badgeUnreadCount
        if badge != notifiedBadgeCount {
            notifiedBadgeCount = badge
            notifier.setBadgeCount(badge)
        }
        if sentMessage {
            messageSentHandler?()
        }
    }

    /// The received message of a conversation that arrived last; of messages received at the
    /// same time, the later one in the conversation.
    private func latestInbound(from destination: Data) -> StoredMessage? {
        var latest: StoredMessage?
        for message in messages(with: destination) where message.direction == .inbound {
            let arrival = message.receivedAt ?? message.date
            if let current = latest, arrival < (current.receivedAt ?? current.date) {
                continue
            }
            latest = message
        }
        return latest
    }
}
