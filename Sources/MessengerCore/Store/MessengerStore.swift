// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the store keeps besides settings, peers, and messages.
struct StoreMeta: Codable, Equatable, Sendable {
    /// When the latest check for messages on a propagation node completed.
    var lastInboxSyncAt: Date?
    /// Whether the store was created with the identity, so every announce of the identity was
    /// recorded (`MessengerStore.enginePacing`). Nil for data from earlier versions.
    var announceHistoryComplete: Bool?
}

/// The app's persistent data: settings, peers, propagation nodes, conversations, and the hashes
/// of received messages, kept as small JSON files in one directory.
///
/// Every file is written atomically (a temporary file renamed over the old one), so a crash
/// never leaves a half-written file. Changes are kept in memory and written by `flush()`;
/// the caller decides when (the app model flushes messages at once and batches announces).
///
/// The store is not thread-safe: use it from one actor (the app uses the main actor).
/// A file that cannot be decoded is moved aside (`*.corrupt`) and the store starts without it.
public final class MessengerStore {
    /// Length of a destination hash.
    private static let destinationLength = 16

    /// The directory that holds the files.
    public let directory: URL
    /// The limits that keep the data bounded.
    public let limits: StoreLimits

    /// The saved settings.
    public private(set) var settings: AppSettings

    private var peersByDestination: [Data: StoredPeer] = [:]
    /// The peers in display order (`PeerOrdering`), kept in step with `peersByDestination` by
    /// `storePeer(_:)` and `removePeers(_:)`, so that an announce moves one peer instead of
    /// sorting all of them again; nil until `sortedPeers` is first read.
    private var sortedPeerCache: [StoredPeer]?
    /// The serial queue that writes `peers.json`, so a write handed off by
    /// `startPeersWrite()` and a later `flush()` reach the disk in order.
    private let peersWriter = DispatchQueue(label: "MessengerStore.peers", qos: .utility)
    /// Failures of the writes started by `startPeersWrite()`, read back by `flush()`.
    private let peersWriteState = PeersWriteState()
    /// Destinations never forgotten although they have no conversation: the saved contacts
    /// (see `updateProtectedPeers(_:)`).
    public private(set) var protectedPeers: Set<Data> = []
    private var conversations: [Data: [StoredMessage]] = [:]
    /// Outbound message id to peer, to apply status updates.
    private var outboundIndex: [UUID: Data] = [:]
    /// Inbound message hash to peer, to apply signature updates.
    private var inboundIndex: [Data: Data] = [:]
    /// Hashes of received messages, oldest first, to drop duplicates across launches.
    private var seenHashes: [Data] = []
    private var seenHashSet: Set<Data> = []
    private var relaysByDestination: [Data: StoredRelay] = [:]
    private var meta = StoreMeta()
    /// The engine's pacing state, saved in `pacing.json`.
    public private(set) var enginePacing: EnginePacing?
    /// Delivery receipt bookkeeping, saved in `receipts.json` (see `MessengerStore+Receipts`).
    var receiptLedger = ReceiptLedger()
    /// Whether `receiptLedger.introducedAt` was set at this launch and is not written yet.
    var receiptsIntroductionUnsaved = false
    /// Whether `receiptLedger` changed since it was written.
    var receiptsDirty = false
    /// Profile photo bookkeeping, saved in `profiles.json` (see `MessengerStore+Profiles`).
    var profileLedger = ProfileLedger()
    /// Whether `profileLedger` changed since it was written.
    var profilesDirty = false
    /// Whether `profileLedger.introducedAt` was set at this launch and is not written yet.
    var profilesIntroductionUnsaved = false
    /// Personal status bookkeeping, saved in `statuses.json` (see `MessengerStore+Statuses`).
    var statusLedger = StatusLedger()
    /// Whether `statusLedger` changed since it was written.
    var statusesDirty = false
    /// Whether `statusLedger.introducedAt` was set at this launch and is not written yet.
    var statusesIntroductionUnsaved = false
    /// Reactions to messages (`reactions.json`, see `MessengerStore+Reactions`).
    var reactionLedger = ReactionLedger()
    /// Whether `reactionLedger` changed since the last flush.
    var reactionsDirty = false
    /// When each destination was last heard through each server, by `ServerEntry.id`, saved in
    /// `heard.json` (see `MessengerStore+HeardPeers`).
    public internal(set) var heardPeers: [UUID: [Data: Date]] = [:]
    /// Whether `heardPeers` changed since it was written.
    var heardPeersDirty = false
    /// The owner's choice of relay, saved in `relay-choice.json` (see `MessengerStore+RelayChoice`).
    var relayChoiceRecord: RelayChoiceRecord?
    /// Whether `relayChoiceRecord` changed since it was written.
    var relayChoiceDirty = false
    /// The messages that wait for their sender's key, by message hash, saved in `awaiting-key/`
    /// (see `MessengerStore+AwaitingKey`).
    var awaitingKey: [Data: MessageAwaitingKey] = [:]
    /// Saved messages not written yet.
    var awaitingKeyWrites: Set<Data> = []
    /// Forgotten messages whose files are not deleted yet.
    var awaitingKeyDeletes: Set<Data> = []
    /// The copies that wait for the MagHop inbox, by message, saved in `relay-copies/` (see
    /// `MessengerStore+RelayCopies`).
    var relayCopyRecords: [UUID: RelayCopy] = [:]
    /// Copies not written yet.
    var relayCopyWrites: Set<UUID> = []
    /// Forgotten copies whose files are not deleted yet.
    var relayCopyDeletes: Set<UUID> = []
    /// How many times `heard.json` was written or removed by this store, so tests can check
    /// that announces are written in batches.
    public internal(set) var heardPeersWrites = 0

    private var settingsDirty = false
    private var peersDirty = false
    private var seenDirty = false
    private var relaysDirty = false
    private var metaDirty = false
    private var pacingDirty = false
    private var dirtyConversations: Set<Data> = []
    /// The inbox check whose messages each conversation received last, with the ordering time
    /// of that batch (see `batchOrderingTime`). In memory only: a relaunch starts a new check.
    private var openBatches: [Data: (batch: UUID, orderedAt: Date)] = [:]

    /// Opens the store in `directory`, creating the directory when needed, and loads its files.
    public init(directory: URL, limits: StoreLimits = .standard) throws {
        self.directory = directory
        self.limits = limits
        // A directory that does not exist yet, or holds nothing, belongs to a new identity: its
        // whole announce history will be recorded here.
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        // A block list restored with the identity (`blocked.json`) is written before the store
        // opens: it does not make the directory an old one.
        let isNew = contents.filter { !$0.hasPrefix(".") && $0 != "blocked.json" }.isEmpty
        settings = Self.load(AppSettings.self, from: directory.appendingPathComponent("settings.json")) ?? AppSettings()
        try FileManager.default.createDirectory(at: conversationsDirectory, withIntermediateDirectories: true)

        for peer in Self.load([StoredPeer].self, from: peersFile) ?? [] where peer.destination.count == Self.destinationLength {
            storePeer(peer)
        }

        for hash in Self.load([Data].self, from: seenFile) ?? [] where !seenHashSet.contains(hash) {
            seenHashes.append(hash)
            seenHashSet.insert(hash)
        }

        for relay in Self.load([StoredRelay].self, from: relaysFile) ?? [] where relay.destination.count == Self.destinationLength {
            relaysByDestination[relay.destination] = relay
        }
        meta = Self.load(StoreMeta.self, from: metaFile) ?? StoreMeta()
        if isNew {
            meta.announceHistoryComplete = true
            metaDirty = true
        }
        enginePacing = Self.load(EnginePacing.self, from: pacingFile)
        relayChoiceRecord = Self.load(RelayChoiceRecord.self, from: relayChoiceFile)
        heardPeers = Self.load(HeardPeersFile.self, from: heardPeersFile)?.entries ?? [:]
        receiptLedger = Self.load(ReceiptLedger.self, from: receiptsFile) ?? ReceiptLedger()
        if receiptLedger.introducedAt == nil {
            // The first launch with delivery receipts: earlier messages could not request one.
            // Written with the first message that records its request, so a store with nothing
            // to keep gets no receipts file.
            receiptLedger.introducedAt = Date()
            receiptsIntroductionUnsaved = true
        }

        profileLedger = Self.load(ProfileLedger.self, from: profilesFile) ?? ProfileLedger()
        if profileLedger.introducedAt == nil {
            // The first launch with profile photos: messages written from now on carry the marker.
            // Written with the first message whose hash is recorded (or any other change), so a
            // store with nothing to keep gets no profiles file.
            profileLedger.introducedAt = Date()
            profilesIntroductionUnsaved = true
        }

        statusLedger = Self.load(StatusLedger.self, from: statusesFile) ?? StatusLedger()
        if statusLedger.introducedAt == nil {
            // The first launch with personal statuses: messages written from now on carry the
            // marker at the status version. Written with the first change, like `profiles.json`.
            statusLedger.introducedAt = Date()
            statusesIntroductionUnsaved = true
        }

        reactionLedger = Self.load(ReactionLedger.self, from: reactionsFile) ?? ReactionLedger()

        loadConversations()
        loadAwaitingKey(now: Date())
        loadRelayCopies(now: Date())
    }

    /// The default directory of the store: `Application Support/<name>`.
    public static func defaultDirectory(name: String = "Messenger") throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent(name, isDirectory: true)
    }

    // MARK: - Settings

    /// Replaces the settings.
    public func updateSettings(_ settings: AppSettings) {
        guard settings != self.settings else { return }
        self.settings = settings
        settingsDirty = true
    }

    // MARK: - Peers

    /// Every known peer, in no particular order.
    public var peers: [StoredPeer] {
        Array(peersByDestination.values)
    }

    /// Every known peer in display order (see `PeerOrdering`).
    ///
    /// The order is kept up to date as peers change, so reading it costs no sort.
    public var sortedPeers: [StoredPeer] {
        if let sortedPeerCache {
            return sortedPeerCache
        }
        let sorted = PeerOrdering.sorted(peers)
        sortedPeerCache = sorted
        return sorted
    }

    /// The peer with the given destination hash, if known.
    public func peer(_ destination: Data) -> StoredPeer? {
        peersByDestination[destination]
    }

    /// The announce packets of every known peer and propagation node, to hand to
    /// `MessengerEngine.start`.
    public var knownAnnouncePackets: [Data] {
        sortedPeers.compactMap(\.announcePacket) + relays.map(\.announcePacket)
    }

    /// When the peers of `knownAnnouncePackets` were last heard (`LastHeardRestoring`).
    public var lastHeardTimes: [Data: Date] {
        peersByDestination.compactMapValues { $0.announcePacket == nil ? nil : $0.lastHeard }
    }

    // MARK: - Relays and inbox checks

    /// The propagation nodes heard, most recently heard first.
    public var relays: [StoredRelay] {
        relaysByDestination.values.sorted { $0.heardAt > $1.heardAt }
    }

    /// Records the announce of a propagation node. An announce older than the one stored is
    /// ignored. Returns the stored relay, or nil when nothing changed.
    @discardableResult
    public func recordRelay(_ node: PropagationNodeAnnouncement) -> StoredRelay? {
        guard node.destination.count == Self.destinationLength else { return nil }
        if let known = relaysByDestination[node.destination], known.heardAt > node.heardAt {
            return nil
        }
        let relay = StoredRelay(
            destination: node.destination, name: node.name, heardAt: node.heardAt, hops: node.hops, announcePacket: node.rawPacket,
            stampCost: node.stampCost, transferLimit: node.transferLimit, isEnabled: node.isEnabled
        )
        guard relaysByDestination[node.destination] != relay else { return nil }
        relaysByDestination[node.destination] = relay
        let excess = relaysByDestination.count - limits.relays
        if excess > 0 {
            // The chosen relay, the previous one and the MagHop inbox stay: the engine needs
            // their announces.
            let kept = Set([relayChoiceRecord?.specific, relayChoiceRecord?.previous?.destination, MagHopInbox.destination].compactMap { $0 })
            for old in relaysByDestination.values.filter({ !kept.contains($0.destination) })
                .sorted(by: { $0.heardAt < $1.heardAt }).prefix(excess) {
                relaysByDestination.removeValue(forKey: old.destination)
            }
        }
        relaysDirty = true
        return relay
    }

    /// When the latest check for messages on a propagation node completed, if ever.
    public var lastInboxSyncAt: Date? {
        meta.lastInboxSyncAt
    }

    /// Records the completion time of a check for messages.
    public func recordInboxSync(at date: Date) {
        guard meta.lastInboxSyncAt != date else { return }
        meta.lastInboxSyncAt = date
        metaDirty = true
    }

    /// Records a peer's announce. An announce older than the one already stored only fills
    /// in what is missing.
    @discardableResult
    public func recordAnnouncement(_ announcement: PeerAnnouncement) -> StoredPeer? {
        let destination = announcement.destination
        guard destination.count == Self.destinationLength else { return nil }
        var peer = peersByDestination[destination] ?? StoredPeer(destination: destination)
        let isNewer = peer.lastHeard.map { announcement.heardAt >= $0 } ?? true
        if isNewer {
            peer.lastHeard = announcement.heardAt
            peer.hops = announcement.hops
            peer.announcePacket = announcement.rawPacket
            peer.identityHash = announcement.identityHash
            if let name = announcement.displayName {
                peer.displayName = name
            }
        } else {
            peer.announcePacket = peer.announcePacket ?? announcement.rawPacket
            peer.identityHash = peer.identityHash ?? announcement.identityHash
            peer.displayName = peer.displayName ?? announcement.displayName
        }
        let isNew = peersByDestination[destination] == nil
        storePeer(peer)
        peersDirty = true
        if isNew {
            trimPeers()
        }
        return peersByDestination[destination]
    }

    /// Lowers the unread count of a peer to `keepingUnread`, zero by default. Unread messages
    /// are the latest received ones, so keeping some leaves the newest unread.
    public func markRead(_ destination: Data, keepingUnread: Int = 0) {
        guard var peer = peersByDestination[destination], peer.unreadCount > max(keepingUnread, 0) else { return }
        peer.unreadCount = max(keepingUnread, 0)
        storePeer(peer)
        peersDirty = true
    }

    // MARK: - Messages

    /// The messages exchanged with a peer, oldest first.
    public func messages(with destination: Data) -> [StoredMessage] {
        conversations[destination] ?? []
    }

    /// Whether an inbound message with this hash was already stored, in this or an earlier launch.
    public func hasReceived(messageHash: Data) -> Bool {
        seenHashSet.contains(messageHash)
    }

    /// Most seconds the sender's time may lie ahead of the receive time and still be used.
    public static let senderClockTolerance: TimeInterval = 10 * 60
    /// Oldest sender time, before the receive time, that is still used.
    public static let senderTimeHorizon: TimeInterval = 400 * 24 * 3600

    /// The time a received message is ordered by: the sender's time when it is usable (not in
    /// the future beyond `senderClockTolerance`, not older than `senderTimeHorizon`), otherwise
    /// the receive time. The second value is true when the receive time was used.
    public static func orderingDate(sentAt: Date, receivedAt: Date) -> (date: Date, usesReceiveTime: Bool) {
        let delta = sentAt.timeIntervalSince(receivedAt)
        guard delta.isFinite, delta <= senderClockTolerance, delta >= -senderTimeHorizon else {
            return (receivedAt, true)
        }
        return (min(sentAt, receivedAt), false)
    }

    /// Most seconds between two relay downloads from the same peer, outside a tracked inbox
    /// check, for the later one to join the batch of the earlier one (see `batchOrderingTime`).
    public static let batchGap: TimeInterval = 2

    /// Stores a received message. Returns nil, and stores nothing, for a duplicate or a message
    /// with a malformed source.
    ///
    /// The message is placed in arrival order: after every message already in the conversation,
    /// unless it joins the batch at the end of the conversation (see `batchOrderingTime`), among
    /// whose messages it is placed by send time (see `orderingDate`).
    ///
    /// - Parameters:
    ///   - read: Whether the user is looking at the conversation, so the message does not count
    ///     as unread.
    ///   - attachments: Records of the message's attachments, whose bytes the caller stored in
    ///     `attachmentFiles` under `id`.
    ///   - id: The id of the stored message.
    ///   - batch: The inbox check that downloaded the message from a relay, nil for a message
    ///     that came another way.
    @discardableResult
    public func addInbound(
        _ inbound: InboundMessage, read: Bool = false, id: UUID = UUID(), attachments: [StoredAttachment]? = nil,
        encodedSize: Int? = nil, batch: UUID? = nil
    ) -> StoredMessage? {
        guard inbound.source.count == Self.destinationLength, !inbound.messageHash.isEmpty else { return nil }
        guard !seenHashSet.contains(inbound.messageHash) else { return nil }
        rememberSeen(inbound.messageHash)

        let ordering = Self.orderingDate(sentAt: inbound.sentAt, receivedAt: inbound.receivedAt)
        var message = StoredMessage(
            id: id,
            peer: inbound.source,
            direction: .inbound,
            title: inbound.title,
            text: inbound.content,
            date: ordering.date,
            senderDate: inbound.sentAt,
            signature: SignatureState(inbound.signature),
            messageHash: inbound.messageHash,
            receivedAt: inbound.receivedAt,
            route: inbound.route,
            usesReceiveTime: ordering.usesReceiveTime ? true : nil
        )
        message.attachments = attachments
        message.encodedSize = encodedSize
        message.reply = inbound.reply.map(StoredReply.init)
        message.sharedContact = inbound.sharedContact
        let orderedAt = batchOrderingTime(
            for: inbound.source, arrival: inbound.receivedAt, route: inbound.route, batch: batch
        )
        message.orderedAt = orderedAt
        if let batch {
            openBatches[inbound.source] = (batch, orderedAt)
        } else {
            openBatches[inbound.source] = nil
        }
        inboundIndex[inbound.messageHash] = inbound.source
        append(message, unread: !read)
        return message
    }

    /// Stores a message we are about to send, in the queued state, with a retry window of
    /// `StoredMessage.retryWindow` from `date`.
    ///
    /// Everything that goes into its LXMF hash is in the store from now on, so that a relaunch builds
    /// the same message again: send it with the date of the returned one (`Date.asStored`), and give
    /// `requestsReceipt`, whether it will ask for a delivery receipt, unless it is still in preparation.
    @discardableResult
    public func addOutbound(
        id: UUID, to destination: Data, text: String, at date: Date, attachments: [StoredAttachment]? = nil,
        encodedSize: Int? = nil, sendsDirectly: Bool? = nil, radioChoice: RadioChoice? = nil, reply: OutgoingReply? = nil, preparation: PendingPreparation? = nil,
        sharedContact: SharedContact? = nil, requestsReceipt: Bool? = nil
    ) -> StoredMessage {
        let date = date.asStored
        var message = StoredMessage(
            id: id,
            peer: destination,
            direction: .outbound,
            text: text,
            date: date,
            delivery: .queued
        )
        message.retryStartedAt = date
        message.retryUntil = date.addingTimeInterval(StoredMessage.retryWindow)
        message.attachments = attachments
        message.encodedSize = encodedSize
        message.sendsDirectly = sendsDirectly
        message.radioChoice = radioChoice
        message.preparation = preparation
        message.requestsReceipt = requestsReceipt
        message.reply = reply.map { StoredReply(messageHash: $0.messageHash, quote: $0.quote) }
        message.sharedContact = sharedContact
        // Never above a message already in the conversation, even if the clock went back.
        message.orderedAt = Self.notBefore(conversations[destination]?.last?.orderingTime, date)
        openBatches[destination] = nil
        outboundIndex[id] = destination
        keepIntroductions()
        append(message, unread: false)
        return message
    }

    /// Applies a status reported by the engine to an outbound message.
    /// Returns the updated message, or nil when the id is unknown or the change is not accepted
    /// (see `DeliveryState.accepts`).
    @discardableResult
    public func updateOutbound(id: UUID, status: OutboundStatus) -> StoredMessage? {
        guard let destination = outboundIndex[id],
              var messages = conversations[destination],
              let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
        let next = DeliveryState(status)
        let current = messages[index].delivery ?? .queued
        guard current != next, current.accepts(next) else { return nil }
        messages[index].delivery = next
        if case .storedForDelivery(let at, let node) = status {
            // A relay holds it: its recorded route is offline delivery from now on.
            messages[index].route = .propagated
            messages[index].storedOnRelayAt = at
            messages[index].storedOnRelay = node
        }
        if case .delivered(let at) = next, messages[index].confirmation == nil {
            messages[index].confirmation = DeliveryConfirmation(source: .deliveryProof, confirmedAt: at)
        }
        conversations[destination] = messages
        dirtyConversations.insert(destination)
        return messages[index]
    }

    /// Applies a later signature verdict to a received message.
    /// Returns the updated message, or nil when the hash is unknown or nothing changed.
    @discardableResult
    public func updateSignature(messageHash: Data, signature: MessageSignature) -> StoredMessage? {
        guard let destination = inboundIndex[messageHash],
              var messages = conversations[destination],
              let index = messages.firstIndex(where: { $0.messageHash == messageHash }) else { return nil }
        let next = SignatureState(signature)
        guard messages[index].signature != next else { return nil }
        messages[index].signature = next
        conversations[destination] = messages
        dirtyConversations.insert(destination)
        return messages[index]
    }

    /// Marks the received messages that can no longer be verified (`StoredMessage.signatureCheckEnded`):
    /// unchecked (`unknownSender`) ones whose bytes are not kept for a later check
    /// (`messagesAwaitingKey`).
    ///
    /// - Parameters:
    ///   - sources: Only the messages from these senders; nil for every sender.
    ///   - messageHashes: Only these messages; nil for every message of `sources`.
    /// - Returns: The peers whose conversations changed.
    @discardableResult
    public func endSignatureChecks(from sources: Set<Data>?, messageHashes: Set<Data>? = nil) -> Set<Data> {
        var changed: Set<Data> = []
        let peers = sources.map { Array($0) } ?? Array(conversations.keys)
        for peer in peers {
            guard var messages = conversations[peer] else { continue }
            var touched = false
            for index in messages.indices {
                let message = messages[index]
                guard message.direction == .inbound, message.signature == .unknownSender,
                      message.signatureCheckEnded != true, let hash = message.messageHash,
                      messageHashes?.contains(hash) ?? true, awaitingKey[hash] == nil,
                      !awaitingKeyWrites.contains(hash) else { continue }
                messages[index].signatureCheckEnded = true
                touched = true
            }
            if touched {
                conversations[peer] = messages
                dirtyConversations.insert(peer)
                changed.insert(peer)
            }
        }
        return changed
    }

    /// Puts a message that failed, expired, or was stopped back in the queued state with a new
    /// retry window of `StoredMessage.retryWindow` from `now`, before the app hands it to the
    /// engine again. It keeps its id, text, and original send time. `radioChoice` replaces the
    /// one for our radio: a new window asks again. Returns the message, or nil when it cannot be retried.
    @discardableResult
    public func resetForRetry(id: UUID, radioChoice: RadioChoice? = nil, now: Date) -> StoredMessage? {
        mutateOutbound(id) { message in
            guard message.delivery?.isRetryable == true else { return false }
            message.delivery = .queued
            message.radioChoice = radioChoice
            message.awaitsRadioChoice = nil
            message.isUnansweredByRadio = nil
            message.preparation?.problem = nil
            message.preparation?.problemItem = nil
            message.retryStartedAt = now
            message.retryUntil = now.addingTimeInterval(StoredMessage.retryWindow)
            return true
        }
    }

    /// Marks a message whose attempts the user stopped ("Stop sending"). Returns the message,
    /// or nil when it is unknown or has nothing to stop.
    @discardableResult
    public func markStopped(id: UUID) -> StoredMessage? {
        mutateOutbound(id) { message in
            guard message.delivery?.isStoppable == true else { return false }
            message.delivery = .stopped
            message.awaitsRadioChoice = nil
            message.isUnansweredByRadio = nil
            // Asked again, with the size and the relay of then, if the person tries again.
            message.preparation?.directChoice = nil
            return true
        }
    }

    /// Changes what is still to be prepared for one of our messages when `change` returns true.
    /// Returns the message, or nil when it is unknown, has nothing to prepare, or did not change.
    @discardableResult
    func updatePreparation(id: UUID, _ change: (inout StoredMessage, inout PendingPreparation) -> Bool) -> StoredMessage? {
        mutateOutbound(id) { message in
            guard var preparation = message.preparation else { return false }
            message.preparation = nil
            guard change(&message, &preparation) else {
                message.preparation = preparation
                return false
            }
            message.preparation = preparation
            return true
        }
    }

    /// The messages whose photo or video is still to be prepared and whose window is open, in
    /// the order they were sent, with those that wait for an answer.
    func messagesInPreparation() -> [StoredMessage] {
        conversations.values.joined().filter { $0.preparation != nil && $0.delivery?.isInProgress == true }.sorted { $0.date < $1.date }
    }

    /// Every message whose photo or video is still to be prepared, also when it was stopped, failed
    /// or ran out of time.
    func messagesWithPreparation() -> [StoredMessage] {
        conversations.values.joined().filter { $0.preparation != nil }
    }

    /// Whether every change of a conversation is on the disk.
    func isConversationSaved(_ destination: Data) -> Bool {
        !dirtyConversations.contains(destination)
    }

    /// Records the route of the latest transmission of one of our messages, for Message info.
    /// A delivered message, or one stored on a relay, keeps the route it was recorded with.
    /// Returns the message, or nil when it is unknown or nothing changed.
    @discardableResult
    public func recordOutboundRoute(id: UUID, route: DeliveryRoute) -> StoredMessage? {
        mutateOutbound(id) { message in
            switch message.delivery {
            case .delivered?, .storedForDelivery?:
                return false
            default:
                guard message.route != route else { return false }
                message.route = route
                return true
            }
        }
    }

    /// Records the time of an attempt the engine made for a message. Returns the message, or
    /// nil when it is unknown or no longer in progress.
    @discardableResult
    public func recordAttempt(id: UUID, at date: Date) -> StoredMessage? {
        mutateOutbound(id) { message in
            guard message.delivery?.isInProgress == true else { return false }
            message.lastAttemptAt = date
            return true
        }
    }

    /// Removes one outbound message from this device (Delete message) and writes its
    /// conversation at once, so the deletion is durable when the call returns. The peer, the
    /// other messages and the conversation stay; the peer's latest message time moves to the
    /// message now last, so the chat list shows it. Later status reports for the id are
    /// ignored, since the id is no longer known.
    ///
    /// - Parameters:
    ///   - id: The stable id of the message.
    ///   - isEligible: Checked on the stored message right before removing it; nothing changes
    ///     when it returns false.
    /// - Returns: The removed message, or nil when the id is unknown or the message is not
    ///   eligible.
    /// - Throws: The error of the write; the message is kept then.
    @discardableResult
    public func deleteOutbound(id: UUID, where isEligible: (StoredMessage) -> Bool) throws -> StoredMessage? {
        guard let destination = outboundIndex[id],
              var messages = conversations[destination],
              let index = messages.firstIndex(where: { $0.id == id }),
              isEligible(messages[index]) else { return nil }
        let removed = messages.remove(at: index)
        try writeConversation(messages, for: destination)
        attachmentFiles.removeAll(messageID: removed.id)
        conversations[destination] = messages
        dirtyConversations.remove(destination)
        outboundIndex.removeValue(forKey: id)
        removeRelayCopies([id])
        try? flushRelayCopies()
        // Reactions to a deleted message are discarded with it.
        if let hash = removed.outboundHash {
            discardReactions(to: hash, with: destination)
        }
        if let latest = Self.latestArrival(in: messages), var peer = peersByDestination[destination],
           peer.lastMessageAt != latest {
            peer.lastMessageAt = latest
            storePeer(peer)
            peersDirty = true
        }
        return removed
    }

    /// Removes every local message and attachment of the conversation with `destination` (Delete
    /// chat), after the user confirmed. The peer record, its saved contact and its block stay; the
    /// chat leaves the list (no last message, no unread count). The conversation file is removed
    /// before the memory changes, so a failure keeps everything.
    ///
    /// - Returns: The removed messages, oldest first; empty when there were none.
    /// - Throws: The error of the file removal; nothing changes then.
    @discardableResult
    public func deleteConversation(with destination: Data) throws -> [StoredMessage] {
        let messages = conversations[destination] ?? []
        try writeConversation([], for: destination)
        for message in messages {
            attachmentFiles.removeAll(messageID: message.id)
            outboundIndex.removeValue(forKey: message.id)
            if let hash = message.messageHash {
                inboundIndex.removeValue(forKey: hash)
            }
        }
        conversations[destination] = nil
        dirtyConversations.remove(destination)
        openBatches[destination] = nil
        discardReactions(with: destination)
        // Messages of the chat that wait for the sender's key go with it, files included.
        removeMessagesAwaitingKey(from: destination)
        try? flushAwaitingKey()
        removeRelayCopies(messages.map(\.id))
        try? flushRelayCopies()
        if var peer = peersByDestination[destination], peer.lastMessageAt != nil || peer.unreadCount != 0 {
            peer.lastMessageAt = nil
            peer.unreadCount = 0
            storePeer(peer)
            peersDirty = true
        }
        return messages
    }

    /// The private store of attachment bytes, under this store's directory.
    public var attachmentFiles: AttachmentFileStore {
        AttachmentFileStore(storeDirectory: directory)
    }

    /// Changes the attachment records of a message in either direction (for example after the
    /// user removed the local copies, or chose Send directly). Returns the message, or nil when
    /// it is unknown or nothing changed.
    @discardableResult
    public func updateMessage(id: UUID, peer: Data, _ change: (inout StoredMessage) -> Bool) -> StoredMessage? {
        guard var messages = conversations[peer], let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
        guard change(&messages[index]) else { return nil }
        conversations[peer] = messages
        dirtyConversations.insert(peer)
        return messages[index]
    }

    /// Changes an outbound message in place when `change` returns true.
    func mutateOutbound(_ id: UUID, _ change: (inout StoredMessage) -> Bool) -> StoredMessage? {
        guard let destination = outboundIndex[id],
              var messages = conversations[destination],
              let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
        guard change(&messages[index]) else { return nil }
        conversations[destination] = messages
        dirtyConversations.insert(destination)
        return messages[index]
    }

    /// Turns the relay problems of the messages still being sent into a plain retry, when relay
    /// selection turns Off: they go on directly. Returns the conversations that changed.
    ///
    /// - Parameter includingDeposits: Whether the messages shown on their way to a relay are
    ///   turned too, because no engine is connected to report how their deposit ends.
    func clearPendingRelayFailures(includingDeposits: Bool) -> [Data] {
        var changed: [Data] = []
        for (destination, messages) in conversations {
            var updated = messages
            for index in updated.indices where updated[index].direction == .outbound {
                switch updated[index].delivery {
                case .retrying(.noRelay)?, .retrying(.declined)?, .retrying(.unreachable)?, .storageUnconfirmed?:
                    updated[index].delivery = .retrying(.recipientUnreachable)
                case .preparing? where includingDeposits, .sendingToRelay? where includingDeposits:
                    updated[index].delivery = .retrying(.recipientUnreachable)
                default:
                    continue
                }
            }
            guard updated != messages else { continue }
            conversations[destination] = updated
            dirtyConversations.insert(destination)
            changed.append(destination)
        }
        return changed
    }

    /// Our messages that are still being sent.
    var outboundInProgress: [StoredMessage] {
        conversations.values.flatMap { $0.filter { $0.direction == .outbound && $0.delivery?.isInProgress == true } }
    }

    /// The outbound message with this id, if it is stored.
    public func outboundMessage(id: UUID) -> StoredMessage? {
        guard let destination = outboundIndex[id] else { return nil }
        return conversations[destination]?.first { $0.id == id }
    }

    /// The outbound messages still in progress whose retry window is open at `now`, oldest
    /// first: the app hands them to the engine again after a launch. Messages whose window
    /// ended while the app was closed fail first, with the reason of their latest state (see
    /// `expiryReason(for:)`). A message whose photo or video is not ready is not among them: it
    /// goes to the engine once it is (see `MessengerModel+Preparation`).
    ///
    /// - Parameter hasRadio: Whether this device can use a radio, so that a text may have waited for one.
    public func resumeOutbound(now: Date, hasRadio: Bool = false) -> [StoredMessage] {
        var pending: [StoredMessage] = []
        let hasServer = settings.hasSavedServer
        for (destination, messages) in conversations {
            var changed = false
            let updated = messages.map { message -> StoredMessage in
                guard message.direction == .outbound, let delivery = message.delivery, delivery.isInProgress else {
                    return message
                }
                guard now < message.retryDeadline else {
                    var expired = message
                    expired.delivery = .failed(reason: message.preparation?.expiryReason
                        ?? (message.awaitsRadioChoice == true ? Self.missedRadioChoice
                            : Self.radioExpiry(of: message, hasServer: hasServer, hasRadio: hasRadio)
                            ?? Self.expiryReason(for: delivery, radioChoice: message.radioChoice)))
                    expired.preparation?.directChoice = nil
                    changed = true
                    return expired
                }
                if message.preparation == nil { pending.append(message) }
                return message
            }
            if changed {
                conversations[destination] = updated
                dirtyConversations.insert(destination)
            }
        }
        return pending.sorted { $0.date < $1.date }
    }

    /// The reason of a message whose 24 hours ended while it waited for the decision about our radio.
    static let missedRadioChoice = "No delivery option chosen within 24 hours"

    /// The reason of a text whose 24 hours ended while only our radio could bring it, without an answer. Its
    /// receipt is the whole sentence, with nothing before it.
    static let radioExpiry = "Not delivered by radio within 24 hours"

    /// The reason of a text that never left, because no radio that may send and no server was there for it.
    static let noRouteExpiry = "No radio or server could send it within 24 hours"

    /// The reason of a text whose 24 hours ended while the app was closed or had no connection, when our radio
    /// was its way or no way was left; nil for any other message.
    private static func radioExpiry(of message: StoredMessage, hasServer: Bool, hasRadio: Bool) -> String? {
        if message.isUnansweredByRadio == true { return hasServer ? "No server route within 24 hours" : radioExpiry }
        guard hasRadio, !hasServer, !message.hasAttachments, message.radioChoice == nil, message.delivery == .queued,
              message.lastAttemptAt == nil else { return nil }
        return noRouteExpiry
    }

    /// The reason of a message whose 24-hour window ended in `state`. One that the user kept for a
    /// server never found a way to one.
    public static func expiryReason(for state: DeliveryState, radioChoice: RadioChoice? = nil) -> String {
        switch state {
        case .queued where radioChoice?.isByRadio == false, .waitingForPath where radioChoice?.isByRadio == false:
            return "No server route within 24 hours"
        case .waitingForPath: return "No path to the recipient after 24 hours"
        case .retrying(.noRelay): return "No relay was available within 24 hours"
        case .retrying(.declined): return "No relay accepted the message within 24 hours"
        case .retrying(.unreachable): return "No relay responded within 24 hours"
        case .retrying(.recipientUnreachable): return "Transfer timed out after 24 hours"
        default: return "Delivery was not confirmed within 24 hours"
        }
    }

    // MARK: - Persistence

    /// Keeps the engine's latest pacing state (`MessengerEvent.pacing`) for the next launch.
    public func updateEnginePacing(_ pacing: EnginePacing) {
        guard pacing != enginePacing else { return }
        enginePacing = pacing
        pacingDirty = true
    }

    /// Whether this store was created with its identity, so that no recorded announce means
    /// the identity never announced. False for data from versions that did not record it.
    public var isAnnounceHistoryComplete: Bool {
        meta.announceHistoryComplete == true
    }

    /// Whether some changes are not written yet.
    public var hasUnsavedChanges: Bool {
        settingsDirty || peersDirty || peersWriteState.hasFailure || seenDirty || relaysDirty || metaDirty || pacingDirty || receiptsDirty || profilesDirty
            || statusesDirty || reactionsDirty
            || heardPeersDirty || relayChoiceDirty || !dirtyConversations.isEmpty
            || !awaitingKeyWrites.isEmpty || !awaitingKeyDeletes.isEmpty
            || !relayCopyWrites.isEmpty || !relayCopyDeletes.isEmpty
    }

    /// Writes every changed file. Files that fail stay marked as changed, so a later
    /// call retries them; the first error is thrown after trying the others.
    ///
    /// - Parameter includingPeers: False to leave `peers.json` to `startPeersWrite()`, without
    ///   waiting for a write of it still running.
    public func flush(includingPeers: Bool = true) throws {
        var firstError: Error?
        /// Runs one write, remembering its error.
        func attempt(_ write: () throws -> Void) -> Bool {
            do {
                try write()
                return true
            } catch {
                firstError = firstError ?? error
                return false
            }
        }

        if settingsDirty, attempt({ try Self.save(settings, to: directory.appendingPathComponent("settings.json")) }) {
            settingsDirty = false
        }
        // A write started by `startPeersWrite()` finishes first; if it failed, the peers are
        // written again now.
        if includingPeers {
            peersWriter.sync {}
            if peersWriteState.takeFailure() {
                peersDirty = true
            }
        }
        if includingPeers, peersDirty, attempt({
            let peers = sortedPeers
            let file = peersFile
            try peersWriter.sync { try Self.save(peers, to: file) }
        }) {
            peersDirty = false
        }
        if seenDirty, attempt({ try Self.save(seenHashes, to: seenFile) }) {
            seenDirty = false
        }
        if relaysDirty, attempt({ try Self.save(relays, to: relaysFile) }) {
            relaysDirty = false
        }
        if metaDirty, attempt({ try Self.save(meta, to: metaFile) }) {
            metaDirty = false
        }
        if pacingDirty, let enginePacing, attempt({ try Self.save(enginePacing, to: pacingFile) }) {
            pacingDirty = false
        }
        if relayChoiceDirty, let relayChoiceRecord, attempt({ try Self.save(relayChoiceRecord, to: relayChoiceFile) }) {
            relayChoiceDirty = false
        }
        if receiptsDirty, attempt({ try Self.save(receiptLedger, to: receiptsFile) }) {
            receiptsDirty = false
            receiptsIntroductionUnsaved = false
        }
        if profilesDirty, attempt({ try Self.save(profileLedger, to: profilesFile) }) {
            profilesDirty = false
            profilesIntroductionUnsaved = false
        }
        if statusesDirty, attempt({ try Self.save(statusLedger, to: statusesFile) }) {
            statusesDirty = false
            statusesIntroductionUnsaved = false
        }
        if reactionsDirty, attempt({ try Self.save(reactionLedger, to: reactionsFile) }) {
            reactionsDirty = false
        }
        if heardPeersDirty, attempt({ try writeHeardPeers() }) {
            heardPeersDirty = false
        }
        _ = attempt { try flushAwaitingKey() }
        _ = attempt { try flushRelayCopies() }
        for destination in dirtyConversations {
            let saved = attempt {
                try writeConversation(conversations[destination] ?? [], for: destination)
            }
            if saved {
                dirtyConversations.remove(destination)
            }
        }
        if let firstError {
            throw firstError
        }
    }

    /// Starts writing `peers.json` on a background queue, when the peers changed, so that it
    /// is encoded and written off the caller's actor. The write is queued before this returns,
    /// so a later `flush()` (which waits for it) cannot be overtaken by it. The peers count as
    /// saved from now on; a write that fails is retried by the next `flush()` and makes
    /// `hasUnsavedChanges` true, so the flush points (going to the background, deleting the
    /// identity) keep every change.
    ///
    /// - Returns: The write under way, or nil when the peers have no unsaved change.
    public func startPeersWrite() -> PeersWrite? {
        if peersWriteState.takeFailure() {
            peersDirty = true
        }
        guard peersDirty else { return nil }
        peersDirty = false
        let write = PeersWrite(queue: peersWriter)
        let peers = sortedPeers
        let file = peersFile
        let state = peersWriteState
        let outcome = write.outcome
        peersWriter.async {
            do {
                try Self.save(peers, to: file)
            } catch {
                state.recordFailure()
                outcome.set(error)
            }
        }
        return write
    }

    // MARK: - Private

    /// Adds or replaces a peer, and moves it to its place in `sortedPeerCache`.
    ///
    /// The display order is a strict total order (it ends with the destination), so the old
    /// entry is found by binary search; a peer whose place did not change is replaced in place.
    private func storePeer(_ peer: StoredPeer) {
        let old = peersByDestination.updateValue(peer, forKey: peer.destination)
        guard var sorted = sortedPeerCache else { return }
        // Released so that the array below is changed in place when nothing else holds it.
        sortedPeerCache = nil
        if let old {
            let index = Self.insertionIndex(of: old, in: sorted)
            guard index < sorted.count, sorted[index].destination == old.destination else {
                // Out of step: rebuilt on the next read.
                return
            }
            let fitsBefore = index == 0 || PeerOrdering.precedes(sorted[index - 1], peer)
            let fitsAfter = index == sorted.count - 1 || PeerOrdering.precedes(peer, sorted[index + 1])
            if fitsBefore, fitsAfter {
                sorted[index] = peer
                sortedPeerCache = sorted
                return
            }
            sorted.remove(at: index)
        }
        sorted.insert(peer, at: Self.insertionIndex(of: peer, in: sorted))
        sortedPeerCache = sorted
    }

    /// Forgets the peers with the given destinations, keeping `sortedPeerCache` in order.
    private func removePeers(_ destinations: Set<Data>) {
        guard !destinations.isEmpty else { return }
        for destination in destinations {
            peersByDestination.removeValue(forKey: destination)
        }
        sortedPeerCache?.removeAll { destinations.contains($0.destination) }
    }

    /// The first index of `sorted` whose peer does not come before `peer` in display order.
    private static func insertionIndex(of peer: StoredPeer, in sorted: [StoredPeer]) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if PeerOrdering.precedes(sorted[middle], peer) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    private var peersFile: URL {
        directory.appendingPathComponent("peers.json")
    }

    private var seenFile: URL {
        directory.appendingPathComponent("seen-messages.json")
    }

    private var relaysFile: URL {
        directory.appendingPathComponent("relays.json")
    }

    private var pacingFile: URL {
        directory.appendingPathComponent("pacing.json")
    }

    private var receiptsFile: URL {
        directory.appendingPathComponent("receipts.json")
    }

    private var profilesFile: URL {
        directory.appendingPathComponent("profiles.json")
    }

    private var statusesFile: URL {
        directory.appendingPathComponent("statuses.json")
    }

    /// The file of `reactionLedger`.
    var reactionsFile: URL {
        directory.appendingPathComponent("reactions.json")
    }

    private var metaFile: URL {
        directory.appendingPathComponent("inbox.json")
    }

    private var conversationsDirectory: URL {
        directory.appendingPathComponent("conversations", isDirectory: true)
    }

    /// The file of the conversation with a peer.
    private func conversationFile(_ destination: Data) -> URL {
        conversationsDirectory.appendingPathComponent("\(destination.hex).json")
    }

    /// Writes the file of a conversation, or removes it when the conversation is empty.
    private func writeConversation(_ messages: [StoredMessage], for destination: Data) throws {
        let file = conversationFile(destination)
        if !messages.isEmpty {
            try Self.save(messages, to: file)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Loads every conversation file and rebuilds the indexes.
    private func loadConversations() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: conversationsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        for file in files where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            guard let destination = Data(hex: name), destination.count == Self.destinationLength,
                  let loaded = Self.load([StoredMessage].self, from: file) else { continue }
            let timed = Self.assigningOrderingTimes(loaded.filter { $0.peer == destination })
            let messages = Self.inConversationOrder(timed.messages)
                .suffix(limits.messagesPerConversation)
            guard let latest = Self.latestArrival(in: messages) else { continue }
            conversations[destination] = Array(messages)
            if timed.changed {
                // Saved once with the ordering times, so the next launch loads it as it is.
                dirtyConversations.insert(destination)
            }
            for message in messages {
                switch message.direction {
                case .outbound:
                    outboundIndex[message.id] = destination
                case .inbound:
                    if let hash = message.messageHash {
                        inboundIndex[hash] = destination
                        if !seenHashSet.contains(hash) {
                            rememberSeen(hash)
                        }
                    }
                }
            }
            // A conversation without its peer (for example after a lost peers file) gets one back.
            var peer = peersByDestination[destination] ?? StoredPeer(destination: destination)
            if peer.lastMessageAt == nil || peer.lastMessageAt! < latest {
                peer.lastMessageAt = latest
                storePeer(peer)
            }
        }
    }

    /// Appends a message to its conversation, updates the peer, and trims the conversation.
    private func append(_ message: StoredMessage, unread: Bool) {
        var messages = conversations[message.peer] ?? []
        // Keep the conversation in arrival order. Usually the new message goes last; one that
        // joins a batch finds its place by binary search instead of a scan or a full sort.
        messages.insert(message, at: Self.insertionIndex(of: message, in: messages))
        let excess = messages.count - limits.messagesPerConversation
        if excess > 0 {
            for removed in messages.prefix(excess) {
                if removed.hasAttachments {
                    attachmentFiles.removeAll(messageID: removed.id)
                }
                outboundIndex.removeValue(forKey: removed.id)
                if let hash = removed.messageHash {
                    inboundIndex.removeValue(forKey: hash)
                }
            }
            messages.removeFirst(excess)
        }
        conversations[message.peer] = messages
        dirtyConversations.insert(message.peer)

        var peer = peersByDestination[message.peer] ?? StoredPeer(destination: message.peer)
        let isNew = peersByDestination[message.peer] == nil
        // The Chats list is sorted by the latest arrival.
        peer.lastMessageAt = max(peer.lastMessageAt ?? message.arrivalDate, message.arrivalDate)
        if unread {
            peer.unreadCount += 1
        }
        storePeer(peer)
        peersDirty = true
        if isNew {
            trimPeers()
        }
    }

    /// The ordering time of a received message from `peer` that arrived at `arrival`: the
    /// ordering time of the batch at the end of the conversation when it joins that batch,
    /// otherwise its arrival (never earlier than the end of the conversation, so a clock that
    /// went back never places it above messages that arrived before it).
    ///
    /// It joins the batch when the conversation ends with a received message and both came from
    /// a relay in one download: the same inbox check (`batch`), or, outside a tracked check,
    /// within `batchGap` of the latest arrival of that batch. Messages that came live are
    /// separate events and never join one. One of ours ends the batch.
    private func batchOrderingTime(for peer: Data, arrival: Date, route: DeliveryRoute, batch: UUID?) -> Date {
        guard let messages = conversations[peer], let last = messages.last else { return arrival }
        let end = last.orderingTime
        guard last.direction == .inbound, last.route == .propagated, route == .propagated else {
            return Self.notBefore(end, arrival)
        }
        if let batch, let open = openBatches[peer], open.batch == batch, open.orderedAt == end {
            return end
        }
        guard batch == nil, openBatches[peer] == nil else { return Self.notBefore(end, arrival) }
        var latestArrival = last.arrivalDate
        for message in messages.reversed() {
            guard message.direction == .inbound, message.orderingTime == end else { break }
            latestArrival = max(latestArrival, message.arrivalDate)
        }
        if abs(arrival.timeIntervalSince(latestArrival)) <= Self.batchGap {
            return end
        }
        return Self.notBefore(end, arrival)
    }

    /// `time`, or just after `end` when `time` is earlier (a clock that went back), so a new
    /// message never goes above the end of the conversation `end` marks.
    private static func notBefore(_ end: Date?, _ time: Date) -> Date {
        guard let end, time < end else { return time }
        // A millisecond: the store saves times to the millisecond.
        return end.addingTimeInterval(0.001)
    }

    /// The latest arrival on this device among `messages`, which the Chats list sorts by; nil
    /// when there are none.
    static func latestArrival<Messages: Sequence<StoredMessage>>(in messages: Messages) -> Date? {
        messages.lazy.map(\.arrivalDate).max()
    }

    /// `messages` with an ordering time for each message stored by an earlier version without
    /// one, and whether any was added. Ours get their send time; messages downloaded from a
    /// relay are grouped in batches: one that arrived within `batchGap` of the previous one
    /// from the relay (in arrival order, with nothing else between them) gets the ordering time
    /// of that message. Every other message gets its own arrival (the receive time when stored,
    /// otherwise the sender's time).
    static func assigningOrderingTimes(_ messages: [StoredMessage]) -> (messages: [StoredMessage], changed: Bool) {
        guard messages.contains(where: { $0.orderedAt == nil }) else { return (messages, false) }
        var result = messages
        let byArrival = result.indices.sorted {
            let lhs = result[$0].arrivalDate, rhs = result[$1].arrivalDate
            return lhs != rhs ? lhs < rhs : $0 < $1
        }
        var previous: (orderedAt: Date, arrival: Date, isRelayed: Bool)?
        for index in byArrival {
            let message = result[index]
            let orderedAt: Date
            if let stored = message.orderedAt {
                orderedAt = stored
            } else if message.direction == .inbound, message.route == .propagated, let previous, previous.isRelayed,
                      message.arrivalDate.timeIntervalSince(previous.arrival) <= batchGap {
                orderedAt = previous.orderedAt
            } else {
                orderedAt = message.arrivalDate
            }
            result[index].orderedAt = orderedAt
            previous = (orderedAt, message.arrivalDate, message.direction == .inbound && message.route == .propagated)
        }
        return (result, true)
    }

    /// Whether `lhs` comes before `rhs` in a conversation (arrival order): by ordering time
    /// (`StoredMessage.orderingTime`: the arrival on this device, shared by a batch), then, within
    /// a batch, by effective time (`date`: the sender's time of a received message when usable),
    /// then by arrival (`StoredMessage.arrivalDate`), then a received message before one of
    /// ours, then, between two received messages, by LXMF message hash (the same on every
    /// device) and local id. Two of ours with the same time are equivalent and keep the order
    /// they were written in.
    public static func orders(_ lhs: StoredMessage, before rhs: StoredMessage) -> Bool {
        let leftTime = lhs.orderingTime, rightTime = rhs.orderingTime
        if leftTime != rightTime { return leftTime < rightTime }
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        let leftArrival = lhs.arrivalDate, rightArrival = rhs.arrivalDate
        if leftArrival != rightArrival { return leftArrival < rightArrival }
        switch (lhs.direction, rhs.direction) {
        case (.inbound, .outbound): return true
        case (.outbound, .inbound), (.outbound, .outbound): return false
        case (.inbound, .inbound): break
        }
        if let left = lhs.messageHash, let right = rhs.messageHash, left != right {
            return left.lexicographicallyPrecedes(right)
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// The index at which `message` goes in `messages`, which are in conversation order: after
    /// every message that does not come after it, so equivalent messages keep the order they
    /// were added in. Binary search, so a late message costs O(log n) comparisons rather than a
    /// scan or a sort.
    static func insertionIndex(of message: StoredMessage, in messages: [StoredMessage]) -> Int {
        // The common case, a message not older than any other, needs one comparison.
        guard let last = messages.last, orders(message, before: last) else {
            return messages.count
        }
        var low = 0
        var high = messages.count - 1
        while low < high {
            let middle = (low + high) / 2
            if orders(message, before: messages[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }

    /// `messages` in conversation order. A conversation saved in order (every one this version
    /// writes) is returned as it is after one O(n) check; one saved by an earlier version with
    /// other tie rules is sorted once.
    static func inConversationOrder(_ messages: [StoredMessage]) -> [StoredMessage] {
        let isOrdered = zip(messages, messages.dropFirst()).allSatisfy { !orders($1, before: $0) }
        guard !isOrdered else { return messages }
        // A stable sort, so equivalent messages keep their saved order.
        return messages.enumerated().sorted {
            orders($0.element, before: $1.element) || (!orders($1.element, before: $0.element) && $0.offset < $1.offset)
        }.map(\.element)
    }

    /// Remembers the hash of a received message, forgetting the oldest beyond the limit.
    private func rememberSeen(_ hash: Data) {
        seenHashes.append(hash)
        seenHashSet.insert(hash)
        let excess = seenHashes.count - limits.seenMessageHashes
        if excess > 0 {
            for old in seenHashes.prefix(excess) {
                seenHashSet.remove(old)
            }
            seenHashes.removeFirst(excess)
        }
        seenDirty = true
    }

    /// Beyond `limits.peers`, drops strangers, least recently heard first, down to
    /// `limits.peersAfterEviction`, so eviction runs rarely. Protected peers (see
    /// `isStranger(_:)`) are never dropped, so the count may stay above the limit when they
    /// alone fill it.
    private func trimPeers() {
        guard peersByDestination.count > limits.peers else { return }
        let excess = peersByDestination.count - limits.peersAfterEviction
        let candidates = peersByDestination.values
            .filter(isStranger)
            .sorted { ($0.lastHeard ?? .distantPast) < ($1.lastHeard ?? .distantPast) }
        removePeers(Set(candidates.prefix(excess).map(\.destination)))
        peersDirty = true
    }

    // MARK: - Strangers

    /// Replaces the destinations that are never forgotten although they have no conversation:
    /// the saved contacts, and any other peer the app must keep (a blocked identity, a relay
    /// it was told to use). The app model keeps it in step with the contacts.
    ///
    /// - Parameter destinations: The protected `lxmf.delivery` destination hashes.
    public func updateProtectedPeers(_ destinations: Set<Data>) {
        protectedPeers = destinations
    }

    /// Whether a peer may be forgotten: it is not protected (`protectedPeers`), and no message
    /// was ever exchanged with it, so there is no chat and no pending outbound message, whose
    /// sending needs the peer's announced key. A chat whose messages were all deleted still
    /// protects its peer.
    public func isStranger(_ peer: StoredPeer) -> Bool {
        !peer.hasConversation
            && (conversations[peer.destination]?.isEmpty ?? true)
            && !protectedPeers.contains(peer.destination)
    }

    /// Forgets the strangers (see `isStranger(_:)`) not heard for more than
    /// `limits.strangerRetention` (one day by default) before `now`, and the
    /// entries of `heard.json` that old. A peer heard in the future, from a clock that moved
    /// back, is kept until the clock passes it.
    ///
    /// - Parameter now: The current time.
    /// - Returns: The destinations forgotten, in no particular order.
    @discardableResult
    public func pruneStrangers(now: Date) -> [Data] {
        let retention = limits.strangerRetention
        let stale = peersByDestination.values.filter { peer in
            guard isStranger(peer) else { return false }
            guard let heard = peer.lastHeard else { return true }
            return now.timeIntervalSince(heard) > retention
        }
        removePeers(Set(stale.map(\.destination)))
        if !stale.isEmpty {
            peersDirty = true
        }
        let heard = heardPeers
            .mapValues { $0.filter { now.timeIntervalSince($0.value) <= retention } }
            .filter { !$0.value.isEmpty }
        if heard != heardPeers {
            heardPeers = heard
            heardPeersDirty = true
        }
        return stale.map(\.destination)
    }

    /// Decodes a JSON file. Returns nil when the file does not exist; moves an undecodable
    /// file aside and returns nil.
    static func load<Value: Decodable>(_ type: Value.Type, from file: URL) -> Value? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            let aside = file.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return nil
        }
    }

    /// Encodes a value to JSON and writes it atomically.
    static func save<Value: Encodable>(_ value: Value, to file: URL) throws {
        let data = try encoder.encode(value)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    /// A JSON encoder for the store files (a new one each time: encoders are not shared).
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    /// A JSON decoder for the store files.
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}

extension Date {
    /// This time as a store file gives it back. The files keep milliseconds since 1970, and the
    /// conversion there and back changes the last bit of some times. The result no longer changes,
    /// however often it is saved and loaded.
    ///
    /// Every time that goes into a new LXMF message must be one of these: the time is part of the
    /// message hash, by which the recipient recognizes a second copy, and a relaunch builds a
    /// pending message again from the saved time.
    var asStored: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970 * 1000 / 1000)
    }
}

/// A write of `peers.json` started by `MessengerStore.startPeersWrite()`.
public struct PeersWrite: Sendable {
    /// The store's serial queue for `peers.json`.
    let queue: DispatchQueue
    /// The error of the write, once it ran.
    let outcome = WriteOutcome()

    /// Waits until the write ran.
    ///
    /// - Returns: The error of the write, or nil when it succeeded.
    @discardableResult
    public func finish() async -> (any Error)? {
        await withCheckedContinuation { continuation in
            // The queue is serial: this runs after the write.
            queue.async {
                continuation.resume(returning: outcome.error)
            }
        }
    }
}

/// The error of a background write, set on the writing queue and read after it.
final class WriteOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (any Error)?

    /// Records the error of the write.
    func set(_ error: any Error) {
        lock.lock()
        stored = error
        lock.unlock()
    }

    /// The error of the write, if it failed.
    var error: (any Error)? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// Whether a handed-off write of `peers.json` failed, shared between the store and the queue
/// that writes the file.
final class PeersWriteState: @unchecked Sendable {
    private let lock = NSLock()
    private var failed = false

    /// Records that a write failed.
    func recordFailure() {
        lock.lock()
        failed = true
        lock.unlock()
    }

    /// Whether a write failed since the last `takeFailure()`.
    var hasFailure: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    /// Returns whether a write failed, and forgets it.
    func takeFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let value = failed
        failed = false
        return value
    }
}
