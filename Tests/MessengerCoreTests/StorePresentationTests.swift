// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Presentation of the MVP review")
struct StorePresentationTests {
    // MARK: - Delivery and signatures

    @Test("Each delivery state has one receipt text; failures carry a short reason")
    func receipts() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(DeliveryReceipt(.queued).text == "Queued")
        #expect(DeliveryReceipt(.waitingForPath).text == "Waiting for path")
        #expect(DeliveryReceipt(.sent(at: date)).text == "Sent")
        #expect(DeliveryReceipt(.delivered(at: date)).kind == .delivered)
        #expect(DeliveryReceipt(.delivered(at: date)).text == "Delivered")
        let failed = DeliveryReceipt(.failed(reason: "The recipient was not found: no announce within 60 s"))
        #expect(failed.kind == .failed)
        #expect(failed.text == "Not delivered: No path to the recipient.")
    }

    @Test("Engine failure reasons map to short user text")
    func failureReasons() {
        let cases: [(String, String)] = [
            ("No path to the recipient.", "No path to the recipient."),
            ("No delivery confirmation, and the recipient did not announce again", "No delivery confirmation."),
            ("No delivery confirmation after 3 attempts", "No delivery confirmation."),
            ("The messenger was stopped before the message was delivered", "Disconnected before delivery."),
            ("The app was closed before the message was sent.", "The app was closed before sending."),
            ("The message is too long (300 bytes; at most 254)", "The message is too long."),
            ("Messages to yourself are not supported", "You can't message yourself."),
            ("The recipient requires too much work per message (stamp cost 30.0)", "The recipient asks for too much work per message."),
            ("Something new", "Something new."),
            ("", "Unknown error."),
        ]
        for (reason, text) in cases {
            #expect(DeliveryReceipt.shortFailureReason(reason) == text)
        }
    }

    @Test("Signature notices: pending keeps the body, invalid hides it, outgoing has none")
    func signatureNotices() {
        let peer = Fixture.destination(0xA1)
        let date = Date(timeIntervalSince1970: 0)
        let pending = StoredMessage(peer: peer, direction: .inbound, text: "Hi", date: date, signature: .unknownSender)
        let invalid = StoredMessage(peer: peer, direction: .inbound, text: "Trust me", date: date, signature: .invalid)
        let valid = StoredMessage(peer: peer, direction: .inbound, text: "Hi", date: date, signature: .valid)
        let outgoing = StoredMessage(peer: peer, direction: .outbound, text: "Hi", date: date, delivery: .queued)
        #expect(SignatureNotice(pending) == .pending)
        #expect(SignatureNotice(pending).title == "Not verified yet")
        #expect(SignatureNotice(pending).detail == "Waiting for sender identity")
        #expect(SignatureNotice(invalid) == .invalid)
        #expect(SignatureNotice(invalid).title == "Invalid signature")
        #expect(SignatureNotice(valid) == .none)
        #expect(SignatureNotice(outgoing) == .none)
    }

    @Test("A check whose data is gone reads Couldn’t verify message, without a clock or waiting text; the body stays visible")
    func unavailableSignatureNotice() {
        let peer = Fixture.destination(0xA1)
        let date = Date(timeIntervalSince1970: 0)
        var unavailable = StoredMessage(peer: peer, direction: .inbound, text: "The cabin is by the lake.", date: date, signature: .unknownSender)
        unavailable.signatureCheckEnded = true
        let pending = StoredMessage(peer: peer, direction: .inbound, text: "Hi", date: date, signature: .unknownSender)
        var invalid = StoredMessage(peer: peer, direction: .inbound, text: "Trust me", date: date, signature: .invalid)
        invalid.signatureCheckEnded = true

        let notice = SignatureNotice(unavailable)
        #expect(notice == .unavailable)
        #expect(notice.isNeutral)
        #expect(notice.title == "Couldn’t verify message")
        #expect(notice.detail == "MagHop lacks the data to check who sent this.")
        #expect(SignatureNotice.pendingDetail(for: unavailable) == nil)
        #expect(SignatureNotice.pendingDetail(for: pending) == "Waiting for sender identity")
        #expect(MessageAction.actions(for: unavailable) == [.copy, .info], "Copy and Message info stay")
        #expect(MessageAction.actions(for: pending) == [.copy, .info])

        // Invalid bodies stay concealed whatever the flag says.
        #expect(SignatureNotice(invalid) == .invalid)
        #expect(!SignatureNotice(invalid).isNeutral)

        // Message info: Couldn’t verify, with the explanation of both causes.
        let info = MessageInfo(message: unavailable, now: date)
        #expect(info.signature == "Couldn’t verify")
        #expect(info.signatureHint?.contains("Older versions") == true)
        #expect(info.signatureHint?.contains("7 days") == true)
        let pendingInfo = MessageInfo(message: pending, now: date)
        #expect(pendingInfo.signature == "Not verified yet")
        #expect(pendingInfo.signatureHint?.contains("announces their identity within 7 days") == true)
        #expect(MessageInfo(message: invalid, now: date).signature == "Invalid signature")
        #expect(MessageInfo(message: invalid, now: date).signatureHint == nil)

        // The contact inspector reflects the latest received message.
        #expect(LatestSignatureStatus(latest: unavailable) == .couldNotVerify)
        #expect(LatestSignatureStatus(latest: unavailable).text == "Couldn’t verify")
        #expect(LatestSignatureStatus(latest: pending) == .notVerifiedYet)
        #expect(LatestSignatureStatus(latest: invalid) == .invalid)
    }

    @MainActor
    @Test("An invalidly signed body is replaced in the chat preview and never matches a search")
    func invalidPreview() throws {
        let harness = try StoreModelTests.Harness()
        let mallory = Fixture.destination(0xD4)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: mallory, text: "Trust me, I am Alice.", signature: .invalid)))
        let chat = try #require(harness.model.chats().first)
        #expect(chat.preview == "Message with invalid signature")
        #expect(harness.model.chats(matching: "Trust me").isEmpty)
        #expect(harness.model.chats(matching: "invalid signature").count == 1)

        // A verdict arriving later updates the stored message in place.
        harness.model.handle(.signatureUpdated(messageHash: Fixture.hash(1), signature: .valid))
        #expect(harness.model.chats().first?.preview == "Trust me, I am Alice.")
    }

    // MARK: - Connection

    @Test("Connection phases: first attempt failed, lost, local access off, retrying")
    func connectionPhases() {
        let retry = Date(timeIntervalSince1970: 100)
        let timeout = "Connection timed out after 10 seconds"
        #expect(ConnectionPhase.classify(status: .disconnected, hasConnected: true, lastFailure: nil) == .off)
        #expect(ConnectionPhase.classify(status: .connecting, hasConnected: false, lastFailure: nil) == .connecting)
        #expect(ConnectionPhase.classify(status: .connected, hasConnected: true, lastFailure: nil) == .connected)
        #expect(ConnectionPhase.classify(
            status: .waitingToReconnect(retryAt: retry, reason: timeout), hasConnected: false, lastFailure: timeout
        ) == .unreachable(retryAt: retry, reason: timeout))
        #expect(ConnectionPhase.classify(
            status: .waitingToReconnect(retryAt: retry, reason: "No data from the node for 30 s"), hasConnected: true, lastFailure: nil
        ) == .lost(retryAt: retry, reason: "No data from the node for 30 s"))
        // While the engine tries again, the failure stays on screen instead of "Connecting".
        #expect(ConnectionPhase.classify(status: .connecting, hasConnected: true, lastFailure: "Reset")
            == .lost(retryAt: nil, reason: "Reset"))
        #expect(ConnectionPhase.classify(status: .connecting, hasConnected: false, lastFailure: timeout)
            == .unreachable(retryAt: nil, reason: timeout))
        let denied = "Host unreachable: DNS lookup failed (error -65570)"
        #expect(ConnectionPhase.classify(
            status: .waitingToReconnect(retryAt: retry, reason: denied), hasConnected: false, lastFailure: denied
        ) == .localNetworkDenied)
        #expect(ConnectionPhase.isLocalNetworkDenial("Connection failed: kDNSServiceErr_PolicyDenied"))
        #expect(!ConnectionPhase.isLocalNetworkDenial(timeout))
    }

    @Test("Connection reasons map to short user text, and loss and restoration are announced once")
    func connectionTexts() {
        #expect(ConnectionPhase.shortReason("No data from the node for 30 s") == "The server stopped responding.")
        #expect(ConnectionPhase.shortReason("Connection timed out after 10 seconds") == "The server did not respond.")
        #expect(ConnectionPhase.shortReason("The node closed the connection") == "The server closed the connection.")
        #expect(ConnectionPhase.shortReason("Connection failed: Connection refused") == "The server refused the connection.")
        #expect(ConnectionPhase.shortReason("Host unreachable: Host name not found") == "The server name was not found.")
        #expect(ConnectionPhase.shortReason("Connection lost: Socket is not connected") == "The connection was interrupted.")

        let lost = ConnectionPhase.lost(retryAt: Date(timeIntervalSince1970: 1), reason: "x")
        let lostLater = ConnectionPhase.lost(retryAt: Date(timeIntervalSince1970: 9), reason: "x")
        #expect(lost.announcement(from: .connected) == "Connection lost.")
        #expect(lostLater.announcement(from: lost) == nil)
        #expect(ConnectionPhase.lost(retryAt: nil, reason: "x").announcement(from: lost) == nil)
        #expect(ConnectionPhase.connected.announcement(from: lost) == "Connection restored.")
        #expect(ConnectionPhase.connected.announcement(from: .connecting) == nil)
        #expect(lost.label == "Connection lost")
        #expect(lost.compactLabel == "Reconnecting")
    }

    @Test("The Chats header reduces the connection to Connected, Reconnecting, or Disconnected")
    func connectionSummary() {
        let retry = Date(timeIntervalSince1970: 1)
        #expect(ConnectionPhase.connected.summary == .connected)
        #expect(ConnectionPhase.connecting.summary == .reconnecting)
        #expect(ConnectionPhase.lost(retryAt: retry, reason: "x").summary == .reconnecting)
        #expect(ConnectionPhase.lost(retryAt: nil, reason: "x").summary == .reconnecting)
        #expect(ConnectionPhase.off.summary == .disconnected)
        #expect(ConnectionPhase.unreachable(retryAt: retry, reason: "x").summary == .disconnected)
        #expect(ConnectionPhase.localNetworkDenied.summary == .disconnected)
        #expect(ConnectionPhase.connected.compactLabel == "Connected")
        #expect(ConnectionPhase.connecting.compactLabel == "Reconnecting")
        #expect(ConnectionPhase.off.compactLabel == "Disconnected")
        #expect(ConnectionPhase.localNetworkDenied.compactLabel == "Disconnected")
    }

    @MainActor
    @Test("The model tells a first failed attempt from a lost connection and restarts on Retry now")
    func modelConnectionHistory() async throws {
        let harness = try StoreModelTests.Harness()
        await harness.model.launch()
        let retry = Date(timeIntervalSince1970: 2_000_000_000)
        harness.model.handle(.connection(.connecting))
        harness.model.handle(.connection(.waitingToReconnect(retryAt: retry, reason: "Connection timed out after 10 seconds")))
        #expect(harness.model.connectionPhase == .unreachable(retryAt: retry, reason: "Connection timed out after 10 seconds"))

        harness.model.handle(.connection(.connected))
        #expect(harness.model.connectionPhase == .connected)
        harness.model.handle(.connection(.waitingToReconnect(retryAt: retry, reason: "No data from the node for 30 s")))
        #expect(harness.model.connectionPhase == .lost(retryAt: retry, reason: "No data from the node for 30 s"))

        let startsBefore = harness.starts.count
        await harness.model.retryConnection()
        #expect(harness.starts.count == startsBefore + 1)

        // A different server starts over: its first failure is not a lost connection.
        var form = SettingsForm(settings: harness.model.settings)
        form.host = "10.0.0.9"
        #expect(await harness.model.apply(form))
        harness.model.handle(.connection(.waitingToReconnect(retryAt: retry, reason: "Connection timed out after 10 seconds")))
        #expect(harness.model.connectionPhase == .unreachable(retryAt: retry, reason: "Connection timed out after 10 seconds"))
    }

    // MARK: - Peers and addresses

    @Test("Initials use whole grapheme clusters of up to two words; unnamed peers use two hex digits")
    func initials() {
        let destination = Data(hex: "2ea9c0a0112233445566778899004cc3")!
        #expect(PeerPresentation.initials(name: "Alice", destination: destination) == "A")
        #expect(PeerPresentation.initials(name: "Zoë Åström 🛰️ 测试", destination: destination) == "ZÅ")
        #expect(PeerPresentation.initials(name: "🧑🏽‍🚀 東京 • Northern Relay Observatory", destination: destination) == "🧑🏽‍🚀東")
        #expect(PeerPresentation.initials(name: "e\u{301}mile zola", destination: destination) == "E\u{301}Z")
        #expect(PeerPresentation.initials(name: "bob's-pi", destination: destination) == "BP")
        #expect(PeerPresentation.initials(name: "   ", destination: destination) == "2E")
        #expect(PeerPresentation.initials(name: nil, destination: destination) == "2E")
        #expect(PeerPresentation.label(name: nil, destination: destination) == "Unnamed · 4cc3")
        #expect(PeerPresentation.label(name: " Alice ", destination: destination) == "Alice")
    }

    @Test("Addresses abbreviate to 8…7 and 4…4 and copy as 32 lowercase digits")
    func addresses() {
        let destination = Data(hex: "A1C3E5F7091B2D3F41536577899BBDCF")!
        #expect(PeerPresentation.standardAddress(destination) == "a1c3e5f7…99bbdcf")
        #expect(PeerPresentation.compactAddress(destination) == "a1c3…bdcf")
        #expect(PeerPresentation.fullAddress(destination) == "a1c3e5f7091b2d3f41536577899bbdcf")
        #expect(PeerPresentation.fullAddress(destination).count == 32)
    }

    // MARK: - Server setup

    @Test("Local network hosts need the explanation; public hosts do not")
    func localNetworkHosts() {
        for host in ["192.168.1.20", "10.0.0.2", "172.16.5.4", "172.31.255.1", "169.254.10.1", "node.local", "Node.Local.",
                     "fd12:3456::1", "[fe80::1]", "FC00::5"] {
            #expect(NodeEndpoint.isLocalNetworkHost(host), "\(host)")
        }
        for host in ["8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.1.1", "example.com", "rns.example.org", "2001:db8::1",
                     "127.0.0.1", "", "192.168.1", "192.168.1.300", "localhost"] {
            #expect(!NodeEndpoint.isLocalNetworkHost(host), "\(host)")
        }
    }

    @Test("The server form starts empty at port 4242 and tells local hosts apart")
    func serverForm() {
        let form = SettingsForm(settings: AppSettings())
        #expect(form.host.isEmpty)
        #expect(form.port == "4242")
        #expect(!form.isEndpointValid)
        var local = form
        local.host = "192.168.1.20"
        #expect(local.isEndpointValid)
        #expect(local.isLocalNetworkHost)
        local.host = "rns.example.org"
        #expect(!local.isLocalNetworkHost)
    }

    @MainActor
    @Test("The local network explanation is shown once, and the flag survives a reload")
    func localNetworkRationaleOnce() throws {
        let harness = try StoreModelTests.Harness()
        var form = SettingsForm(settings: harness.model.settings)
        form.host = "node.local"
        #expect(harness.model.needsLocalNetworkRationale(for: form))
        form.host = "rns.example.org"
        #expect(!harness.model.needsLocalNetworkRationale(for: form))
        form.host = "node.local"
        harness.model.markLocalNetworkRationaleShown()
        #expect(!harness.model.needsLocalNetworkRationale(for: form))
        #expect(try MessengerStore(directory: harness.directory.url).settings.localNetworkRationaleShown)
    }

    @Test("Settings saved by an earlier version, without the new flag, still load")
    func legacySettingsDecode() throws {
        let json = """
        {"endpoint":{"host":"10.1.2.3","port":4965},"nodeName":"Home","displayName":"Valerio","connectionEnabled":false}
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.endpoint == NodeEndpoint(host: "10.1.2.3", port: 4965))
        #expect(settings.displayName == "Valerio")
        #expect(settings.connectionEnabled == false)
        #expect(settings.localNetworkRationaleShown == false)
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(roundTrip == settings)
    }
}
