// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Contact addresses and QR payloads")
struct ContactAddressTests {
    /// The address the designer's sample QR code decodes to.
    static let sample = "e3d185ed67fd403da17679540299474e"
    /// Our own address in these tests.
    static let own = Data(hex: "beee2e9c5c91c097b3d2a9e283ecabeb")!

    @Test("Mixed case, surrounding whitespace, and angle brackets normalize to the same address")
    func normalizes() throws {
        let expected = try #require(Data(hex: Self.sample))
        for entry in [
            Self.sample,
            "E3D185ED67FD403DA17679540299474E",
            "  e3D185ed67fd403DA17679540299474e\n",
            "<e3d185ed67fd403da17679540299474e>",
            "\t< E3d185ed67fd403da17679540299474e >  ",
        ] {
            #expect(ContactAddress.parse(entry, ownDestination: Self.own) == .success(expected), "\(entry)")
        }
        #expect(ContactAddress.normalized("  AbC  ") == "abc")
    }

    @Test("Empty, non-hexadecimal, wrong length, and own address have distinct errors")
    func rejections() {
        #expect(ContactAddress.parse("   ") == .failure(.empty))
        #expect(ContactAddress.parse("") == .failure(.empty))
        #expect(ContactAddress.parse("e3d185ed67fd403da17679540299474g") == .failure(.notHexadecimal))
        #expect(ContactAddress.parse("e3d185ed67fd403d a17679540299474e") == .failure(.notHexadecimal))
        #expect(ContactAddress.parse("e3d185ed67fd403da1767954029947é4") == .failure(.notHexadecimal))
        #expect(ContactAddress.parse("0x\(Self.sample)") == .failure(.notHexadecimal))
        #expect(ContactAddress.parse(String(Self.sample.dropLast())) == .failure(.wrongLength(digits: 31)))
        #expect(ContactAddress.parse(Self.sample + "0") == .failure(.wrongLength(digits: 33)))
        #expect(ContactAddress.parse(Self.sample + Self.sample) == .failure(.wrongLength(digits: 64)))
        #expect(ContactAddress.parse("BEEE2E9C5C91C097B3D2A9E283ECABEB", ownDestination: Self.own) == .failure(.ownAddress))
        #expect(ContactAddress.parse("beee2e9c5c91c097b3d2a9e283ecabeb") == .success(Self.own))

        let messages = [
            ContactAddressError.empty,
            .notHexadecimal,
            .wrongLength(digits: 31),
            .ownAddress,
        ].map(\.message)
        #expect(Set(messages).count == messages.count)
        #expect(ContactAddressError.wrongLength(digits: 31).message.contains("31"))
    }

    @Test("A plain 32-digit QR payload decodes to the address")
    func plainPayload() throws {
        let expected = try #require(Data(hex: Self.sample))
        #expect(ContactQRCode.parse(Self.sample) == .destination(expected))
        #expect(ContactQRCode.parse(" E3D185ED67FD403DA17679540299474E\n") == .destination(expected))
    }

    @Test("lxmf:// and lxma:// payloads yield only the address")
    func schemePayloads() throws {
        let expected = try #require(Data(hex: Self.sample))
        for payload in [
            "lxmf://\(Self.sample)",
            "LXMF://\(Self.sample.uppercased())",
            "lxma://\(Self.sample)",
            "lxma://\(Self.sample):",
            "lxma://\(Self.sample):3b5f0a9c1e7d4b2a8f6e0d1c3b5a7f9e1d3c5b7a9f0e2d4c6b8a0f1e3d5c7b9a",
            "Lxma://\(Self.sample):anything:else",
        ] {
            #expect(ContactQRCode.parse(payload) == .destination(expected), "\(payload)")
        }
    }

    @Test("Other payloads are unsupported")
    func unsupportedPayloads() {
        for payload in [
            "",
            "   ",
            "hello",
            "https://example.com/\(Self.sample)",
            "lxm://\(Self.sample)",
            "lxmf://",
            "lxmf://\(Self.sample.dropLast())",
            "lxmf://\(Self.sample)/",
            "lxmf://\(Self.sample):key",
            "lxma://:\(Self.sample)",
            "lxma://\(Self.sample.dropLast(2))zz:key",
            "<\(Self.sample)>",
            String(Self.sample.dropLast()),
            Self.sample + "00",
            String(repeating: "a", count: 5000),
        ] {
            #expect(ContactQRCode.parse(payload) == .unsupported, "\(payload.prefix(80))")
        }
    }
}
