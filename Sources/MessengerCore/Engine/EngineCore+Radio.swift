// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Whether and how a message may go by our own radio.
enum RadioUse: Sendable {
    /// Only through servers: profile photos and statuses.
    case never
    /// What the user wrote: up to three copies.
    case text
    /// A reaction or a receipt: one transmission, after everything else.
    case once
    /// The same from before a restart. It waits until its recipient is heard, or every start would
    /// send it again.
    case onceHeard
}

/// Our radio, as the engine sees it. It is no server: it is in no list of servers or connections,
/// so whatever goes to all servers never goes to it.
struct EngineRadio {
    /// The way of one text over the radio.
    struct Text {
        /// Copies the radio took.
        var copies = 0
        /// Bytes of the latest one.
        var length = 0
        /// The latest copy while it waits for its turn, as `RadioPort` calls it.
        var waiting: UUID?
        /// Whether the three copies are used up: the next one goes when the contact is heard.
        var isExhausted = false
        /// Whether the servers have the text now.
        var isWithServers = false

        /// The text once its radio is gone.
        func leftBehind(limit: Int) -> Text {
            Text(copies: copies, length: length, waiting: nil, isExhausted: isExhausted || copies >= limit, isWithServers: true)
        }
    }

    /// A search for the path to somebody a text waits for.
    struct Search {
        /// Path requests handed to the port.
        var requests = 0
        var nextAt: Date
    }

    let port: RadioPort
    /// Tells the app about the radio.
    let status: AsyncStream<RadioStatus>.Continuation
    /// Tells this radio from an earlier one, whose last events may still come.
    let number: Int
    /// The settings the radio confirmed; nil while it is not on.
    var settings: RNodeSettings?
    /// The paths heard by radio, apart from those of the servers.
    var router: InterfaceRouter
    /// Since when no server is connected, or nil while one is.
    var withoutServerSince: Date?
    /// Whether the user asked for an announce.
    var announceWanted = false
    var texts: [UUID: Text] = [:]
    /// The message of each copy that waits in the port.
    var copies: [UUID: UUID] = [:]
    /// When a copy left the radio, by the start of its packet hash, to measure the answer.
    var departures: [Data: (message: UUID, copy: UUID, leavesAt: Date?)] = [:]
    var patience: [Data: RadioPatience] = [:]
    var searches: [Data: Search] = [:]
    /// Since when a text waits for somebody that neither the servers nor the radio know.
    var unknownSince: [Data: Date] = [:]
    /// How often each of the latest messages was confirmed by radio, by message hash.
    var confirmations: [Data: Int] = [:]
    var confirmationOrder: [Data] = []

    /// The settings the paths, searches and answers belong to.
    var heardWith: RNodeSettings?

    /// Goes on with what an earlier radio did and heard. A weak connection to the radio must not
    /// bring three more copies and another path request each time it comes back.
    mutating func goOn(from earlier: EngineRadio) {
        texts = earlier.texts.mapValues { $0.leftBehind(limit: EngineCore.radioCopies) }
        router = earlier.router
        patience = earlier.patience
        searches = earlier.searches
        confirmations = earlier.confirmations
        confirmationOrder = earlier.confirmationOrder
        heardWith = earlier.heardWith
    }

    /// Forgets the paths, searches and answers: other settings reach other nodes.
    mutating func forgetWays() {
        router = InterfaceRouter(configuration: .messenger, localTransportID: router.localTransportID)
        router.addInterface(EngineCore.radioInterface)
        patience = [:]
        searches = [:]
    }

    /// Forgets a text and all its copies.
    mutating func forget(_ id: UUID) {
        texts[id] = nil
        copies = copies.filter { $0.value != id }
        departures = departures.filter { $0.value.message != id }
    }

    /// Forgets a copy that did not leave.
    mutating func forget(copy: UUID) {
        departures = departures.filter { $0.value.copy != copy }
    }
}

/// Texts, confirmations, announces and path requests over our own radio.
///
/// The radio is used for a text only when no server can carry it: none is connected, or none knows
/// the recipient and the radio does. The text then follows its own rules here and none of those for
/// servers: three copies at most, with waits that follow the settings, and no repeats in between.
/// What goes out, and how often, is in one place, so that it can be read like the rules themselves.
extension EngineCore {
    /// The radio in the path table of `EngineRadio`.
    static let radioInterface: InterfaceID = "radio"
    /// Most copies of a text before the contact is heard again.
    static let radioCopies = 3
    /// Times a message is confirmed at most, however often it arrives.
    static let radioConfirmations = 2
    /// Seconds between two of our announces by radio.
    static let radioAnnounceInterval: TimeInterval = 6 * 3600
    /// The same when the user asks for one.
    static let radioWantedAnnounceInterval: TimeInterval = 600
    /// Seconds between two answers to path requests for us.
    static let radioAnswerInterval: TimeInterval = 120
    /// Seconds from one path request for a contact to the next: after the first at 1, 5 and 15 min,
    /// then every hour while something waits.
    static let radioSearchWaits: [TimeInterval] = [60, 240, 600, 3600]
    /// Seconds without a server before texts go by radio: a connection that comes back at once, or
    /// the first one after the start, still carries them.
    static let radioServerGrace: TimeInterval = 10
    /// Seconds the servers have to find a recipient before the radio asks too.
    static let radioSearchDelay: TimeInterval = 10
    /// Bytes of an explicit delivery proof, the longer kind.
    static let radioProofLength = 115
    /// Texts, contacts and confirmations remembered.
    static let radioMemory = 256

    // MARK: - The radio itself

    /// Uses a radio from now on, in place of an earlier one.
    ///
    /// - Parameters:
    ///   - line: A connection that was not started yet.
    ///   - store: The airtime used before, and where it is kept.
    /// - Returns: What the app should know, until the radio is gone.
    func useRadio(_ line: any RadioLine, store: RadioStore) -> AsyncStream<RadioStatus> {
        stopRadio()
        radioCount += 1
        let number = radioCount
        let port = RadioPort(line: line, store: store, now: now)
        let (stream, status) = AsyncStream<RadioStatus>.makeStream()
        var router = InterfaceRouter(configuration: .messenger, localTransportID: transportID)
        router.addInterface(Self.radioInterface)
        radio = EngineRadio(port: port, status: status, number: number, router: router)
        if let earlierRadio { radio?.goOn(from: earlierRadio) }
        earlierRadio = nil
        let events = port.start()
        Task { [weak self] in
            for await event in events { await self?.takeRadio(event, number: number) }
        }
        return stream
    }

    /// Stops using the radio and turns it off.
    func stopRadio() {
        guard let current = radio else { return }
        current.port.stop()
        leaveRadio(nil)
    }

    /// Whether the radio can carry something.
    var isRadioReady: Bool { radio?.settings != nil }

    /// Follows the radio. Events of an earlier radio are ignored.
    private func takeRadio(_ event: RadioPort.Event, number: Int) {
        guard radio?.number == number else { return }
        switch event {
        case .ready(let settings):
            if let heardWith = radio?.heardWith, heardWith != settings { radio?.forgetWays() }
            radio?.heardWith = settings
            radio?.settings = settings
            radio?.status.yield(.on(settings))
            _ = radio?.router.interfaceConnected(Self.radioInterface)
            log("RADIO on: \(settings.frequency) Hz, \(settings.bandwidth) Hz wide, SF\(settings.spreadingFactor), CR 4/\(settings.codingRate)")
            tickRadio(at: now())
        case .powerReduced(let reduction):
            radio?.status.yield(.powerReduced(reduction))
        case .heard(let packet, _):
            guard running else { return }
            receiveByRadio(packet)
        case .handedOver(let copy, let leavesAt):
            radioTook(copy, leavesAt: leavesAt)
        case .dropped(let copy):
            radioDropped(copy)
        case .waiting(let until):
            radio?.status.yield(.waitingForAirtime(until: until))
            log("RADIO at its airtime limit" + (until.map { ", next packet at \(clock.string(from: $0))" } ?? ""))
        case .resumed:
            radio?.status.yield(.resumed)
            log("RADIO goes on")
        case .closed(let failure):
            log("RADIO off" + (failure.map { ": \($0)" } ?? ""))
            leaveRadio(failure)
        }
    }

    /// Forgets the radio, and gives its texts back to the servers.
    private func leaveRadio(_ failure: RadioFailure?) {
        guard let current = radio else { return }
        let texts = current.texts.keys
        earlierRadio = current
        radio = nil
        current.status.yield(.off(failure))
        current.status.finish()
        for id in texts {
            switch outbound[id]?.phase {
            case .sending, .awaitingProof, .waitingForPath: outbound[id]?.phase = .queued
            default: break
            }
            advance(id)
        }
    }

    // MARK: - Sending texts

    /// Whether a text goes by radio now. A server that is connected and knows the recipient is always
    /// preferred, also when the radio needs fewer hops.
    ///
    /// Profile photos and statuses always wait for a server. A reaction or a receipt goes once, and
    /// only to somebody whose key is known: nobody is looked for because of it.
    func goesByRadio(_ message: OutboundMessage) -> Bool {
        guard let radio, radio.settings != nil, fitsOnePacket(message),
              radio.texts[message.id]?.isExhausted != true else { return false }
        switch message.radioUse {
        case .never, .onceHeard: return false
        case .once: guard !sentOnceByRadio.contains(message.id), peers.entry(for: message.destination) != nil else { return false }
        case .text: break
        }
        guard canWrite else {
            return servers.isEmpty || radio.withoutServerSince.map { now().timeIntervalSince($0) >= Self.radioServerGrace } == true
        }
        return message.stage == .direct && router.path(to: message.destination, at: now()) == nil
            && radio.router.path(to: message.destination, at: now()) != nil
    }

    /// How a reaction or a receipt may go by radio: at once only when it is new.
    func onceByRadio(issuedAt: Date) -> RadioUse {
        issuedAt >= createdAt ? .once : .onceHeard
    }

    /// Takes the texts that wait for a server to the radio, while no server is there.
    private func offerToRadio() {
        guard !canWrite else { return }
        for id in outboundOrder where !isOnRadio(id) {
            guard let message = outbound[id], goesByRadio(message) else { continue }
            switch message.phase {
            // A text from before a restart keeps its wait, or every start would send copies.
            case .retryWait where message.resumesOnRoute: continue
            case .queued, .retryWait, .waitingForPath: break
            default: continue
            }
            // Without a server there is no relay either: the text tries its recipient again.
            if message.stage == .relay { outbound[id]?.returnToDirect() }
            outbound[id]?.phase = .queued
            advance(id)
        }
    }

    /// Whether a text is on its way by radio, so that the rules for servers leave it alone.
    func isOnRadio(_ id: UUID) -> Bool {
        guard let text = radio?.texts[id], !text.isExhausted, !text.isWithServers else { return false }
        switch outbound[id]?.phase {
        case .sending, .awaitingProof, .waitingForPath: return true
        default: return false
        }
    }

    /// The state of a text whose first copy waits for airtime; nil for any other. A text that went
    /// out before stays Sent while a further copy waits.
    func airtimeState(of id: UUID) -> OutboundAttemptState? {
        guard isOnRadio(id), let radio, let text = radio.texts[id], text.copies == 0, let copy = text.waiting,
              case .later(let until) = radio.port.wait(of: copy) else { return nil }
        return .waitingForAirtime(until: until)
    }

    /// Hands the next copy of a text to the radio, or looks for its recipient first.
    func advanceByRadio(_ id: UUID) {
        guard let message = outbound[id] else { return }
        var text = radio?.texts[id] ?? EngineRadio.Text()
        // One that is left from before the engine stopped.
        if let copy = text.waiting {
            radio?.port.remove(copy)
            radio?.copies[copy] = nil
            radio?.forget(copy: copy)
            text.waiting = nil
        }
        text.isWithServers = false
        radio?.texts[id] = text
        guard let peer = peers.entry(for: message.destination) else {
            // Without its key nothing can be sealed for it.
            searchByRadio(message.destination)
            outbound[id]?.phase = .waitingForPath(deadline: message.deadline)
            if !message.waitingReported {
                outbound[id]?.waitingReported = true
                emit(.outbound(id: id, status: .waitingForPath))
            }
            return
        }
        let path = radio?.router.path(to: message.destination, at: now())
        // The radio is tried without a path too: a neighbor hears it, and a node that knows the
        // recipient passes it on. The search runs beside it.
        if path == nil, message.radioUse == .text { searchByRadio(message.destination) }
        let recipient = LXMFRecipient(
            destinationHash: message.destination, publicKey: peer.recipient.publicKey, ratchet: peer.recipient.ratchet,
            stampCost: peer.recipient.stampCost, displayName: peer.recipient.displayName,
            pathHops: path?.hops ?? 1, receivedFrom: path?.receivedFrom ?? message.destination
        )
        if let cost = recipient.stampCost, message.stamp == nil || message.stampCost != cost {
            guard cost.isFinite, cost <= configuration.maximumMessageStampCost else {
                fail(id, reason: String(format: "The recipient requires too much work per message (stamp cost %.1f)", cost))
                return
            }
            prepareStamp(id, cost: cost)
            return
        }
        let built: LXMFOpportunisticDelivery
        do {
            built = try LXMFOpportunisticDelivery.build(
                message: message.message, signer: identity, recipient: recipient, stamp: recipient.stampCost == nil ? nil : message.stamp
            )
        } catch {
            fail(id, reason: "The message cannot be sent to this recipient: \(error)")
            return
        }
        let copy = UUID()
        let key = Data(built.packetHash.prefix(RNSHash.truncatedLength))
        let isFirst = radio?.texts[id]?.copies == 0
        radio?.copies[copy] = id
        radio?.departures[key] = (id, copy, nil)
        radio?.texts[id]?.waiting = copy
        radio?.texts[id]?.length = built.packet.count
        outbound[id]?.packetHashes.append(built.packetHash)
        outbound[id]?.recipientPublicKey = recipient.publicKey
        outbound[id]?.transmissionConnection = nil
        outbound[id]?.phase = .sending
        proofIndex[key] = id
        guard radio?.port.add(built.packet, for: isFirst && message.radioUse == .text ? .text : .background, id: copy) == true else {
            radioDropped(copy)
            return
        }
        log("MESSAGE \(id) by radio, copy \((radio?.texts[id]?.copies ?? 0) + 1), \(built.packet.count) B, packet \(built.packetHash.hex)")
    }

    /// The radio took a copy: from the moment it left, the text waits for its confirmation.
    private func radioTook(_ copy: UUID, leavesAt: Date) {
        guard let id = radio?.copies.removeValue(forKey: copy) else { return }
        for (key, departure) in radio?.departures ?? [:] where departure.copy == copy {
            radio?.departures[key]?.leavesAt = leavesAt
        }
        radio?.texts[id]?.copies += 1
        if outbound[id]?.radioUse == .once { sentOnceByRadio.insert(id) }
        guard let message = outbound[id], message.phase == .sending, let text = radio?.texts[id], text.waiting == copy,
              let settings = radio?.settings else { return }
        radio?.texts[id]?.waiting = nil
        let hops = radio?.router.path(to: message.destination, at: now())?.hops ?? 1
        let patience = radio?.patience[message.destination] ?? RadioPatience()
        let wait = patience.wait(length: text.length, answerLength: Self.radioProofLength, hops: hops, settings: settings)
            ?? RadioPatience.minimumWait
        let delay = RadioPatience.delay(afterTransmissions: text.copies, wait: wait) ?? wait
        outbound[id]?.phase = .awaitingProof(deadline: leavesAt.addingTimeInterval(delay))
        noteAttempt(id)
        noteOutboundRoute(id, .opportunistic)
        if !message.sentReported {
            outbound[id]?.sentReported = true
            emit(.outbound(id: id, status: .sent(at: leavesAt)))
        }
        reportAttemptState(id)
    }

    /// The port gave a copy up before it left: the text goes back in the queue.
    private func radioDropped(_ copy: UUID) {
        guard let id = radio?.copies.removeValue(forKey: copy) else { return }
        radio?.forget(copy: copy)
        guard radio?.texts[id]?.waiting == copy else { return }
        radio?.texts[id]?.waiting = nil
        if outbound[id]?.phase == .sending { outbound[id]?.phase = .queued }
    }

    /// Runs the timers of the radio.
    func tickRadio(at time: Date) {
        guard radio?.settings != nil else { return }
        // The timer of the port stands still while the app sleeps.
        radio?.port.pump()
        for id in (radio?.texts ?? [:]).keys where outbound[id] == nil { forgetRadioText(id) }
        let since = radio?.withoutServerSince
        radio?.withoutServerSince = canWrite ? nil : since ?? time
        for id in outboundOrder where isOnRadio(id) { tickRadioText(id, at: time) }
        offerToRadio()
        let missing = missingBesideServers(at: time)
        for destination in missing { searchByRadio(destination) }
        for (destination, search) in radio?.searches ?? [:] where time >= search.nextAt && !missing.contains(destination) {
            if outbound.values.contains(where: { $0.destination == destination && isOnRadio($0.id) }) {
                searchByRadio(destination)
            } else {
                radio?.searches[destination] = nil
            }
        }
        announceByRadio(at: time)
    }

    /// The recipients of waiting texts that the connected servers did not find within
    /// `radioSearchDelay`, so that the radio asks for them too.
    private func missingBesideServers(at time: Date) -> Set<Data> {
        guard canWrite else {
            radio?.unknownSince = [:]
            return []
        }
        let unknown = Set(outbound.values.filter { message in
            message.stage == .direct && message.radioUse == .text && fitsOnePacket(message) && !isOnRadio(message.id)
                && router.path(to: message.destination, at: time) == nil
        }.map(\.destination)).filter { radio?.router.path(to: $0, at: time) == nil }
        let earlier = radio?.unknownSince ?? [:]
        let since = Dictionary(uniqueKeysWithValues: unknown.map { ($0, earlier[$0] ?? time) })
        radio?.unknownSince = since
        return unknown.filter { since[$0].map { time.timeIntervalSince($0) >= Self.radioSearchDelay } ?? false }
    }

    /// Sends the next copy of a text whose confirmation did not come, or ends its way by radio.
    private func tickRadioText(_ id: UUID, at time: Date) {
        guard let message = outbound[id] else { return }
        if message.hasRetryWindow, time >= message.deadline {
            fail(id, reason: expiryReason(message))
            return
        }
        switch message.phase {
        case .waitingForPath:
            // A server that came back may know the recipient.
            guard canWrite else { return }
        case .sending:
            // A copy that still waits for its turn is not needed when a server can take the text.
            guard !goesByRadio(message), let copy = radio?.texts[id]?.waiting else { return }
            radio?.port.remove(copy)
            radio?.forget(copy: copy)
            radio?.copies[copy] = nil
            radio?.texts[id]?.waiting = nil
        case .awaitingProof(let deadline):
            guard time >= deadline else { return }
            if let text = radio?.texts[id], text.copies >= Self.radioCopies {
                log("MESSAGE \(id): no confirmation by radio after \(text.copies) copies")
                radio?.texts[id]?.isExhausted = true
            }
        default:
            return
        }
        outbound[id]?.phase = .queued
        if !goesByRadio(message) {
            radio?.texts[id]?.isWithServers = true
            outbound[id]?.pathRequestConnection = nil
        }
        advance(id)
    }

    /// Forgets a text that ended, and takes back a copy that did not leave yet.
    private func forgetRadioText(_ id: UUID) {
        if let copy = radio?.texts[id]?.waiting { radio?.port.remove(copy) }
        radio?.forget(id)
    }

    // MARK: - Receiving

    /// Takes a packet heard by radio. What is not for us is left alone: MagHop passes nothing on.
    private func receiveByRadio(_ raw: Data) {
        guard let packet = try? Packet(raw: raw) else {
            log("RADIO <  unreadable packet of \(raw.count) B dropped")
            return
        }
        let time = now()
        switch radio?.router.filter(packet, on: Self.radioInterface, at: time) {
        case .accept, .acceptRepeatedAnnounce: break
        default: return
        }
        switch packet.packetType {
        case .announce:
            learnByRadio(packet, at: time)
        case .proof:
            guard let id = proofIndex[packet.destinationHash] ?? lateProofs[packet.destinationHash]?.id else { return }
            let destination = outbound[id]?.destination ?? retired[id]?.destination
            let departure = radio?.departures[packet.destinationHash]
            if proofIndex[packet.destinationHash] != nil {
                deliveryProof(packet, for: id, at: time)
            } else {
                lateDeliveryProof(packet, at: time)
            }
            // Only a valid proof ended the message, and only it measures.
            if outbound[id] == nil, let destination, let leavesAt = departure?.leavesAt {
                noteRadioAnswer(from: destination, after: time.timeIntervalSince(leavesAt))
            }
        case .data:
            if packet.destinationHash == PathRequest.controlDestinationHash {
                answerByRadio(packet, at: time)
            } else if packet.destinationHash == ownDestination {
                receiveMessageByRadio(packet, at: time)
            }
        case .linkRequest:
            if packet.destinationHash == ownDestination { log("RADIO <  link request: links by radio come later") }
        }
    }

    /// Keeps the measured time of an answer. Contacts beyond the memory start again from the calculation.
    private func noteRadioAnswer(from destination: Data, after seconds: TimeInterval) {
        guard var patience = radio?.patience else { return }
        if patience[destination] == nil, patience.count >= Self.radioMemory { patience = [:] }
        patience[destination, default: RadioPatience()].noteAnswer(after: seconds)
        radio?.patience = patience
    }

    /// Opens a message for us, confirms it and delivers it.
    ///
    /// By radio the message is read before it is confirmed: the confirmation counts for its sender,
    /// and only a valid signature shows who that is.
    private func receiveMessageByRadio(_ packet: Packet, at time: Date) {
        guard case .success(let opened) = LXMFOpportunisticReceive.open(packet, identity: identity) else {
            log("RADIO <  message for us, not opened")
            return
        }
        guard receivedPackets.insert(opened.packetHash) else { return }
        if refusedSources.refuses(packed: opened.lxmfData) {
            logBlockedDrop("message by radio", source: LXMFSourceFilter.sourceHash(ofPacked: opened.lxmfData))
            return
        }
        log("RADIO <  message, \(packet.raw.count) B, packet \(opened.packetHash.hex)")
        let result = receiver.receive(plaintext: opened.lxmfData, linkID: Self.opportunisticLinkID, linkIdentityPublicKey: nil, at: time)
        var sender = RadioBudget.Sender.stranger
        var isConfirmed = true
        if case .success(let delivery) = result {
            let message = delivery.message
            if delivery.signature == .valid, contactPaths.recent.contains(message.sourceHash) { sender = .contact(message.sourceHash) }
            isConfirmed = countRadioConfirmation(of: message.hash)
        }
        if isConfirmed, let proof = PacketProof.packet(provingPacketHash: opened.packetHash, identity: identity) {
            radio?.port.add(proof, for: .confirmation(sender))
        }
        report(result, route: .opportunistic, at: time)
    }

    /// Counts a confirmation of a message. Returns false when it had enough of them.
    private func countRadioConfirmation(of message: Data) -> Bool {
        let count = radio?.confirmations[message] ?? 0
        guard count < Self.radioConfirmations else { return false }
        if count == 0 {
            radio?.confirmationOrder.append(message)
            if let order = radio?.confirmationOrder, order.count > Self.radioMemory {
                radio?.confirmations[order[0]] = nil
                radio?.confirmationOrder.removeFirst()
            }
        }
        radio?.confirmations[message] = count + 1
        return true
    }

    /// Takes an announce heard by radio: the key serves everywhere, the path only the radio.
    private func learnByRadio(_ packet: Packet, at time: Date) {
        guard let announce = try? Announce(packet: packet), announce.isValid,
              announce.stampSatisfies(cost: Self.requiredAnnounceCost), announce.aspect == .lxmfDelivery,
              announce.destinationHash != ownDestination, let recipient = try? LXMFRecipient(announcePacket: packet) else { return }
        let destination = announce.destinationHash
        radio?.router.learnPath(from: packet, announce: announce, on: Self.radioInterface, at: time)
        emit(.heard(destination: destination, server: RadioModel.route, at: time))
        let (remembered, updates) = receiver.remember(announce, at: time)
        if remembered { senderKeyArrived(destination) }
        // A copy of an announce that a server brought must not take that server's route away.
        if peers.entry(for: destination)?.randomHash != announce.randomHash {
            let entry = PeerEntry(
                announcement: PeerAnnouncement(
                    destination: destination, displayName: announce.displayName, identityHash: announce.identityHash, heardAt: time,
                    hops: recipient.pathHops, rawPacket: packet.raw, publicStatus: announce.publicStatus
                ),
                recipient: LXMFRecipient(
                    destinationHash: destination, publicKey: recipient.publicKey, ratchet: recipient.ratchet, stampCost: recipient.stampCost,
                    displayName: recipient.displayName, pathHops: 1, receivedFrom: destination
                ),
                randomHash: announce.randomHash, emittedAt: announce.emittedAt, learnedAt: time, heardOnConnection: 0,
                linkCost: announce.destinationStamp?.linkCost
            )
            if peers.offer(entry) == .updated {
                log("RADIO <  ANNOUNCE  name=\(announce.displayName.map { "\"\($0)\"" } ?? "-")  dest=\(destination.hex)  hops=\(recipient.pathHops)")
                emit(.peer(entry.announcement))
            }
        }
        report(updates)
        contactHeardByRadio(destination)
    }

    /// Sends the texts that waited for a contact: the first copy of those that waited for its key,
    /// one more of those whose copies are used up.
    private func contactHeardByRadio(_ destination: Data) {
        radio?.searches[destination] = nil
        for id in outboundOrder where outbound[id]?.destination == destination {
            if outbound[id]?.radioUse == .onceHeard { outbound[id]?.radioUse = .once }
            let isLeft = radio?.texts[id].map { $0.isWithServers && !$0.isExhausted } ?? true
            guard !isLeft, let text = radio?.texts[id] else {
                guard let message = outbound[id] else { continue }
                switch message.phase {
                case .retryWait where !canWrite:
                    // One from before a restart does not wait any longer.
                    outbound[id]?.resumesOnRoute = false
                case .waitingForPath where goesByRadio(message), .retryWait where goesByRadio(message):
                    // The servers did not find the recipient, and the radio did.
                    outbound[id]?.phase = .queued
                    advance(id)
                default: break
                }
                continue
            }
            if text.isExhausted, !canWrite {
                radio?.texts[id]?.isExhausted = false
                radio?.texts[id]?.copies = Self.radioCopies - 1
            } else if case .waitingForPath? = outbound[id]?.phase {
                outbound[id]?.phase = .queued
            } else {
                continue
            }
            advance(id)
        }
    }

    // MARK: - Paths and announces

    /// Asks for the path to somebody a text waits for, unless the last request is still recent.
    private func searchByRadio(_ destination: Data) {
        let time = now()
        var search = radio?.searches[destination] ?? EngineRadio.Search(nextAt: time)
        guard time >= search.nextAt else { return }
        search.nextAt = time.addingTimeInterval(Self.radioSearchWaits[min(search.requests, Self.radioSearchWaits.count - 1)])
        search.requests += 1
        radio?.searches[destination] = search
        let tag = Data((0 ..< RNSHash.truncatedLength).map { _ in UInt8.random(in: .min ... .max) })
        let number = radio?.number
        Task { [weak self] in
            guard let result = try? await PathRequest.generateStamp(destinationHash: destination, tag: tag) else { return }
            await self?.sendRadioPathRequest(destination, tag: tag, stamp: result.stamp, number: number)
        }
    }

    /// Hands a path request to the radio once its stamp is ready.
    private func sendRadioPathRequest(_ destination: Data, tag: Data, stamp: Data, number: Int?) {
        guard running, let radio, radio.number == number, radio.searches[destination] != nil,
              let packet = PathRequest.packet(destinationHash: destination, transportID: transportID, tag: tag, stamp: stamp),
              radio.port.add(packet, for: .pathRequest) else { return }
        log("PATH REQUEST for \(destination.hex) by radio, \(packet.count) B")
    }

    /// Answers a path request for us, at most once in `radioAnswerInterval`.
    private func answerByRadio(_ packet: Packet, at time: Date) {
        guard let request = PathRequest(data: packet.data), request.destinationHash == ownDestination,
              isRadioDue(radio?.port.store.record.answeredAt, after: Self.radioAnswerInterval, at: time) else { return }
        if sendRadioAnnounce(at: time, isAnswer: true) { radio?.port.store.update { $0.answeredAt = time } }
    }

    /// Announces us when it is due: with a new radio, then every six hours, or when the user asks.
    private func announceByRadio(at time: Date) {
        let interval = radio?.announceWanted == true ? Self.radioWantedAnnounceInterval : Self.radioAnnounceInterval
        guard isRadioDue(radio?.port.store.record.announcedAt, after: interval, at: time), sendRadioAnnounce(at: time, isAnswer: false) else { return }
        radio?.port.store.update { $0.announcedAt = time }
        radio?.announceWanted = false
    }

    /// Whether something is due again. A time in the future, from a clock set back, is not believed.
    private func isRadioDue(_ last: Date?, after interval: TimeInterval, at time: Date) -> Bool {
        last.map { $0 > time || time.timeIntervalSince($0) >= interval } ?? true
    }

    /// Whether the radio told a later emission time than our latest announce on the servers.
    var radioOutrunsAnnounce: Bool {
        guard let latest = radio?.port.store.record.latestEmission else { return false }
        return latest > (latestAnnounceEmission ?? .distantPast)
    }

    /// Hands our announce to the radio, after a random moment. Returns whether the radio took it.
    ///
    /// The other end of the radio may be connected to the servers too. While a server is connected,
    /// the announce therefore carries the emission time of our latest one there: a later time would
    /// draw what is for us from the servers to the radio.
    private func sendRadioAnnounce(at time: Date, isAnswer: Bool) -> Bool {
        guard let port = radio?.port, let stamp = announceStampValue else { return false }
        let known = canWrite ? latestAnnounceEmission : nil
        let emitted = known ?? nextAnnounceEmission(at: time)
        guard let prepared = try? LXMFDeliveryAnnounce.prepare(
            identity: identity, displayName: displayName.isEmpty ? nil : displayName, stamp: stamp, linkCost: configuration.linkCost,
            emitted: emitted, pathResponse: isAnswer
        ), port.add(prepared.packet, for: .background, delay: .random(in: RadioQueue.backgroundSpread)) else { return false }
        if known == nil { radio?.port.store.update { $0.latestEmission = emitted } }
        log("ANNOUNCE by radio\(isAnswer ? ", an answer to a path request" : ""), \(prepared.packet.count) B")
        return true
    }
}
