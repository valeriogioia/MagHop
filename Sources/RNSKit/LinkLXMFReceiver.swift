// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Whether the signature of a received LXMF message could be checked, and its outcome.
public enum LXMFSignatureStatus: Sendable, Equatable {
    /// The signature matches the sender's key.
    case valid
    /// The signature does not match the sender's key, or the key does not
    /// belong to the source hash.
    case invalid
    /// The sender's key is not known, so the signature cannot be checked
    /// (`LXMessage.SOURCE_UNKNOWN`).
    case sourceUnknown
}

/// Where the public key that checked a signature came from.
public enum LXMFSignatureKeySource: Sendable, Equatable {
    /// The identity the sender revealed on the link the message arrived on (LINKIDENTIFY).
    case linkIdentity
    /// A valid announce of the source destination.
    case announce
}

extension LXMFMessage.Unpacked {
    /// Title as text. Invalid UTF-8 is replaced.
    public var titleText: String {
        String(decoding: title, as: UTF8.self)
    }

    /// Content as text. Invalid UTF-8 is replaced.
    public var contentText: String {
        String(decoding: content, as: UTF8.self)
    }

    /// The `lxmf.delivery` destination hash of a 64-byte public key, or nil
    /// when the key does not have the right length.
    public static func lxmfDeliveryHash(publicKey: Data) -> Data? {
        guard publicKey.count == Identity.keyLength else { return nil }
        let identityHash = RNSHash.truncated(publicKey)
        return RNSHash.truncated(RNSHash.nameHash(KnownAspect.lxmfDelivery.rawValue) + identityHash)
    }

    /// Whether a 64-byte public key is the key of the source of this message:
    /// its `lxmf.delivery` destination hash equals the source hash.
    public func isSourceKey(_ publicKey: Data) -> Bool {
        Self.lxmfDeliveryHash(publicKey: publicKey) == sourceHash
    }

    /// Checks the signature against the 64-byte public key of the sender, as
    /// learned from its announce (`RNS.Identity.recall`) or from the identity it
    /// revealed on the link. Pass nil when the sender is unknown. A key whose
    /// `lxmf.delivery` destination is not the source hash gives `.invalid`.
    public func signatureStatus(senderPublicKey: Data?) -> LXMFSignatureStatus {
        guard let senderPublicKey, senderPublicKey.count == Identity.keyLength else { return .sourceUnknown }
        // The source hash must be the lxmf.delivery destination of that key.
        guard isSourceKey(senderPublicKey) else { return .invalid }
        return signatureValid(senderPublicKey: senderPublicKey) ? .valid : .invalid
    }
}

/// The announces heard so far, by destination hash, so that the sender of a
/// message can be recognized and its signature checked (`RNS.Identity.recall`).
public struct AnnouncedDestinations: Sendable {
    /// What is kept of one announce.
    public struct Entry: Sendable, Equatable {
        /// Destination hash.
        public let destinationHash: Data
        /// The 64-byte public key of the identity.
        public let publicKey: Data
        /// Display name, when the announce carries one.
        public let displayName: String?
        /// Aspect, when known.
        public let aspect: KnownAspect?
        /// When the announce was last heard.
        public let heardAt: Date
    }

    /// Most destinations kept, as many as the path table (`PathTable.defaultCapacity`), so
    /// that the key of every peer the messenger keeps is known. When full, the one heard
    /// longest ago is forgotten.
    public static let capacity = PathTable.defaultCapacity

    /// Entries by destination hash.
    public private(set) var entries: [Data: Entry] = [:]

    /// Creates an empty directory.
    public init() {}

    /// Remembers a valid announce (signature and destination hash). Returns
    /// false, and keeps nothing, for an announce that is not valid.
    @discardableResult
    public mutating func remember(_ announce: Announce, at now: Date = Date()) -> Bool {
        guard announce.isValid else { return false }
        if entries[announce.destinationHash] == nil, entries.count >= Self.capacity,
           let oldest = entries.values.min(by: { $0.heardAt < $1.heardAt }) {
            entries[oldest.destinationHash] = nil
        }
        entries[announce.destinationHash] = Entry(
            destinationHash: announce.destinationHash,
            publicKey: announce.publicKey,
            displayName: announce.displayName,
            aspect: announce.aspect,
            heardAt: now
        )
        return true
    }

    /// The entry of a destination, if its announce was heard.
    public func entry(for destinationHash: Data) -> Entry? {
        entries[destinationHash]
    }
}

/// One LXMF message received over a link, checked.
public struct LinkLXMFDelivery: Sendable, Equatable {
    /// The link it arrived on.
    public let linkID: Data
    /// The message.
    public let message: LXMFMessage.Unpacked
    /// Outcome of the signature check.
    public let signature: LXMFSignatureStatus
    /// Where the key that checked the signature came from; nil when it was not checked.
    public let signatureKeySource: LXMFSignatureKeySource?
    /// Display name of the sender, when its announce was heard.
    public let senderDisplayName: String?
    /// Whether the message is for our destination.
    public let isForUs: Bool
    /// Whether a message with the same hash was already delivered.
    public let isDuplicate: Bool
    /// Whether the message waits for the sender's key, to be checked again
    /// when the sender identifies on the link or announces.
    public let isPendingVerification: Bool

    /// The same delivery with the late outcome of its signature check: the signature, the
    /// key source and the sender's name of `update`, no longer waiting for the key.
    ///
    /// - Parameter update: The late outcome; its message hash should be this message's.
    /// - Returns: The checked delivery, or this one unchanged when `update` is for another message.
    public func checked(by update: LXMFSignatureUpdate) -> LinkLXMFDelivery {
        guard update.messageHash == message.hash else { return self }
        return LinkLXMFDelivery(
            linkID: linkID,
            message: message,
            signature: update.signature,
            signatureKeySource: update.keySource,
            senderDisplayName: update.senderDisplayName ?? senderDisplayName,
            isForUs: isForUs,
            isDuplicate: isDuplicate,
            isPendingVerification: update.signature == .sourceUnknown
        )
    }
}

/// A message that waits for its sender's key, as it arrived: what the app saves so that the
/// signature can still be checked after a relaunch (`LinkLXMFReceiver.restorePending`).
public struct LinkLXMFPendingMessage: Sendable, Equatable {
    /// Hash of the message.
    public let messageHash: Data
    /// Source hash of the message.
    public let sourceHash: Data
    /// The packed message, as received (the bytes the signature check needs).
    public let packed: Data
    /// The link it arrived on.
    public let linkID: Data
    /// When it was received.
    public let receivedAt: Date

    /// Creates a saved pending message.
    public init(messageHash: Data, sourceHash: Data, packed: Data, linkID: Data, receivedAt: Date) {
        self.messageHash = Data(messageHash)
        self.sourceHash = Data(sourceHash)
        self.packed = Data(packed)
        self.linkID = Data(linkID)
        self.receivedAt = receivedAt
    }
}

/// The late outcome of the signature check of a message that arrived while
/// its sender was unknown.
public struct LXMFSignatureUpdate: Sendable, Equatable {
    /// Hash of the message.
    public let messageHash: Data
    /// Source hash of the message.
    public let sourceHash: Data
    /// The link the message arrived on.
    public let linkID: Data
    /// Outcome of the check: `.valid` or `.invalid`.
    public let signature: LXMFSignatureStatus
    /// Where the key came from.
    public let keySource: LXMFSignatureKeySource
    /// Display name of the sender, when its announce was heard.
    public let senderDisplayName: String?
}

/// Turns the data that arrives on delivery links into checked LXMF messages,
/// as `LXMF.LXMRouter.delivery_packet` and `lxmf_delivery` do for the DIRECT method.
///
/// The signature is checked with the first of these keys that is available:
/// the identity the sender revealed on the same link (LINKIDENTIFY), when its
/// `lxmf.delivery` destination is the source hash; then the key of a valid
/// announce of the source hash. The reference uses only announces
/// (`RNS.Identity.recall`); the link identity is just as strong, because the
/// initiator signed the link id with it and the source hash is checked against it.
/// A message whose sender is unknown is kept for a while (`pendingCapacity`,
/// `pendingByteCapacity`, `pendingLifetime`) and checked again when the key becomes known.
///
/// Our announce carries no stamp cost for incoming messages, so stamps on
/// received messages are reported but not required.
public struct LinkLXMFReceiver: Sendable {
    /// A message whose signature could not be checked yet.
    struct PendingMessage: Sendable {
        let message: LXMFMessage.Unpacked
        /// The packed message as it arrived, kept so that the app can save it and restore it.
        let packed: Data
        let linkID: Data
        let receivedAt: Date
    }

    /// Number of message hashes remembered to recognize duplicates.
    public static let rememberedMessages = 1024
    /// Most messages kept waiting for their sender's key. When full, the oldest is dropped.
    public static let pendingCapacity = 200
    /// Most bytes of packed messages kept waiting for their sender's key, all together. When
    /// full, the oldest are dropped. Room for one message of the largest size the engine
    /// receives (25 MB) and some more.
    public static let pendingByteCapacity = 30_000_000
    /// Seconds a message waits for its sender's key before it is dropped from the pending set:
    /// seven days.
    public static let pendingLifetime: TimeInterval = 7 * 86_400

    /// Largest packed message kept waiting for its sender's key, in bytes; a larger one is
    /// still delivered, unverified, but never checked again. The engine sets its incoming limit.
    public var maximumPendingSize = 1_000_000

    /// Hash of our `lxmf.delivery` destination.
    public let destinationHash: Data
    /// The announces heard so far.
    public var directory = AnnouncedDestinations()
    /// Hashes of delivered messages, oldest first.
    private var deliveredHashes: [Data] = []
    /// Messages waiting for their sender's key, oldest first.
    private var pending: [PendingMessage] = []

    /// Creates a receiver for our `lxmf.delivery` destination.
    public init(destinationHash: Data) {
        self.destinationHash = Data(destinationHash)
    }

    /// Hashes of the messages that wait for their sender's key, oldest first.
    public var pendingMessageHashes: [Data] {
        pending.map(\.message.hash)
    }

    /// Source hashes of the messages that wait for their sender's key.
    public var pendingSourceHashes: Set<Data> {
        Set(pending.map(\.message.sourceHash))
    }

    /// The messages that wait for their sender's key, oldest first, as they arrived.
    public var pendingMessages: [LinkLXMFPendingMessage] {
        pending.map {
            LinkLXMFPendingMessage(
                messageHash: $0.message.hash, sourceHash: $0.message.sourceHash,
                packed: $0.packed, linkID: $0.linkID, receivedAt: $0.receivedAt
            )
        }
    }

    /// Total bytes of the packed messages that wait for their sender's key.
    public var pendingByteCount: Int {
        pending.reduce(0) { $0 + $1.packed.count }
    }

    /// Unpacks and checks the plaintext of a data packet received on a link.
    ///
    /// - Parameters:
    ///   - plaintext: The decrypted payload.
    ///   - linkID: The link it arrived on.
    ///   - linkIdentityPublicKey: The 64-byte public key the initiator of that
    ///     link identified with (`LinkSession.remoteIdentityPublicKey`), or nil.
    ///   - now: The time of reception.
    /// - Returns: The delivery, or the reason the bytes are not a message.
    public mutating func receive(
        plaintext: Data,
        linkID: Data,
        linkIdentityPublicKey: Data? = nil,
        at now: Date = Date()
    ) -> Result<LinkLXMFDelivery, LXMFMessage.UnpackError> {
        let message: LXMFMessage.Unpacked
        do {
            message = try LXMFMessage.unpack(plaintext)
        } catch let error as LXMFMessage.UnpackError {
            return .failure(error)
        } catch {
            return .failure(.invalidPayload)
        }
        expirePending(at: now)
        let sender = directory.entry(for: message.sourceHash)
        let duplicate = deliveredHashes.contains(message.hash)
        if !duplicate {
            deliveredHashes.append(message.hash)
            if deliveredHashes.count > Self.rememberedMessages {
                deliveredHashes.removeFirst(deliveredHashes.count - Self.rememberedMessages)
            }
        }

        let status: LXMFSignatureStatus
        let keySource: LXMFSignatureKeySource?
        if let linkIdentityPublicKey, message.isSourceKey(linkIdentityPublicKey) {
            status = message.signatureStatus(senderPublicKey: linkIdentityPublicKey)
            keySource = .linkIdentity
        } else if let sender {
            status = message.signatureStatus(senderPublicKey: sender.publicKey)
            keySource = .announce
        } else {
            status = .sourceUnknown
            keySource = nil
        }

        var waiting = false
        if status == .sourceUnknown, !duplicate {
            waiting = admitPending(PendingMessage(message: message, packed: Data(plaintext), linkID: Data(linkID), receivedAt: now))
        }
        return .success(LinkLXMFDelivery(
            linkID: linkID,
            message: message,
            signature: status,
            signatureKeySource: keySource,
            senderDisplayName: sender?.displayName,
            isForUs: message.destinationHash == destinationHash,
            isDuplicate: duplicate,
            isPendingVerification: waiting
        ))
    }

    /// Puts back a message that waited for its sender's key before a relaunch, as saved from
    /// `pendingMessages`. The bytes come from disk and are checked like received ones.
    ///
    /// A message that does not unpack, whose hash or source does not match the saved ones, that
    /// is not for our destination, larger than `maximumPendingSize`, older than
    /// `pendingLifetime`, or already waiting, is not restored. The limits of the pending set
    /// apply, as for received messages. It is checked with the next announce of its sender.
    ///
    /// - Parameters:
    ///   - saved: The saved message.
    ///   - now: The current time.
    /// - Returns: The delivery as it was received (unverified, waiting), or nil when it is not restored.
    public mutating func restorePending(_ saved: LinkLXMFPendingMessage, at now: Date = Date()) -> LinkLXMFDelivery? {
        expirePending(at: now)
        guard saved.packed.count <= maximumPendingSize,
              saved.receivedAt >= now.addingTimeInterval(-Self.pendingLifetime),
              let message = try? LXMFMessage.unpack(saved.packed),
              message.hash == saved.messageHash, message.sourceHash == saved.sourceHash,
              message.destinationHash == destinationHash,
              !pending.contains(where: { $0.message.hash == message.hash }) else { return nil }
        // A message in the future (a clock that moved back) waits from now, so it still expires.
        let receivedAt = min(saved.receivedAt, now)
        guard admitPending(PendingMessage(message: message, packed: Data(saved.packed), linkID: Data(saved.linkID), receivedAt: receivedAt)) else {
            return nil
        }
        if !deliveredHashes.contains(message.hash) {
            deliveredHashes.append(message.hash)
            if deliveredHashes.count > Self.rememberedMessages {
                deliveredHashes.removeFirst(deliveredHashes.count - Self.rememberedMessages)
            }
        }
        return LinkLXMFDelivery(
            linkID: Data(saved.linkID),
            message: message,
            signature: .sourceUnknown,
            signatureKeySource: nil,
            senderDisplayName: nil,
            isForUs: true,
            isDuplicate: false,
            isPendingVerification: true
        )
    }

    /// Stops waiting for the key of the messages that `matches` selects (a blocked sender, a
    /// deleted chat): they are never checked again.
    ///
    /// - Returns: Hashes of the messages dropped, oldest first.
    @discardableResult
    public mutating func removePending(where matches: (LinkLXMFPendingMessage) -> Bool) -> [Data] {
        let removed = pendingMessages.filter(matches).map(\.messageHash)
        guard !removed.isEmpty else { return [] }
        let set = Set(removed)
        pending.removeAll { set.contains($0.message.hash) }
        return removed
    }

    /// Adds a message to the pending set, in arrival order, and drops the oldest ones while the
    /// set holds more than `pendingCapacity` messages or `pendingByteCapacity` bytes.
    ///
    /// - Returns: Whether the message is kept: false when it is larger than `maximumPendingSize`,
    ///   or when it is the oldest and the limits dropped it at once.
    private mutating func admitPending(_ entry: PendingMessage) -> Bool {
        guard entry.packed.count <= min(maximumPendingSize, Self.pendingByteCapacity) else { return false }
        let index = pending.firstIndex { $0.receivedAt > entry.receivedAt } ?? pending.endIndex
        pending.insert(entry, at: index)
        var bytes = pendingByteCount
        while pending.count > Self.pendingCapacity || bytes > Self.pendingByteCapacity {
            bytes -= pending.removeFirst().packed.count
        }
        return pending.contains { $0.message.hash == entry.message.hash }
    }

    /// Checks again the waiting messages of a link whose initiator just
    /// identified itself. Only messages whose source hash is the
    /// `lxmf.delivery` destination of `publicKey` are checked; the others keep waiting.
    ///
    /// - Parameters:
    ///   - linkID: The link.
    ///   - publicKey: The 64-byte public key the initiator identified with.
    ///   - now: The current time, to drop messages that waited too long.
    /// - Returns: The new outcomes, oldest message first.
    public mutating func linkIdentified(linkID: Data, publicKey: Data, at now: Date = Date()) -> [LXMFSignatureUpdate] {
        expirePending(at: now)
        guard let sourceHash = LXMFMessage.Unpacked.lxmfDeliveryHash(publicKey: publicKey) else { return [] }
        return resolvePending(keySource: .linkIdentity, publicKey: publicKey) {
            $0.linkID == linkID && $0.message.sourceHash == sourceHash
        }
    }

    /// Remembers a valid announce, as `directory.remember` does, and checks
    /// again the waiting messages from that destination.
    ///
    /// Only an announce a node that enforces stamps accepts (`Announce.isAccepted`: valid
    /// signature, destination hash, and destination stamp) is remembered. Without the stamp
    /// check, anyone could flood the directory with free announces and push out the keys of
    /// real senders.
    ///
    /// - Parameters:
    ///   - announce: The announce. One that is not accepted is ignored.
    ///   - now: The time of reception.
    /// - Returns: Whether the announce was remembered, and the new outcomes, oldest message first.
    public mutating func remember(_ announce: Announce, at now: Date = Date()) -> (remembered: Bool, updates: [LXMFSignatureUpdate]) {
        guard announce.isAccepted, directory.remember(announce, at: now) else { return (false, []) }
        expirePending(at: now)
        let sourceHash = announce.destinationHash
        let updates = resolvePending(keySource: .announce, publicKey: announce.publicKey) {
            $0.message.sourceHash == sourceHash
        }
        return (true, updates)
    }

    /// Drops the waiting messages that arrived more than `pendingLifetime` before `now`.
    ///
    /// - Returns: Hashes of the messages dropped, oldest first.
    @discardableResult
    public mutating func expirePending(at now: Date = Date()) -> [Data] {
        let limit = now.addingTimeInterval(-Self.pendingLifetime)
        let expired = pending.filter { $0.receivedAt < limit }
        guard !expired.isEmpty else { return [] }
        pending.removeAll { $0.receivedAt < limit }
        return expired.map(\.message.hash)
    }

    /// Checks the waiting messages that `matches` selects with `publicKey`,
    /// removes them from the pending set, and returns their outcomes.
    private mutating func resolvePending(
        keySource: LXMFSignatureKeySource,
        publicKey: Data,
        where matches: (PendingMessage) -> Bool
    ) -> [LXMFSignatureUpdate] {
        var updates: [LXMFSignatureUpdate] = []
        var kept: [PendingMessage] = []
        for entry in pending {
            guard matches(entry) else {
                kept.append(entry)
                continue
            }
            let status = entry.message.signatureStatus(senderPublicKey: publicKey)
            guard status != .sourceUnknown else {
                kept.append(entry)
                continue
            }
            updates.append(LXMFSignatureUpdate(
                messageHash: entry.message.hash,
                sourceHash: entry.message.sourceHash,
                linkID: entry.linkID,
                signature: status,
                keySource: keySource,
                senderDisplayName: directory.entry(for: entry.message.sourceHash)?.displayName
            ))
        }
        pending = kept
        return updates
    }
}
