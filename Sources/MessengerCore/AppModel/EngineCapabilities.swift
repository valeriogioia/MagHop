// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// An engine that can change the announced display name without reconnecting.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model changes the
/// name in place and announces it at once; otherwise it restarts the engine with the new name.
public protocol DisplayNameUpdating: MessengerEngine {
    /// Uses `displayName` in the following announces, without reconnecting.
    func setDisplayName(_ displayName: String) async
}

extension LXMFMessengerEngine: DisplayNameUpdating {}

/// An engine that can check the relay for messages at the automatic pace.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, returning to the foreground
/// asks for a check that respects the engine's pacing (`EngineConfiguration.automaticSyncInterval`
/// and the backoff of relays that did not answer), instead of a check the user asked for.
/// Opening the app many times then cannot send a link request to the relays every time.
public protocol PacedInboxChecking: MessengerEngine {
    /// Checks the relay for messages unless every known relay is backing off after failures. When
    /// an automatic check started recently, this one waits until the time between two is over.
    func checkForMessagesIfDue() async
}

extension LXMFMessengerEngine: PacedInboxChecking {}

/// An engine that paces itself across launches with state the app keeps for it.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model saves every
/// `MessengerEvent.pacing` with the identity's data and hands the saved state back before the
/// first start of a launch, so a relaunch does not announce again within the reconnect
/// announce gap or retry propagation nodes that are backing off. Pending messages are handed
/// back with `resume`, which keeps their retry pacing, instead of `send`.
public protocol PacingPersisting: MessengerEngine {
    /// Takes back the state of an earlier launch. Call it before `start`; state of another
    /// identity is ignored, and newer state already in the engine wins.
    func restorePacing(_ pacing: EnginePacing) async

    /// The current state, to save before the app is suspended.
    func currentPacing() async -> EnginePacing

    /// Hands back a message that was in progress before the engine was stopped or the app was
    /// relaunched, without resetting its pacing: a message that was waiting (for a path, a
    /// delivery proof, or its next attempt) goes on waiting, and one attempted at
    /// `lastAttemptAt` is not attempted again before its retry delay. `send` stays for new
    /// messages and for Try again.
    func resume(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?) async
}

extension LXMFMessengerEngine: PacingPersisting {}

/// An engine that lets a propagation node delete a downloaded message only once the app
/// stored it durably.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model asks for it
/// before the first start and confirms every message received from a propagation node after
/// a successful write of its data. A message the app could not write stays on the node, and a
/// relaunch downloads it again; one the app saved is never asked for again.
public protocol InboxStorageConfirming: MessengerEngine {
    /// From now on, a downloaded message counts as held only once `confirmInboxStored` names it.
    func requireInboxStorageConfirmation() async

    /// The app wrote these messages, by `InboundMessage.messageHash`, to storage.
    func confirmInboxStored(messageHashes: [Data]) async
}

extension LXMFMessengerEngine: InboxStorageConfirming {}

/// Optional on top of `MessengerEngine`: an engine whose sockets stay open for a minimum
/// session duration (`EngineConfiguration.minimumSessionDuration`) says until when, so that the
/// background routines keep the app awake until then. A backbone node counts a connection that
/// lives less than 20 s as a flap, and blocks the address after a few; a socket the system
/// closes by ending a suspended app would count.
public protocol SessionHolding: MessengerEngine {
    /// Until when a live or recently closed connection must stay open, by the system clock;
    /// nil when none needs more time.
    func connectionsHeldUntil() async -> Date?
}

extension LXMFMessengerEngine: SessionHolding {}

/// What the path table says about a destination, read without any network traffic.
public enum DeliveryPathLookup: Equatable, Sendable {
    /// An unexpired path is cached; `hops` is its hop count when known (zero is a known value).
    case known(hops: Int?)
    /// No current path is cached, but an established direct link to the destination is open:
    /// messages go over it. `hops` is the cached path's hop count, else the hops the link was
    /// opened over, when known. A link can outlive its path entry (opened over a path of an
    /// earlier connection, or over the announced route without any path entry).
    case directLink(hops: Int?)
    /// No unexpired path is cached (a confirmed cache miss).
    case noPath
    /// The path table could not be read: the engine does not report paths, or is not running.
    case unavailable
}

/// An engine that reports a contact's reachability from its own state: the established direct
/// links and the cached paths.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model reconciles the
/// open direct links on foreground (the `MessengerEvent.directLink` events report the changes
/// in between) and contact details show the cached delivery path. Neither call sends a packet,
/// opens a link, or requests a path.
public protocol ContactReachabilityReporting: MessengerEngine {
    /// The contacts (`lxmf.delivery` destinations) with an established, usable direct link now.
    func openDirectLinks() async -> Set<Data>

    /// The cached path to `destination`, read from the path table only.
    func deliveryPath(to destination: Data) async -> DeliveryPathLookup
}

extension LXMFMessengerEngine: ContactReachabilityReporting {}

extension LXMFMessengerEngine: DeliveryPathInspecting {}

/// An engine that holds sockets to public hubs back while the app could be ended at any moment.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model tells it when
/// public hubs may connect (see `PublicHubAccess`): after a delay at launch and on every return
/// to the foreground, never once the app moved to the background, and during background work
/// only while the task keeps the app awake long enough for a socket to live its minimum session
/// duration. Local hosts are not affected.
public protocol PublicHubPacing: MessengerEngine {
    /// Sets when sockets to public hubs may open; `.afterDelay` starts the delay again.
    func setPublicHubAccess(_ access: PublicHubAccess) async
}

extension LXMFMessengerEngine: PublicHubPacing {}

/// An engine whose short-session pauses and hub blocks the user can override.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, "Retry now"
/// (`MessengerModel.retryConnection()`) gives every paused or blocked server one attempt at
/// once; a short session or a block sign on that attempt pauses the server again at once.
public protocol PauseOverriding: MessengerEngine {
    /// Gives every paused or blocked server one attempt now.
    func retryPausedServersNow() async

    /// Gives one server one attempt now: past its pause or block when it has one, at once when
    /// it waits for its next reconnect. Other servers are not affected.
    ///
    /// - Parameter id: The id of the server (`ServerEndpoint.id`).
    /// - Returns: Whether an attempt was started: false when the server is not in use, is
    ///   connected, or is already connecting.
    func retryServerNow(_ id: UUID) async -> Bool

    /// Gives one server one attempt past its pause or block, when it has one, at its next
    /// check of the pause (within seconds); a server that is not paused keeps its schedule.
    ///
    /// - Parameter id: The id of the server (`ServerEndpoint.id`).
    func grantAttemptIfPaused(_ id: UUID) async
}

extension LXMFMessengerEngine: PauseOverriding {}
