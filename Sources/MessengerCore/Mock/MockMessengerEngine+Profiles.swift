// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// Profile photos in the mock engine: it records the calls and, in the demo behavior, reports
/// every profile message as delivered at once.
extension MockMessengerEngine: ProfilePhotoHandling {
    /// Records the call.
    public func setProfilePhotoMarker(since: Date?) async {
        record(.setProfilePhotoMarker(since))
    }

    /// Records the call and reports the message queued; in demo mode, delivered a moment later.
    public func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) async {
        record(.sendProfile(id: id, to: destination, payload: payload))
        emit(.outbound(id: id, status: .queued))
        guard behavior == .demo else { return }
        later(0.4) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
    }

    /// The demo network's profile photos: Alice and Bob's Pi share synthetic portraits (see
    /// `DemoProfilePhotos`); the other peers show their initials.
    func emitDemoProfilePhotos(now: Date) {
        for (seed, index) in [0, 1].enumerated() {
            emit(.profileMessage(IncomingProfileMessage(
                source: DemoNetwork.peers[index].destination,
                payload: .photo(revision: 1, image: DemoProfilePhotos.peer(seed: seed)),
                receivedAt: now,
                route: .direct
            )))
        }
    }
}

/// Personal statuses in the mock engine: it records the calls and, in the demo behavior, reports
/// every status message as delivered at once.
extension MockMessengerEngine: PersonalStatusHandling {
    /// Records the call.
    public func setPersonalStatusMarker(since: Date?) async {
        record(.setPersonalStatusMarker(since))
    }

    /// Records the call.
    public func setAnnouncedStatus(_ status: AnnouncedStatus) async {
        record(.setAnnouncedStatus(status))
    }

    /// Records the call and reports the message queued; in demo mode, delivered a moment later.
    public func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async {
        record(.sendStatus(id: id, to: destination, payload: payload))
        emit(.outbound(id: id, status: .queued))
        guard behavior == .demo else { return }
        later(0.4) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
    }

    /// The demo network's private statuses: Alice shares one; Bob's Pi announces a public one
    /// (`DemoNetwork.publicStatus(of:)`).
    func emitDemoStatuses(now: Date) {
        emit(.statusMessage(IncomingStatusMessage(
            source: DemoNetwork.peers[0].destination,
            payload: .status(revision: 1, text: "Hiking until Sunday ⛰️"),
            receivedAt: now.addingTimeInterval(-25 * 60),
            route: .direct
        )))
        for (destination, text) in DemoNetwork.boardStatuses where scenario.people.contains(where: { $0.destination == destination }) {
            emit(.statusMessage(IncomingStatusMessage(
                source: destination, payload: .status(revision: 1, text: text), receivedAt: now.addingTimeInterval(-25 * 60), route: .direct
            )))
        }
    }
}

extension DemoNetwork {
    /// The public status a demo peer announces: Bob's Pi, Nina Vale of the active peer boards and
    /// three people of the Contacts boards have one.
    static func publicStatus(of peer: Peer) -> PublicStatusExtension {
        if peer.destination == boardPeers[0].destination { return .text("Back Monday") }
        if peer.destination == peers[1].destination { return .text("Solar node, back online") }
        return savedPeople.first { $0.destination == peer.destination }?.status.map { .text($0) } ?? .absent
    }
}
#endif
