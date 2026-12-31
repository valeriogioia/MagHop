// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine keeps for profile photos (see `ProfilePhotoHandling`).
struct EngineProfileState: Sendable {
    /// Messages written at or after this time carry the marker; nil marks none.
    var markerSince: Date?
    /// Messages written at or after this time carry the marker at the version that reads
    /// personal statuses (`LXMFPersonalStatus.markerVersion`); nil marks none.
    var statusMarkerSince: Date?
}

/// Private profile photos: the marker on outgoing messages, hidden profile messages sent on
/// behalf of the app, and those received from peers.
extension EngineCore {
    /// Sets which messages built from now on carry the marker.
    func setProfilePhotoMarker(since: Date?) {
        guard profileState.markerSince != since else { return }
        profileState.markerSince = since
        log("PROFILE new messages \(since == nil ? "do not carry" : "carry") the profile photo marker")
    }

    /// Sets which messages built from now on carry the marker at the version that reads
    /// personal statuses.
    func setPersonalStatusMarker(since: Date?) {
        guard profileState.statusMarkerSince != since else { return }
        profileState.statusMarkerSince = since
        log("PROFILE new messages \(since == nil ? "do not carry" : "carry") the personal status marker")
    }

    /// The message with the marker: at the status version when it was written at or after
    /// `statusMarkerSince`, else at the photo version when written at or after `markerSince`.
    /// A message written before either keeps the fields it had, so its LXMF hash does not change
    /// when it is built again.
    func withProfileMarker(_ message: LXMFMessage) -> LXMFMessage {
        let timestamp = message.timestamp
        if let since = profileState.statusMarkerSince, timestamp >= since.timeIntervalSince1970 {
            return message.addingMeta(LXMFPersonalStatus.markerFields())
        }
        guard let since = profileState.markerSince, timestamp >= since.timeIntervalSince1970 else { return message }
        return message.addingMeta(LXMFProfilePhoto.markerFields())
    }

    /// Starts sending a hidden profile message: the same pipeline as `send`, without the
    /// content checks (its title and content are empty) and without any marker.
    func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) {
        sendHiddenMessage(
            id: id, to: destination, fields: payload.fields, prefix: "PROFILE", logName: payload.logName, issuedAt: issuedAt,
            retryUntil: retryUntil
        )
    }

    /// Starts sending a hidden personal status message, as `sendProfileMessage` does. The log
    /// never names the text.
    func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) {
        sendHiddenMessage(
            id: id, to: destination, fields: payload.fields, prefix: "STATUS", logName: payload.logName, issuedAt: issuedAt,
            retryUntil: retryUntil
        )
    }

    /// The pipeline of hidden messages: `fields` nil means the payload is out of bounds, and the
    /// message fails. `prefix` starts every log line. `content` is empty for profile and status
    /// messages, and the fallback text for reactions.
    func sendHiddenMessage(
        id: UUID, to destination: Data, fields: [MsgPackPair]?, prefix: String, logName: String, issuedAt: Date, retryUntil: Date,
        content: String = "", radioUse: RadioUse = .never
    ) {
        guard outbound[id] == nil else {
            log("\(prefix) \(id) is already being sent; ignored")
            return
        }
        if let node = retired[id]?.storedOn {
            log("\(prefix) \(id) is already stored on a relay; not sent again")
            emit(.outbound(id: id, status: .storedForDelivery(at: now(), node: node)))
            return
        }
        emit(.outbound(id: id, status: .queued))
        let timestamp = issuedAt.timeIntervalSince1970
        guard destination.count == RNSHash.truncatedLength, destination != ownDestination,
              timestamp.isFinite, let fields else {
            emit(.outbound(id: id, status: .failed(reason: "The profile message is not valid")))
            return
        }
        if retired.removeValue(forKey: id) != nil {
            retiredOrder.removeAll { $0 == id }
        }
        let message = LXMFMessage(
            destinationHash: destination, sourceHash: ownDestination, timestamp: timestamp, content: content, fields: fields
        )
        var entry = OutboundMessage(
            id: id, destination: Data(destination), message: message, windowStart: now(), deadline: retryUntil
        )
        entry.radioUse = radioUse
        entry.needsNoAlert = Self.needsNoAlert(message)
        outbound[id] = entry
        outboundOrder.append(id)
        log("\(prefix) \(id) queued for \(destination.hex): \(logName), trying until \(clock.string(from: retryUntil))")
        advance(id)
    }

    /// Handles a received message whose fields hold a profile payload: reports it when its
    /// signature is valid, and keeps it out of the conversation in every case. Returns nil when
    /// the message is not of our profile type, else whether it was reported as a message (never).
    func receiveProfileMessage(_ delivery: LinkLXMFDelivery, route: DeliveryRoute, at time: Date) -> Bool? {
        let message = delivery.message
        if let reported = receiveStatusMessage(delivery, route: route, at: time) {
            return reported
        }
        let payload: ProfilePayload
        switch LXMFProfilePhoto.parse(fields: message.fields) {
        case .none:
            return nil
        case .malformed, .unsupported:
            reportedMessages.insert(message.hash)
            log("PROFILE <  \(route.rawValue) from \(message.sourceHash.hex): unreadable payload; ignored")
            return false
        case .photo(let revision, let image):
            payload = .photo(revision: revision, image: image)
        case .invalidation(let revision):
            payload = .invalidation(revision: revision)
        case .request(let held):
            payload = .request(heldRevision: held)
        }
        reportedMessages.insert(message.hash)
        guard delivery.signature == .valid else {
            log("PROFILE <  \(route.rawValue) from \(message.sourceHash.hex): signature \(Self.signature(delivery.signature)); ignored")
            return false
        }
        guard message.sourceHash != ownDestination else {
            log("PROFILE <  from ourselves; ignored")
            return false
        }
        log("PROFILE <  \(route.rawValue) from \(message.sourceHash.hex): \(payload.logName)")
        emit(.profileMessage(IncomingProfileMessage(source: message.sourceHash, payload: payload, receivedAt: time, route: route)))
        return false
    }

    /// Handles a received message whose fields hold a personal status payload, as
    /// `receiveProfileMessage` does for photos. Returns nil when the message holds none.
    private func receiveStatusMessage(_ delivery: LinkLXMFDelivery, route: DeliveryRoute, at time: Date) -> Bool? {
        let message = delivery.message
        let payload: StatusPayload
        switch LXMFPersonalStatus.parse(fields: message.fields) {
        case .none:
            return nil
        case .malformed:
            reportedMessages.insert(message.hash)
            log("STATUS <  \(route.rawValue) from \(message.sourceHash.hex): unreadable payload; ignored")
            return false
        case .status(let revision, let text, let isPublic):
            payload = .status(revision: revision, text: text, isPublic: isPublic)
        case .removal(let revision):
            payload = .removal(revision: revision)
        case .request(let held):
            payload = .request(heldRevision: held)
        }
        reportedMessages.insert(message.hash)
        guard delivery.signature == .valid else {
            log("STATUS <  \(route.rawValue) from \(message.sourceHash.hex): signature \(Self.signature(delivery.signature)); ignored")
            return false
        }
        guard message.sourceHash != ownDestination else {
            log("STATUS <  from ourselves; ignored")
            return false
        }
        log("STATUS <  \(route.rawValue) from \(message.sourceHash.hex): \(payload.logName)")
        emit(.statusMessage(IncomingStatusMessage(source: message.sourceHash, payload: payload, receivedAt: time, route: route)))
        return false
    }

    /// Whether a received message carries the marker "reads personal statuses".
    static func supportsPersonalStatus(_ message: LXMFMessage.Unpacked) -> Bool {
        LXMFPersonalStatus.carriesMarker(message.fields)
    }

    /// Whether a received message carries the marker "supports profile photos".
    static func supportsProfilePhotos(_ message: LXMFMessage.Unpacked) -> Bool {
        LXMFProfilePhoto.carriesMarker(message.fields)
    }
}
