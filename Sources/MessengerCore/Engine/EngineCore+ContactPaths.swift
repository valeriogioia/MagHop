// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The limits of the path requests that nobody asked for.
public enum ContactPathLimits {
    /// Most contacts the engine asks about on its own after a connect. A server sees every address
    /// we ask for, and so learns whom we write with: this bounds what one connection tells it. It
    /// also bounds the traffic, one small packet for each contact.
    public static let maximumContacts = 5
}

/// An engine that keeps the paths to the contacts of the user ready.
///
/// Optional on top of `MessengerEngine`. The app decides who counts (`ContactPathRanking`), the
/// engine when it asks (`EngineCore+ContactPaths`).
public protocol ContactPathPreparing: MessengerEngine {
    /// Replaces the contacts whose paths the engine asks for on its own.
    ///
    /// - Parameters:
    ///   - recent: The contacts to ask about after a connect, the most important first. The engine
    ///     takes the first `ContactPathLimits.maximumContacts`.
    ///   - open: The contact whose conversation is on screen, or nil.
    func prepareContactPaths(recent: [Data], open: Data?) async
}

extension LXMFMessengerEngine: ContactPathPreparing {
    /// Replaces the contacts whose paths the engine asks for on its own. See `ContactPathPreparing`.
    public func prepareContactPaths(recent: [Data], open: Data?) async {
        await core.prepareContactPaths(recent: recent, open: open)
    }
}

/// What the engine keeps to ask for the paths of contacts on its own. In memory only.
struct ContactPathState: Sendable {
    /// What was asked on one connection of a server.
    struct Asked: Sendable {
        /// The connection.
        let connection: Int
        /// Every contact asked about.
        var contacts: Set<Data> = []
        /// How many of them came from the list of recent contacts.
        var recentCount = 0
        /// When the latest request left.
        var latest: Date
    }

    /// A request whose stamp is being computed.
    struct Preparing: Sendable {
        /// Tells this search from an earlier one for the same contact.
        let number: Int
        /// The contact.
        let destination: Data
        /// Whether its conversation is on screen.
        let isOpen: Bool
        /// The connections to ask on, by server.
        let servers: [InterfaceID: Int]
        /// The search for the stamp.
        let task: Task<Void, Never>
    }

    /// A request that left and has no answer yet.
    struct UnderWay: Sendable {
        /// When it left.
        let sentAt: Date
        /// The connections it left on.
        let connections: Set<Int>
    }

    /// How the answers through a server were, for one contact.
    enum Pace: Sendable, Equatable {
        /// Fast enough for requests nobody asked for.
        case fast
        /// Too slow for them, as on a radio link.
        case slow
        /// Nothing was measured.
        case unknown
    }

    /// The contacts to ask about after a connect, in order.
    var recent: [Data] = []
    /// The contact whose conversation is on screen.
    var open: Data?
    /// What was asked on the latest connection of each server.
    var asked: [InterfaceID: Asked] = [:]
    /// The request being prepared: one at a time.
    var preparing: Preparing?
    /// The number of the latest search.
    var count = 0
    /// The requests without an answer, by contact.
    var underWay: [Data: UnderWay] = [:]
    /// The fastest round trip of a link opened on the present connection of each server.
    var linkAnswers: [InterfaceID: (connection: Int, seconds: TimeInterval)] = [:]
    /// Stamps being computed for the path requests of messages, relays and the user.
    var otherStamps = 0
}

/// Paths to the contacts of the user, asked for before they are needed.
///
/// A path counts only when it was learned on the present connection, and on a phone nearly every
/// return to the app is a new one. So in the foreground the engine asks on its own:
///
/// - for the contact whose conversation is on screen, at once;
/// - for the recent contacts the app named (`ContactPathRanking`), one after the other: the next one
///   after the answer to the one before, or after `linkPathWait` without one.
///
/// Each contact is asked about once per connection, and not at all while its path is fresh.
///
/// These requests come last. None starts while a stamp for anything else is being computed or while
/// another path request waits for its slot, and those for recent contacts also wait for the end of
/// a running check for messages. The stamp is the work of one task at a low priority. Any other path
/// request ends it; a stamp for a message, a link or a relay that starts meanwhile runs beside it. No
/// other request waits for the slot of one of these (`pathRequestDebt`). A message that needs a path already asked for
/// waits for the same answer (`contactPathRequest(to:at:)`); without one after `linkPathWait` it asks
/// again as if nothing had been asked before.
///
/// Every request floods the network behind a server that does not know the contact, which costs much
/// on a radio link. Only a measurement tells such a route from a fast one, so the recent contacts are
/// asked about through a server only as far as answers through it were fast (`contactPathPace`).
/// Before the first measurement nobody is asked about, except the contact on screen. The link of the
/// check for messages usually gives one on each connection, before the first request may go.
extension EngineCore {
    // MARK: What to ask for

    /// Takes the contacts from the app (see `ContactPathPreparing`).
    func prepareContactPaths(recent: [Data], open: Data?) {
        contactPaths.recent = Array(recent.filter(mayAskForContact).prefix(ContactPathLimits.maximumContacts))
        contactPaths.open = open.flatMap { mayAskForContact($0) ? $0 : nil }
        if let preparing = contactPaths.preparing, preparing.destination != contactPaths.open,
           !contactPaths.recent.contains(preparing.destination) {
            cancelContactPathRequest()
        }
        askForContactPaths(at: now())
    }

    /// Whether `destination` is an address the engine may ask about on its own.
    private func mayAskForContact(_ destination: Data) -> Bool {
        destination.count == RNSHash.truncatedLength && destination != ownDestination && !refusedSources.refuses(source: destination)
    }

    /// Forgets contacts whose chat or entry was deleted.
    func forgetContactPaths(to contacts: Set<Data>) {
        contactPaths.recent.removeAll { contacts.contains($0) }
        if let preparing = contactPaths.preparing, contacts.contains(preparing.destination) {
            cancelContactPathRequest()
        }
    }

    // MARK: When to ask

    /// Whether the engine may ask on its own now: in the foreground, with a server connected.
    private var asksForContactPaths: Bool {
        running && isConnected && publicHubAccess == .afterDelay
    }

    /// Whether something that matters more is being computed or waits for its turn.
    private var hasWorkBeforeContactPaths: Bool {
        stampTask != nil || relayCopies.stampTask != nil || contactPaths.otherStamps > 0 || !openingLinks.isEmpty || !preparationTasks.isEmpty
    }

    /// Starts the next request, if one is due. Runs with every tick, and when a conversation opens.
    func askForContactPaths(at time: Date) {
        contactPaths.underWay = contactPaths.underWay.filter { isAwaited($0.value, for: $0.key, at: time) }
        guard asksForContactPaths else {
            cancelContactPathRequest()
            return
        }
        guard contactPaths.preparing == nil, !hasWorkBeforeContactPaths else { return }
        if let open = contactPaths.open, prepareContactPathRequest(for: open, isOpen: true, at: time) { return }
        guard inboxSync == nil, contactPaths.underWay.isEmpty else { return }
        for contact in contactPaths.recent where prepareContactPathRequest(for: contact, isOpen: false, at: time) {
            return
        }
    }

    /// Starts the stamp of a request for `contact`, on the servers where it may go now. Returns
    /// whether there is one.
    private func prepareContactPathRequest(for contact: Data, isOpen: Bool, at time: Date) -> Bool {
        guard mayAskForContact(contact), !router.hasFreshPath(to: contact, at: time), contactPaths.underWay[contact] == nil else { return false }
        guard pathRequests[contact] == nil else {
            // A message or the user asked on this connection already.
            for id in onlineInterfaces {
                noteAsked(contact, on: id, isRecent: false, leftAt: nil)
            }
            return false
        }
        let servers = onlineInterfaces.filter { mayAskForContact(contact, through: $0, isOpen: isOpen, at: time) }
        guard !servers.isEmpty else { return false }
        var generator = SystemRandomNumberGenerator()
        let tag = Data((0 ..< RNSHash.truncatedLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        contactPaths.count += 1
        let number = contactPaths.count
        // One worker at a low priority: it may run beside a stamp that is needed later, but never
        // starts before one.
        let task = Task(priority: .utility) { [weak self] in
            let result = try? await PathRequest.generateStamp(destinationHash: contact, tag: tag, workerCount: 1, priority: .utility)
            guard let result, !Task.isCancelled else { return }
            await self?.sendContactPathRequest(number, tag: tag, stamp: result.stamp)
        }
        contactPaths.preparing = ContactPathState.Preparing(
            number: number, destination: contact, isOpen: isOpen,
            servers: Dictionary(uniqueKeysWithValues: servers.compactMap { id in connections[id].map { (id, $0.number) } }), task: task
        )
        return true
    }

    /// Whether a request for `contact` may leave through the server `id` now.
    private func mayAskForContact(_ contact: Data, through id: InterfaceID, isOpen: Bool, at time: Date) -> Bool {
        guard let connection = connections[id],
              time >= connection.connectedAt.addingTimeInterval(configuration.pathRequestConnectDelay) else { return false }
        if let slot = pathRequestSlots[id], slot.connection == connection.number, slot.next > time { return false }
        let asked = contactPaths.asked[id].flatMap { $0.connection == connection.number ? $0 : nil }
        if let asked {
            guard !asked.contacts.contains(contact), time.timeIntervalSince(asked.latest) >= configuration.pathRequestSpacing else { return false }
        }
        if isOpen { return true }
        guard asked.map({ $0.recentCount < ContactPathLimits.maximumContacts }) ?? true else { return false }
        switch contactPathPace(to: contact, through: id) {
        case .fast: return true
        case .slow, .unknown: return false
        }
    }

    /// Sends the request `number` once its stamp is ready, if it may still go.
    func sendContactPathRequest(_ number: Int, tag: Data, stamp: Data) {
        guard let request = contactPaths.preparing, request.number == number else { return }
        contactPaths.preparing = nil
        let time = now()
        guard asksForContactPaths, mayAskForContact(request.destination), !router.hasFreshPath(to: request.destination, at: time),
              let packet = PathRequest.packet(
                  destinationHash: request.destination, transportID: transportID, tag: tag, stamp: stamp
              ) else { return }
        var sent: Set<Int> = []
        for (id, connection) in request.servers where connections[id]?.number == connection {
            guard mayAskForContact(request.destination, through: id, isOpen: request.isOpen, at: time) else { continue }
            guard enqueue(packet, purpose: .pathRequest(request.destination), on: [id]) else { continue }
            noteAsked(request.destination, on: id, isRecent: !request.isOpen, leftAt: time)
            sent.insert(connection)
        }
        guard !sent.isEmpty else { return }
        contactPaths.underWay[request.destination] = ContactPathState.UnderWay(sentAt: time, connections: sent)
        log("PATH of \(request.destination.hex) asked for: \(request.isOpen ? "its chat is open" : "a recent contact")")
    }

    /// Remembers that `contact` was asked about on the present connection of the server `id`.
    /// `leftAt` is nil when the request was not one of ours.
    private func noteAsked(_ contact: Data, on id: InterfaceID, isRecent: Bool, leftAt: Date?) {
        guard let connection = connections[id] else { return }
        var asked = contactPaths.asked[id].flatMap { $0.connection == connection.number ? $0 : nil }
            ?? ContactPathState.Asked(connection: connection.number, latest: .distantPast)
        asked.contacts.insert(contact)
        if isRecent {
            asked.recentCount += 1
        }
        asked.latest = leftAt ?? asked.latest
        contactPaths.asked[id] = asked
    }

    /// Ends the search for a stamp: something else needs the time, the app left the foreground, or
    /// the connection ended. Nothing left, so the contact may be asked about later.
    func cancelContactPathRequest() {
        contactPaths.preparing?.task.cancel()
        contactPaths.preparing = nil
    }

    // MARK: Next to other requests

    /// Whether the answer to `request` may still come: for `linkPathWait`, until there is a path, and
    /// while one of its connections stands.
    private func isAwaited(_ request: ContactPathState.UnderWay, for contact: Data, at time: Date) -> Bool {
        (0 ..< max(0, configuration.linkPathWait)).contains(time.timeIntervalSince(request.sentAt))
            && request.connections.contains(where: isLiveConnection) && !router.hasFreshPath(to: contact, at: time)
    }

    /// When the engine asked every connected server for the path to `destination` on its own, while
    /// the answer may still come. Whoever needs that path waits for the same answer.
    func contactPathRequest(to destination: Data, at time: Date) -> Date? {
        guard let request = contactPaths.underWay[destination], isAwaited(request, for: destination, at: time),
              connections.values.allSatisfy({ request.connections.contains($0.number) }) else { return nil }
        return request.sentAt
    }

    /// Seconds to add to the spacing after another path request that leaves at `slot`, when one of
    /// ours left the server just before. That request does not wait, but the one after it does, so
    /// that the server still counts no more requests than it allows.
    func pathRequestDebt(on id: InterfaceID, connection: Connection, at slot: Date) -> TimeInterval {
        guard let asked = contactPaths.asked[id], asked.connection == connection.number else { return 0 }
        let since = slot.timeIntervalSince(asked.latest)
        return since < 0 ? 0 : max(0, configuration.pathRequestSpacing - since)
    }

    /// The time an announce says its sender was there, when it answers a request of ours; nil for any
    /// other announce.
    ///
    /// A server answers with the last announce it kept, maybe hours old. That shows a route, not that
    /// the contact is there now, so it counts from when the contact made it. The contact's clock may
    /// be wrong: the time is never before we last heard the contact, or a new name would count as
    /// older than the one we know, and an announce from the future says nothing new about it.
    func contactPathAnswer(_ announce: Announce, packet: Packet, from interface: InterfaceID, at time: Date) -> Date? {
        guard packet.context == AnnounceBuilder.pathResponseContext, let asked = contactPaths.asked[interface],
              asked.connection == connections[interface]?.number, asked.latest > .distantPast,
              asked.contacts.contains(announce.destinationHash) else { return nil }
        guard let known = peers.entry(for: announce.destinationHash) else { return min(announce.emittedAt ?? time, time) }
        let heardAt = known.announcement.heardAt
        guard known.randomHash != announce.randomHash, let emittedAt = announce.emittedAt, emittedAt <= time else { return heardAt }
        return max(heardAt, emittedAt)
    }

    // MARK: The route

    /// Keeps the round trip of a link that just opened, to a relay or a contact: it measures the
    /// server on this connection.
    func noteServerAnswer(_ seconds: TimeInterval, on route: LinkRoute) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let earlier = contactPaths.linkAnswers[route.interface].flatMap { $0.connection == route.connection ? $0.seconds : nil }
        contactPaths.linkAnswers[route.interface] = (route.connection, min(seconds, earlier ?? seconds))
    }

    /// Whether requests nobody asked for may go to `contact` through the server `id`.
    ///
    /// The contact's own answers through that server decide, on any number of hops, also from earlier
    /// launches. Without any, the fastest answer of anybody through it does: another contact, or the
    /// relay on this connection. The limit is that of the repeated texts (`repeatMaximumAnswerTime`).
    func contactPathPace(to contact: Data, through id: InterfaceID) -> ContactPathState.Pace {
        guard let server = announceKey(of: id) else { return .unknown }
        let pace = { (seconds: TimeInterval) -> ContactPathState.Pace in
            seconds <= self.configuration.repeatMaximumAnswerTime ? .fast : .slow
        }
        let fastest = { (answers: DirectAttemptState.AnswerTimes) in
            answers.times.filter { $0.key.server == server }.values.compactMap { $0.min() }.min()
        }
        if let own = directAttempts.answers[contact].flatMap(fastest) {
            return pace(own)
        }
        let link = contactPaths.linkAnswers[id].flatMap { $0.connection == connections[id]?.number ? $0.seconds : nil }
        let others = directAttempts.answers.values.compactMap(fastest)
        return ([link].compactMap { $0 } + others).min().map(pace) ?? .unknown
    }
}
