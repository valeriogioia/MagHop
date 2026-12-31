// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// An LXMF message sealed for propagated delivery: encrypted to the recipient
/// so that a propagation node can store it without reading it
/// (`LXMessage.pack` with `desired_method = PROPAGATED`, LXMF 1.3.2).
///
/// The `lxmf_data` that travels through propagation nodes is:
///
///     destination hash (16) | IdentityEncryption token of the packed message without its destination hash
///
/// Its SHA-256 is the transient ID, which names the message on every node.
/// When it is deposited, the propagation stamp (`LXMFPropagationStamp`) follows
/// it; nodes strip the stamp again before they hand the message to its recipient.
public struct LXMFPropagatedMessage: Sendable, Equatable {
    /// Why a message was not sealed.
    public enum SealError: Error, Sendable, Equatable {
        /// The packed message is shorter than its two hashes, or its destination is not the recipient.
        case wrongRecipient
    }

    /// The packed and signed message (`LXMessage.packed`).
    public let packed: LXMFMessage.Packed
    /// Destination hash followed by the encrypted message, without a stamp.
    public let lxmfData: Data
    /// SHA-256 of `lxmfData` (`LXMessage.transient_id`).
    public let transientID: Data
    /// Identifier of the ratchet the message was encrypted to, or nil for the identity key.
    public let ratchetID: Data?

    /// Hash of the recipient's `lxmf.delivery` destination.
    public var destinationHash: Data {
        Data(lxmfData.prefix(LXMFMessage.hashLength))
    }

    /// Encrypts a packed message for its recipient, to the announced ratchet when
    /// there is one, as `RNS.Destination.encrypt` does.
    ///
    /// - Parameters:
    ///   - packed: The message, packed and signed with `LXMFMessage.pack`; it
    ///     includes the recipient's message stamp when the recipient requires one.
    ///   - recipient: The recipient, from its `lxmf.delivery` announce.
    public static func seal(_ packed: LXMFMessage.Packed, recipient: LXMFRecipient) throws -> LXMFPropagatedMessage {
        try seal(packed, destinationHash: recipient.destinationHash, recipientPublicKey: recipient.publicKey, ratchet: recipient.ratchet)
    }

    /// Encrypts a packed message for the identity with the given public key.
    ///
    /// - Parameters:
    ///   - packed: The packed and signed message.
    ///   - destinationHash: The recipient's `lxmf.delivery` destination hash; must be the message's destination.
    ///   - recipientPublicKey: The 64-byte public key of the recipient identity.
    ///   - ratchet: The ratchet public key from the recipient's latest announce, or nil.
    public static func seal(
        _ packed: LXMFMessage.Packed,
        destinationHash: Data,
        recipientPublicKey: Data,
        ratchet: Data?
    ) throws -> LXMFPropagatedMessage {
        let plaintext = try body(of: packed, destinationHash: destinationHash)
        let token = try IdentityEncryption.encrypt(plaintext, recipientPublicKey: recipientPublicKey, ratchet: ratchet)
        return make(packed: packed, destinationHash: destinationHash, token: token, ratchet: ratchet)
    }

    /// Deterministic variant for test vectors: the ephemeral key and the IV are
    /// given instead of drawn at random. Never reuse them for real traffic.
    public static func seal(
        _ packed: LXMFMessage.Packed,
        destinationHash: Data,
        recipientPublicKey: Data,
        ratchet: Data?,
        ephemeralPrivateKey: Data,
        iv: Data
    ) throws -> LXMFPropagatedMessage {
        let plaintext = try body(of: packed, destinationHash: destinationHash)
        let token = try IdentityEncryption.encrypt(
            plaintext, recipientPublicKey: recipientPublicKey, ratchet: ratchet, ephemeralPrivateKey: ephemeralPrivateKey, iv: iv
        )
        return make(packed: packed, destinationHash: destinationHash, token: token, ratchet: ratchet)
    }

    /// `lxmfData` followed by a propagation stamp: what is deposited on a node.
    public func stamped(with stamp: Data) -> Data {
        lxmfData + Data(stamp)
    }

    /// The packed message without its destination hash, after checking that the destination is the recipient.
    private static func body(of packed: LXMFMessage.Packed, destinationHash: Data) throws -> Data {
        let bytes = Data(packed.bytes)
        guard bytes.count > LXMFMessage.hashLength, destinationHash.count == LXMFMessage.hashLength,
              Data(bytes.prefix(LXMFMessage.hashLength)) == Data(destinationHash) else {
            throw SealError.wrongRecipient
        }
        return Data(bytes.dropFirst(LXMFMessage.hashLength))
    }

    /// Assembles the sealed message from the encryption token.
    private static func make(packed: LXMFMessage.Packed, destinationHash: Data, token: Data, ratchet: Data?) -> LXMFPropagatedMessage {
        let lxmfData = Data(destinationHash) + token
        return LXMFPropagatedMessage(
            packed: packed,
            lxmfData: lxmfData,
            transientID: RNSHash.full(lxmfData),
            ratchetID: ratchet.map(IdentityEncryption.ratchetID)
        )
    }
}

/// One message ready to be deposited on a propagation node: the sealed
/// message, its propagation stamp, and the container the node receives.
///
/// The container is the MessagePack array `[time, [lxmf_data | stamp]]`, with
/// the time as a double (`LXMessage.propagation_packed`). Send it over a link
/// to the node's `lxmf.propagation` destination: as one link DATA packet when
/// `representation` is `.packet` (the node proves the packet when it accepts
/// the message), otherwise as a Resource with the application flag set (the
/// transfer completes when it accepts it). A node that refuses the stamp
/// answers with a link packet that `LXMFPropagationSync.depositRejection` reads,
/// then tears the link down.
///
/// A client without a peering key may deposit only one message per transfer:
/// nodes tear down the link when a resource from a client holds more.
public struct LXMFPropagationDeposit: Sendable, Equatable {
    /// How the container travels over the link.
    public enum Representation: Sendable, Equatable {
        /// One link DATA packet.
        case packet
        /// A Resource with the application flag set.
        case resource
    }

    /// Why a deposit was not prepared.
    public enum PreparationError: Error, Sendable, Equatable {
        /// The stamp is not `LXMFPropagationStamp.length` bytes long.
        case invalidStamp
        /// The node announces that it does not accept messages from clients.
        case nodeDisabled
        /// The stamped message is larger than the node accepts. Carries its size in bytes.
        case tooLargeForNode(Int)
    }

    /// Why a container was not read.
    public enum ContainerError: Error, Sendable, Equatable {
        /// Not MessagePack, or not the array `[time, [messages]]`.
        case malformed
        /// A message of the list is not a binary value.
        case invalidMessage
    }

    /// Largest container sent as one link packet (`LXMessage.LINK_PACKET_MAX_CONTENT`
    /// with default Reticulum parameters: link MDU 431 minus `LXMF_OVERHEAD` 112).
    public static let linkPacketMaxContent = 319

    /// The sealed message.
    public let message: LXMFPropagatedMessage
    /// The propagation stamp.
    public let stamp: Data
    /// Value of the stamp for the transient ID.
    public let stampValue: Double
    /// Time written into the container, seconds since the Unix epoch.
    public let timestamp: Double
    /// The bytes to send to the node.
    public let container: Data

    /// Transient ID of the deposited message.
    public var transientID: Data {
        message.transientID
    }

    /// `lxmf_data | stamp`, as the node stores it. Its size is what the node's
    /// per-transfer limit applies to.
    public var stampedData: Data {
        message.stamped(with: stamp)
    }

    /// How the container travels: as one packet when it fits, as in `LXMessage.pack`.
    public var representation: Representation {
        container.count <= Self.linkPacketMaxContent ? .packet : .resource
    }

    /// Wraps a sealed message and its stamp in a container.
    ///
    /// - Parameters:
    ///   - message: The sealed message.
    ///   - stamp: A propagation stamp for `message.transientID`.
    ///   - timestamp: Time to write into the container. The node does not use it.
    public init(message: LXMFPropagatedMessage, stamp: Data, timestamp: Double = Date().timeIntervalSince1970) throws {
        guard stamp.count == LXMFPropagationStamp.length else { throw PreparationError.invalidStamp }
        self.message = message
        self.stamp = Data(stamp)
        self.stampValue = LXMFPropagationStamp.value(transientID: message.transientID, stamp: stamp)
        self.timestamp = timestamp
        self.container = try Self.container(stampedMessages: [message.stamped(with: stamp)], timestamp: timestamp)
    }

    /// Packs, seals, and stamps a message for a propagation node.
    ///
    /// The propagation stamp is generated at `node.requiredStampCost`, or at
    /// `minimumStampCost` when that is higher, which can take a while: see
    /// `LXMFPropagationStamp.generate`. Cancel the calling task to stop it.
    ///
    /// - Parameters:
    ///   - message: The message. Its source must be the `lxmf.delivery` destination of `signer`.
    ///   - signer: The identity of the sender.
    ///   - recipient: The recipient, from its `lxmf.delivery` announce.
    ///   - messageStamp: The recipient's message stamp when it requires one (`LXMFMessage.generateStamp`).
    ///   - node: What the chosen propagation node announced.
    ///   - minimumStampCost: Lowest cost to stamp for, even when the node asks for less. The stamp
    ///     stays with the message when nodes sync, and a node drops messages stamped below what
    ///     the next node accepts (`LXMPeer.sync`).
    ///   - timestamp: Time to write into the container.
    ///   - workerCount: Number of parallel workers of the stamp search.
    ///   - priority: Priority of the stamp search.
    ///   - onSealed: Receives the transient ID as soon as the message is sealed, before the search
    ///     for the stamp.
    public static func prepare(
        message: LXMFMessage,
        signer: Identity,
        recipient: LXMFRecipient,
        messageStamp: Data? = nil,
        node: LXMFPropagationNodeInfo,
        minimumStampCost: Double = 0,
        timestamp: Double = Date().timeIntervalSince1970,
        workerCount: Int? = nil,
        priority: TaskPriority? = nil,
        onSealed: (@Sendable (Data) -> Void)? = nil
    ) async throws -> LXMFPropagationDeposit {
        guard node.isEnabled else { throw PreparationError.nodeDisabled }
        let packed = try message.pack(signer: signer, stamp: messageStamp)
        let sealed = try LXMFPropagatedMessage.seal(packed, recipient: recipient)
        let size = sealed.lxmfData.count + LXMFPropagationStamp.length
        guard node.accepts(messageSize: size) else { throw PreparationError.tooLargeForNode(size) }
        onSealed?(sealed.transientID)
        let search = try await LXMFPropagationStamp.generate(
            transientID: sealed.transientID, cost: max(node.requiredStampCost, minimumStampCost), workerCount: workerCount, priority: priority
        )
        return try LXMFPropagationDeposit(message: sealed, stamp: search.stamp, timestamp: timestamp)
    }

    /// The container of stamped messages: `[timestamp, [message, ...]]`.
    public static func container(stampedMessages: [Data], timestamp: Double) throws -> Data {
        try MsgPack.encode(.array([.double(timestamp), .array(stampedMessages.map { .binary(Data($0)) })]))
    }

    /// Reads a container as a node does (`LXMRouter.propagation_resource_concluded`):
    /// an array of exactly two elements, the second an array of binary messages.
    /// The reference does not use the time: it is nil when it is not a number.
    /// The data is untrusted.
    public static func parseContainer(_ data: Data) throws(ContainerError) -> (timestamp: Double?, messages: [Data]) {
        guard let items = (try? MsgPack.decode(Data(data)))?.arrayValue, items.count == 2,
              let list = items[1].arrayValue else {
            throw .malformed
        }
        let timestamp = items[0].numberValue
        var messages: [Data] = []
        messages.reserveCapacity(list.count)
        for item in list {
            guard let bytes = item.binaryValue else { throw .invalidMessage }
            messages.append(bytes)
        }
        return (timestamp, messages)
    }
}

/// Opening messages downloaded from a propagation node, as `LXMRouter.lxmf_propagation`
/// does for a message addressed to one of our delivery destinations.
public enum LXMFPropagationDownload {
    /// Why a downloaded message was not opened.
    public enum Failure: Error, Sendable, Equatable {
        /// Shorter than `LXMFPropagationStamp.lxmfOverhead`: the reference ignores it.
        case tooShort
        /// Addressed to another destination.
        case otherDestination
        /// No key opens the encrypted part.
        case decryptionFailed
        /// The decrypted message does not unpack.
        case invalidMessage
    }

    /// A downloaded message, opened.
    public struct Received: Sendable, Equatable {
        /// SHA-256 of the downloaded data: name the message with it in the
        /// `haves` of the next `/get` request, and to detect duplicates.
        public let transientID: Data
        /// The packed message as the recipient reads it: destination hash followed by the decrypted data.
        public let deliveryData: Data
        /// The unpacked message. Check its signature against the sender's public
        /// key and, when we require one, its message stamp.
        public let message: LXMFMessage.Unpacked
    }

    /// Opens one message from a `/get` download response.
    ///
    /// - Parameters:
    ///   - lxmfData: One element of the response: destination hash followed by the encrypted message.
    ///   - identity: Our identity, which owns the `lxmf.delivery` destination.
    ///   - ratchetPrivateKeys: Private keys of the ratchets we announced, newest first.
    ///   - enforceRatchets: When true, a message encrypted to the identity key is refused.
    public static func open(
        _ lxmfData: Data,
        identity: Identity,
        ratchetPrivateKeys: [Data] = [],
        enforceRatchets: Bool = false
    ) -> Result<Received, Failure> {
        let data = Data(lxmfData)
        guard data.count >= LXMFPropagationStamp.lxmfOverhead else { return .failure(.tooShort) }
        let destinationHash = Data(data.prefix(LXMFMessage.hashLength))
        guard destinationHash == identity.destinationHash(for: .lxmfDelivery) else { return .failure(.otherDestination) }
        guard let plaintext = IdentityEncryption.decrypt(
            Data(data.dropFirst(LXMFMessage.hashLength)), identity: identity,
            ratchetPrivateKeys: ratchetPrivateKeys, enforceRatchets: enforceRatchets
        ) else {
            return .failure(.decryptionFailed)
        }
        let deliveryData = destinationHash + plaintext
        guard let message = try? LXMFMessage.unpack(deliveryData) else { return .failure(.invalidMessage) }
        return .success(Received(transientID: RNSHash.full(data), deliveryData: deliveryData, message: message))
    }
}
