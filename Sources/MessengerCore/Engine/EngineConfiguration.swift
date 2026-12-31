// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Timings and limits of `LXMFMessengerEngine`. The defaults are what the app
/// uses; tests shorten the timings.
public struct EngineConfiguration: Sendable, Equatable {
    /// Link cost that LXMF 1.3.2 announces for delivery destinations
    /// (`LXMF.LXMRouter.DELIVERY_LINK_COST`).
    public static let lxmfDeliveryLinkCost = 3.25

    /// Shortest time between two path requests on one connection. A node allows 3 per second
    /// on a connection younger than 2 hours and slows down the requests of whoever exceeds it.
    public var pathRequestSpacing: TimeInterval = 0.5

    /// How long after a connection is ready the first path request waits, so that the
    /// requests of the queued messages do not arrive together with the announce.
    public var pathRequestConnectDelay: TimeInterval = 3

    /// Shortest time, in seconds, between two answers to path requests for our own
    /// destination. A transport node that lost our path asks again on behalf of every client
    /// looking for us; one answer per interval keeps us reachable without flooding announces.
    public var pathResponseInterval: TimeInterval = 30

    /// Whether every new connection starts with a path response for our destination, so that the
    /// server can deliver to us at once (see `EngineCore.presentOwnPath`).
    public var presentsPathOnConnect = true

    /// Seconds after which that path response is sent once more when several servers are in the
    /// list: a node may still hold the path of our previous connection at the first one, and RNS
    /// 1.6.2 drops such a path within about 5 s (`Transport.tables_cull_interval`).
    public var pathPresentationRepeat: TimeInterval = 10

    /// Seconds a server of the list may be out of reach, with another one connected, before it
    /// counts like a removed one and we announce on the others
    /// (`EngineCore.latestPathWentToLostServer`). A short drop costs no announce.
    public var lostServerDelay: TimeInterval = 30

    /// Seconds between a connect and the first announce on that connection.
    public var announceDelay: TimeInterval = 2
    /// Shortest time, in seconds, between an announce on a server and the automatic announce
    /// after the next connect to it. A reconnect or relaunch sooner than this waits for the
    /// rest of the gap before announcing, so reconnects and app restarts never send announces
    /// in a burst. An announce the user asks for (`announce()`) only follows the node's rate
    /// limit. Nil (the default) follows `announceInterval`, so the first announce after a
    /// reconnect comes when the next periodic one would have; zero announces after every
    /// connect. See `effectiveReconnectAnnounceGap`.
    public var reconnectAnnounceGap: TimeInterval?
    /// Seconds between two periodic announces on one connection.
    public var announceInterval: TimeInterval = AnnounceSchedule.defaultInterval

    /// The gap the engine applies after a reconnect or relaunch: `reconnectAnnounceGap` when
    /// set, else `announceInterval`, or `AnnounceSchedule.minimumInterval` when periodic
    /// announces are off (an interval of zero or less), so a relaunch still never announces
    /// in a burst.
    public var effectiveReconnectAnnounceGap: TimeInterval {
        if let reconnectAnnounceGap { return reconnectAnnounceGap }
        return announceInterval > 0 ? announceInterval : AnnounceSchedule.minimumInterval
    }
    /// Value the announce stamp is generated for, when no stamp is given.
    public var announceStampValue: Double = Stamp.defaultDestinationValue
    /// Key stamp cost announced for link requests, and required from initiators.
    public var linkCost: Double = EngineConfiguration.lxmfDeliveryLinkCost
    /// Seconds to wait for the delivery proof of one transmission.
    public var proofTimeout: TimeInterval = 30
    /// Transmissions of one message before it fails: the first plus the retransmissions.
    public var maximumTransmissions = 3
    /// Seconds a message waits for an answer from its recipient before it goes to a relay, on
    /// ordinary routes. Its other direct attempts go on beside the relay; without a relay that may
    /// take it they all come first. See `EngineCore.relayDelay(for:)`.
    public var relayDelay: TimeInterval = 3
    /// The same for a message that does not fit one packet: a long text, a photo, a video, a file or a
    /// voice note. Once a relay has it, it is not sent directly again, so a recipient that is there but
    /// answers slowly would get it only with its next check of the relay.
    public var relayDelayOverLink: TimeInterval = 10
    /// The most of the slowest recent answer that counts for the wait, in seconds. A phone that wakes
    /// up may answer much later than its route takes.
    public var slowestAnswerMaximum: TimeInterval = 5
    /// Hops up to which `relayDelay` is enough on a route whose answers were not measured yet: two
    /// contacts on one server are 2 hops apart, on servers connected over the internet 3 or 4.
    public var relayDelayHops = 4
    /// Seconds added for each further hop: what Reticulum allows per hop
    /// (`RNS.Reticulum.DEFAULT_PER_HOP_TIMEOUT`).
    public var relayDelayPerHop: TimeInterval = 6
    /// The longest wait on a route whose answers were not measured. The path to a contact that is
    /// away is an old one, so its length says little.
    public var relayDelayMaximum: TimeInterval = 15
    /// Seconds before the end of the wait at which the deposit is prepared, when the answer is
    /// overdue by then: its proof of work is wasted on a message that is confirmed directly. A
    /// stamp of cost 20 takes hundredths of a second, one of cost 26 about a second.
    public var relayPreparationLead: TimeInterval = 1.5
    /// Bytes up to which a deposit is prepared before the end of the wait. Sealing a video takes its
    /// size in memory once more, and next to its upload the time saved is nothing.
    public var relayPreparationMaximumSize = 1_000_000
    /// Seconds after the slowest recent answer from which an answer is overdue.
    public var answerOverdue: TimeInterval = 1
    /// Seconds a proof is still awaited after the recipient announced again on
    /// the current connection, when the transmission used a route from an
    /// earlier connection. Then the message is sent again on the fresh route.
    public var freshRouteGrace: TimeInterval = 5
    /// Announces of one contact, within `announceRetryWindow`, that make the messages waiting for it
    /// try again at once. Later ones change nothing, so that a contact that announces without end
    /// cannot make the app send without end.
    public var maximumAnnounceRetries = 5
    /// Seconds over which `maximumAnnounceRetries` counts.
    public var announceRetryWindow: TimeInterval = 600
    /// Seconds between two copies of a text without an answer in the first `repeatDuration` after it
    /// was sent (see `EngineCore+Repeats`), so that a contact that comes back has it within about 2 s.
    /// Zero turns all repeats off.
    public var repeatInterval: TimeInterval = 2
    /// How long a text is repeated that often, also when a relay has it.
    public var repeatDuration: TimeInterval = 60
    /// Seconds between two copies after that, while no relay has the text.
    public var slowRepeatInterval: TimeInterval = 3
    /// Seconds after the text was sent from which the copies are `lateRepeatInterval` apart.
    public var lateRepeatStart: TimeInterval = 150
    /// Seconds between two copies from then on.
    public var lateRepeatInterval: TimeInterval = 10
    /// When the repeats end, in seconds after the text was sent.
    public var slowRepeatDuration: TimeInterval = 300
    /// When a text gets an extra copy on a route on which the contact never answered, in seconds after
    /// the first copy. Such a route may lead over a slow radio, so there are no other repeats on it. Both
    /// leave after a relay usually has the text (`relayDelay`): a contact that is back by then need not
    /// check the relay.
    public var extraCopyTimes: [TimeInterval] = [5, 12]
    /// Contacts to which texts or link requests are repeated at the same time.
    public var maximumRepeatedContacts = 5
    /// Most packets for one message until its repeats end: every copy of a text on every server, or
    /// every link request.
    public var maximumMessagePackets = 120
    /// The slowest answer, in seconds, on a route on which texts and link requests are repeated.
    public var repeatMaximumAnswerTime: TimeInterval = 1
    /// Seconds to wait for a new announce of the recipient when every
    /// transmission of a message used a route from an earlier connection and
    /// none was proved: the node probably restarted and forgot the path, so
    /// the message waits for the recipient to announce again (once), then
    /// gets a new set of transmissions.
    public var staleRouteWait: TimeInterval = 300
    /// Seconds to wait for the announce of an unknown recipient after the path request.
    public var pathTimeout: TimeInterval = 60
    /// Seconds after the first path request for an unknown recipient at which the next ones
    /// go (0, 50, 110 s in all): each lands just after the 45 s gate of Python
    /// transport nodes, which ignore a repeated request for the same destination before it.
    public var pathRequestRetryTimes: [TimeInterval] = [50, 110]
    /// Delay after the last of `pathRequestRetryTimes` before the next path request. It
    /// doubles after every request, up to `maximumRetryInterval`.
    public var pathRequestBackoff: TimeInterval = 240
    /// Shortest time between two path requests for the same destination, across all
    /// messages: Python transport nodes ignore a repeated request within about 45 s.
    public var pathRequestGate: TimeInterval = 45
    /// Seconds a message keeps trying from its send time, when `send` gives no deadline. Zero
    /// turns the retry window off: a message then fails at its first failure.
    public var deliveryWindow: TimeInterval = 24 * 3600
    /// First delay before trying a message again after a failed attempt (no relay, relay
    /// unreachable or declined, storage unconfirmed). It doubles after every failed attempt.
    public var retryInterval: TimeInterval = 60
    /// Longest delay between two attempts for one message, and between two path requests for a
    /// recipient that does not answer.
    public var maximumRetryInterval: TimeInterval = 15 * 60
    /// Highest message stamp cost a recipient may require. The work doubles
    /// with every unit; above this the message fails instead of searching for minutes.
    public var maximumMessageStampCost: Double = 28
    /// First delay before reconnecting, in seconds. The next delays follow
    /// `reconnectSchedule`, as multiples of it.
    public var reconnectInitialDelay: TimeInterval = 1
    /// The delays before reconnecting after failures in a row, as multiples of
    /// `reconnectInitialDelay`: 1, 2, 5, 10, 30 and 60 s, then 120 and 300 s for a server that
    /// keeps refusing the client. Each delay is capped by `reconnectMaximumDelay` (by
    /// `refusedReconnectMaximumDelay` while the server refuses the client); past the end the last
    /// step repeats.
    public var reconnectSchedule: [Double] = [1, 2, 5, 10, 30, 60, 120, 300]
    /// Longest delay before reconnecting after an ordinary failure, in seconds.
    public var reconnectMaximumDelay: TimeInterval = 60
    /// Shortest time, in seconds, between the starts of two attempts on one server when the
    /// engine reconnects at once, ignoring the backoff: on a return to the foreground and on a
    /// change of the network path. It keeps several such events in a row from hammering a
    /// server.
    public var reconnectMinimumGap: TimeInterval = 3
    /// Relative jitter applied to every reconnect delay: 0.2 means plus or minus 20 %.
    public var reconnectJitter: Double = 0.2
    /// Seconds a connection must last to reset the reconnect delay to its first value.
    public var stableConnectionDuration: TimeInterval = 30
    /// A connection that the server closes within this many seconds of accepting it, before
    /// sending a single byte, counts as refused: the server accepts the TCP connection but
    /// does not want the client (for example a per-address block).
    public var refusedConnectionWindow: TimeInterval = 5
    /// Refused connections in a row after which the server counts as refusing the client:
    /// the engine then reports `ConnectionStatus.refusedReason` and waits longer between
    /// attempts, up to `refusedReconnectMaximumDelay`.
    public var refusedConnectionThreshold = 3
    /// Longest delay before reconnecting to a server that keeps refusing the client, in
    /// seconds. A connection that lasts `stableConnectionDuration`, a return to the foreground,
    /// and a change of the network path reset it; starting the engine again keeps it.
    public var refusedReconnectMaximumDelay: TimeInterval = 300
    /// Shortest life, in seconds, of a connection the engine closes itself (stop, restart,
    /// background suspension, server removed). A Python `BackboneInterface`, which public hubs
    /// run, refuses a client's IP address for 12 hours after more than 5 sessions shorter than
    /// 20 s from it, whichever client made them; a younger connection therefore stays open
    /// (sending keepalives) until it is this old (`TCPClientInterface.minimumSessionDuration`).
    /// Zero closes at once.
    public var minimumSessionDuration: TimeInterval = 25
    /// Sessions shorter than `minimumSessionDuration` (closed by the server or lost) that the
    /// engine accepts on one host before it pauses that host. The backbone blocks at the sixth;
    /// the margin covers short sessions the engine cannot see (another app on the same
    /// network, an earlier install). Zero turns the pause off.
    public var shortSessionLimit = 4
    /// How long the short sessions of a host are remembered, counted from the latest one: the
    /// backbone forgets an address 12 hours after its latest short session
    /// (`fast_flapping_block_time`), and the engine's count follows the same rule. A host at
    /// its limit is paused for `shortSessionPauseInitial` (growing up to
    /// `shortSessionPauseMaximum`), never for the whole memory.
    public var shortSessionMemory: TimeInterval = 12 * 3600
    /// `shortSessionLimit` for public hubs (`HubScope.public`). The user's public address is
    /// shared with every device at home (another Reticulum app, computers), whose short sessions
    /// the engine cannot see, so it allows fewer of its own there. Zero turns the pause off.
    public var shortSessionLimitPublic = 2
    /// How long a host is paused once it reached its short-session limit, counted from the
    /// latest short session. Each short session past the limit doubles it, up to
    /// `shortSessionPauseMaximum`: 60, 120, 240, then 300 s. A return to the foreground and a
    /// change of the network path give a paused host one careful attempt at once.
    public var shortSessionPauseInitial: TimeInterval = 60
    /// Longest pause of a host after short sessions (see `shortSessionPauseInitial`).
    public var shortSessionPauseMaximum: TimeInterval = 300
    /// Sessions shorter than this, in seconds, count as flaps for a Python backbone
    /// (`fast_flapping_threshold`). A session cut by the end of the process counts at the next
    /// start when it was seen open for less than this (see `sessionHeartbeatInterval`).
    public var backboneFlapThreshold: TimeInterval = 20
    /// Seconds between two refreshes of the saved record of each open socket (its last-alive
    /// time), so that the next launch can tell a session cut by the end of the process within
    /// `backboneFlapThreshold` from a longer one. A record older than the threshold is dropped.
    public var sessionHeartbeatInterval: TimeInterval = 5
    /// A connection that becomes ready and then ends (end of stream or reset) within this many
    /// seconds without a single byte from the server looks like a backbone that blocks the
    /// address: it accepts the TCP connection and closes it at once.
    public var hubBlockSignatureWindow: TimeInterval = 1
    /// Such connections in a row, to one host or address, after which the engine takes the
    /// host as blocked by the hub and stops connecting to it for `hubBlockDuration`. Zero
    /// turns the detection off.
    public var hubBlockSignatureThreshold = 2
    /// How long a blocked host is left alone, counted from the first connection of the series.
    /// The backbone's own block lasts 12 hours (`fast_flapping_block_time`), but a backbone that
    /// blocks an address closes its connections before they become sessions, so an attempt
    /// neither counts as a short session nor makes the block longer: the engine checks again
    /// every 5 minutes, and sees at once when the block ends or the network changes.
    public var hubBlockDuration: TimeInterval = 300
    /// How many short sessions a Python backbone tolerates from one address before it blocks
    /// it for 12 hours (`BackboneInterface` blocks at the sixth). The delay before a socket to
    /// a public hub (see `PublicHubDelay`) protects what is left of that budget.
    public var hubTolerance = 5
    /// Short sessions of the hub's budget left to other apps on the same address (another
    /// Reticulum client behind the same network address), never spent by this engine.
    public var hubSafetyMargin = 3
    /// The wait before a socket to a public hub, after a launch or a return to the foreground,
    /// when exactly one short session of the budget is left (`hubTolerance` minus
    /// `hubSafetyMargin` minus the short sessions recorded for the hub). It is scaled by the
    /// share of quick visits (`quickVisitDuration`), so the delay grows with the recorded short
    /// sessions and shrinks for users who stay in the app. With two or more left there is no
    /// wait; with none the hub is paused (`shortSessionLimitPublic`).
    public var publicHubBudgetDelay: TimeInterval = 20
    /// No two sessions to the same public hub start within this many seconds of each other: a
    /// reconnect right after a drop waits until this long after the previous session started.
    public var publicHubSessionSpacing: TimeInterval = 20
    /// The longest wait before a socket to a public hub, whatever the budget and the spacing
    /// say. Zero connects at once.
    public var publicHubMaximumDelay: TimeInterval = 30
    /// A stay in the foreground shorter than this counts as a quick visit: a socket opened
    /// during it could be cut short by the user leaving and the system ending the app.
    public var quickVisitDuration: TimeInterval = 20
    /// How many foreground stays the engine remembers to learn the share of quick visits.
    public var visitHistoryLength = 20
    /// Below this many remembered stays every visit counts as quick (a factor of 1).
    public var visitHistoryMinimum = 5
    /// The domain of the servers we run ourselves. Every host name below it, on any port, connects
    /// without the delay and the limits of public hubs (see `EngineCore+OwnServers`).
    ///
    /// This is the only place that names them, and it is a promise: every Reticulum server with a
    /// name below this domain must allow at least 30 short connections from one address
    /// (`fast_flapping_grace` of 30 or more) and block for 10 minutes at most
    /// (`fast_flapping_block_time` of 10 or less).
    public var ownServerDomain = "maghop.app"
    /// Short sessions on one of our servers after which the next socket waits
    /// (`shortSessionPauseInitial`, doubled up to `ownServerPauseMaximum`). High enough for several
    /// restarts within minutes. Zero turns the wait off.
    public var ownServerShortSessionLimit = 6
    /// The longest wait of one of our servers after short sessions. Short on purpose: who gets
    /// there is most likely a user who quits and opens the app again because something fails.
    public var ownServerPauseMaximum: TimeInterval = 120
    /// Short sessions on one of our servers from which the next socket waits
    /// `ownServerForgetInterval`: nobody opens the app that often by hand, so this is a loop, and
    /// without a longer wait it would reach the 30 of the server.
    public var ownServerLoopLimit = 15
    /// The time without a new short session after which one is forgotten: the server forgets an
    /// address 10 minutes after its latest one.
    public var ownServerForgetInterval: TimeInterval = 600
    /// Whether the engine watches the network path (`NWPathMonitor`) and gives paused servers
    /// one careful attempt when it changes (see `EngineCore+PauseWaivers`).
    public var monitorsNetworkPath = true
    /// Seconds for which the local address of a connection must be missing, after a change of the
    /// network path, before the engine closes that connection (see `EngineCore+LostAddress`). A
    /// Wi-Fi that flickers gets its address back sooner.
    public var lostAddressGrace: TimeInterval = 3
    /// How servers are told apart as public hubs or local hosts.
    public var hubScopePolicy: HubScopePolicy = .automatic
    /// Whether the engine refuses to connect to public hubs at all. It does in builds for the
    /// iOS simulator, where agents and scripts launch and kill the app many times in a row,
    /// unless the environment variable `RETICULUM_ALLOW_PUBLIC_HUBS` is `1`
    /// (`refusesPublicHubsByDefault(isSimulator:environment:)`).
    public var refusesPublicHubs = EngineConfiguration.refusesPublicHubsByDefault(
        isSimulator: EngineConfiguration.isSimulatorBuild,
        environment: ProcessInfo.processInfo.environment
    )
    /// Seconds between two runs of the timers (announces, timeouts, links).
    public var tickInterval: TimeInterval = 1
    /// Seconds without any byte from the node after which the connection is
    /// considered dead and reopened. Armed only once the node has sent a
    /// keepalive frame on the connection: RGNode sends one every 30 seconds,
    /// while a Python node sends nothing on a quiet network. Zero turns it off.
    public var silenceTimeout: TimeInterval = 75
    /// Seconds between two keepalive frames sent to the node.
    public var keepaliveInterval: TimeInterval = TCPClientInterface.defaultKeepaliveInterval
    /// Most peers kept in memory, with the announced key needed to send to them. Larger than
    /// the 5000 peers the app keeps (`StoreLimits.peers`), so every peer
    /// the app hands back at start fits; bounded, since every announce is untrusted. When full,
    /// the peer heard longest ago is forgotten.
    public var peerCapacity = PathTable.defaultCapacity
    /// Most events buffered for a consumer that falls behind. When full, the oldest are dropped.
    public var eventBufferLimit = 4096

    // MARK: Links

    /// Links opened to a recipient for one message before it goes to a propagation node.
    public var directLinkAttempts = 2
    /// Most links the engine keeps open at the same time (to peers and propagation nodes).
    /// A message that needs another link waits for one to close.
    public var maximumOutboundLinks = 4
    /// Seconds an outbound link may stay unused before the engine closes it. Ten minutes, so
    /// a conversation with pauses between replies reuses its link instead of opening a new one.
    public var linkIdleTimeout: TimeInterval = 600
    /// Seconds after which a link from before a message is given up when nothing came back on it since
    /// the message left, or ten round trips when that is longer (see `EngineCore+LinkRepeats`).
    public var silentLinkTimeout: TimeInterval = 1
    /// Seconds to wait for the proof of a link we open; nil for the reference's 6 s plus 6 s per hop.
    public var linkEstablishmentTimeout: TimeInterval?
    /// Largest MTU to ask for on the links the engine opens, and to confirm on the links peers
    /// open, from `LinkRequest.defaultMTU` (which turns larger packets off) to
    /// `LinkRequest.maximumMTU`. Every node on the way can lower it, and what the proof of the link
    /// confirms is what it uses.
    public var maximumLinkMTU = LinkRequest.maximumMTU
    /// Seconds a destination, or a server, gets links with the default MTU after large packets were
    /// lost there (`LinkTransfers.Event.largePacketsLost`, `EngineCore+LargePackets`).
    public var defaultMTUPeriod: TimeInterval = 3600
    /// Seconds the first large packets of a link may take to show that they arrive
    /// (`LinkTransfers.Configuration.largePacketTimeout`).
    public var largePacketTimeout: TimeInterval = 8
    /// The smallest message, in bytes, that takes the fastest route and whose speed is measured
    /// (`EngineCore+TransferRates`). `Int.max` turns both off.
    public var fileRouteMinimumSize = 128 * 1024
    /// Seconds a file must arrive sooner on another route to leave the ordinary one.
    public var fileRouteMinimumSaving: TimeInterval = 1
    /// The longest wait, in seconds, for the answer of a route chosen for a file, before the
    /// ordinary link request follows.
    public var fileRouteWait: TimeInterval = 1
    /// Seconds no file is sent on purpose on a route that did not answer, or lost one.
    public var fileRouteLeaveOut: TimeInterval = 600
    /// Largest message received, attachments included, in bytes: on a link, or from a
    /// propagation node. The app shows it when it refuses a larger one. LXMF's default delivery
    /// limit is 1000 KB, so other clients may refuse what this one accepts.
    public var maximumIncomingResourceSize = 25_000_000
    /// Largest response to an inbox request, in bytes: one message of
    /// `maximumIncomingResourceSize` with what the node and the request add around it.
    public var maximumInboxResponseSize: Int { maximumIncomingResourceSize + 1000 }
    /// Most bytes, all together over every server and link, of the resources above
    /// `ResourceTransfer.largeSize` that peers may send at the same time: two messages of the
    /// largest size. Anyone may open a link, so this bounds the memory strangers can take.
    /// Smaller resources are not counted, and always get through; so do the answers to our own
    /// inbox requests, which do count.
    public var maximumLargeIncomingBytes: Int { 2 * maximumIncomingResourceSize }
    /// Largest packed message, attachments included, that `send` accepts, in bytes. Above
    /// 1 MiB the resource travels in segments.
    public var maximumOutgoingMessageSize = AttachmentLimitDecision.maximumMessageSize
    /// Seconds to wait for a current relay path, or to choose a server for a direct link,
    /// counted from when the path request leaves. Only direct links may fall back to a stored
    /// route when the wait ends; a relay counts one failure and backs off instead.
    public var linkPathWait: TimeInterval = 5

    // MARK: Offline delivery and inbox checks

    /// How propagation nodes are chosen. The stamp cost cap (26) was approved for phones.
    public var relaySelection = PropagationNodeSelector.Configuration()
    /// Shortest time between two tries of the preferred relay when its back-off is cut short
    /// because the connection came back, in seconds, counted from its latest failure or check. It
    /// is the time in which transport nodes ignore a repeated path request (`pathRequestGate`), and
    /// bounds what a flapping connection can cause.
    public var preferredRelayRetryInterval: TimeInterval = 45
    /// Seconds between a change of the network and that early try while a server is still
    /// connected: the old connection may be about to end, and the next connect then tries at once.
    public var networkChangeSettleTime: TimeInterval = 5
    /// Lowest cost a message left on a propagation node is stamped for, even when the node asks
    /// for less. The stamp stays with the message when nodes sync, and a node at LXMF's default
    /// cost (22.5, flexibility 3) accepts only stamps worth at least 19.5.
    public var minimumRelayStampCost: Double = 20
    /// Seconds the propagation stamp may take before `.preparing` is reported.
    public var preparingReportDelay: TimeInterval = 1
    /// Propagation nodes tried in one relay attempt before the message fails as unreachable.
    public var maximumRelayNodesPerAttempt = 3
    /// Seconds to wait for a node to confirm a deposit sent as one packet.
    public var depositProofTimeout: TimeInterval = 30
    /// Seconds a copy for the MagHop inbox waits after the inbox answered again, drawn at random, so
    /// that the clients of a relay that has just restarted do not return at once. Short enough for
    /// someone who opens the app only briefly.
    public var relayCopyDelay: ClosedRange<TimeInterval> = 3 ... 15
    /// Seconds between two copies for the MagHop inbox, drawn at random.
    public var relayCopySpacing: ClosedRange<TimeInterval> = 3 ... 8
    /// Seconds after a copy that was not confirmed before the next attempt.
    public var relayCopyRetryDelay: TimeInterval = 60
    /// Uploads of one copy before it is dropped.
    public var maximumRelayCopyAttempts = 5
    /// Seconds after a connect during which an inbox check waits for a propagation node to be
    /// heard before it reports that none is available.
    public var relayDiscoveryWait: TimeInterval = 20
    /// Seconds to wait for the answer to a `/get` request for messages.
    public var syncRequestTimeout: TimeInterval = 45
    /// Seconds to wait for the list of our messages, or nil (the default) to follow the round
    /// trip of the link (see `listTimeout(roundTrip:)`).
    public var inboxListTimeout: TimeInterval?
    /// Longest wait for the list of our messages, whatever the round trip of the link.
    public var maximumInboxListTimeout: TimeInterval = 120

    /// How long an inbox check waits for the list on a link with this round-trip time: what the
    /// reference client waits for the answer to a request (`RNS.Link.request`), six round trips
    /// plus 11.25 s for the relay to answer. That is about 12 s over the internet and a minute
    /// on a radio route with a round trip of 8 s, at most `maximumInboxListTimeout`.
    func listTimeout(roundTrip: TimeInterval?) -> TimeInterval {
        if let inboxListTimeout { return inboxListTimeout }
        let measured = roundTrip.map { $0.isFinite ? max(0, $0) : 0 } ?? 0
        return min(maximumInboxListTimeout, measured * LinkSession.trafficTimeoutFactor + ResourceTransfer.responseMaxGraceTime * 1.125)
    }
    /// Most messages asked for in one download request.
    public var syncBatchSize = 10
    /// Kilobytes a propagation node may put in one download response (the third element of
    /// the `/get` request), before `InboxBatchPlan.transferLimit` raises it to the node's
    /// announced per-message limit plus 1 KB. 256 KB is LXMF's default per-message limit
    /// (`PROPAGATION_LIMIT`): large messages then come one per response, so a link drop costs
    /// at most about one of them, while short text messages still come `syncBatchSize` at a
    /// time. The reference client sends 1000 KB.
    public var syncTransferLimit: Double = 256
    /// Shortest time, in seconds, between two reports of the progress of the inbox response in
    /// flight (`InboxSyncState.transferring`); the advertisement is always reported at once.
    public var inboxProgressInterval: TimeInterval = 0.25
    /// Failed resumed inbox checks, within `inboxResumeFailureWindow`, after which an
    /// interrupted check no longer resumes at once on connect but waits for the normal
    /// schedule and the relay back-off. Failures while offline, suspended, or stopped do not
    /// count.
    public var maximumInboxResumeFailures = 3
    /// Seconds over which `maximumInboxResumeFailures` counts.
    public var inboxResumeFailureWindow: TimeInterval = 1800
    /// Shortest time between two automatic inbox checks, in seconds. Checks the user asks for
    /// are not limited.
    public var automaticSyncInterval: TimeInterval = 60
    /// The same for the first automatic check after a return: the first connect of a launch, or one
    /// after at least `returnAbsence` without a connection or suspended. A message may have reached
    /// the relay meanwhile. A connection that carried nothing any more counts as none, but such a
    /// return counts only once in `automaticSyncInterval` (see `EngineCore+SilentReturn`).
    public var returnSyncInterval: TimeInterval = 15
    /// Seconds away from which coming back is a return: sooner, no message can have waited for the
    /// recipient and gone to a relay.
    public var returnAbsence: TimeInterval = 8
    /// Seconds between periodic inbox checks while the app stays in the foreground and
    /// connected, counted from the latest check of any kind, so a manual or automatic check
    /// postpones the next periodic one and the node is never asked twice in a row. Zero or less
    /// turns the periodic check off; there is none in the background.
    public var inboxCheckInterval: TimeInterval = 300
    /// Seconds between the automatic path requests for a chosen relay that was never heard:
    /// the first counts from the request sent on the choice, on a connect or on Try again, each
    /// next one from the one before, and the last repeats. Every delay is longer than
    /// `pathRequestGate`, so no request is ignored by the nodes, and none is longer than
    /// `inboxCheckInterval` (when positive): 0, 50, 170, 470 s, then every 5 minutes.
    public var chosenRelayLookupDelays: [TimeInterval] = [50, 120, 300]
    /// The relay that Automatic prefers with Prefer MagHop inboxes on. Only tests change it.
    public var magHopInbox = MagHopInbox.destination

    /// Whether the engine only asks a service something and stops again, with an identity made for
    /// that: it never announces it and uses no relay (`NotifierLinkService`).
    public var sendsRequestsOnly = false

    /// Creates the default configuration.
    public init() {}

    /// A host name in lowercase, without the trailing dot of a fully qualified name.
    static func normalizedName(_ host: String) -> String {
        let name = host.lowercased()
        return name.hasSuffix(".") ? String(name.dropLast()) : name
    }

    /// Whether `host` is the name of one of our servers: a name below `ownServerDomain`, by whole
    /// labels. The name alone counts, never the address it resolves to.
    public func isOwnServer(host: String) -> Bool {
        let name = Self.normalizedName(host)
        let suffix = "." + ownServerDomain
        return !ownServerDomain.isEmpty && name.hasSuffix(suffix) && name.count > suffix.count
    }

    /// The environment variable that lets a simulator build connect to public hubs.
    public static let allowPublicHubsVariable = "RETICULUM_ALLOW_PUBLIC_HUBS"

    /// Whether this is a build for the iOS simulator.
    public static var isSimulatorBuild: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// Whether public hubs are refused: in a simulator build, unless `environment` sets
    /// `allowPublicHubsVariable` to `1`.
    public static func refusesPublicHubsByDefault(isSimulator: Bool, environment: [String: String]) -> Bool {
        isSimulator && environment[allowPublicHubsVariable] != "1"
    }
}
