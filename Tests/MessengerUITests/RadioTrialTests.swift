// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
@testable import MessengerUI
@testable import RNSKit
import Testing

/// The record and the form of the radio trial, without a radio.
struct RadioTrialTests {
    private static let filled = RadioTrialForm(
        frequency: "869,4625", bandwidth: "62.5", spreadingFactor: "8", codingRate: "6", txPower: "14"
    )
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A comma and a point both separate decimals, and no hertz is lost.
    @Test func readsNumbers() throws {
        let settings = try #require(Self.filled.settings)
        #expect(settings == RNodeSettings(
            frequency: 869_462_500, bandwidth: 62_500, txPower: 14, spreadingFactor: 8, codingRate: 6, longAirtimeLimit: 100
        ))
    }

    /// Nothing is assumed for a missing value, and nothing impossible is taken.
    @Test func refusesMissingAndWrongValues() {
        #expect(RadioTrialForm().settings == nil)
        for (path, value) in [
            (\RadioTrialForm.frequency, ""), (\.frequency, "869462500"), (\.frequency, "-1"), (\.frequency, "nan"), (\.bandwidth, "x"),
            (\.spreadingFactor, "13"), (\.spreadingFactor, "8.5"), (\.codingRate, "4"), (\.txPower, "300"),
        ] {
            var form = Self.filled
            form[keyPath: path] = value
            #expect(form.settings == nil, "\(value)")
        }
    }

    /// Packets are counted, those with an access code also apart.
    @Test func countsPackets() {
        var report = RadioTrialReport()
        let reception = RNodeSession.Event.packet(Data([0x01, 0x00]), RNodeSession.Reception(rssi: -92, snr: 7.25))
        report.take(.session(reception), reported: nil, at: Self.start)
        report.take(.session(.packet(Data([0x81, 0x00, 0x00]), RNodeSession.Reception(rssi: -92, snr: 7.25))), reported: nil, at: Self.start)
        #expect(report.packets == 2)
        #expect(report.packetsWithAccessCode == 1)
        #expect(report.lastPacket?.hasPrefix("3 bytes") == true)
        #expect(report.lines.count == 2)
    }

    /// A refused setting stays visible after the connection closed, with what the radio reported.
    @Test func keepsTheReasonOfAFailure() throws {
        var report = RadioTrialReport()
        var reported = try #require(Self.filled.settings)
        reported.spreadingFactor = 9
        report.take(.session(.failed(.settingsRejected([.spreadingFactor]))), reported: reported, at: Self.start)
        report.take(.closed(nil), reported: nil, at: Self.start)
        #expect(report.status.contains("spreadingFactor"))
        #expect(report.lines.contains { $0.contains("SF9") })
        for _ in 0 ..< 300 { report.log("line", at: Self.start) }
        #expect(report.lines.count == RadioTrialReport.maximumLines)
    }
}
#endif
