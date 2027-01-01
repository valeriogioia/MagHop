// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Why a request to the notification service got no answer.
public enum NotifierError: Error, Equatable, Sendable {
    /// The request has an element of a wrong length and was not sent.
    case invalidRequest
    /// The request never left: no path, no link, or cancelled before. The service learned nothing.
    case notSent
    /// The request left, and no answer came in time, or one that is none.
    case noAnswer
}

/// Something that can ask the notification service, normally the engine.
public protocol NotifierRequesting: AnyObject, Sendable {
    /// Sends one request on a link of its own and returns the answer. The link is identified only
    /// if the request needs it (`NotifierRequest.needsIdentity`), and closed afterwards.
    ///
    /// - Parameters:
    ///   - request: What to ask.
    ///   - service: The service.
    ///   - limit: Seconds until it gives up, the search for a path and the handshake included.
    /// - Throws: `NotifierError`, or `CancellationError` when the calling task is cancelled after the
    ///   request left.
    func ask(_ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval) async throws -> NotifierAnswer
    /// Tells `service` about the messages that need no alert before they are left on a relay, from
    /// now on; nil sends it nothing.
    func announceSilentMessages(to service: NotifierDestination?) async
}

/// A request to the notification service on its way.
struct NotifierExchange: Sendable {
    /// What is asked.
    let request: NotifierRequest
    /// The service.
    let service: NotifierDestination
    /// When it gives up.
    let deadline: Date
    /// Takes the outcome, once.
    let settle: @Sendable (Result<NotifierAnswer, any Error>) -> Void
    /// Ends the request at its deadline.
    var timer: Task<Void, Never>?
    /// Whether the path was asked for.
    var askedForPath = false
    /// The id of the request, once it left on its link.
    var requestID: Data?

    /// What its link is for.
    func purpose(_ id: UUID) -> OutboundLinkPurpose {
        .notifier(service.hash, request: id)
    }
}

/// What the engine knows about the notification service.
struct NotifierState: Sendable {
    /// The requests on their way.
    var exchanges: [UUID: NotifierExchange] = [:]
    /// The link cost from the latest announce of each service asked so far; nil inside when it
    /// announced none.
    var linkCosts: [Data: Double?] = [:]
    /// The services whose announces are taken: those asked in this session, and the one for silent
    /// messages.
    var services: Set<Data> = []
}

/// Requests to the notification service (`NotifierRequest`): each on a link of its own, so that
/// one that shows our identity never shares a link with one that must not.
extension EngineCore {
    /// Sends a request and waits for its answer (see `NotifierRequesting.ask`).
    func askNotifier(_ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval) async throws -> NotifierAnswer {
        guard request.isValid else { throw NotifierError.invalidRequest }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: NotifierError.notSent)
                    return
                }
                startNotifierRequest(id, request, of: service, within: limit) { continuation.resume(with: $0) }
            }
        } onCancel: {
            Task { await self.cancelNotifierRequest(id) }
        }
    }

    /// Registers a request and takes its first step.
    private func startNotifierRequest(
        _ id: UUID, _ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval,
        settle: @escaping @Sendable (Result<NotifierAnswer, any Error>) -> Void
    ) {
        var exchange = NotifierExchange(request: request, service: service, deadline: now().addingTimeInterval(limit), settle: settle)
        exchange.timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled else { return }
            await self?.notifierRequestFailed(id, reason: "no answer within \(Int(limit)) s")
        }
        notifier.services.insert(service.hash)
        notifier.exchanges[id] = exchange
        log("NOTIFIER \(request.path) to \(service.hash.hex)")
        advanceNotifierRequest(id)
    }

    /// Takes the next step of every request that has no link yet. Called when a path arrives and on
    /// every tick, which also covers a connection that comes up and a link that had no room.
    func advanceNotifierRequests() {
        for id in Array(notifier.exchanges.keys) {
            advanceNotifierRequest(id)
        }
    }

    /// Asks for the path of the service, or opens the link of a request once there is one. The
    /// announce that brings the path also brings the link cost: a link with too little work gets no
    /// answer.
    private func advanceNotifierRequest(_ id: UUID) {
        guard let exchange = notifier.exchanges[id], exchange.requestID == nil, isConnected else { return }
        let destination = exchange.service.hash
        guard router.hasFreshPath(to: destination, at: now()), let cost = notifier.linkCosts[destination] else {
            if !exchange.askedForPath {
                notifier.exchanges[id]?.askedForPath = true
                requestPath(for: destination)
            }
            return
        }
        let link = ensureLink(exchange.purpose(id), publicKey: exchange.service.publicKey, linkCost: cost, nextHop: nil, hops: 1)
        if case .active(let linkID) = link {
            sendNotifierRequest(id, on: linkID)
        }
    }

    /// Takes the path and the link cost from an announce of a service in use.
    /// Returns whether it was one. The address is made from the public key, so an announce with
    /// another key never has it.
    func learnNotifier(_ announce: Announce, packet: Packet, from interface: InterfaceID?, at time: Date) -> Bool {
        guard let interface, notifier.services.contains(announce.destinationHash) else { return false }
        notifier.linkCosts[announce.destinationHash] = .some(announce.destinationStamp?.linkCost)
        _ = router.learnPath(from: packet, announce: announce, on: interface, at: time)
        advanceNotifierRequests()
        return true
    }

    /// Sends a request on its link, which just opened.
    func sendNotifierRequest(_ id: UUID, on linkID: Data) {
        guard let exchange = notifier.exchanges[id], exchange.requestID == nil, var link = links[linkID] else { return }
        let time = now()
        do {
            var identification: LinkInitiator.Output?
            if exchange.request.needsIdentity {
                identification = try link.initiator.identify(as: identity, at: time)
                link.identified = true
            }
            let sent = try link.initiator.request(
                path: exchange.request.path, data: exchange.request.value,
                timeout: max(1, exchange.deadline.timeIntervalSince(time)), maximumResponseSize: Self.maximumNotifierAnswer, at: time
            )
            link.lastActivity = time
            links[linkID] = link
            notifier.exchanges[id]?.requestID = sent.requestID
            if let identification { process(identification, linkID: linkID) }
            process(sent.output, linkID: linkID)
        } catch {
            notifierRequestFailed(id, reason: "not sent: \(error)")
        }
    }

    /// The most bytes of an answer: two integers, and room for what a later version adds.
    static let maximumNotifierAnswer = 256

    /// Handles what arrives on the link of a request. Only the answer counts.
    func notifierTransfer(_ event: LinkTransfers.Event, request id: UUID) {
        guard let requestID = notifier.exchanges[id]?.requestID else { return }
        switch event {
        case .response(requestID, let response, _):
            guard let answer = NotifierAnswer(response) else {
                notifierRequestFailed(id, reason: "an answer in another format")
                return
            }
            log("NOTIFIER answers \(answer)")
            endNotifierRequest(id, .success(answer))
        case .requestFailed(requestID, let failure):
            notifierRequestFailed(id, reason: "\(failure)")
        default:
            break
        }
    }

    /// Handles the end of a link to the service, or of the attempt to open one. A path that led
    /// nowhere is forgotten, so the next request asks for it again.
    func notifierLinkFailed(_ id: UUID, established: Bool, reason: String) {
        guard let exchange = notifier.exchanges[id] else { return }
        if !established { router.expirePath(exchange.service.hash) }
        notifierRequestFailed(id, reason: reason)
    }

    /// Ends a request that is not wanted anymore.
    private func cancelNotifierRequest(_ id: UUID) {
        guard let exchange = notifier.exchanges[id] else { return }
        endNotifierRequest(id, .failure(exchange.requestID == nil ? NotifierError.notSent : CancellationError()))
    }

    /// Ends a request without an answer.
    private func notifierRequestFailed(_ id: UUID, reason: String) {
        guard let exchange = notifier.exchanges[id] else { return }
        log("NOTIFIER request failed: \(reason)")
        endNotifierRequest(id, .failure(exchange.requestID == nil ? NotifierError.notSent : .noAnswer))
    }

    /// Hands over the outcome of a request and closes its link.
    private func endNotifierRequest(_ id: UUID, _ result: Result<NotifierAnswer, any Error>) {
        guard let exchange = notifier.exchanges.removeValue(forKey: id) else { return }
        exchange.timer?.cancel()
        let purpose = exchange.purpose(id)
        openingLinks.removeValue(forKey: purpose)?.task.cancel()
        for (linkID, link) in links where link.purpose == purpose {
            if link.initiator.isActive {
                closeLink(linkID, reason: "the request ended")
            } else {
                // As the reference does with a link whose proof never came, nothing is sent.
                links[linkID] = nil
            }
        }
        exchange.settle(result)
    }

    /// Ends every request, when the engine stops.
    func endNotifierRequests() {
        for id in Array(notifier.exchanges.keys) {
            notifierRequestFailed(id, reason: "the messenger stops")
        }
    }
}
