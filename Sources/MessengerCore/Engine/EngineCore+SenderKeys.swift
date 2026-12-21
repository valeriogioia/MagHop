// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The path requests sent for one sender whose key we wait for.
struct SenderKeyLookup: Sendable, Equatable {
    /// When the first message of the sender that waits for its key arrived.
    let since: Date
    /// When the latest path request for the sender went, or nil before the first one.
    var lastRequest: Date?
    /// Path requests sent (or found already sent) for the sender so far.
    var requests = 0
    /// The connect (`transportEpoch`) of the latest request.
    var connection = -1
}

/// A hidden message (receipt, profile photo, personal status) whose sender was unknown: it is
/// handled again once the signature is checked, instead of being lost.
struct DeliveryAwaitingKey: Sendable {
    /// The delivery as it was received.
    let delivery: LinkLXMFDelivery
    /// The route it came by.
    let route: DeliveryRoute
    /// When it was received.
    let receivedAt: Date
}

/// Path requests for the senders of messages that arrive before their announce.
///
/// The signature of an LXMF message can only be checked with the sender's key, which comes
/// with its announce (`RNS.Identity.recall`). A fresh identity, or one that has not heard the
/// sender for a long time, gets messages whose source is unknown (`LXMessage.SOURCE_UNKNOWN`).
/// The reference router only marks such a message as unverified; it never asks for the key, so
/// the message stays unverified until the sender happens to announce again, which can take
/// hours. Here the engine asks for a path to the source destination, the same request it sends
/// before a message to an unknown recipient (`RNS.Transport.request_path`): the node, or the
/// sender, answers with the announce, and `LinkLXMFReceiver.remember` checks the waiting
/// messages with its key.
///
/// The requests go through `requestPath(for:)`, so they share its gate (one request per
/// destination within `pathRequestGate`: a burst of messages from one sender asks once) and
/// the pacing per connection. Without an answer the engine asks again after
/// `senderKeyRetryDelays`, and once more on a new connection, at most
/// `senderKeyRequestLimit` times, and only while a message still waits
/// (`LinkLXMFReceiver.pendingLifetime`, seven days).
///
/// The waiting messages survive a relaunch (`SenderKeyWaitPersisting`), the lookups do not: a
/// relaunch starts a new, short episode for each sender, with a single request after the first
/// connection (and none while offline), so that relaunching the app often cannot flood the
/// network with path requests. The announce itself, whenever it is heard, still checks the
/// messages.
extension EngineCore {
    /// Seconds after the n-th request before the next one, for a sender that has not answered.
    static let senderKeyRetryDelays: [TimeInterval] = [120, 480, 1200]
    /// Most path requests for one sender while its messages wait.
    static let senderKeyRequestLimit = 5
    /// Most senders, and most hidden messages, the engine keeps waiting for a key.
    static let senderKeyCapacity = LinkLXMFReceiver.pendingCapacity

    /// Asks for the key of the sender of `delivery`, when the message waits for it.
    func lookUpSenderKey(of delivery: LinkLXMFDelivery, at time: Date) {
        guard delivery.isPendingVerification else { return }
        let source = delivery.message.sourceHash
        guard source.count == RNSHash.truncatedLength, source != ownDestination,
              !refusedSources.refuses(source: source) else { return }
        if senderKeyLookups[source] == nil {
            if senderKeyLookups.count >= Self.senderKeyCapacity,
               let oldest = senderKeyLookups.min(by: { $0.value.since < $1.value.since })?.key {
                senderKeyLookups[oldest] = nil
            }
            senderKeyLookups[source] = SenderKeyLookup(since: time)
            log("MESSAGE <  sender \(source.hex) unknown: asking for its announce")
        }
        requestSenderKeyIfDue(source, at: time)
    }

    /// Runs the retries of the sender lookups, and drops those with no message left waiting.
    func tickSenderKeyLookups(at time: Date) {
        guard !senderKeyLookups.isEmpty else { return }
        let waiting = receiver.pendingSourceHashes
        for source in senderKeyLookups.keys where !waiting.contains(source) {
            senderKeyLookups[source] = nil
        }
        guard isConnected else { return }
        for source in senderKeyLookups.keys {
            requestSenderKeyIfDue(source, at: time)
        }
    }

    /// Sends the next path request for `source` when it is due: the first at once, then after
    /// the delays of `senderKeyRetryDelays`, or on a new connection, up to the limit.
    func requestSenderKeyIfDue(_ source: Data, at time: Date) {
        guard var lookup = senderKeyLookups[source], lookup.requests < Self.senderKeyRequestLimit,
              isConnected else { return }
        if let last = lookup.lastRequest {
            let elapsed = time.timeIntervalSince(last)
            let delays = Self.senderKeyRetryDelays
            let delay = delays.isEmpty ? configuration.pathRequestGate : delays[min(lookup.requests - 1, delays.count - 1)]
            let reconnected = lookup.connection != transportEpoch && elapsed >= configuration.pathRequestGate
            guard elapsed >= delay || reconnected else { return }
        }
        requestPath(for: source)
        // A request that went now, or one for the same destination still within the gate,
        // counts; none goes while no server is connected, and the lookup then waits.
        guard let sentAt = pathRequests[source], time.timeIntervalSince(sentAt) < configuration.pathRequestGate else { return }
        lookup.requests += 1
        lookup.lastRequest = time
        lookup.connection = transportEpoch
        senderKeyLookups[source] = lookup
        if lookup.requests == Self.senderKeyRequestLimit {
            log("PATH REQUEST for sender \(source.hex): \(lookup.requests) sent, no more while its messages wait")
        }
    }

    /// Starts the lookup of a sender whose messages waited before a relaunch, with one request
    /// left: it goes after the next connection, through the same gate and pacing.
    func restoreSenderKeyLookup(_ source: Data, since time: Date) {
        guard source.count == RNSHash.truncatedLength, source != ownDestination,
              !refusedSources.refuses(source: source) else { return }
        if var lookup = senderKeyLookups[source] {
            if time < lookup.since {
                lookup = SenderKeyLookup(since: time, lastRequest: lookup.lastRequest, requests: lookup.requests, connection: lookup.connection)
                senderKeyLookups[source] = lookup
            }
            return
        }
        if senderKeyLookups.count >= Self.senderKeyCapacity,
           let oldest = senderKeyLookups.min(by: { $0.value.since < $1.value.since })?.key {
            senderKeyLookups[oldest] = nil
        }
        senderKeyLookups[source] = SenderKeyLookup(since: time, requests: Self.senderKeyRequestLimit - 1)
    }

    /// Forgets the lookup of a sender whose announce was just heard.
    func senderKeyArrived(_ source: Data) {
        senderKeyLookups[source] = nil
    }

    /// Keeps a hidden message (receipt, profile photo, personal status) whose sender is
    /// unknown, to handle it again once the signature is checked.
    func holdUntilVerified(_ delivery: LinkLXMFDelivery, route: DeliveryRoute, at time: Date) {
        guard delivery.isPendingVerification else { return }
        let hash = delivery.message.hash
        if deliveriesAwaitingKey[hash] == nil, deliveriesAwaitingKey.count >= Self.senderKeyCapacity,
           let oldest = deliveriesAwaitingKey.min(by: { $0.value.receivedAt < $1.value.receivedAt })?.key {
            deliveriesAwaitingKey[oldest] = nil
        }
        deliveriesAwaitingKey[hash] = DeliveryAwaitingKey(delivery: delivery, route: route, receivedAt: time)
    }

    /// Handles again the held hidden message of `update` now that its signature is checked: a
    /// valid one is reported as if it had arrived verified; an invalid one is dropped.
    func releaseHeldDelivery(for update: LXMFSignatureUpdate) {
        guard update.signature != .sourceUnknown,
              let held = deliveriesAwaitingKey.removeValue(forKey: update.messageHash) else { return }
        guard update.signature == .valid, !refusedSources.refuses(source: update.sourceHash) else { return }
        let delivery = held.delivery.checked(by: update)
        if receiveDeliveryReceipt(delivery, route: held.route, at: held.receivedAt) == nil {
            _ = receiveProfileMessage(delivery, route: held.route, at: held.receivedAt)
        }
    }
}
