// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the classifier reads from one engine log line.
public struct ActivityClassification: Equatable, Sendable {
    /// What the line is about.
    public var category: ActivityCategory
    /// How serious it is.
    public var severity: ActivitySeverity
    /// The sentence for the log, with `{peer}`, `{relay}` and `{server}` placeholders.
    public var summary: String
    /// The server host, or host and port, named in the line.
    public var server: String?
    /// The saved server id named in the line.
    public var serverID: UUID?
    /// The peer's full LXMF delivery destination named in the line.
    public var destination: Data?
    /// The relay's full propagation destination named in the line.
    public var relay: Data?
    /// The message id named in the line.
    public var messageID: UUID?
    /// Names and hashes in the line.
    public var sensitive: [ActivitySensitiveValue] = []
    /// The explanation shown under the event.
    public var hint: ActivityHint?
    /// A local clock time ("09:48:00.000") at which the engine said it would try again.
    public var retryClock: String?
    /// A delay in seconds after which the engine said it would try again.
    public var retryDelay: TimeInterval?
    /// How many times something happened in a row.
    public var count: Int?

    /// Creates a classification.
    public init(_ category: ActivityCategory, _ severity: ActivitySeverity, _ summary: String) {
        self.category = category
        self.severity = severity
        self.summary = summary
    }
}

/// Turns the engine's plain log lines into structured activity events, by their prefixes
/// (`Connecting`, `VIDEO`, `ANNOUNCE`, `PATH`, `MESSAGE`, `INBOX`, `RELAY`, `LINK`, `SHORT SESSION`,
/// `TUNNEL SYNTHESIS`, `BACKGROUND`, …), so the engine's log calls stay as they are.
///
/// Every name and hash in a line is marked sensitive at capture. Lines that only repeat
/// earlier ones (duplicate packets) are not recorded.
public enum ActivityClassifier {
    /// The structured reading of `line`, or nil when the line is not worth recording.
    public static func classify(_ line: String) -> ActivityClassification? {
        guard var result = classifyPrefix(line) else { return nil }
        result.sensitive = sensitiveValues(in: line, marked: result.sensitive)
        return result
    }

    // MARK: - Prefixes

    /// The classification by the line's prefix, before hashes are marked.
    private static func classifyPrefix(_ line: String) -> ActivityClassification? {
        if line.hasPrefix("DUPLICATE ") || line.contains(": duplicate packet ") || line.hasPrefix("DATA <  duplicate") {
            return nil
        }
        if line.hasPrefix("BACKGROUND ") {
            return background(line)
        }
        if line.hasPrefix("SENT >  ") {
            return sent(line)
        }
        if line.hasPrefix("VOICE NOTE ") {
            return ActivityClassification(.messages, .warning, "Voice note couldn’t be played")
        }
        if line.hasPrefix("VIDEO not prepared: ") {
            return ActivityClassification(.messages, .warning, "Video couldn’t be prepared (\(line.dropFirst(20)))")
        }
        if line.hasPrefix("VIDEO timed data left out: ") {
            return ActivityClassification(.messages, .info, "Video prepared without the camera’s timed data (\(line.dropFirst(27)))")
        }
        if line.hasPrefix("BLOCK ") || line.hasPrefix("UNBLOCK ") || line.hasPrefix("DROP <  ") {
            return blocking(line)
        }
        if line.hasPrefix("MESSAGE") || line.hasPrefix("PROOF") || line.hasPrefix("Signature of message")
            || line.hasPrefix("DATA <") {
            return message(line)
        }
        if line.hasPrefix("INBOX") || line.hasPrefix("RELAY ") {
            return inbox(line)
        }
        if line.hasPrefix("RECEIPT") {
            return receipt(line)
        }
        if line.hasPrefix("PROFILE") {
            return profile(line)
        }
        if line.hasPrefix("STATUS") {
            return status(line)
        }
        if line.hasPrefix("ANNOUNCE") || line.hasPrefix("Announce stamp") || line.hasPrefix("Generating the announce")
            || line.hasPrefix("Seeded ") {
            return announce(line)
        }
        if line.hasPrefix("PATH") {
            return path(line)
        }
        if line.hasPrefix("LINK") {
            return link(line)
        }
        return connection(line)
    }

    /// `BACKGROUND …` lines, written by the app itself.
    private static func background(_ line: String) -> ActivityClassification {
        let rest = String(line.dropFirst("BACKGROUND ".count))
        let summary: String
        switch rest {
        case "app moved to the background": summary = "App moved to the background"
        case "app returned to the foreground": summary = "App returned to the foreground"
        case "refresh ended": summary = "Background refresh ended"
        case "refresh ended: failed": summary = "Background refresh failed"
        default: summary = capitalized(rest)
        }
        return ActivityClassification(.background, rest.contains("failed") ? .warning : .info, summary)
    }

    /// `BLOCK …`, `UNBLOCK …` and `DROP <  …` lines: local blocking. They never hold content;
    /// the address is marked sensitive like every hash.
    private static func blocking(_ line: String) -> ActivityClassification {
        if line.hasPrefix("BLOCK LIST ") {
            return ActivityClassification(.messages, .info, "Block list applied")
        }
        if line.hasPrefix("BLOCK ") {
            var result = ActivityClassification(.messages, .info, "{peer} blocked on this device")
            result.destination = destination(after: "BLOCK ", in: line)
            return result
        }
        if line.hasPrefix("UNBLOCK ") {
            var result = ActivityClassification(.messages, .info, "{peer} unblocked on this device")
            result.destination = destination(after: "UNBLOCK ", in: line)
            return result
        }
        if let peer = destination(after: " from blocked ", in: line) {
            var result = ActivityClassification(.messages, .info, "Dropped traffic from blocked {peer}")
            result.destination = peer
            return result
        }
        return ActivityClassification(.messages, .info, "Dropped traffic from a blocked address")
    }

    /// `SENT >  …` lines: a packet was written.
    private static func sent(_ line: String) -> ActivityClassification? {
        let rest = line.dropFirst("SENT >  ".count)
        if rest.hasPrefix("ANNOUNCE"), rest.hasSuffix("a path response for this server") {
            return ActivityClassification(.paths, .info, "Path to you sent to {server}")
        }
        if rest.hasPrefix("ANNOUNCE") {
            return ActivityClassification(.announces, .info, "Announced on {server}")
        }
        if rest.hasPrefix("PATH REQUEST for ") {
            var result = ActivityClassification(.paths, .info, "Path to {peer} requested")
            result.destination = destination(after: "PATH REQUEST for ", in: line)
            return result
        }
        if rest.hasPrefix("DELIVERY PROOF") {
            return ActivityClassification(.messages, .info, "Delivery proof sent")
        }
        if rest.hasPrefix("TUNNEL SYNTHESIS") {
            return ActivityClassification(.connection, .info, "Tunnel requested from {server}")
        }
        if rest.hasPrefix("LINKREQUEST to ") {
            var result = ActivityClassification(.links, .info, "Link request sent to {peer}")
            result.destination = destination(after: "LINKREQUEST to ", in: line)
            return result
        }
        return ActivityClassification(.connection, .info, "Packet sent")
    }

    /// Connection, server list, pacing and tunnel lines, and anything not recognized.
    private static func connection(_ line: String) -> ActivityClassification {
        if line.hasPrefix("Starting") {
            return ActivityClassification(.connection, .info, "Network started")
        }
        if line == "Stopped" {
            return ActivityClassification(.connection, .info, "Network stopped")
        }
        if line.hasPrefix("Server ") {
            let server = token(after: "Server ", in: line)
            var result: ActivityClassification
            if line.hasSuffix(" removed") {
                result = ActivityClassification(.connection, .info, "Server {server} removed")
            } else if line.hasSuffix(" added") {
                result = ActivityClassification(.connection, .info, "Server {server} added")
            } else {
                result = ActivityClassification(.connection, .info, "Server {server} changed its address")
            }
            result.server = server
            return result
        }
        if line.hasPrefix("Connecting to ") {
            var result = ActivityClassification(.connection, .info, "Connecting to {server}")
            result.server = token(after: "Connecting to ", in: line)
            return result
        }
        if line == "Connected" || line.hasPrefix("Connected to ") {
            var result = ActivityClassification(.connection, .info, "Connected to {server}")
            result.server = token(after: "Connected to ", in: line)
            return result
        }
        if line.hasPrefix("Connection"), line.contains(" ended (") {
            var result = ActivityClassification(.connection, .warning, "Reconnecting to {server}")
            if line.hasPrefix("Connection to ") {
                result.server = token(after: "Connection to ", in: line)
            }
            if let range = line.range(of: "reconnecting in ", options: .backwards) {
                result.retryDelay = TimeInterval(line[range.upperBound...].prefix { $0.isNumber || $0 == "." })
            }
            return result
        }
        if line.hasPrefix("No data from the node") {
            return ActivityClassification(.connection, .warning, "No data from {server}; reconnecting")
        }
        if line.hasPrefix("SHORT SESSION "), line.contains(" blocked by hub until ") {
            var result = ActivityClassification(.connection, .error, "{server} blocked this network")
            result.server = token(after: "SHORT SESSION ", in: line)
            result.retryClock = clock(after: " until ", in: line)
            result.hint = .blockedByHub
            return result
        }
        if line.hasPrefix("SHORT SESSION ") {
            let count = Int(line.dropFirst("SHORT SESSION ".count).prefix { $0.isNumber }) ?? 1
            var result = ActivityClassification(
                .connection, .warning,
                count > 1 ? "Server closed \(count) connections quickly" : "Server closed a connection quickly"
            )
            result.count = count
            result.server = token(after: " on ", in: line)
            if count > 1, !line.hasSuffix("no wait)") {
                result.hint = .retriesPaused
            }
            return result
        }
        if line.hasPrefix("Not connecting to "), line.contains(ConnectionStatus.hubBlockedReason) {
            var result = ActivityClassification(.connection, .error, "{server} blocked this network")
            if let id = token(after: "Not connecting to ", in: line) {
                result.serverID = UUID(uuidString: id)
            }
            result.retryClock = clock(after: " until ", in: line)
            result.hint = .blockedByHub
            return result
        }
        if line.hasPrefix("PUBLIC HUBS refused") {
            return ActivityClassification(.connection, .warning, "Public hubs are off in the simulator")
        }
        if line.hasPrefix("PUBLIC HUB ") {
            // "PUBLIC HUB host:port connecting in 12 s (budget 1 of 2, quick visits 60%)": the
            // decision of the delay, once per stay in the foreground.
            let server = token(after: "PUBLIC HUB ", in: line)
            let decision = server.flatMap { line.components(separatedBy: "PUBLIC HUB \($0) ").last }
            let summary: String
            if line.contains("background") {
                summary = "{server} waits for the foreground"
            } else if let decision, decision.hasPrefix("connecting") {
                summary = "{server}: \(decision)"
            } else {
                summary = "{server} waits a moment after launch"
            }
            var result = ActivityClassification(.connection, .info, summary)
            result.server = server
            result.retryClock = clock(after: " until ", in: line)
            return result
        }
        if line.hasPrefix("RETRY requested by you") {
            var result = ActivityClassification(.connection, .info, "Retry requested by you")
            result.server = token(after: " for ", in: line)
            return result
        }
        if line.hasPrefix("RETRY of ") {
            var result = ActivityClassification(
                .connection, line.contains("failed") ? .warning : .info,
                line.contains("failed") ? "Retry of {server} failed; paused again" : "{server} accepts this network again"
            )
            result.server = token(after: "RETRY of ", in: line)
            return result
        }
        if line.hasPrefix("NETWORK changed") {
            return ActivityClassification(.connection, .info, "Network changed; paused servers get one careful attempt")
        }
        if line.hasPrefix("HUB GUARD") {
            return ActivityClassification(.connection, .info, "Connections cut when the app ended counted")
        }
        if line.hasPrefix("Not connecting to ") {
            var result = ActivityClassification(.connection, .warning, "Retries to {server} paused")
            if let id = token(after: "Not connecting to ", in: line) {
                result.serverID = UUID(uuidString: id)
            }
            result.retryClock = clock(after: " until ", in: line)
            result.hint = .retriesPaused
            return result
        }
        if line.hasPrefix("PACING") {
            return ActivityClassification(.connection, .info, line.contains("ignored")
                ? "Saved pacing of another identity ignored" : "Retry pacing restored")
        }
        if line.hasPrefix("TUNNEL SYNTHESIS") {
            if line.contains("not built") || line.contains("NOT SENT") || line.contains("invalid") {
                return ActivityClassification(.connection, .warning, "Tunnel setup with {server} failed")
            }
            if line.contains("repeated") {
                return ActivityClassification(.connection, .info, "Repeated tunnel answer ignored")
            }
            if line.contains("transport on") {
                return ActivityClassification(.connection, .info, "Transport enabled on {server}")
            }
            return ActivityClassification(.connection, .info, "Tunnel set up with {server}")
        }
        if line.hasPrefix("UNPARSEABLE") {
            return ActivityClassification(.errors, .warning, "Unreadable data from a server")
        }
        if line.hasPrefix("Event buffer full") {
            return ActivityClassification(.errors, .warning, "Too many events at once; the oldest was dropped")
        }
        if line.hasPrefix("DROPPED ") {
            return ActivityClassification(.connection, .info, "Packet dropped")
        }
        let severity: ActivitySeverity = line.contains("NOT SENT") || line.contains("failed") ? .warning : .info
        return ActivityClassification(.connection, severity, capitalized(line))
    }

    /// Announce lines: ours, peers', relays', and the announce stamp.
    private static func announce(_ line: String) -> ActivityClassification {
        if line.hasPrefix("ANNOUNCE NOT SENT") {
            return ActivityClassification(.announces, .error, "Announce not sent")
        }
        if line.hasPrefix("ANNOUNCE requested while not connected") {
            return ActivityClassification(.announces, .info, "Announce waits for a connection")
        }
        if line.hasPrefix("ANNOUNCE held") {
            var result = ActivityClassification(.announces, .info, "Announce held for the server's rate limit")
            result.retryClock = clock(after: " until ", in: line)
            return result
        }
        if line.hasPrefix("ANNOUNCE cannot be built") {
            return ActivityClassification(.announces, .error, "Couldn't build the announce")
        }
        if line.hasPrefix("Generating the announce") {
            return ActivityClassification(.announces, .info, "Preparing the announce")
        }
        if line.hasPrefix("Announce stamp ready") {
            return ActivityClassification(.announces, .info, "Announce ready")
        }
        if line.hasPrefix("Announce stamp too weak") {
            return ActivityClassification(.announces, .info, "Preparing the announce again")
        }
        if line.hasPrefix("Announce stamp not generated") {
            return ActivityClassification(.announces, .error, "Couldn't prepare the announce")
        }
        if line.hasPrefix("Seeded ") {
            return ActivityClassification(.announces, .info, "Known peers restored")
        }
        if line.hasPrefix("ANNOUNCE <  our own announce") {
            return ActivityClassification(.announces, .info, "Heard our own announce")
        }
        if line.hasPrefix("ANNOUNCE <  propagation node") {
            var result = ActivityClassification(.announces, .info, "Relay {relay} announced")
            result.relay = destination(after: "dest=", in: line)
            if let name = quoted(after: "propagation node ", in: line) {
                result.sensitive.append(ActivitySensitiveValue(kind: .relayName, value: name))
            }
            return result
        }
        if line.hasPrefix("ANNOUNCE <  name=") {
            var result = ActivityClassification(.announces, .info, "Announce from {peer}")
            result.destination = destination(after: "dest=", in: line)
            if let name = quoted(after: "name=", in: line) {
                result.sensitive.append(ActivitySensitiveValue(kind: .contactName, value: name))
            }
            return result
        }
        return ActivityClassification(.announces, .info, capitalized(line))
    }

    /// Path lines.
    private static func path(_ line: String) -> ActivityClassification {
        if line.hasPrefix("PATH to ") {
            var result = ActivityClassification(.paths, .info, "Path to {peer} found")
            result.destination = destination(after: "PATH to ", in: line)
            return result
        }
        if line.hasPrefix("PATH REQUEST for ") {
            let target = destination(after: "PATH REQUEST for ", in: line)
            var result: ActivityClassification
            if line.contains("NOT SENT") {
                result = ActivityClassification(.paths, .warning, "Path request for {peer} not sent")
            } else if line.contains("already sent") {
                result = ActivityClassification(.paths, .info, "Path to {peer} already requested")
            } else {
                result = ActivityClassification(.paths, .info, "Path request for {peer} waits for a connection")
            }
            result.destination = target
            return result
        }
        if line.hasPrefix("PATH RESPONSE") {
            return ActivityClassification(.paths, .warning, "Couldn't answer a path request")
        }
        return ActivityClassification(.paths, .info, capitalized(line))
    }

    /// Message, proof, signature and incoming data lines.
    private static func message(_ line: String) -> ActivityClassification {
        var result = messageKind(line)
        result.messageID = result.messageID ?? firstUUID(in: line)
        return result
    }

    /// The classification of a message line, before its message id.
    private static func messageKind(_ line: String) -> ActivityClassification {
        if line.hasPrefix("MESSAGE <  ") {
            if line.contains(" from ") {
                var result = ActivityClassification(.messages, .info, "Message from {peer}")
                result.destination = destination(after: " from ", in: line)
                result.relay = destination(after: " via ", in: line)
                return result
            }
            if line.contains("not an LXMF message") {
                return ActivityClassification(.messages, .warning, "Unreadable message received")
            }
            if line.contains("for another destination") {
                return ActivityClassification(.messages, .info, "Message for another address dropped")
            }
            if line.contains("already received") {
                return ActivityClassification(.messages, .info, "Message already received")
            }
            return ActivityClassification(.messages, .info, "Message without text ignored")
        }
        if line.hasPrefix("MESSAGE >  ") {
            if line.contains(" not written") {
                return ActivityClassification(.messages, .warning, "Message to {peer} waits for the connection")
            }
            if line.contains(" write failed") {
                return ActivityClassification(.messages, .warning, "Message to {peer} couldn't be written")
            }
            if line.contains(" deposit on ") {
                var result = ActivityClassification(.messages, .info, "Message to {peer} sent to relay {relay}")
                result.relay = destination(after: " deposit on ", in: line)
                return result
            }
            if line.contains(" over link ") {
                return ActivityClassification(.messages, .info, "Message sent to {peer} over a link")
            }
            var result = ActivityClassification(.messages, .info, "Message sent to {peer}")
            result.destination = destination(after: " to ", in: line)
            return result
        }
        if line.hasPrefix("PROOF NOT SENT") {
            return ActivityClassification(.messages, .warning, "Delivery proof not sent")
        }
        if line.hasPrefix("PROOF <  ") {
            if line.contains("refused") {
                return ActivityClassification(.messages, .warning, "Delivery proof from {peer} rejected")
            }
            return ActivityClassification(.messages, .info, "Delivered to {peer}")
        }
        if line.hasPrefix("Signature of message") {
            if line.contains("never checked") {
                return ActivityClassification(.messages, .warning, "Couldn't check a message signature")
            }
            return ActivityClassification(.messages, .info, "Message signature checked")
        }
        if line.hasPrefix("DATA <") {
            if line.contains("not opened") {
                return ActivityClassification(.messages, .warning, "Couldn't open received data")
            }
            return ActivityClassification(.messages, .info, "Message data received")
        }
        return outboundMessage(line)
    }

    /// `RECEIPT …` and `RECEIPTS …` lines: hidden delivery receipts, sent and received.
    private static func receipt(_ line: String) -> ActivityClassification {
        if line.hasPrefix("RECEIPTS ") {
            let summary = line.contains(" do not accept ")
                ? "New messages don’t request delivery receipts" : "New messages request delivery receipts"
            return ActivityClassification(.messages, .info, summary)
        }
        if line.hasPrefix("RECEIPT <  ") {
            if line.contains("from ourselves") {
                return ActivityClassification(.messages, .info, "Own delivery receipt ignored")
            }
            var result = line.contains(": signature ")
                ? ActivityClassification(.messages, .warning, "Delivery receipt from {peer} rejected")
                : ActivityClassification(.messages, .info, "Delivery receipt received from {peer}")
            result.destination = destination(after: " from ", in: line)
            return result
        }
        if line.hasPrefix("RECEIPT >  ") {
            return outboundReceipt(line)
        }
        var result: ActivityClassification
        if line.contains(" queued for ") {
            result = ActivityClassification(.messages, .info, "Sending a delivery receipt to {peer}")
            result.destination = destination(after: " queued for ", in: line)
        } else {
            result = ActivityClassification(.messages, .info, "Delivery receipt already on its way")
        }
        result.messageID = firstUUID(in: line)
        return result
    }

    /// `RECEIPT >  <id> …` lines: a transmission of a delivery receipt the app sends, the
    /// counterpart of `MESSAGE >  ` for ordinary messages.
    private static func outboundReceipt(_ line: String) -> ActivityClassification {
        var result: ActivityClassification
        if line.contains(" not written") {
            result = ActivityClassification(.messages, .warning, "Delivery receipt to {peer} waits for the connection")
        } else if line.contains(" write failed") {
            result = ActivityClassification(.messages, .warning, "Delivery receipt to {peer} couldn't be written")
        } else if line.contains(" deposit on ") {
            result = ActivityClassification(.messages, .info, "Delivery receipt to {peer} sent to relay {relay}")
            result.relay = destination(after: " deposit on ", in: line)
        } else {
            result = ActivityClassification(.messages, .info, "Delivery receipt sent to {peer}")
            if !line.contains(" over link ") {
                result.destination = destination(after: " to ", in: line)
            }
        }
        result.messageID = firstUUID(in: line)
        return result
    }

    /// `PROFILE …` lines: hidden profile photo updates, sent and received. The summaries never
    /// say what an update carried.
    private static func profile(_ line: String) -> ActivityClassification {
        if line.hasPrefix("PROFILE new messages") {
            return line.contains("personal status")
                ? ActivityClassification(.messages, .info, "Personal status support is shown on new messages")
                : ActivityClassification(.messages, .info, "Profile photo support is shown on new messages")
        }
        if line.hasPrefix("PROFILE <  ") {
            if line.contains("from ourselves") {
                return ActivityClassification(.messages, .info, "Own profile update ignored")
            }
            var result = line.contains("; ignored")
                ? ActivityClassification(.messages, .warning, "Profile update from {peer} ignored")
                : ActivityClassification(.messages, .info, "Profile update received from {peer}")
            result.destination = destination(after: " from ", in: line)
            return result
        }
        var result: ActivityClassification
        if line.contains(" queued for ") {
            result = ActivityClassification(.messages, .info, "Sending a profile update to {peer}")
            result.destination = destination(after: " queued for ", in: line)
        } else {
            result = ActivityClassification(.messages, .info, "Profile update already on its way")
        }
        result.messageID = firstUUID(in: line)
        return result
    }

    /// `STATUS …` lines: hidden personal status updates, sent and received. Neither the lines nor
    /// the summaries ever contain the text of a status.
    private static func status(_ line: String) -> ActivityClassification {
        if line.hasPrefix("STATUS our ") {
            if line.contains("clear") { return ActivityClassification(.messages, .info, "Your public status is removed with the next announce") }
            return ActivityClassification(
                .messages, .info, line.contains("carry none") ? "Announces have no status" : "Your public status goes out with the next announce"
            )
        }
        if line.hasPrefix("STATUS cannot be announced") {
            return ActivityClassification(.messages, .warning, "Your public status could not be announced")
        }
        if line.hasPrefix("STATUS <  ") {
            if line.contains("from ourselves") {
                return ActivityClassification(.messages, .info, "Own status update ignored")
            }
            var result = line.contains("; ignored")
                ? ActivityClassification(.messages, .warning, "Status update from {peer} ignored")
                : ActivityClassification(.messages, .info, "Status update received from {peer}")
            result.destination = destination(after: " from ", in: line)
            return result
        }
        var result: ActivityClassification
        if line.contains(" queued for ") {
            result = ActivityClassification(.messages, .info, "Sending a status update to {peer}")
            result.destination = destination(after: " queued for ", in: line)
        } else {
            result = ActivityClassification(.messages, .info, "Status update already on its way")
        }
        result.messageID = firstUUID(in: line)
        return result
    }

    /// `MESSAGE <id> …` lines about an outgoing message.
    private static func outboundMessage(_ line: String) -> ActivityClassification {
        let checks: [(String, ActivitySeverity, String)] = [
            (" delivered over link ", .info, "Delivered to {peer}"),
            (" failed: ", .error, "Message to {peer} failed"),
            (" stored for delivery on ", .info, "Message to {peer} stored on {relay}"),
            (": storage on ", .warning, "Storage on {relay} unconfirmed"),
            (": offline delivery failed", .warning, "Offline delivery to {peer} failed"),
            (" declined: ", .warning, "Relay {relay} declined the message"),
            (" unconfirmed: ", .warning, "Relay {relay} didn't confirm the message"),
            (": relay ", .warning, "Relay {relay} unreachable"),
            (": no deposit for ", .warning, "Couldn't prepare the message for {relay}"),
            (": link delivery attempt ", .warning, "Direct delivery to {peer} failed"),
            (" goes to a relay", .info, "Message to {peer} goes to a relay"),
            (": no proof within ", .warning, "No delivery proof from {peer}; sending again"),
            (": no proof on the old route", .warning, "No delivery proof from {peer}; waiting for a new route"),
            ("; trying again in ", .info, "Message to {peer} will be retried"),
            ("the recipient is still unknown", .warning, "Path to {peer} still unknown; asking again"),
            ("the recipient announced again", .info, "Sending to {peer} again on a fresh route"),
            (" stopped by the user", .info, "Sending to {peer} stopped"),
            (" queued for ", .info, "Message to {peer} queued"),
        ]
        for (marker, severity, summary) in checks where line.contains(marker) {
            var result = ActivityClassification(.messages, severity, summary)
            if marker == " queued for " {
                result.destination = destination(after: marker, in: line)
            }
            for relayMarker in [" stored for delivery on ", ": storage on ", " deposit on ", ": relay ", ": no deposit for ", "for delivery on "]
            where result.relay == nil {
                result.relay = destination(after: relayMarker, in: line)
            }
            return result
        }
        // Other steps: "MESSAGE <id> set aside until the next start" reads "Message to {peer} set
        // aside until the next start".
        var rest = Substring(line.dropFirst("MESSAGE".count))
        rest = rest.drop { $0 == " " }
        if let id = rest.split(separator: " ", maxSplits: 1).first, UUID(uuidString: String(id.trimmingCharacters(in: [":"]))) != nil {
            rest = rest.dropFirst(id.count - (id.hasSuffix(":") ? 1 : 0))
        }
        let tail = rest.hasPrefix(":") ? String(rest) : " " + rest.trimmingCharacters(in: .whitespaces)
        return ActivityClassification(.messages, .info, "Message to {peer}" + (tail == " " ? "" : tail))
    }

    /// Relay selection and inbox check lines.
    private static func inbox(_ line: String) -> ActivityClassification {
        if let choice = relayChoice(line) {
            return choice
        }
        if line.hasPrefix("RELAY ") {
            if let relay = destination(after: "selected ", in: line) {
                var result = ActivityClassification(.inbox, .info, "Relay {relay} selected")
                result.relay = relay
                return result
            }
            return ActivityClassification(.inbox, .warning, "No relay available")
        }
        if line.hasPrefix("INBOX checking ") {
            var result = ActivityClassification(.inbox, .info, "Checking {relay} for messages")
            result.relay = destination(after: "INBOX checking ", in: line)
            return result
        }
        if line.hasPrefix("INBOX trying ") {
            var result = ActivityClassification(.inbox, .info, "Trying relay {relay}")
            result.relay = destination(after: "INBOX trying ", in: line)
            return result
        }
        if line.hasPrefix("INBOX failed: no propagation node answered") {
            var result = ActivityClassification(.inbox, .error, "No relay answered")
            result.hint = .noRelayAnswered
            result.retryClock = clock(after: "next check at ", in: line)
            return result
        }
        if line.hasPrefix("INBOX every propagation node is backing off") {
            var result = ActivityClassification(.inbox, .warning, "Relays are resting after failures")
            result.retryClock = clock(after: "next check at ", in: line)
            return result
        }
        if line.hasPrefix("INBOX no propagation node is known") {
            return ActivityClassification(.inbox, .warning, "No relay known yet")
        }
        if line.contains(" unreachable: ") {
            let timedOut = line.contains("timed out") || line.contains("timeout")
            var result = ActivityClassification(.inbox, .warning, timedOut ? "Relay {relay} timed out" : "Relay {relay} unreachable")
            result.relay = destination(after: "INBOX ", in: line)
            return result
        }
        if line.contains("request not sent") {
            return ActivityClassification(.inbox, .warning, "Couldn't ask the relay for messages")
        }
        if line.contains(" refused") {
            return ActivityClassification(.inbox, .warning, "The relay refused the request")
        }
        if line.hasPrefix("INBOX the node sent none") {
            return ActivityClassification(.inbox, .warning, "The relay sent none of the requested messages")
        }
        if line.hasPrefix("INBOX message "), line.contains("not opened") {
            return ActivityClassification(.inbox, .warning, "Couldn't open a stored message")
        }
        if line.hasPrefix("INBOX request failed") {
            return ActivityClassification(.inbox, .warning, "Relay request failed")
        }
        if line.hasPrefix("INBOX done: ") {
            let count = Int(line.dropFirst("INBOX done: ".count).prefix { $0.isNumber }) ?? 0
            return ActivityClassification(.inbox, .info, count == 1 ? "Checked for messages: 1 new" : "Checked for messages: \(count) new")
        }
        if line.hasPrefix("INBOX failed") {
            return ActivityClassification(.inbox, .error, "Check for messages failed")
        }
        if line.contains(" messages listed") {
            return ActivityClassification(.inbox, .info, "Relay listed its messages")
        }
        return ActivityClassification(.inbox, .info, capitalized(line))
    }

    /// The lines of the owner's relay choice (RM-060): the choice itself, the previous relay
    /// collected for 24 hours, and a chosen relay that is missing or resting. Nil for others.
    private static func relayChoice(_ line: String) -> ActivityClassification? {
        if line.hasPrefix("RELAY choice: off") {
            return ActivityClassification(.inbox, .info, "Relay selection set to Off")
        }
        if line.hasPrefix("RELAY choice: automatic") {
            return ActivityClassification(
                .inbox, .info,
                line.hasSuffix("MagHop inboxes first")
                    ? "Relay selection set to Automatic, MagHop inboxes first" : "Relay selection set to Automatic"
            )
        }
        if line.hasPrefix("RELAY MagHop inbox ") {
            var result = ActivityClassification(.inbox, .info, "MagHop inbox {relay} not heard yet")
            result.relay = destination(after: "RELAY MagHop inbox ", in: line)
            return result
        }
        if line.hasPrefix("INBOX "), line.hasSuffix("relay selection is Off") {
            return ActivityClassification(.inbox, .info, "Checks for messages stopped")
        }
        if line.hasPrefix("RELAY choice: specific ") {
            var result = ActivityClassification(.inbox, .info, "Relay {relay} chosen")
            result.relay = destination(after: "RELAY choice: specific ", in: line)
            return result
        }
        if line.hasPrefix("RELAY choice ignored") {
            return ActivityClassification(.inbox, .warning, "Relay choice ignored")
        }
        if line.hasPrefix("RELAY previous ") {
            var result = line.hasSuffix("collection ended")
                ? ActivityClassification(.inbox, .info, "Stopped checking previous relay {relay}")
                : ActivityClassification(.inbox, .info, "Checking previous relay {relay} for old messages")
            result.relay = destination(after: "RELAY previous ", in: line)
            return result
        }
        if line.hasPrefix("RELAY chosen ") {
            let contact = line.contains("contact address")
            var result = ActivityClassification(
                .inbox, .warning, contact ? "Chosen relay {relay} is a contact address" : "Chosen relay {relay} not heard yet"
            )
            result.relay = destination(after: "RELAY chosen ", in: line)
            return result
        }
        if line.hasPrefix("INBOX chosen relay ") {
            let resting = line.contains("backing off")
            let unanswered = line.contains("didn't answer")
            var result = ActivityClassification(
                .inbox, .warning,
                resting ? "Chosen relay {relay} isn't responding"
                    : unanswered ? "Chosen relay {relay} didn't answer" : "Chosen relay {relay} not heard yet"
            )
            result.relay = destination(after: "INBOX chosen relay ", in: line)
            result.retryClock = clock(after: "next check at ", in: line)
            return result
        }
        if line.hasPrefix("INBOX previous relay ") {
            let succeeded = line.contains(" done: ")
            var result = ActivityClassification(
                .inbox, succeeded ? .info : .warning,
                succeeded ? "Checked previous relay {relay}" : "Previous relay {relay} didn't answer"
            )
            result.relay = destination(after: "INBOX previous relay ", in: line)
            return result
        }
        if line.hasPrefix("INBOX checking "), line.contains("(previous relay") {
            var result = ActivityClassification(.inbox, .info, "Checking previous relay {relay} for old messages")
            result.relay = destination(after: "INBOX checking ", in: line)
            return result
        }
        if line.hasPrefix("INBOX "), line.hasSuffix(" is being checked already") {
            var result = ActivityClassification(.inbox, .info, "Relay {relay} is being checked already")
            result.relay = destination(after: "INBOX ", in: line)
            return result
        }
        return nil
    }

    /// Link lines.
    private static func link(_ line: String) -> ActivityClassification {
        if line.hasPrefix("LINKREQUEST <") {
            return ActivityClassification(.links, .info, "Link requested by a peer")
        }
        if line.hasPrefix("LINK opening to ") {
            var result = ActivityClassification(.links, .info, "Opening a link to {peer}")
            result.destination = destination(after: "LINK opening to ", in: line)
            return result
        }
        if line.hasPrefix("LINK to ") {
            var result = line.contains("waits for a path")
                ? ActivityClassification(.links, .info, "Link to {peer} waits for a path")
                : ActivityClassification(.links, .warning, "Couldn't prepare a link to {peer}")
            result.destination = destination(after: "LINK to ", in: line)
            return result
        }
        // "LINK <id> to <destination> …" names the peer; "LINK <id> …" does not.
        let peer = destination(after: " to ", in: line)
        var result: ActivityClassification
        if line.contains(" established") {
            result = ActivityClassification(.links, .info, peer == nil ? "Link opened by a peer" : "Link opened with {peer}")
        } else if line.contains(" closed: ") {
            let timedOut = line.contains("timed out") || line.contains("timeout")
            result = timedOut
                ? ActivityClassification(.links, .warning, peer == nil ? "Link timed out" : "Link to {peer} timed out")
                : ActivityClassification(.links, .info, peer == nil ? "Link closed" : "Link to {peer} closed")
        } else if line.contains(" closing: ") {
            result = ActivityClassification(.links, .info, "Closing the link to {peer}")
        } else if line.hasSuffix(" stale") {
            result = ActivityClassification(.links, .warning, "Link went quiet")
        } else if line.contains(" accepted (") {
            result = ActivityClassification(.links, .info, "Link request accepted")
        } else if line.contains(" refused: ") {
            result = ActivityClassification(.links, .warning, "Link request refused")
        } else if line.contains("sender identified") {
            result = ActivityClassification(.links, .info, "Peer identified on a link")
        } else if line.contains("resource") && line.contains("failed") {
            result = ActivityClassification(.links, .warning, "Transfer over a link failed")
        } else if line.contains("resource") && line.contains("received") {
            result = ActivityClassification(.links, .info, "Transfer received over a link")
        } else if line.contains("resource") {
            result = ActivityClassification(.links, .info, "Transfer offered over a link")
        } else if line.contains("NOT SENT") {
            result = ActivityClassification(.links, .warning, "Link request not sent")
        } else if line.contains("dropped") {
            result = ActivityClassification(.links, .info, "Link packet dropped")
        } else {
            result = ActivityClassification(.links, .info, capitalized(line))
        }
        result.destination = peer
        return result
    }

    // MARK: - Reading values

    /// The 16-byte destination written in hexadecimal right after `marker`, if any.
    static func destination(after marker: String, in line: String) -> Data? {
        guard let range = line.range(of: marker) else { return nil }
        let hex = line[range.upperBound...].prefix { $0.isHexDigit }
        guard hex.count == 32 else { return nil }
        return Data(hex: String(hex))
    }

    /// The word right after `marker`, up to a space, comma, parenthesis or the end.
    static func token(after marker: String, in line: String) -> String? {
        guard let range = line.range(of: marker) else { return nil }
        let word = line[range.upperBound...].prefix { !" ,()".contains($0) }
        return word.isEmpty ? nil : String(word)
    }

    /// The text between double quotes right after `marker`, if any.
    static func quoted(after marker: String, in line: String) -> String? {
        guard let range = line.range(of: marker + "\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let name = rest[..<end]
        return name.isEmpty ? nil : String(name)
    }

    /// The clock time ("09:48:00.000" or "09:48:00") right after `marker`, if any.
    static func clock(after marker: String, in line: String) -> String? {
        guard let range = line.range(of: marker) else { return nil }
        let text = line[range.upperBound...].prefix { $0.isNumber || $0 == ":" || $0 == "." }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: ":."))
        return trimmed.count >= 5 ? trimmed : nil
    }

    /// The first UUID in the line, if any.
    static func firstUUID(in line: String) -> UUID? {
        for word in line.split(whereSeparator: { " ,:;()".contains($0) }) where word.count == 36 {
            if let id = UUID(uuidString: String(word)) {
                return id
            }
        }
        return nil
    }

    /// The hexadecimal runs of at least 16 digits in the line: destinations, identities, links,
    /// packets and transient ids.
    public static func hexRuns(in line: String) -> [Substring] {
        var runs: [Substring] = []
        var start: String.Index?
        var index = line.startIndex
        func close(at end: String.Index) {
            if let begin = start, line.distance(from: begin, to: end) >= 16 {
                let before = begin > line.startIndex ? line[line.index(before: begin)] : " "
                let after = end < line.endIndex ? line[end] : " "
                if !before.isLetter && !before.isNumber && !after.isLetter && !after.isNumber {
                    runs.append(line[begin..<end])
                }
            }
            start = nil
        }
        while index < line.endIndex {
            if line[index].isHexDigit && line[index].isASCII {
                if start == nil {
                    start = index
                }
            } else {
                close(at: index)
            }
            index = line.index(after: index)
        }
        close(at: line.endIndex)
        return runs
    }

    /// The marked values plus every hash in the line.
    private static func sensitiveValues(in line: String, marked: [ActivitySensitiveValue]) -> [ActivitySensitiveValue] {
        var values = marked
        for run in hexRuns(in: line) {
            let value = ActivitySensitiveValue(kind: .address, value: String(run))
            if !values.contains(value) {
                values.append(value)
            }
        }
        return values
    }

    /// The line with its first letter in upper case and the engine's double spaces removed.
    private static func capitalized(_ line: String) -> String {
        let text = line.replacingOccurrences(of: "  ", with: " ")
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// Turns a recorded clock time into a date: the next such time at or after `date`, allowing
    /// a minute of difference, in `calendar`'s time zone.
    public static func retryDate(clock: String, after date: Date, calendar: Calendar = .current) -> Date? {
        let parts = clock.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        let second = parts.count > 2 ? Double(parts[2]) ?? 0 : 0
        guard second >= 0, second < 61 else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        components.second = Int(second)
        guard var result = calendar.date(from: components) else { return nil }
        if result < date.addingTimeInterval(-60) {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result
        }
        return result
    }
}
