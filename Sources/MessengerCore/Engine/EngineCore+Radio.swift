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
        /// Copies the radio took, those of earlier runs of the app included.
        var copies = 0
        /// Bytes of the latest one.
        var length = 0
        /// The latest copy while it waits for its turn, as `RadioPort` calls it.
        var waiting: UUID?
        /// Whether the three copies are used up: the next one goes when the contact is heard.
        var isExhausted = false
        /// Whether the contact was heard after the last of the three copies left. Without a confirmation
        /// one more goes then, as if the contact were heard after the wait.
        var isHeardAfterLast = false
        /// Whether the servers have the text now. The radio then only helps out
        /// (`EngineCore.sendBesideServers(at:)`).
        var isWithServers = false
        /// Where a message that needs a link stands; nil for one that fits a packet.
        var step: RadioLinkStep?
        /// Links asked for on its behalf, those of earlier runs of the app included.
        var linkRequests = 0
        /// Whether its packet is longer than the airtime limit ever allows with these settings.
        var isTooLong = false
        /// When the first of the copies that count for the present path left.
        var firstLeftAt: Date?
        /// Beside the servers: until when the latest copy waits for its confirmation.
        var waitsUntil: Date?

        /// The text once its radio is gone.
        func leftBehind(limit: Int) -> Text {
            var text = self
            text.waiting = nil
            text.step = nil
            text.isExhausted = isExhausted || copies >= limit || linkRequests >= EngineCore.radioLinkRequests
            text.isWithServers = true
            return text
        }
    }

    /// An announce that waits in the port.
    struct Announcement {
        let isAnswer: Bool
        /// Its emission time, when only the radio carries it.
        let emittedAt: Date?
    }

    /// A search for the path to somebody a text waits for.
    struct Search {
        /// Path requests handed to the port.
        var requests = 0
        var nextAt: Date
    }

    /// How a contact's announces come in by radio.
    struct Hearing {
        /// Seconds from the time a contact wrote into its latest ordinary announce to the arrival. More than
        /// `EngineCore.radioFreshness`, or a time in the future, may come from a wrong clock.
        var lag: TimeInterval?
        /// The announce that last showed that the contact is there. Each one does so once.
        var freshest: Data?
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
    /// Whether the radio may send at all on its channel (`RadioBand`). If not, it only listens.
    var maySend = true
    /// Whether our announce is longer than the airtime limit ever allows with these settings.
    var isAnnounceTooLong = false
    /// Whether the user asked for an announce.
    var announceWanted = false
    var texts: [UUID: Text] = [:]
    /// The message of each copy that waits in the port.
    var copies: [UUID: UUID] = [:]
    /// When a copy left the radio, by the start of its packet hash, to measure the answer.
    var departures: [Data: (message: UUID, copy: UUID, leavesAt: Date?)] = [:]
    var patience: [Data: RadioPatience] = [:]
    var searches: [Data: Search] = [:]
    var hearings: [Data: Hearing] = [:]
    /// Since when each text is with the servers without a confirmation.
    var unconfirmedSince: [UUID: Date] = [:]
    /// When each contact last confirmed something by radio.
    var confirmedAt: [Data: Date] = [:]
    /// Our announces that wait in the port.
    var announcements: [UUID: Announcement] = [:]
    /// The message of each confirmation that waits in the port.
    var waitingConfirmations: [UUID: Data] = [:]
    /// How often each of the latest messages was confirmed by radio, by message hash.
    var confirmations: [Data: Int] = [:]
    var confirmationOrder: [Data] = []

    /// Our own link, when one is open or being opened.
    var link: RadioLink?
    /// The message for which a link request is being prepared.
    var openingLink: UUID?
    /// The time of the links that others opened.
    var responderClock = RadioLinkClock()
    /// The settings the paths, searches and answers belong to.
    var heardWith: RNodeSettings?

    /// Goes on with what an earlier radio did and heard. A weak connection to the radio must not
    /// bring three more copies and another path request each time it comes back.
    mutating func goOn(from earlier: EngineRadio) {
        texts = earlier.texts.mapValues { $0.leftBehind(limit: EngineCore.radioCopies) }
        router = earlier.router
        patience = earlier.patience
        searches = earlier.searches
        hearings = earlier.hearings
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
        isAnnounceTooLong = false
        for id in texts.keys { texts[id]?.isTooLong = false }
    }

    /// Lets one more copy of a text go, since its contact was heard. Returns whether it had used up
    /// its copies.
    mutating func renew(_ id: UUID) -> Bool {
        guard texts[id]?.isExhausted == true else { return false }
        texts[id]?.isExhausted = false
        texts[id]?.copies = EngineCore.radioCopies - 1
        texts[id]?.linkRequests = EngineCore.radioLinkRequests - 1
        texts[id]?.firstLeftAt = nil
        texts[id]?.waitsUntil = nil
        texts[id]?.isHeardAfterLast = false
        unconfirmedSince[id] = .distantPast
        return true
    }

    /// Notes that a contact confirmed something. Beyond the memory the oldest is forgotten.
    mutating func noteConfirmation(from destination: Data, at time: Date) {
        searches[destination] = nil
        confirmedAt[destination] = time
        if confirmedAt.count > EngineCore.radioMemory, let oldest = confirmedAt.min(by: { $0.value < $1.value })?.key {
            confirmedAt[oldest] = nil
        }
    }

    /// Keeps how long each copy still waits for its confirmation, for when the radio or the engine is back.
    mutating func keepWaits(of outbound: [UUID: OutboundMessage]) {
        for id in texts.keys where texts[id]?.isWithServers == false {
            if case .awaitingProof(let deadline)? = outbound[id]?.phase { texts[id]?.waitsUntil = deadline }
        }
    }

    /// Forgets what waited in the port, and the links: the port dropped it all.
    mutating func forgetWaiting() {
        for id in texts.keys {
            texts[id]?.waiting = nil
            texts[id]?.step = nil
        }
        copies = [:]
        departures = departures.filter { $0.value.leavesAt != nil }
        announcements = [:]
        waitingConfirmations = [:]
        link = nil
        openingLink = nil
        responderClock = RadioLinkClock()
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

/// A text that a relay stored and nobody confirmed yet: the radio may still bring it.
struct StoredText {
    let message: LXMFMessage
    let destination: Data
    let stamp: Data?
    let stampCost: Double?
    /// Until when it is tried.
    let deadline: Date
}

/// Texts, confirmations, announces and path requests over our own radio.
///
/// The radio is used for a text only when no server can carry it: none is connected, or none knows
/// the recipient and the radio does. The text then follows its own rules here and none of those for
/// servers: three copies at most, with waits that follow the settings, and no repeats in between.
/// What does not fit a packet goes over a link, see `EngineCore+RadioLinks.swift`.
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
    /// Seconds after which an announce no longer shows that its contact is there: a node answers a path
    /// request with the last one it kept, maybe hours old.
    static let radioFreshness: TimeInterval = 300
    /// Seconds an earlier connection to the radio has to end before the next one gives up.
    static let radioCloseTime: TimeInterval = 5
    /// Seconds the servers have for a confirmation before the radio helps out: with a copy when it
    /// knows a path, else with a search. A relay that took the text meanwhile changes nothing.
    static let radioHelpDelay: TimeInterval = 10
    /// Bytes of an explicit delivery proof, the longer kind.
    static let radioProofLength = 115
    /// Texts, contacts and confirmations remembered.
    static let radioMemory = 256

    // MARK: - The radio itself

    /// Uses a radio from now on, in place of an earlier one.
    ///
    /// The new connection starts only when the earlier one has ended, also one of another engine: a radio
    /// takes one at a time, and while two are open neither of them works.
    ///
    /// - Parameters:
    ///   - line: A connection that was not started yet.
    ///   - store: The airtime used before, and where it is kept. The app has one.
    /// - Returns: What the app should know, until the radio is gone.
    func useRadio(_ line: any RadioLine, store: RadioStore) async -> AsyncStream<RadioStatus> {
        stopRadio()
        radioCount += 1
        let number = radioCount
        let port = RadioPort(line: line, store: store, now: now)
        let (stream, status) = AsyncStream<RadioStatus>.makeStream()
        guard !isRadioRetired else {
            status.yield(.off(nil))
            status.finish()
            return stream
        }
        let closeBy = ContinuousClock.now + .seconds(Self.radioCloseTime)
        while let earlier = store.reserve(for: port) {
            earlier.stop()
            let isClosed = await earlier.closed(within: Self.radioCloseTime)
            // Another call, or `stopRadio()`, came meanwhile.
            let isWanted = radioCount == number
            guard isWanted, isClosed, ContinuousClock.now < closeBy else {
                if isWanted { log("RADIO not opened: the earlier connection does not end") }
                status.yield(.off(isWanted ? .transport(.lost(nil)) : nil))
                status.finish()
                return stream
            }
        }
        store.serve(ownDestination)
        if !running { port.pause() }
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
        // One that still waits for an earlier connection to end does not start any more.
        radioCount += 1
        guard let current = radio else { return }
        current.port.stop()
        leaveRadio(nil)
    }

    /// Turns the radio off for good: the identity of this engine is gone. An app model that still tries to
    /// connect for it gets nothing, and cannot take the radio from the next identity.
    func retireRadio() {
        isRadioRetired = true
        stopRadio()
        earlierRadio = nil
        storedTexts = [:]
    }

    /// Keeps the radio connected but lets nothing leave any more, because the engine stops: what waited
    /// for airtime is dropped, a link ends without a word, and a text waits for the next start.
    func pauseRadio() {
        guard radio != nil else { return }
        radio?.port.pause()
        radio?.keepWaits(of: outbound)
        radio?.forgetWaiting()
        // Its links must not say goodbye.
        dropRadioLinks()
        // The servers get their time again after the next start.
        radio?.withoutServerSince = nil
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
            let share = RadioBand.dutyCycle(for: settings)
            radio?.maySend = share > 0
            log(share > 0 ? "RADIO airtime limit \(share * 100) % of an hour" : "RADIO only listens: its channel reaches into a part of the band for alarms, or out of the band")
            if let power = RadioBand.power(for: settings), Int(settings.txPower) > power {
                log("RADIO power \(settings.txPower) dBm is above the European limit of \(power) dBm for this frequency")
            }
            tickRadio(at: now())
        case .powerReduced(let reduction):
            radio?.status.yield(.powerReduced(reduction))
        case .heard(let packet, _):
            guard running else { return }
            receiveByRadio(packet)
        case .handedOver(let copy, let leavesAt):
            radioLinkPacketLeft(copy, at: leavesAt)
            radioTook(copy, leavesAt: leavesAt)
        case .dropped(let copy):
            radioLinkPacketLeft(copy, at: now())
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
        let texts = current.texts.keys.filter(isOnRadio)
        earlierRadio = current
        earlierRadio?.keepWaits(of: outbound)
        dropRadioLinks()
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
        guard running, let radio, radio.settings != nil, radio.maySend, fitsRadio(message) else { return false }
        let text = radioText(message.id)
        guard !text.isExhausted, !text.isTooLong else { return false }
        switch message.radioUse {
        case .never, .onceHeard: return false
        case .once: guard text.copies == 0, peers.entry(for: message.destination) != nil else { return false }
        case .text: break
        }
        guard canWrite else {
            return servers.isEmpty || radio.withoutServerSince.map { now().timeIntervalSince($0) >= Self.radioServerGrace } == true
        }
        return message.stage == .direct && router.path(to: message.destination, at: now()) == nil
            && radio.router.path(to: message.destination, at: now()) != nil
    }

    /// Whether a message can only go by a server although the radio is on: it is too long for the airtime
    /// limit, a file that the user did not send by radio, its attempts by radio are used up, or the radio
    /// may not send on its channel.
    func needsServer(_ message: OutboundMessage) -> Bool {
        guard let radio, radio.settings != nil else { return false }
        guard radio.maySend, message.radioUse != .never, fitsRadio(message) else { return true }
        let text = radioText(message.id)
        return text.isTooLong || text.isExhausted || message.radioUse == .once && text.copies > 0
    }

    /// Whether a text made all its attempts by radio without an answer, so that only its contact, heard by
    /// radio, or a server brings it further. It holds while the radio is being connected again. A radio that
    /// only listens sends nothing when it hears the contact, so nothing waits for that; neither does a file,
    /// nor a text that a server sent: that one waits for its confirmation.
    func waitsForContact(_ message: OutboundMessage) -> Bool {
        guard message.radioUse == .text, !Self.carriesFile(message.message),
              (radio ?? earlierRadio)?.port.store.record.copies?[message.id]?.isWithServers != true else { return false }
        guard let radio, radio.settings != nil else {
            return (radio ?? earlierRadio)?.texts[message.id]?.isExhausted == true
        }
        let text = radioText(message.id)
        return radio.maySend && fitsRadio(message) && text.isExhausted && !text.isTooLong
    }

    /// Notes that a server sent a message, which no longer depends on our radio alone.
    func noteSentByServer(_ id: UUID) {
        (radio ?? earlierRadio)?.port.store.noteServer(of: id)
    }

    /// Opens a new set of attempts by radio for a message that the user sends again. The airtime rules
    /// stay, and a path is asked for again only a minute after the last request. The app never calls this
    /// for a message that it sends again by itself.
    func renewRadioAttempts(of id: UUID, to destination: Data) {
        guard outbound[id] == nil else { return }
        renewedByUser.insert(id)
        for store in [radio?.port.store, earlierRadio?.port.store].compactMap({ $0 }) { store.forgetCopies(of: id) }
        radio?.texts[id] = nil
        earlierRadio?.texts[id] = nil
        guard let search = radio?.searches[destination], search.requests > 0 else { return }
        let last = search.nextAt.addingTimeInterval(-Self.radioSearchWaits[min(search.requests, Self.radioSearchWaits.count) - 1])
        radio?.searches[destination] = EngineRadio.Search(nextAt: last.addingTimeInterval(Self.radioSearchWaits[0]))
    }

    /// The way of a text by radio, also of one whose copies left before a restart of the app.
    private func radioText(_ id: UUID) -> EngineRadio.Text {
        if let text = radio?.texts[id] { return text }
        let copies = radio?.port.store.record.copies?[id]?.count ?? 0
        if let message = outbound[id], !fitsOnePacket(message) {
            return EngineRadio.Text(isExhausted: copies >= Self.radioLinkRequests, linkRequests: copies)
        }
        return EngineRadio.Text(copies: copies, isExhausted: copies >= Self.radioCopies)
    }

    /// Remembers a text that used up its copies before a restart of the app.
    private func recallUsedUpCopies(of id: UUID) {
        guard radio != nil, radio?.texts[id] == nil else { return }
        var text = radioText(id)
        guard text.isExhausted else { return }
        text.isWithServers = true
        radio?.texts[id] = text
    }

    /// Leaves a text to the servers, and takes back a copy that did not go yet.
    func leaveRadioToServers(_ id: UUID) {
        guard radio?.texts[id]?.isWithServers == false else { return }
        if let copy = radio?.texts[id]?.waiting { takeBack(copy, of: id) }
        radio?.texts[id]?.isWithServers = true
        radio?.unconfirmedSince[id] = now()
    }

    /// Takes a copy back that did not leave yet.
    private func takeBack(_ copy: UUID, of id: UUID) {
        radio?.port.remove(copy)
        radio?.forget(copy: copy)
        radio?.copies[copy] = nil
        radio?.texts[id]?.waiting = nil
    }

    /// How a reaction or a receipt may go by radio: at once only when it is new, or when the user sends it
    /// again.
    func onceByRadio(_ id: UUID, issuedAt: Date) -> RadioUse {
        issuedAt >= createdAt || renewedByUser.contains(id) ? .once : .onceHeard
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

    /// The state of a message on a link by radio, or of a text whose first copy waits for airtime; nil
    /// for any other. A text that went out before stays Sent while a further copy waits, unless its attempts
    /// were used up in between.
    func radioState(of id: UUID) -> OutboundAttemptState? {
        guard isOnRadio(id), let radio, let text = radio.texts[id] else { return nil }
        if let step = text.step, let message = outbound[id] { return radioLinkState(of: message, step: step) }
        guard text.copies == 0 || outbound[id]?.sentReported == false, let copy = text.waiting,
              case .later(let until) = radio.port.wait(of: copy) else { return nil }
        return .waitingForAirtime(until: until)
    }

    /// Hands the next copy of a text to the radio, or looks for its recipient first.
    func advanceByRadio(_ id: UUID) {
        guard let message = outbound[id] else { return }
        // One that is left from before the engine stopped.
        if let copy = radio?.texts[id]?.waiting { takeBack(copy, of: id) }
        var text = radioText(id)
        text.isWithServers = false
        // The latest copy beside the servers still has its time.
        if let deadline = text.waitsUntil, deadline > now() {
            text.waitsUntil = nil
            radio?.texts[id] = text
            outbound[id]?.phase = .awaitingProof(deadline: deadline)
            return
        }
        text.waitsUntil = nil
        radio?.texts[id] = text
        let needsLink = !fitsOnePacket(message)
        guard peers.entry(for: message.destination) != nil,
              !needsLink || radio?.router.path(to: message.destination, at: now()) != nil else {
            // Without its key nothing can be sealed for it, and a link is too long for a guess.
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
        guard let recipient = radioRecipient(message.destination) else { return }
        if let cost = recipient.stampCost, message.stamp == nil || message.stampCost != cost {
            guard cost.isFinite, cost <= configuration.maximumMessageStampCost else {
                fail(id, reason: String(format: "The recipient requires too much work per message (stamp cost %.1f)", cost))
                return
            }
            prepareStamp(id, cost: cost)
            return
        }
        if needsLink {
            advanceByRadioLink(id)
            return
        }
        let isFirst = text.copies == 0
        do {
            let isTaken = try sendRadioCopy(
                id, of: message.message, stamp: message.stamp, to: recipient, for: isFirst && message.radioUse == .text ? .text : .background
            )
            guard isTaken else {
                // It waits for a server.
                if radio?.texts[id]?.isTooLong == true { advance(id) }
                return
            }
            outbound[id]?.transmissionConnection = nil
            outbound[id]?.phase = .sending
        } catch {
            fail(id, reason: "The message cannot be sent to this recipient: \(error)")
        }
    }

    /// The recipient as our radio reaches it, or nil without its key.
    private func radioRecipient(_ destination: Data) -> LXMFRecipient? {
        guard let recipient = peers.entry(for: destination)?.recipient else { return nil }
        let path = radio?.router.path(to: destination, at: now())
        return LXMFRecipient(
            destinationHash: destination, publicKey: recipient.publicKey, ratchet: recipient.ratchet, stampCost: recipient.stampCost,
            displayName: recipient.displayName, pathHops: path?.hops ?? 1, receivedFrom: path?.receivedFrom ?? destination
        )
    }

    /// Builds a copy of a text, hands it to the radio, and accepts its proof as a delivery. Returns
    /// false when the radio cannot take it: it is off, too many others wait, or the packet is too long
    /// for the airtime limit (`EngineRadio.Text.isTooLong`).
    private func sendRadioCopy(
        _ id: UUID, of message: LXMFMessage, stamp: Data?, to recipient: LXMFRecipient, for use: RadioBudget.Use
    ) throws -> Bool {
        guard let port = radio?.port, port.hasRoom(for: use) else { return false }
        let built = try LXMFOpportunisticDelivery.build(
            message: message, signer: identity, recipient: recipient, stamp: recipient.stampCost == nil ? nil : stamp
        )
        guard port.fits(built.packet.count, for: use) else {
            log("MESSAGE \(id) is too long for the airtime limit of the radio, \(built.packet.count) B")
            radio?.texts[id]?.isTooLong = true
            return false
        }
        let copy = UUID()
        guard port.add(built.packet, for: use, id: copy) else { return false }
        let key = Data(built.packetHash.prefix(RNSHash.truncatedLength))
        radio?.copies[copy] = id
        radio?.departures[key] = (id, copy, nil)
        radio?.texts[id]?.waiting = copy
        radio?.texts[id]?.length = built.packet.count
        if outbound[id] != nil {
            outbound[id]?.packetHashes.append(built.packetHash)
            outbound[id]?.recipientPublicKey = recipient.publicKey
            proofIndex[key] = id
        } else {
            lateProofs[key] = (id, built.packetHash, recipient.publicKey)
            lateProofOrder.append(key)
        }
        log("MESSAGE \(id) by radio, copy \((radio?.texts[id]?.copies ?? 0) + 1), \(built.packet.count) B, packet \(built.packetHash.hex)")
        return true
    }

    /// The radio took a packet: only now a copy, a confirmation or an announce counts as sent.
    private func radioTook(_ copy: UUID, leavesAt: Date) {
        if let announcement = radio?.announcements.removeValue(forKey: copy) {
            // Not when it leaves: that is still ahead, and a time in the future is not believed.
            announceLeft(announcement, at: now())
            return
        }
        if let message = radio?.waitingConfirmations.removeValue(forKey: copy) {
            countRadioConfirmation(of: message)
            return
        }
        guard let id = radio?.copies.removeValue(forKey: copy) else { return }
        for (key, departure) in radio?.departures ?? [:] where departure.copy == copy {
            radio?.departures[key]?.leavesAt = leavesAt
        }
        radio?.texts[id]?.copies += 1
        radio?.texts[id]?.isHeardAfterLast = false
        if radio?.texts[id]?.firstLeftAt == nil { radio?.texts[id]?.firstLeftAt = leavesAt }
        radio?.port.store.countCopy(of: id, at: leavesAt, isWithServers: radio?.texts[id]?.isWithServers == true)
        guard let text = radio?.texts[id], text.waiting == copy, let settings = radio?.settings,
              let destination = outbound[id]?.destination ?? storedTexts[id]?.destination else { return }
        radio?.texts[id]?.waiting = nil
        let hops = radio?.router.path(to: destination, at: now())?.hops ?? 1
        let patience = radio?.patience[destination] ?? RadioPatience()
        let wait = patience.wait(length: text.length, answerLength: Self.radioProofLength, hops: hops, settings: settings)
            ?? RadioPatience.minimumWait
        let deadline = leavesAt.addingTimeInterval(RadioPatience.delay(afterTransmissions: text.copies, wait: wait) ?? wait)
        if text.isWithServers {
            radio?.texts[id]?.waitsUntil = deadline
        } else {
            guard outbound[id]?.phase == .sending else { return }
            outbound[id]?.phase = .awaitingProof(deadline: deadline)
            noteOutboundRoute(id, .opportunistic)
        }
        guard let message = outbound[id] else { return }
        noteAttempt(id)
        if !message.sentReported, message.stage == .direct {
            outbound[id]?.sentReported = true
            emit(.outbound(id: id, status: .sent(at: leavesAt)))
        }
        reportAttemptState(id)
    }

    /// The port gave a packet up before it left: a text goes back in the queue.
    private func radioDropped(_ copy: UUID) {
        radio?.announcements[copy] = nil
        radio?.waitingConfirmations[copy] = nil
        guard let id = radio?.copies.removeValue(forKey: copy) else { return }
        radio?.forget(copy: copy)
        guard radio?.texts[id]?.waiting == copy else { return }
        radio?.texts[id]?.waiting = nil
        if radio?.texts[id]?.isWithServers == false, outbound[id]?.phase == .sending { outbound[id]?.phase = .queued }
    }

    /// Runs the timers of the radio.
    func tickRadio(at time: Date) {
        guard running, radio?.settings != nil else { return }
        // The timer of the port stands still while the app sleeps.
        radio?.port.pump()
        storedTexts = storedTexts.filter { time < $0.value.deadline }
        for id in (radio?.texts ?? [:]).keys where outbound[id] == nil && storedTexts[id] == nil { forgetRadioText(id) }
        let since = radio?.withoutServerSince
        radio?.withoutServerSince = canWrite ? nil : since ?? time
        for id in outboundOrder where isOnRadio(id) { tickRadioText(id, at: time) }
        offerToRadio()
        guard radio?.maySend == true else { return }
        tickRadioLinks(at: time)
        sendBesideServers(at: time)
        searchForWaiting(at: time)
        announceByRadio(at: time)
    }

    /// The texts without a confirmation, with their recipients: those on their way, and those that a
    /// relay stored.
    private var unconfirmedTexts: [(id: UUID, destination: Data)] {
        outboundOrder.compactMap { id in
            guard let message = outbound[id], message.radioUse == .text, fitsRadio(message) else { return nil }
            return (id, message.destination)
        } + storedTexts.map { ($0.key, $0.value.destination) }
    }

    /// Whether the servers had their time for a text.
    private func isDueByRadio(_ id: UUID, at time: Date) -> Bool {
        radio?.unconfirmedSince[id].map { time.timeIntervalSince($0) >= Self.radioHelpDelay } ?? false
    }

    /// Helps the servers out with the texts that nobody confirmed within `radioHelpDelay`, also when a
    /// relay has them: somebody in reach of the radio only would not look there. The three copies and
    /// their waits are those of every text by radio, and end with a confirmation.
    private func sendBesideServers(at time: Date) {
        guard radio?.maySend == true else { return }
        let texts = unconfirmedTexts
        let earlier = radio?.unconfirmedSince ?? [:]
        radio?.unconfirmedSince = Dictionary(texts.map { ($0.id, min(earlier[$0.id] ?? time, time)) }, uniquingKeysWith: min)
        for (id, destination) in texts where !isOnRadio(id) && isDueByRadio(id, at: time) {
            // Without a server a text on its way goes the ordinary way.
            guard canWrite || outbound[id] == nil, outbound[id]?.phase != .sending else { continue }
            // What needs a link takes one way only: by radio when the servers do not find the recipient.
            if let message = outbound[id], !fitsOnePacket(message) { continue }
            sendBesideServers(id, to: destination, at: time)
        }
    }

    /// Sends the next copy of one of these texts, when it is time and the radio knows a path.
    private func sendBesideServers(_ id: UUID, to destination: Data, at time: Date) {
        var text = radioText(id)
        text.isWithServers = true
        guard !text.isExhausted, !text.isTooLong, text.waiting == nil else { return }
        if let deadline = text.waitsUntil {
            guard time >= deadline else { return }
            text.waitsUntil = nil
        }
        radio?.texts[id] = text
        guard text.copies < Self.radioCopies else {
            useUpRadioCopies(of: id, to: destination)
            return
        }
        guard radio?.router.path(to: destination, at: time) != nil, !refusedSources.refuses(source: destination),
              let recipient = radioRecipient(destination) else { return }
        let message = outbound[id]?.message ?? storedTexts[id]?.message
        let stamp = outbound[id].map { ($0.stamp, $0.stampCost) } ?? (storedTexts[id]?.stamp, storedTexts[id]?.stampCost)
        // The way to the servers or the relay finds the stamp that the recipient wants.
        guard let message, recipient.stampCost == nil || (stamp.0 != nil && stamp.1 == recipient.stampCost) else { return }
        do {
            _ = try sendRadioCopy(id, of: message, stamp: stamp.0, to: recipient, for: text.copies == 0 ? .text : .background)
        } catch {
            radio?.texts[id]?.isExhausted = true
        }
    }

    /// Ends the copies of a text. A path that carried three of them without any answer is dropped, so
    /// that the next search may find another one.
    func useUpRadioCopies(of id: UUID, to destination: Data) {
        log("MESSAGE \(id): no confirmation by radio after \(radio?.texts[id]?.copies ?? 0) copies")
        radio?.texts[id]?.isExhausted = true
        // The next copy, by radio or through a server, is Sent again.
        if radio?.texts[id]?.isWithServers == false { outbound[id]?.sentReported = false }
        let firstLeftAt = radio?.texts[id]?.firstLeftAt ?? .distantPast
        if let confirmedAt = radio?.confirmedAt[destination], confirmedAt >= firstLeftAt { return }
        radio?.router.removePath(to: destination)
    }

    /// Looks for the recipients without a path by radio, for as long as a text waits for them. The pace
    /// slows down to once an hour and starts again only when the recipient confirmed something: a node
    /// may answer again and again with a path that leads nowhere.
    private func searchForWaiting(at time: Date) {
        let texts = unconfirmedTexts
        let waiting = Set(texts.map(\.destination))
        for destination in (radio?.searches ?? [:]).keys where !waiting.contains(destination) { radio?.searches[destination] = nil }
        for (id, destination) in texts where isOnRadio(id) || isDueByRadio(id, at: time) {
            guard radio?.texts[id]?.isTooLong != true, !refusedSources.refuses(source: destination),
                  radio?.router.path(to: destination, at: time) == nil else { continue }
            searchByRadio(destination)
        }
    }

    /// Keeps a text that a relay stored, for the radio.
    func keepStoredText(_ message: OutboundMessage) {
        guard radio != nil || earlierRadio != nil, message.radioUse == .text, fitsOnePacket(message), isChosenForRadio(message) else { return }
        if storedTexts.count >= Self.radioMemory, let oldest = storedTexts.min(by: { $0.value.deadline < $1.value.deadline })?.key {
            storedTexts[oldest] = nil
        }
        storedTexts[message.id] = StoredText(
            message: message.message, destination: message.destination, stamp: message.stamp, stampCost: message.stampCost,
            deadline: message.hasRetryWindow ? message.deadline : now().addingTimeInterval(configuration.deliveryWindow)
        )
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
        case .sending where radio?.texts[id]?.step != nil:
            // One that has no link yet goes to a server that can take it.
            guard case .waiting? = radio?.texts[id]?.step, !goesByRadio(message) else { return }
            radio?.texts[id]?.step = nil
        case .sending:
            // A copy that still waits for its turn is not needed when a server can take the text.
            guard !goesByRadio(message), let copy = radio?.texts[id]?.waiting else { return }
            takeBack(copy, of: id)
        case .awaitingProof(let deadline):
            guard time >= deadline else { return }
            if let text = radio?.texts[id], text.copies >= Self.radioCopies {
                if text.isHeardAfterLast, takeAnnounceRetry(for: message.destination) {
                    radio?.texts[id]?.isExhausted = true
                    _ = radio?.renew(id)
                } else {
                    useUpRadioCopies(of: id, to: message.destination)
                }
            }
        default:
            return
        }
        outbound[id]?.phase = .queued
        if !goesByRadio(message) {
            leaveRadioToServers(id)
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
        if radio?.maySend == true, receiveOnRadioLink(packet, at: time) || receiveOnRadioResponder(packet, at: time) { return }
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
            if proofIndex[packet.destinationHash] == nil, lateProofs[packet.destinationHash] == nil, let destination {
                radio?.noteConfirmation(from: destination, at: time)
                if let leavesAt = departure?.leavesAt { noteRadioAnswer(from: destination, after: time.timeIntervalSince(leavesAt)) }
                contactHeardByRadio(destination, isThere: true)
            }
        case .data:
            if packet.destinationHash == PathRequest.controlDestinationHash {
                answerByRadio(packet, at: time)
            } else if packet.destinationHash == ownDestination {
                receiveMessageByRadio(packet, at: time)
            }
        case .linkRequest:
            break
        }
    }

    /// Keeps the measured time of an answer. Contacts beyond the memory start again from the calculation.
    func noteRadioAnswer(from destination: Data, after seconds: TimeInterval) {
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
        var hash: Data?
        if case .success(let delivery) = result {
            let message = delivery.message
            hash = message.hash
            if delivery.signature == .valid, isKnownContact(message.sourceHash) { sender = .contact(message.sourceHash) }
            let waiting = radio?.waitingConfirmations.values.count { $0 == message.hash } ?? 0
            isConfirmed = (radio?.confirmations[message.hash] ?? 0) + waiting < Self.radioConfirmations
        }
        // A radio that only listens confirms nothing, whatever the size and the airtime.
        if isConfirmed, radio?.maySend == true, let proof = PacketProof.packet(provingPacketHash: opened.packetHash, identity: identity) {
            let id = UUID()
            if radio?.port.add(proof, for: .confirmation(sender), id: id) == true {
                if let hash { radio?.waitingConfirmations[id] = hash }
            } else {
                logNeverFits("CONFIRMATION", length: proof.count)
            }
        }
        report(result, route: .opportunistic, at: time)
        if case .success(let delivery) = result, delivery.signature == .valid {
            contactHeardByRadio(delivery.message.sourceHash, isThere: true)
        }
    }

    /// See `LXMFMessengerEngine.setKnownContacts(_:)`.
    func setKnownContacts(_ destinations: Set<Data>) {
        knownContacts = destinations.union(outbound.values.filter { $0.radioUse == .text }.map(\.destination))
    }

    /// Writes down a packet that was dropped because the airtime limit never allows it.
    private func logNeverFits(_ kind: String, length: Int) {
        log("\(kind) not sent by radio: \(length) B never fit the airtime limit of this channel")
    }

    /// Whether somebody is a saved contact, or the user wrote to them. Whoever is blocked is not.
    func isKnownContact(_ destination: Data) -> Bool {
        knownContacts.contains(destination) && !refusedSources.refuses(source: destination)
    }

    /// Counts a confirmation of a message that the radio took.
    private func countRadioConfirmation(of message: Data) {
        let count = radio?.confirmations[message] ?? 0
        if count == 0 {
            radio?.confirmationOrder.append(message)
            if let order = radio?.confirmationOrder, order.count > Self.radioMemory {
                radio?.confirmations[order[0]] = nil
                radio?.confirmationOrder.removeFirst()
            }
        }
        radio?.confirmations[message] = count + 1
    }

    /// Takes an announce heard by radio: the key serves everywhere, the path only the radio.
    private func learnByRadio(_ packet: Packet, at time: Date) {
        guard let announce = try? Announce(packet: packet), announce.isValid,
              announce.stampSatisfies(cost: Self.requiredAnnounceCost), announce.aspect == .lxmfDelivery,
              announce.destinationHash != ownDestination, let recipient = try? LXMFRecipient(announcePacket: packet) else { return }
        let destination = announce.destinationHash
        let storedAt = storedRadioAnnounceTime(announce, packet: packet, at: time)
        let known = peers.entry(for: destination)
        let update = radio?.router.learnPath(from: packet, announce: announce, on: Self.radioInterface, at: time)
        emit(.heard(destination: destination, server: RadioModel.route, at: storedAt ?? time))
        if storedAt != nil, update?.changedPath == true || packet.context == AnnounceBuilder.pathResponseContext {
            emit(.pathFound(destination: destination, at: time))
        }
        let (remembered, updates) = receiver.remember(announce, at: time)
        if remembered { senderKeyArrived(destination) }
        // A copy of an announce that a server brought must not take that server's route away.
        if known?.randomHash != announce.randomHash {
            let entry = PeerEntry(
                announcement: PeerAnnouncement(
                    destination: destination, displayName: announce.displayName, identityHash: announce.identityHash, heardAt: storedAt ?? time,
                    hops: recipient.pathHops, rawPacket: packet.raw, publicStatus: announce.publicStatus,
                    emittedAt: announce.emittedAt
                ),
                recipient: LXMFRecipient(
                    destinationHash: destination, publicKey: recipient.publicKey, ratchet: recipient.ratchet, stampCost: recipient.stampCost,
                    // The servers keep the route they know.
                    displayName: recipient.displayName, pathHops: known?.recipient.pathHops ?? 1,
                    receivedFrom: known?.recipient.receivedFrom ?? destination
                ),
                randomHash: announce.randomHash, emittedAt: announce.emittedAt, learnedAt: time,
                heardOnConnection: known?.heardOnConnection ?? 0,
                linkCost: announce.destinationStamp?.linkCost
            )
            if peers.offer(entry) == .updated {
                log("RADIO <  ANNOUNCE  name=\(announce.displayName.map { "\"\($0)\"" } ?? "-")  dest=\(destination.hex)  hops=\(recipient.pathHops)")
                emit(.peer(entry.announcement))
            } else if announce.publicStatus != .absent {
                // A node passed on one from the servers.
                reportOlderStatus(of: entry)
            }
        }
        report(updates)
        contactHeardByRadio(destination, isThere: storedAt == nil)
    }

    /// When the contact was heard, for an announce that does not show that it is there now; nil for a
    /// fresh one. Only the time at which the contact made it counts, not when it arrives: a node passes on
    /// what it kept. Call it before the announce is learned.
    ///
    /// The time is that of the contact's clock, which may be wrong. Its ordinary announces, which nodes
    /// pass on at once, show by how much: the first one with a slow clock counts as old, the next ones are
    /// measured against it. A time in the future only a wrong clock can write: an ordinary announce with it
    /// is fresh, an answer to a path request may have waited, and is not. Each announce counts once,
    /// however often it is repeated.
    private func storedRadioAnnounceTime(_ announce: Announce, packet: Packet, at time: Date) -> Date? {
        let destination = announce.destinationHash
        let isAnswer = packet.context == AnnounceBuilder.pathResponseContext
        let isCopy = radio?.router.path(to: destination, at: time)?.randomBlobs.contains(announce.randomHash) ?? false
        var hearing = radio?.hearings[destination] ?? EngineRadio.Hearing()
        let isRepeated = isCopy || hearing.freshest == announce.randomHash
        var isFresh = false
        let age = announce.emittedAt.map { time.timeIntervalSince($0) }
        if let age, !isRepeated {
            let limit = Self.radioFreshness
            let lag = hearing.lag.flatMap { abs($0) > limit ? $0 : nil } ?? 0
            // Measured with the clock as it was last time, or with a clock that is right, maybe again.
            isFresh = abs(age - lag) <= limit || lag >= 0 && age <= limit && (!isAnswer || age >= -limit)
            if !isAnswer { hearing.lag = age }
            if isFresh { hearing.freshest = announce.randomHash }
        }
        if radio?.hearings[destination] == nil, let hearings = radio?.hearings, hearings.count >= Self.radioMemory {
            radio?.hearings = [:]
        }
        radio?.hearings[destination] = hearing
        guard !isFresh else { return nil }
        let made = age.flatMap { $0 >= 0 ? announce.emittedAt : nil }
        guard let known = peers.entry(for: destination)?.announcement.heardAt else { return made ?? time }
        return max(known, made ?? .distantPast)
    }

    /// Sends the texts that waited for a contact: the first copy of those that waited for its key or
    /// path, and when the contact is there now, one more of those whose copies are used up.
    ///
    /// An announce, a message or a confirmation shows that the contact is there. None of them changes when
    /// a text ends, and a contact that is heard again and again draws only as many copies as on a server
    /// (`takeAnnounceRetry`).
    func contactHeardByRadio(_ destination: Data, isThere: Bool) {
        let time = now()
        let waiting = outboundOrder.filter { id in
            outbound[id].map { $0.destination == destination && !($0.hasRetryWindow && time >= $0.deadline) } == true
        }
        let stored = storedTexts.keys.filter { storedTexts[$0]?.destination == destination }
        for id in waiting where outbound[id]?.radioUse == .text { recallUsedUpCopies(of: id) }
        for id in stored { recallUsedUpCopies(of: id) }
        let renews = isThere && radio?.maySend == true
            && (waiting + stored).contains { radio?.texts[$0]?.isExhausted == true } && takeAnnounceRetry(for: destination)
        for id in waiting {
            if isThere, outbound[id]?.radioUse == .onceHeard { outbound[id]?.radioUse = .once }
            let wasUsedUp = renews && radio?.renew(id) == true
            guard let message = outbound[id] else { continue }
            if isThere, case .awaitingProof = message.phase, let text = radio?.texts[id], text.copies >= Self.radioCopies {
                radio?.texts[id]?.isHeardAfterLast = true
            }
            switch message.phase {
            case .waitingForPath where isOnRadio(id): break
            case .waitingForPath where goesByRadio(message), .retryWait where canWrite && goesByRadio(message): break
            case .retryWait where !canWrite:
                // One from before a restart does not wait any longer.
                if isThere { outbound[id]?.resumesOnRoute = false }
                continue
            case .queued where wasUsedUp: break
            default: continue
            }
            outbound[id]?.phase = .queued
            advance(id)
        }
        if renews {
            for id in stored { _ = radio?.renew(id) }
        }
        sendBesideServers(at: time)
    }

    // MARK: - Paths and announces

    /// Asks for the path to somebody a text waits for, unless the last request is still recent.
    private func searchByRadio(_ destination: Data) {
        guard radio?.maySend == true else { return }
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
        guard running, let radio, radio.maySend, radio.number == number, radio.searches[destination] != nil,
              let packet = PathRequest.packet(destinationHash: destination, transportID: transportID, tag: tag, stamp: stamp)
        else { return }
        guard radio.port.add(packet, for: .pathRequest) else {
            logNeverFits("PATH REQUEST for \(destination.hex)", length: packet.count)
            return
        }
        log("PATH REQUEST for \(destination.hex) by radio, \(packet.count) B")
    }

    /// Answers a path request for us, at most once in `radioAnswerInterval`.
    private func answerByRadio(_ packet: Packet, at time: Date) {
        guard radio?.maySend == true, let request = PathRequest(data: packet.data), request.destinationHash == ownDestination,
              isRadioDue(radio?.port.store.record.answeredAt, after: Self.radioAnswerInterval, at: time) else { return }
        sendRadioAnnounce(at: time, isAnswer: true)
    }

    /// Announces us when it is due: with a new radio, then every six hours, or when the user asks.
    private func announceByRadio(at time: Date) {
        let interval = radio?.announceWanted == true ? Self.radioWantedAnnounceInterval : Self.radioAnnounceInterval
        guard isRadioDue(radio?.port.store.record.announcedAt, after: interval, at: time) else { return }
        sendRadioAnnounce(at: time, isAnswer: false)
    }

    /// Notes that the radio took an announce. One that is lost with the connection before that is still due.
    private func announceLeft(_ announcement: EngineRadio.Announcement, at time: Date) {
        radio?.port.store.update { record in
            if announcement.isAnswer { record.answeredAt = time } else { record.announcedAt = time }
            if let emittedAt = announcement.emittedAt { record.latestEmission = max(emittedAt, record.latestEmission ?? .distantPast) }
        }
        if !announcement.isAnswer { radio?.announceWanted = false }
    }

    /// Whether something is due again. A time in the future, from a clock set back, is not believed.
    private func isRadioDue(_ last: Date?, after interval: TimeInterval, at time: Date) -> Bool {
        last.map { $0 > time || time.timeIntervalSince($0) >= interval } ?? true
    }

    /// The latest emission time that only the radio carried, unless it is more than a day ahead: then the
    /// clock was wrong at the time, and no announce of ours should follow it.
    func latestRadioEmission(at time: Date) -> Date? {
        guard let latest = (radio ?? earlierRadio)?.port.store.record.latestEmission,
              latest.timeIntervalSince(time) <= 86_400 else { return nil }
        return latest
    }

    /// Whether the radio told a later emission time than our latest announce on the servers.
    var radioOutrunsAnnounce: Bool {
        guard let latest = latestRadioEmission(at: now()) else { return false }
        return latest > (latestAnnounceEmission ?? .distantPast)
    }

    /// Hands our announce to the radio, after a random moment, unless the last one still waits there.
    ///
    /// The other end of the radio may be connected to the servers too. While a server is connected,
    /// the announce therefore carries the emission time of our latest one there: a later time would
    /// draw what is for us from the servers to the radio.
    ///
    /// It never has our status, which would take airtime. An announce without one says nothing about
    /// it, so whoever hears both keeps the one from the servers.
    private func sendRadioAnnounce(at time: Date, isAnswer: Bool) {
        guard radio?.maySend == true, radio?.isAnnounceTooLong == false, let port = radio?.port, let stamp = announceStampValue,
              radio?.announcements.values.contains(where: { $0.isAnswer == isAnswer }) == false else { return }
        let id = UUID()
        let known = canWrite ? latestAnnounceEmission : nil
        let emitted = known ?? nextAnnounceEmission(at: time)
        guard let prepared = try? LXMFDeliveryAnnounce.prepare(
            identity: identity, displayName: displayName.isEmpty ? nil : displayName, stamp: stamp, linkCost: configuration.linkCost,
            emitted: emitted, pathResponse: isAnswer
        ) else { return }
        guard port.add(prepared.packet, for: .background, id: id, delay: .random(in: RadioQueue.backgroundSpread)) else {
            // Said once: with these settings the next one is as long.
            if !port.fits(prepared.packet.count, for: .background) {
                radio?.isAnnounceTooLong = true
                logNeverFits("ANNOUNCE", length: prepared.packet.count)
            }
            return
        }
        radio?.announcements[id] = EngineRadio.Announcement(isAnswer: isAnswer, emittedAt: known == nil ? emitted : nil)
        log("ANNOUNCE by radio\(isAnswer ? ", an answer to a path request" : ""), \(prepared.packet.count) B")
    }
}
