// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Long texts and files over a link by radio.
///
/// A message that needs a link starts only when the hour's budget has room for all of it: the other
/// side gives up on a transfer that pauses for minutes, and everything sent until then is lost. One
/// link is open at a time, it is asked for twice at most, and it is closed after a minute without use.
/// Links that others open to us go through the responder of the radio, like those of a server.
extension EngineCore {
    /// Times a link is asked for, until the contact is heard again.
    static let radioLinkRequests = 2
    /// Seconds a link stays open without use.
    static let radioLinkIdleTime: TimeInterval = 60
    /// Seconds between a failure and the next link.
    static let radioLinkPause = 30.0 ... 45.0

    // MARK: - Whether

    /// See `LXMFMessengerEngine.setRadioChoice(_:for:)`.
    func setRadioChoice(_ settings: RNodeSettings?, for id: UUID) {
        radioFiles[id] = settings
        tickRadio(at: now())
    }

    /// Whether a message can go by radio now: in one packet, or over a link. One with a file goes only
    /// when the user chose the radio for it, however small it is.
    func fitsRadio(_ message: OutboundMessage) -> Bool {
        isChosenForRadio(message) && (fitsOnePacket(message) || fitsRadioLink(message))
    }

    /// Whether a message has no file, or the user chose the radio for it with settings that were not
    /// faster. How long a file takes is not known before it was measured with real radios, so none goes
    /// without asking.
    func isChosenForRadio(_ message: OutboundMessage) -> Bool {
        guard Self.carriesFile(message.message) else { return true }
        guard let chosen = radioFiles[message.id], let settings = radio?.settings else { return false }
        return !RadioLinkEstimate.isLonger(size: packedSize(of: message.id), with: settings, than: chosen)
    }

    /// Whether the hour's budget can hold all of a message that does not fit one packet.
    private func fitsRadioLink(_ message: OutboundMessage) -> Bool {
        guard message.radioUse == .text, let settings = radio?.settings, let airtime = radioLinkAirtime(of: message) else { return false }
        return RadioBudget.fits(airtime, for: .transfer, limit: RadioBand.dutyCycle(for: settings))
    }

    /// Our airtime for a message over a new link.
    private func radioLinkAirtime(of message: OutboundMessage) -> TimeInterval? {
        guard let settings = radio?.settings else { return nil }
        let size = packedSize(of: message.id)
        return size > 0 ? RadioLinkEstimate.airtime(size: size, settings: settings) : nil
    }

    /// The fields of files, images and recordings.
    private static let attachmentKeys: [MsgPackValue] = [LXMFField.fileAttachments, LXMFField.image, LXMFField.audio].map(MsgPackValue.int)

    /// Whether a message has a photo, a video, a recording or a file.
    static func carriesFile(_ message: LXMFMessage) -> Bool {
        message.fields.contains { attachmentKeys.contains($0.key) }
    }

    /// Whether there is airtime for a message over a link now.
    private func radioLinkRoom(for message: OutboundMessage) -> RadioBudget.Decision {
        guard let port = radio?.port, let airtime = radioLinkAirtime(of: message) else { return .now }
        return port.room(for: .transfer, airtime: airtime)
    }

    /// What a message that goes over a link by radio does next.
    func radioLinkState(of message: OutboundMessage, step: RadioLinkStep) -> OutboundAttemptState {
        switch step {
        case .opening: return .reachingRecipient
        case .sending: return .trying
        case .waiting(let notBefore):
            if let notBefore, notBefore > now() { return .scheduled(at: notBefore) }
            // Only the first one in line has a time that is its own.
            let isFirst = nextForRadioLink(at: now()) == message.id
            if case .later(let until) = radioLinkRoom(for: message) { return .waitingForAirtime(until: isFirst ? until : nil) }
            return .waitingForLink
        }
    }

    // MARK: - Sending

    /// Puts a message in line for the link.
    func advanceByRadioLink(_ id: UUID) {
        radio?.texts[id]?.step = .waiting(notBefore: nil)
        outbound[id]?.phase = .sending
        startNextRadioTransfer(at: now())
        reportAttemptState(id)
    }

    /// The first message in line whose pause is over.
    private func nextForRadioLink(at time: Date) -> UUID? {
        outboundOrder.first { id in
            guard isOnRadio(id), case .waiting(let notBefore)? = radio?.texts[id]?.step else { return false }
            return notBefore.map { $0 <= time } ?? true
        }
    }

    /// Starts the next message when the link is free and the airtime is there.
    private func startNextRadioTransfer(at time: Date) {
        guard let id = nextForRadioLink(at: time), let message = outbound[id], radio?.openingLink == nil,
              radioLinkRoom(for: message) == .now else { return }
        if let link = radio?.link {
            guard link.message == nil, link.initiator.isActive else { return }
            if link.destination == message.destination {
                sendOnRadioLink(id)
            } else {
                closeRadioLink(reason: "making room for another one")
            }
            return
        }
        openRadioLink(for: id)
    }

    /// Prepares a link for a message; the request goes once its stamp is found.
    private func openRadioLink(for id: UUID) {
        guard let message = outbound[id], let settings = radio?.settings, let peer = peers.entry(for: message.destination) else { return }
        let destination = message.destination
        let path = radio?.router.path(to: destination, at: now())
        let hops = max(1, path?.hops ?? 1)
        let patience = radio?.patience[destination] ?? RadioPatience()
        let timeout = patience.wait(
            length: RadioLinkEstimate.requestLength, answerLength: RadioLinkEstimate.proofLength, hops: hops, settings: settings
        ) ?? RadioPatience.minimumWait
        radio?.texts[id]?.step = .opening
        radio?.texts[id]?.linkRequests += 1
        radio?.port.store.countCopy(of: id, at: now(), isWithServers: false)
        radio?.openingLink = id
        noteAttempt(id)
        log("RADIO LINK opening to \(destination.hex) (\(hops) hops)")
        let number = radio?.number
        let clock = now
        let nextHop = path?.nextHop
        Task { [weak self] in
            let initiator = try? await LinkInitiator.open(
                destinationHash: destination, destinationPublicKey: peer.recipient.publicKey, linkCost: peer.linkCost,
                nextHop: nextHop, hops: hops, mtu: LinkRequest.defaultMTU, establishmentTimeout: timeout,
                configuration: LinkTransfers.Configuration(asksAgainEarly: true), clock: clock
            )
            await self?.radioLinkPrepared(initiator, for: id, to: destination, number: number)
        }
    }

    /// Sends the request of a link that is ready.
    private func radioLinkPrepared(_ initiator: LinkInitiator?, for id: UUID, to destination: Data, number: Int?) {
        guard let radio, radio.number == number, radio.openingLink == id else { return }
        self.radio?.openingLink = nil
        // The message may have ended meanwhile, or gone to a server.
        guard isOnRadio(id), radio.texts[id]?.step == .opening else { return }
        guard let initiator else {
            radioTransferFailed(id, reason: "the link request could not be prepared")
            return
        }
        self.radio?.link = RadioLink(destination: destination, initiator: initiator, message: id, lastUse: now())
        sendOnRadio(initiator.requestPacket)
    }

    /// Sends a message on the open link.
    private func sendOnRadioLink(_ id: UUID) {
        guard var link = radio?.link, let message = outbound[id], let recipient = peers.entry(for: message.destination)?.recipient else { return }
        let time = now()
        do {
            let packed = try message.message.pack(signer: identity, stamp: recipient.stampCost == nil ? nil : message.stamp)
            let sent = try LXMFDirectTransfer.send(packed, on: &link.initiator, at: link.clock.time(at: time))
            link.message = id
            link.transfer = sent.transfer
            link.lastUse = time
            radio?.link = link
            radio?.texts[id]?.step = .sending
            outbound[id]?.recipientPublicKey = recipient.publicKey
            log("MESSAGE \(id) over radio link \(link.initiator.linkID.hex) as a \(sent.transfer.representation), \(packed.bytes.count) B")
            noteOutboundRoute(id, .direct)
            noteAttempt(id)
            processRadioLink(sent.output)
            reportRadioProgress()
            reportAttemptState(id)
        } catch {
            radioTransferFailed(id, reason: "the message could not be sent on the link: \(error)")
        }
    }

    /// Hands a packet of a link to the radio. Its link's clock stands still until it has left.
    ///
    /// Packets of links that others opened count like confirmations: for the contact once it said who
    /// it is, before that for the strangers, so that nobody uses up our airtime by writing to us.
    @discardableResult
    func sendOnRadio(_ raw: Data) -> Bool {
        guard let port = radio?.port else { return false }
        let id = UUID()
        let packet = try? Packet(raw: raw)
        let isOurs = radio?.link.map { link in
            raw == link.initiator.requestPacket || packet?.destinationHash == link.initiator.linkID
        } ?? false
        let measures = packet.map { $0.packetType == .linkRequest || $0.packetType == .proof && $0.context == LinkPacket.Context.linkRequestProof } ?? false
        var use = RadioBudget.Use.transfer
        if isOurs {
            radio?.link?.clock.wait(for: id, measures: measures, at: now())
        } else {
            let sender = packet.flatMap { incomingSender(linkID: $0.destinationHash, on: Self.radioInterface) }
            use = .confirmation(sender.flatMap { isKnownContact($0) ? .contact($0) : nil } ?? .stranger)
            radio?.responderClock.wait(for: id, measures: measures, at: now())
        }
        if port.add(raw, for: use, id: id) { return true }
        radioLinkPacketLeft(id, at: now())
        return false
    }

    /// Lets the clock of a link go on once its packet has left the radio, or was dropped.
    func radioLinkPacketLeft(_ packet: UUID, at date: Date) {
        let taken = now()
        if radio?.link?.clock.leave(packet, taken: taken, at: date) == true { return }
        radio?.responderClock.leave(packet, taken: taken, at: date)
    }

    /// Reports how much of the message on the link has left, and that it is Sent once all of it has.
    private func reportRadioProgress() {
        guard let link = radio?.link, !link.clock.isStopped, let id = link.message, let transfer = link.transfer, let message = outbound[id] else { return }
        if transfer.representation == .resource {
            guard let fraction = link.initiator.transfers?.progress(ofResource: transfer.transferID) else { return }
            let total = packedSize(of: id)
            let progress = TransferProgress(
                completed: max(message.reportedProgress?.completed ?? 0, Int((Double(total) * fraction).rounded(.down))), total: total
            )
            if progress != message.reportedProgress {
                outbound[id]?.reportedProgress = progress
                emit(.outboundTransfer(id: id, .progress(progress)))
            }
            guard total > 0, progress.completed >= total else { return }
        }
        guard !message.sentReported else { return }
        outbound[id]?.sentReported = true
        emit(.outbound(id: id, status: .sent(at: now())))
        reportAttemptState(id)
    }

    // MARK: - The link

    /// Takes a packet of our link. Returns false when it belongs to no link of ours.
    func receiveOnRadioLink(_ packet: Packet, at time: Date) -> Bool {
        guard var link = radio?.link, link.initiator.isAddressed(packet) else { return false }
        let output = link.initiator.receive(packet, at: link.clock.time(at: time))
        radio?.link = link
        processRadioLink(output)
        reportRadioProgress()
        return true
    }

    /// Sends the packets of our link and handles its events.
    private func processRadioLink(_ output: LinkInitiator.Output) {
        guard let link = radio?.link else { return }
        let linkID = link.initiator.linkID
        for packet in output.packets { sendOnRadio(packet) }
        for event in output.events {
            switch event {
            case .established(let rtt, _):
                log(String(format: "RADIO LINK %@ established, rtt %.1f s", linkID.hex, rtt))
                noteRadioAnswer(from: link.destination, after: rtt)
                radio?.noteConfirmation(from: link.destination, at: now())
                radio?.link?.lastUse = now()
                if let id = link.message {
                    radio?.link?.message = nil
                    if isOnRadio(id) { sendOnRadioLink(id) }
                }
                contactHeardByRadio(link.destination, isThere: true)
            case .transfer(let transfer):
                radioLinkTransfer(transfer, linkID: linkID, from: link.destination)
            case .closed(let reason):
                log("RADIO LINK \(linkID.hex) closed: \(reason)")
                let id = radio?.link?.message
                radio?.link = nil
                if let id { radioTransferFailed(id, reason: "the link closed (\(reason))") }
            case .stale, .dropped:
                break
            }
        }
    }

    /// Handles what happened to a transfer on our link: our message, or one that came back on it.
    private func radioLinkTransfer(_ event: LinkTransfers.Event, linkID: Data, from contact: Data) {
        radio?.link?.lastUse = now()
        let key = peers.entry(for: contact)?.recipient.publicKey
        switch event {
        case .data(let plaintext, _, _):
            deliver(plaintext, linkID: linkID, linkIdentity: key, route: .direct, at: now())
        case .resourceReceived(let resource):
            if let result = receiver.receive(resource: resource, linkID: linkID, linkIdentityPublicKey: key, at: now()) {
                report(result, route: .direct, at: now())
            }
        default:
            guard let id = radio?.link?.message, let outcome = radio?.link?.transfer?.outcome(of: event) else { return }
            radio?.link?.message = nil
            radio?.link?.transfer = nil
            switch outcome {
            case .delivered:
                log("MESSAGE \(id) delivered over radio link \(linkID.hex)")
                radioTransferDelivered(id)
            case .rejected:
                fail(id, reason: OutboundStatus.tooLargeReason)
            case .failed(let reason):
                closeRadioLink(reason: "the delivery failed")
                radioTransferFailed(id, reason: reason)
            }
        }
    }

    /// Ends a message that arrived: the bar is full and Sent comes before Delivered.
    private func radioTransferDelivered(_ id: UUID) {
        guard let message = outbound[id] else { return }
        let time = now()
        finish(id)
        if let reported = message.reportedProgress, reported.completed < reported.total {
            emit(.outboundTransfer(id: id, .progress(TransferProgress(completed: reported.total, total: reported.total))))
        }
        if !message.sentReported { emit(.outbound(id: id, status: .sent(at: time))) }
        emit(.outbound(id: id, status: .delivered(at: time)))
    }

    /// Puts a message back in line after a failure, or leaves it until its contact is heard.
    private func radioTransferFailed(_ id: UUID, reason: String) {
        guard var message = outbound[id], let text = radio?.texts[id] else { return }
        log("MESSAGE \(id): attempt \(text.linkRequests) over a radio link failed: \(reason)")
        noteTransferInterrupted(&message)
        outbound[id] = message
        guard text.linkRequests >= Self.radioLinkRequests else {
            radio?.texts[id]?.step = .waiting(notBefore: now().addingTimeInterval(.random(in: Self.radioLinkPause)))
            reportAttemptState(id)
            return
        }
        radio?.texts[id]?.step = nil
        useUpRadioCopies(of: id, to: message.destination)
        outbound[id]?.phase = .queued
        advance(id)
    }

    /// Closes our link with a word to the other side.
    private func closeRadioLink(reason: String) {
        guard var link = radio?.link else { return }
        log("RADIO LINK \(link.initiator.linkID.hex) closing: \(reason)")
        let output = link.initiator.close(at: link.clock.time(at: now()))
        for packet in output.packets { sendOnRadio(packet) }
        radio?.link = nil
    }

    /// Runs the timers of the links by radio, closes ours when nobody uses it, and starts what waits.
    func tickRadioLinks(at time: Date) {
        if var link = radio?.link {
            if let id = link.message, !isOnRadio(id) {
                // It was stopped, or it ended: the other side need not take the rest.
                if let transfer = link.transfer, transfer.representation == .resource {
                    let output = link.initiator.cancelResource(transfer.transferID, at: link.clock.time(at: time))
                    link.message = nil
                    link.transfer = nil
                    radio?.link = link
                    processRadioLink(output)
                } else {
                    link.message = nil
                    link.transfer = nil
                    radio?.link = link
                }
            }
        }
        if var link = radio?.link {
            let output = link.initiator.tick(at: link.clock.time(at: time))
            radio?.link = link
            processRadioLink(output)
            reportRadioProgress()
        }
        if let link = radio?.link, link.message == nil, link.initiator.isActive, time.timeIntervalSince(link.lastUse) >= Self.radioLinkIdleTime {
            closeRadioLink(reason: "idle")
        }
        if let linkTime = radio?.responderClock.time(at: time), let output = responders[Self.radioInterface]?.tick(at: linkTime) {
            apply(output, on: Self.radioInterface)
        }
        startNextRadioTransfer(at: time)
        for id in outboundOrder where radio?.texts[id]?.step != nil { reportAttemptState(id) }
    }

    // MARK: - Links of others

    /// Takes a packet of a link that somebody opened to us by radio, or a request for one. Returns
    /// false when it is neither.
    func receiveOnRadioResponder(_ packet: Packet, at time: Date) -> Bool {
        if responders[Self.radioInterface] == nil {
            var responder = LinkResponder(
                identity: identity, linkCost: configuration.linkCost, maximumMTU: LinkRequest.defaultMTU, rejectResources: false,
                maximumResourceSize: configuration.maximumIncomingResourceSize, largeResourceBudget: configuration.maximumLargeIncomingBytes
            )
            responder.refusedSources = refusedSources
            responder.asksAgainEarly = true
            responders[Self.radioInterface] = responder
        }
        guard responders[Self.radioInterface]?.isAddressed(packet) == true, let linkTime = radio?.responderClock.time(at: time) else { return false }
        receiveOnResponder(packet, from: Self.radioInterface, at: linkTime)
        return true
    }

    /// Forgets the links of a radio that is gone, and the transfers on those of others.
    func dropRadioLinks() {
        guard let responder = responders.removeValue(forKey: Self.radioInterface) else { return }
        for (hash, tracking) in incomingTransfers where responder.sessions[tracking.linkID] != nil {
            incomingTransfers[hash] = nil
            emit(.inboundTransfer(InboundTransfer(id: hash, sender: tracking.sender, state: .interrupted)))
        }
    }
}
