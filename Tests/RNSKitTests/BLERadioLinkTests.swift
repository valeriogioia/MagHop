// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import RNSKit
import Testing

@Suite("Radio over Bluetooth, rules")
struct BLERadioLinkTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let limits = BLERadioLink.WriteLimits(maximumLength: 20, withResponse: true)
    private static let probe = BLERadioLink.Action.write(Data([0xC0]), withResponse: true)

    /// A link whose first write is on its way.
    private func pairingLink() -> BLERadioLink {
        var link = BLERadioLink()
        #expect(link.availability(.on, at: Self.start) == [.connect])
        #expect(link.connected(at: Self.start) == [.discover])
        #expect(link.discovered(Self.limits, at: Self.start) == [.subscribe])
        #expect(link.subscribed(at: Self.start) == [Self.probe])
        return link
    }

    /// A link that is open.
    private func openLink() -> BLERadioLink {
        var link = pairingLink()
        #expect(link.written(at: Self.start + 0.1) == [.report(.opened)])
        return link
    }

    @Test("A paired radio opens after the first write is confirmed")
    func opens() {
        var link = openLink()
        #expect(link.state == .open)
        #expect(link.received(Data([1])) == [.report(.received(Data([1])))])
        #expect(link.disconnected(at: Self.start + 9) == [.disconnect, .report(.closed(.lost(nil)))])
        #expect(link.state == .closed)
        #expect(link.received(Data([1])).isEmpty)
    }

    @Test("After a pairing the radio disconnects, and the link connects again by itself")
    func pairing() {
        var link = pairingLink()
        #expect(link.tick(at: Self.start + 30).isEmpty)
        #expect(link.written(at: Self.start + 30).isEmpty)
        #expect(link.state == .settling)
        #expect(link.disconnected(at: Self.start + 32) == [.connect])
        #expect(link.connected(at: Self.start + 33) == [.discover])
        #expect(link.discovered(Self.limits, at: Self.start + 33) == [.subscribe])
        #expect(link.subscribed(at: Self.start + 33) == [Self.probe])
        #expect(link.written(at: Self.start + 33.1) == [.report(.opened)])
    }

    @Test("A radio that stays connected after a slow first write opens, too")
    func slowFirstWrite() {
        var link = pairingLink()
        #expect(link.written(at: Self.start + 3).isEmpty)
        #expect(link.tick(at: Self.start + 7).isEmpty)
        #expect(link.tick(at: Self.start + 8) == [.report(.opened)])
    }

    @Test("A wrong code, none, and a forgotten pairing end the link without another question")
    func pairingFailures() {
        var link = pairingLink()
        #expect(link.written(error: .authentication, at: Self.start + 9) == [.disconnect, .report(.closed(.pairingFailed))])
        link = pairingLink()
        #expect(link.tick(at: Self.start + 40) == [.disconnect, .report(.closed(.pairingFailed))])
        link = pairingLink()
        #expect(link.disconnected(error: .pairingRemoved, at: Self.start + 1) == [.disconnect, .report(.closed(.pairingRemoved))])
    }

    @Test("A connection that breaks before it is open is tried three times more")
    func retries() {
        var link = BLERadioLink()
        _ = link.availability(.on, at: Self.start)
        for _ in 0 ..< 3 {
            _ = link.connected(at: Self.start)
            #expect(link.disconnected(at: Self.start) == [.connect])
        }
        _ = link.connected(at: Self.start)
        #expect(link.disconnected(at: Self.start) == [.disconnect, .report(.closed(.unreachable(nil)))])

        // With a connection that still stands, the next attempt waits for its end.
        link = BLERadioLink()
        _ = link.availability(.on, at: Self.start)
        _ = link.connected(at: Self.start)
        _ = link.discovered(Self.limits, at: Self.start)
        #expect(link.subscribed(error: .other("busy"), at: Self.start) == [.disconnect])
        #expect(link.disconnected(at: Self.start) == [.connect])
    }

    @Test("Bytes leave in order, one piece at a time, each as long as the connection takes")
    func pieces() {
        var link = openLink()
        let bytes = Data((0 ..< 45).map { UInt8($0) })
        #expect(link.write(bytes) == [.write(Data(bytes[0 ..< 20]), withResponse: true)])
        #expect(link.write(Data([99])).isEmpty)
        #expect(link.written(at: Self.start) == [.write(Data(bytes[20 ..< 40]), withResponse: true)])
        #expect(link.written(at: Self.start) == [.write(Data(bytes[40 ..< 45]) + [99], withResponse: true)])
        #expect(link.written(at: Self.start).isEmpty)
        #expect(link.write(Data(count: 9000)) == [.disconnect, .report(.closed(.overflow))])
    }

    @Test("Closing lets the last bytes out, but does not wait for long")
    func closing() {
        var link = openLink()
        _ = link.write(Data(count: 30))
        #expect(link.close(at: Self.start).isEmpty)
        #expect(link.written(at: Self.start) == [.write(Data(count: 10), withResponse: true)])
        #expect(link.written(at: Self.start) == [.disconnect, .report(.closed(nil))])
        link = openLink()
        _ = link.write(Data(count: 30))
        _ = link.close(at: Self.start)
        #expect(link.tick(at: Self.start + 1) == [.disconnect, .report(.closed(nil))])
        #expect(link.close(at: Self.start + 1).isEmpty)
    }

    @Test("Bluetooth off, not allowed, and a device that is no radio have their own failure")
    func unavailable() {
        var link = BLERadioLink()
        #expect(link.availability(.unknown, at: Self.start).isEmpty)
        #expect(link.availability(.notAllowed, at: Self.start) == [.report(.closed(.notAllowed))])
        link = openLink()
        #expect(link.availability(.off, at: Self.start) == [.disconnect, .report(.closed(.bluetoothOff))])
        link = BLERadioLink()
        _ = link.availability(.on, at: Self.start)
        // A radio that is off may take as long as it wants.
        #expect(link.tick(at: Self.start + 3600).isEmpty)
        _ = link.connected(at: Self.start)
        #expect(link.discovered(nil, at: Self.start) == [.disconnect, .report(.closed(.notARadio))])
    }
}
