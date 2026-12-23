// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// The initiator side of one Reticulum link (`RNS.Link` created with a
/// destination), as a state machine driven by received packets and a clock.
///
/// It builds the link request (LINKREQUEST) with an ephemeral X25519 key and
/// an ephemeral Ed25519 key, stamped for the link cost the destination
/// announced. It checks the link proof against the destination's identity,
/// derives the link key (HKDF-SHA256, salt the link id), and sends the RTT
/// packet. Once the link is active it sends keepalives, marks the link stale
/// and closes it when the destination goes silent, identifies us when asked
/// (LINKIDENTIFY), and passes data, requests, and resources to `LinkTransfers`.
///
/// It does no I/O: the caller sends `requestPacket`, feeds every packet that
/// `isAddressed(_:)` accepts to `receive(_:at:)`, calls `tick(at:)` about once
/// a second, and sends the packets of every output in order.
public struct LinkInitiator: Sendable {
    /// Where the link stands (`RNS.Link.status`).
    public enum State: Sendable, Equatable {
        /// The request was sent; no valid proof yet (`RNS.Link.PENDING`).
        case pending
        /// The proof arrived and the RTT packet was sent (`RNS.Link.ACTIVE`).
        case active
        /// Nothing arrived for the stale time; the link closes soon unless something arrives (`RNS.Link.STALE`).
        case stale
        /// The link is closed (`RNS.Link.CLOSED`).
        case closed(LinkSession.CloseReason)
    }

    /// Something that happened on the link.
    public enum Event: Sendable, Equatable {
        /// The destination proved the link: it is active. Carries the RTT and the MTU it confirmed.
        case established(rtt: TimeInterval, mtu: Int)
        /// Nothing arrived for the stale time.
        case stale
        /// The link closed. When we closed it, a LINKCLOSE packet is among the packets.
        case closed(LinkSession.CloseReason)
        /// Data, a proof, a response, or a resource event (see `LinkTransfers.Event`).
        case transfer(LinkTransfers.Event)
        /// A packet for the link was not used. Carries a readable reason.
        case dropped(String)
    }

    /// The result of one call: events in order, and raw packets to send in order.
    public struct Output: Sendable {
        /// What happened.
        public var events: [Event] = []
        /// Raw packets to write to the interface, unframed.
        public var packets: [Data] = []

        /// Creates an empty output.
        public init() {}
    }

    /// Why a link could not be opened, or why an operation is not possible.
    public enum Error: Swift.Error, Sendable, Equatable {
        /// The destination hash or the next hop is not 16 bytes, or the public key not 64 bytes.
        case invalidArgument(String)
        /// The link cost is not within 0 to `Stamp.linkCostCap`.
        case invalidLinkCost(Double)
        /// No key stamp was found within the attempts allowed.
        case stampNotFound
        /// The link is not active.
        case notActive
        /// The data could not be sent (see `LinkTransfers.SendError`).
        case send(LinkTransfers.SendError)
    }

    /// Default time allowed for the first hop, in seconds (`RNS.Reticulum.DEFAULT_PER_HOP_TIMEOUT`).
    public static let firstHopTimeout: TimeInterval = 6

    /// Hash of the destination the link goes to.
    public let destinationHash: Data
    /// The 64-byte public key of the destination's identity, which signs the link proof.
    public let destinationPublicKey: Data
    /// The link id.
    public let linkID: Data
    /// The raw LINKREQUEST packet, to send once.
    public let requestPacket: Data
    /// The MTU asked for in the signalling bytes.
    public let requestedMTU: Int
    /// Our ephemeral X25519 public key, which is also the key stamp.
    public let encryptionPublicKey: Data
    /// Our ephemeral Ed25519 public key for this link.
    public let signingPublicKey: Data
    /// When the request was built.
    public let requestedAt: Date
    /// Seconds allowed for the proof to arrive.
    public let establishmentTimeout: TimeInterval
    /// Current state.
    public private(set) var state: State = .pending
    /// Round-trip time, known once the link is active.
    public private(set) var rtt: TimeInterval?
    /// The MTU confirmed by the destination, once the link is active.
    public private(set) var mtu: Int?
    /// When the link became active.
    public private(set) var activatedAt: Date?
    /// Keepalive interval derived from the RTT (`RNS.Link.__update_keepalive`).
    public private(set) var keepaliveInterval: TimeInterval = LinkSession.keepaliveMax
    /// Data, requests, and resources, once the link is active.
    public private(set) var transfers: LinkTransfers?
    /// Limits and policies for `transfers`.
    public let configuration: LinkTransfers.Configuration

    /// Our ephemeral X25519 private key.
    private let encryptionKey: Data
    /// Our ephemeral Ed25519 private key (seed).
    private let signingKey: Data
    /// When the latest packet of the destination arrived; the time of the request before that.
    public private(set) var lastInbound: Date
    private var lastOutbound: Date
    private var lastKeepalive: Date = .distantPast
    private var staleDeadline: Date?

    /// Seconds without inbound traffic after which the link becomes stale.
    public var staleTime: TimeInterval {
        keepaliveInterval * LinkSession.staleFactor
    }

    /// The link MDU: the longest plaintext of one data packet, once the link is active.
    public var mdu: Int? {
        transfers?.mdu
    }

    /// Whether the link is active (or stale but not closed yet).
    public var isActive: Bool {
        state == .active || state == .stale
    }

    /// Opens a link: searches an ephemeral X25519 key whose key stamp meets
    /// the link cost, then builds the request (`RNS.Link.__initiate`).
    ///
    /// The search hashes about 2^cost keys: a few thousand for the default
    /// cost of 12.5, which takes a fraction of a second.
    ///
    /// - Parameters:
    ///   - destinationHash: Hash of the destination.
    ///   - destinationPublicKey: The 64-byte public key of its identity, from its announce.
    ///   - linkCost: The link cost the destination announced; nil when it
    ///     announced none, in which case the reference stamps with 12.5 (`ALWAYS_STAMP_LRS`).
    ///   - nextHop: The transport id of the next hop when the destination is
    ///     more than one hop away (`LXMFRecipient.nextHop`), or nil.
    ///   - hops: Hops to the destination, for the establishment timeout.
    ///   - mtu: The MTU to ask for.
    ///   - establishmentTimeout: Seconds to wait for the proof; by default 6 s for the first hop plus 6 s per hop.
    ///   - configuration: Limits and policies for the link's traffic.
    ///   - clock: The clock of the times the caller passes to `tick` and `receive`.
    public static func open(
        destinationHash: Data,
        destinationPublicKey: Data,
        linkCost: Double?,
        nextHop: Data? = nil,
        hops: Int = 1,
        mtu: Int = LinkRequest.defaultMTU,
        establishmentTimeout: TimeInterval? = nil,
        configuration: LinkTransfers.Configuration = LinkTransfers.Configuration(),
        clock: @Sendable () -> Date = { Date() }
    ) async throws -> LinkInitiator {
        let cost = linkCost ?? Stamp.defaultLinkRequestCost
        guard cost.isFinite, cost >= 0, cost <= Stamp.linkCostCap else { throw Error.invalidLinkCost(cost) }
        let signing = Curve25519.Signing.PrivateKey()
        let material = Data(destinationHash) + signing.publicKey.rawRepresentation
        let search = Task.detached(priority: Task.currentPriority) {
            try searchStampedKey(material: material, cost: cost).rawRepresentation
        }
        let keyBytes = try await withTaskCancellationHandler {
            try await search.value
        } onCancel: {
            search.cancel()
        }
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: keyBytes)
        // The request time is taken after the search, when the request is ready to go.
        return try LinkInitiator(
            destinationHash: destinationHash,
            destinationPublicKey: destinationPublicKey,
            encryptionKey: key,
            signingKey: signing,
            nextHop: nextHop,
            hops: hops,
            mtu: mtu,
            establishmentTimeout: establishmentTimeout,
            configuration: configuration,
            at: clock()
        )
    }

    /// Searches an X25519 key whose key stamp meets `cost` for `material`
    /// (`RNS.Stamps.generate_stamped_key`): SHA-256(material | public key) must
    /// not be above the target of the cost. Checks for cancellation regularly.
    ///
    /// - Parameters:
    ///   - material: Destination hash followed by our Ed25519 public key.
    ///   - cost: The link cost.
    ///   - maximumAttempts: Keys tried before giving up.
    /// - Throws: `Error.stampNotFound`, or `CancellationError`.
    public static func searchStampedKey(
        material: Data,
        cost: Double,
        maximumAttempts: Int = 1 << 26
    ) throws -> Curve25519.KeyAgreement.PrivateKey {
        let target = Stamp.Target(cost: cost)
        for attempt in 0 ..< maximumAttempts {
            if attempt & 0xFF == 0xFF { try Task.checkCancellation() }
            let key = Curve25519.KeyAgreement.PrivateKey()
            if target.accepts(digest: Stamp.digest(material: material, stamp: key.publicKey.rawRepresentation)) {
                return key
            }
        }
        throw Error.stampNotFound
    }

    /// Builds the link request with given keys. `open` draws the keys; this
    /// initializer is for test vectors and for callers that search the key themselves.
    ///
    /// - Parameters:
    ///   - destinationHash: Hash of the destination (16 bytes).
    ///   - destinationPublicKey: The 64-byte public key of its identity.
    ///   - encryptionKey: Our ephemeral X25519 key, stamped for the link cost.
    ///   - signingKey: Our ephemeral Ed25519 key.
    ///   - nextHop: The transport id of the next hop, or nil to send the request as a HEADER_1 broadcast.
    ///   - hops: Hops to the destination, for the establishment timeout.
    ///   - mtu: The MTU to ask for.
    ///   - establishmentTimeout: Seconds to wait for the proof; by default 6 s for the first hop plus 6 s per hop.
    ///   - configuration: Limits and policies for the link's traffic.
    ///   - now: The time of the request.
    public init(
        destinationHash: Data,
        destinationPublicKey: Data,
        encryptionKey: Curve25519.KeyAgreement.PrivateKey,
        signingKey: Curve25519.Signing.PrivateKey,
        nextHop: Data? = nil,
        hops: Int = 1,
        mtu: Int = LinkRequest.defaultMTU,
        establishmentTimeout: TimeInterval? = nil,
        configuration: LinkTransfers.Configuration = LinkTransfers.Configuration(),
        at now: Date = Date()
    ) throws(Error) {
        guard destinationHash.count == RNSHash.truncatedLength else { throw .invalidArgument("destination hash") }
        guard destinationPublicKey.count == Identity.keyLength,
              (try? Curve25519.Signing.PublicKey(rawRepresentation: Data(destinationPublicKey.suffix(32)))) != nil else {
            throw .invalidArgument("destination public key")
        }
        if let nextHop, nextHop.count != RNSHash.truncatedLength { throw .invalidArgument("next hop") }
        let mtu = max(1, min(mtu, LinkRequest.mtuMask))
        let encryptionPublicKey = encryptionKey.publicKey.rawRepresentation
        let signingPublicKey = signingKey.publicKey.rawRepresentation
        let signalling = LinkPacket.signallingBytes(mtu: mtu, mode: LinkRequest.modeAES256CBC)

        // HEADER_1 broadcast, or HEADER_2 in transport to the next hop; SINGLE destination, LINKREQUEST.
        var raw = Data([nextHop == nil ? 0x02 : 0x40 | 0x10 | 0x02, 0x00])
        if let nextHop { raw.append(Data(nextHop)) }
        raw.append(Data(destinationHash))
        raw.append(LinkPacket.Context.none)
        raw.append(encryptionPublicKey)
        raw.append(signingPublicKey)
        raw.append(signalling)
        guard let packet = try? Packet(raw: raw) else { throw .invalidArgument("request packet") }

        self.destinationHash = Data(destinationHash)
        self.destinationPublicKey = Data(destinationPublicKey)
        linkID = LinkRequest.linkID(of: packet)
        requestPacket = raw
        requestedMTU = mtu
        self.encryptionPublicKey = encryptionPublicKey
        self.signingPublicKey = signingPublicKey
        self.encryptionKey = encryptionKey.rawRepresentation
        self.signingKey = signingKey.rawRepresentation
        requestedAt = now
        self.establishmentTimeout = establishmentTimeout
            ?? Self.firstHopTimeout + LinkSession.establishmentTimeoutPerHop * Double(max(1, hops))
        self.configuration = configuration
        lastInbound = now
        lastOutbound = now
    }

    /// The value of our key stamp for this destination (`RNS.Stamps.stamp_value`).
    public var stampValue: Double {
        Stamp.value(material: destinationHash + signingPublicKey, stamp: encryptionPublicKey)
    }

    /// True when the packet belongs to this link: addressed to the link id with the destination type `link`.
    public func isAddressed(_ packet: Packet) -> Bool {
        packet.destinationType == .link && packet.destinationHash == linkID
    }

    // MARK: - Receiving

    /// Handles one received packet of the link.
    ///
    /// - Parameters:
    ///   - packet: The packet. Packets that `isAddressed(_:)` refuses give an empty output.
    ///   - now: The time of reception.
    /// - Returns: Events and packets to send.
    public mutating func receive(_ packet: Packet, at now: Date = Date()) -> Output {
        var output = Output()
        guard isAddressed(packet) else { return output }
        switch state {
        case .closed:
            output.events.append(.dropped("the link is closed"))
            return output
        case .pending:
            guard packet.packetType == .proof, packet.context == LinkPacket.Context.linkRequestProof else {
                output.events.append(.dropped("packet before the link proof"))
                return output
            }
            validateProof(packet, at: now, into: &output)
            return finish(output, at: now)
        case .active, .stale:
            break
        }

        // RNS.Link.__receive: the initiator ignores keepalive requests altogether.
        if packet.packetType == .data, packet.context == LinkPacket.Context.keepalive,
           packet.data == Data([LinkPacket.keepaliveRequest]) {
            output.events.append(.dropped("keepalive request on the initiator side"))
            return output
        }
        lastInbound = now
        if state == .stale {
            state = .active
            staleDeadline = nil
        }

        switch (packet.packetType, packet.context) {
        case (.proof, LinkPacket.Context.linkRequestProof):
            output.events.append(.dropped("link proof on a link that is already active"))
        case (.data, LinkPacket.Context.keepalive):
            break
        case (.data, LinkPacket.Context.linkClose):
            guard let plaintext = transfers?.cipher.decrypt(packet.data), plaintext == linkID else {
                output.events.append(.dropped("LINKCLOSE that does not carry the link id"))
                return output
            }
            closeLocally(.destinationClosed, into: &output)
        case (.data, LinkPacket.Context.roundTripTime), (.data, LinkPacket.Context.linkIdentify):
            output.events.append(.dropped("context 0x\(String(format: "%02x", packet.context)) is for the destination side"))
        default:
            guard var transfers, let result = transfers.handle(packet, at: now) else {
                output.events.append(.dropped("context 0x\(String(format: "%02x", packet.context)) is not supported"))
                return output
            }
            self.transfers = transfers
            output.events += result.events.map { .transfer($0) }
            output.packets += result.packets
            if result.closeLink {
                output.packets.append(closePacket())
                closeLocally(.initiatorClosed, into: &output)
            }
        }
        return finish(output, at: now)
    }

    /// Checks the link proof and activates the link (`RNS.Link.validate_proof`).
    private mutating func validateProof(_ packet: Packet, at now: Date, into output: inout Output) {
        let data = packet.data
        let base = 64 + IdentityEncryption.x25519KeyLength
        guard data.count == base || data.count == base + LinkRequest.signallingLength else {
            output.events.append(.dropped("link proof of \(data.count) bytes"))
            return
        }
        var signalling = Data()
        var confirmedMTU: Int?
        if data.count > base {
            let bytes = data.slice(base, LinkRequest.signallingLength)
            let mode = bytes[0] >> 5
            guard mode == LinkRequest.modeAES256CBC else {
                output.events.append(.dropped("link proof with mode \(mode)"))
                return
            }
            let mtu = LinkPacket.mtu(fromSignalling: bytes) ?? LinkRequest.defaultMTU
            guard mtu == 0 || mtu >= LinkRequest.minimumMTU else {
                output.events.append(.dropped("link proof with an MTU of \(mtu)"))
                return
            }
            // A zero MTU counts as none, as in the reference.
            confirmedMTU = mtu == 0 ? nil : mtu
            signalling = LinkPacket.signallingBytes(mtu: mtu, mode: mode)
        }
        let peerKey = data.slice(64, IdentityEncryption.x25519KeyLength)
        let signed = linkID + peerKey + Data(destinationPublicKey.suffix(32)) + signalling
        guard let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(destinationPublicKey.suffix(32))),
              verifier.isValidSignature(data.slice(0, 64), for: signed) else {
            output.events.append(.dropped("link proof with an invalid signature"))
            return
        }
        guard let ephemeral = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: encryptionKey),
              let secret = try? LinkHandshake.sharedSecret(ephemeralKey: ephemeral, peerPublicKey: peerKey),
              let cipher = try? LinkCipher(linkID: linkID, derivedKey: LinkHandshake.deriveKey(sharedSecret: secret, linkID: linkID)) else {
            output.events.append(.dropped("link proof with an unusable key"))
            return
        }

        let rtt = max(0, now.timeIntervalSince(requestedAt))
        let mtu = min(confirmedMTU ?? LinkRequest.defaultMTU, requestedMTU)
        self.rtt = rtt
        self.mtu = mtu
        state = .active
        activatedAt = now
        lastInbound = now
        let scaled = rtt * (LinkSession.keepaliveMax / LinkSession.keepaliveMaxRTT)
        keepaliveInterval = max(min(scaled, LinkSession.keepaliveMax), LinkSession.keepaliveMin)
        transfers = LinkTransfers(
            cipher: cipher,
            mtu: mtu,
            rtt: rtt,
            signingKey: signingKey,
            peerSigningKey: Data(destinationPublicKey.suffix(32)),
            establishmentCost: requestPacket.count + packet.raw.count,
            configuration: configuration
        )
        output.events.append(.established(rtt: rtt, mtu: mtu))
        // The RTT packet: the measured RTT as a MessagePack float, encrypted (context LRRTT).
        let rttPayload = (try? MsgPack.encode(.double(rtt))) ?? Data()
        output.packets.append(cipher.encryptedPacket(context: LinkPacket.Context.roundTripTime, plaintext: rttPayload))
    }

    // MARK: - Timers and closing

    /// Runs the timers (`RNS.Link.__watchdog_job`): closes a link whose proof
    /// did not arrive, sends keepalives, marks the link stale, closes a stale
    /// link, and runs the timers of the link's transfers.
    public mutating func tick(at now: Date = Date()) -> Output {
        var output = Output()
        switch state {
        case .closed:
            return output
        case .pending:
            if now >= requestedAt.addingTimeInterval(establishmentTimeout) {
                // The reference closes a link whose proof never came without sending anything.
                closeLocally(.timeout, into: &output)
            }
            return output
        case .active:
            let lastIn = max(lastInbound, activatedAt ?? .distantPast)
            if now >= lastIn.addingTimeInterval(keepaliveInterval) || now >= lastOutbound.addingTimeInterval(keepaliveInterval) {
                if now >= lastKeepalive.addingTimeInterval(keepaliveInterval) {
                    output.packets.append(LinkPacket.build(
                        destination: linkID, packetType: .data, context: LinkPacket.Context.keepalive,
                        payload: Data([LinkPacket.keepaliveRequest])
                    ))
                    lastKeepalive = now
                }
                if now >= lastIn.addingTimeInterval(staleTime) {
                    state = .stale
                    staleDeadline = now.addingTimeInterval((rtt ?? 0) * LinkSession.keepaliveTimeoutFactor + LinkSession.staleGrace)
                    output.events.append(.stale)
                }
            }
        case .stale:
            if let staleDeadline, now >= staleDeadline {
                output.packets.append(closePacket())
                closeLocally(.timeout, into: &output)
                return finish(output, at: now)
            }
        }
        if var transfers {
            let result = transfers.tick(at: now)
            self.transfers = transfers
            output.events += result.events.map { .transfer($0) }
            output.packets += result.packets
            if result.closeLink {
                output.packets.append(closePacket())
                closeLocally(.initiatorClosed, into: &output)
            }
        }
        return finish(output, at: now)
    }

    /// Closes the link (`RNS.Link.teardown`). An active link sends LINKCLOSE;
    /// a pending one closes silently.
    public mutating func close(at now: Date = Date()) -> Output {
        var output = Output()
        switch state {
        case .closed:
            return output
        case .pending:
            closeLocally(.initiatorClosed, into: &output)
        case .active, .stale:
            output.packets.append(closePacket())
            closeLocally(.initiatorClosed, into: &output)
        }
        return finish(output, at: now)
    }

    /// The LINKCLOSE packet: the link id, encrypted (`RNS.Link.__teardown_packet`).
    private func closePacket() -> Data {
        transfers?.cipher.encryptedPacket(context: LinkPacket.Context.linkClose, plaintext: linkID)
            ?? LinkPacket.build(destination: linkID, packetType: .data, context: LinkPacket.Context.linkClose, payload: Data())
    }

    /// Marks the link closed and fails its transfers.
    private mutating func closeLocally(_ reason: LinkSession.CloseReason, into output: inout Output) {
        state = .closed(reason)
        if var transfers {
            let result = transfers.linkClosed()
            output.events += result.events.map { .transfer($0) }
        }
        transfers = nil
        output.events.append(.closed(reason))
    }

    /// Records outbound activity when the output carries packets.
    private mutating func finish(_ output: Output, at now: Date) -> Output {
        if !output.packets.isEmpty {
            lastOutbound = now
        }
        return output
    }

    // MARK: - Sending

    /// Reveals our identity to the destination (`RNS.Link.identify`): our
    /// public key and its signature of link id | public key, encrypted (LINKIDENTIFY).
    /// LXMF propagation nodes and the backchannel of DIRECT delivery need it.
    public mutating func identify(as identity: Identity, at now: Date = Date()) throws(Error) -> Output {
        guard isActive, let transfers else { throw .notActive }
        guard let signature = try? identity.sign(linkID + identity.publicKey) else { throw .invalidArgument("identity") }
        var output = Output()
        output.packets.append(transfers.cipher.encryptedPacket(
            context: LinkPacket.Context.linkIdentify, plaintext: identity.publicKey + signature
        ))
        return finish(output, at: now)
    }

    /// Sends one data packet (context `none`) and waits for its proof.
    ///
    /// - Returns: The output with the packet, and the packet hash that the `packetDelivered` event names.
    public mutating func send(_ plaintext: Data, timeout: TimeInterval? = nil, at now: Date = Date()) throws(Error) -> (output: Output, packetHash: Data) {
        guard isActive, var transfers else { throw .notActive }
        do {
            let sent = try transfers.send(plaintext, timeout: timeout, at: now)
            self.transfers = transfers
            var output = Output()
            output.packets.append(sent.packet)
            return (finish(output, at: now), sent.packetHash)
        } catch {
            throw .send(error)
        }
    }

    /// Sends a request (`RNS.Link.request`); see `LinkTransfers.request`.
    ///
    /// - Returns: The request id and the output.
    public mutating func request(
        path: String,
        data: MsgPackValue = .null,
        timeout: TimeInterval? = nil,
        maximumResponseSize: Int? = nil,
        at now: Date = Date()
    ) throws(Error) -> (requestID: Data, output: Output) {
        guard isActive, var transfers else { throw .notActive }
        do {
            let sent = try transfers.request(path: path, data: data, timeout: timeout, maximumResponseSize: maximumResponseSize, at: now)
            self.transfers = transfers
            return (sent.requestID, finish(wrap(sent.output), at: now))
        } catch {
            throw .send(error)
        }
    }

    /// Sends data as a resource; see `LinkTransfers.sendResource`.
    ///
    /// - Returns: The resource hash and the output.
    public mutating func sendResource(
        _ data: Data,
        metadata: MsgPackValue? = nil,
        applicationFlag: Bool = false,
        at now: Date = Date()
    ) throws(Error) -> (hash: Data, output: Output) {
        guard isActive, var transfers else { throw .notActive }
        do {
            let sent = try transfers.sendResource(data, metadata: metadata, applicationFlag: applicationFlag, at: now)
            self.transfers = transfers
            return (sent.hash, finish(wrap(sent.output), at: now))
        } catch {
            throw .send(error)
        }
    }

    /// Bytes of data of the incoming resources above `ResourceTransfer.largeSize` in transfer.
    public var largeIncomingBytes: Int { transfers?.largeIncomingBytes ?? 0 }

    /// Sets the budget for large incoming resources from now on
    /// (`LinkTransfers.Configuration.largeResourceBudget`), for an owner that shares one over several links.
    public mutating func setLargeResourceBudget(_ budget: Int) {
        transfers?.configuration.largeResourceBudget = max(0, budget)
    }

    /// Tells the link that packets of its resources still wait to be written to the interface
    /// (see `LinkTransfers.noteSendBacklog`).
    public mutating func noteSendBacklog(at now: Date = Date()) {
        transfers?.noteSendBacklog(at: now)
    }

    /// Tells the link that the device was suspended (see `LinkTransfers.noteSuspension`).
    public mutating func noteSuspension() {
        transfers?.noteSuspension()
    }

    /// Cancels a resource in either direction.
    public mutating func cancelResource(_ hash: Data, at now: Date = Date()) -> Output {
        guard var transfers else { return Output() }
        let result = transfers.cancelResource(hash, at: now)
        self.transfers = transfers
        return finish(wrap(result), at: now)
    }

    /// Wraps the output of the transfers layer.
    private func wrap(_ result: LinkTransfers.Output) -> Output {
        var output = Output()
        output.events = result.events.map { .transfer($0) }
        output.packets = result.packets
        return output
    }
}
