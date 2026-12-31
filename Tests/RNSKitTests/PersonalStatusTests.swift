// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// Hand-built msgpack bytes for announce application data.
private enum AppData {
    /// `bin8` "Alice".
    static let name: [UInt8] = [0xc4, 0x05] + Array("Alice".utf8)
    /// The standard third element: `[0x00]`.
    static let flags: [UInt8] = [0x91, 0x00]

    /// `[name, 13, [0x00], extension]` with the raw bytes of the fourth element.
    static func extended(_ fourth: [UInt8]) -> Data {
        Data([0x94] + name + [0x0d] + flags + fourth)
    }

    /// The public status extension `[1, capabilities, {"s": status}]` with the raw bytes of the status.
    static func ext(status: [UInt8], capabilities: [UInt8] = [0x03]) -> [UInt8] {
        [0x93, 0x01] + capabilities + [0x81, 0xa1, 0x73] + status
    }

    /// A msgpack `str` of `text` (up to 255 bytes).
    static func str(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        return bytes.count < 32 ? [0xa0 | UInt8(bytes.count)] + bytes : [0xd9, UInt8(bytes.count)] + bytes
    }
}

@Suite("Public status extension in announces")
struct AnnounceStatusTests {
    @Test("An announce with a status, a cleared status, and a bin status")
    func extensionStatus() {
        #expect(PublicStatusExtension.parse(appData: AppData.extended(AppData.ext(status: AppData.str("Available")))) == .text("Available"))
        #expect(PublicStatusExtension.parse(appData: AppData.extended(AppData.ext(status: [0xa0]))) == .cleared)
        let bin: [UInt8] = [0xc4, 0x04] + Array("Away".utf8)
        #expect(PublicStatusExtension.parse(appData: AppData.extended(AppData.ext(status: bin))) == .text("Away"))
        // A larger capabilities integer, other keys in the map, and elements after the map.
        let wide: [UInt8] = [0x94, 0x01, 0xcd, 0x01, 0x00, 0x82, 0xa1, 0x78, 0x07, 0xa1, 0x73] + AppData.str("Busy") + [0xc0]
        #expect(PublicStatusExtension.parse(appData: AppData.extended(wide)) == .text("Busy"))
    }

    @Test("The Python float form and the legacy forms carry no status")
    func noStatus() {
        // [name, 13, [0x00], 12.5]: the exact stamp cost of the Python reference.
        let float: [UInt8] = [0xcb, 0x40, 0x29, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        #expect(PublicStatusExtension.parse(appData: AppData.extended(float)) == .absent)
        // A float 32 and nil there too.
        #expect(PublicStatusExtension.parse(appData: AppData.extended([0xca, 0x41, 0x48, 0x00, 0x00])) == .absent)
        #expect(PublicStatusExtension.parse(appData: AppData.extended([0xc0])) == .absent)
        // [name, nil] and [name, 13, [0x00]].
        #expect(PublicStatusExtension.parse(appData: Data([0x92] + AppData.name + [0xc0])) == .absent)
        #expect(PublicStatusExtension.parse(appData: Data([0x93] + AppData.name + [0x0d] + AppData.flags)) == .absent)
        // The format before LXMF 0.5.0: the name itself; and nothing.
        #expect(PublicStatusExtension.parse(appData: Data("Alice".utf8)) == .absent)
        #expect(PublicStatusExtension.parse(appData: Data()) == .absent)
        // Our own application data, with the decimal stamp cost in the fourth field.
        let own = AnnounceBuilder.lxmfDeliveryAppData(displayName: "Me", stampCost: 12.5)
        #expect(PublicStatusExtension.parse(appData: own) == .absent)
        #expect((try? MsgPack.decode(own))?.arrayValue?[3] == .double(12.5))
    }

    @Test("Malformed and oversized extensions are invalid and never trap")
    func malformed() {
        let fifty = String(repeating: "x", count: 50)
        #expect(PublicStatusExtension.parse(appData: AppData.extended(AppData.ext(status: AppData.str(fifty)))) == .text(fifty))
        let cases: [[UInt8]] = [
            AppData.ext(status: AppData.str(fifty + "y")),                        // 51 bytes
            AppData.ext(status: AppData.str(String(repeating: "é", count: 26))),  // 52 bytes
            [0x93, 0x02, 0x03, 0x81, 0xa1, 0x73] + AppData.str("Future"),         // another version
            [0x93, 0xcb, 0x3f, 0xf0, 0, 0, 0, 0, 0, 0, 0x03, 0x81, 0xa1, 0x73, 0xa1, 0x78], // version 1.0
            AppData.ext(status: AppData.str("Neg"), capabilities: [0xff]),        // capabilities -1
            AppData.ext(status: AppData.str("Flt"), capabilities: [0xca, 0, 0, 0, 0]),
            [0x93, 0x01, 0x03, 0x81, 0xa1, 0x74] + AppData.str("No s"),           // no "s"
            [0x93, 0x01, 0x03, 0x90],                                             // not a map
            [0x92, 0x01, 0x03],                                                   // too short
            AppData.ext(status: [0x07]),                                          // an integer
            AppData.ext(status: [0xc4, 0x02, 0xff, 0xfe]),                        // bin, not UTF-8
            AppData.ext(status: [0xc4, 0x20]),                                    // truncated
        ]
        for fourth in cases {
            #expect(PublicStatusExtension.parse(appData: AppData.extended(fourth)) == .invalid, "\(fourth)")
        }
        // Truncated or invalid msgpack, and a declared length beyond the data.
        #expect(PublicStatusExtension.parse(appData: Data([0x94, 0xc4, 0x05])) == .invalid)
        #expect(PublicStatusExtension.parse(appData: Data([0xdc, 0xff, 0xff])) == .invalid)
        #expect(PublicStatusExtension.parse(appData: Data([0x94] + [0xc1] + [0x0d] + AppData.flags + [0xc0])) == .invalid)
        // Larger than any announce.
        let huge = AppData.extended(AppData.ext(status: [0xc5, 0x08, 0x00] + Array(repeating: 0x41, count: 2048)))
        #expect(PublicStatusExtension.parse(appData: huge) == .invalid)
    }

    @Test("Statuses are sanitized, then stripped of unsafe characters")
    func sanitized() {
        let parse = { (text: String) in PublicStatusExtension.parse(appData: AppData.extended(AppData.ext(status: AppData.str(text)))) }
        #expect(parse("  On\r\nthe\tway\u{0}  ") == .text("On  the way"))
        #expect(parse(" \t\n ") == .cleared)
        #expect(parse("\u{202E}evil\u{2066}") == .text("evil"))
        #expect(parse("Line\u{2028}break\u{7}") == .text("Line break"))
        // NULs do not count against the limit.
        #expect(parse(String(repeating: "a", count: 50) + "\u{0}\u{0}") == .text(String(repeating: "a", count: 50)))
    }

    @Test("A signed announce exposes the status and keeps the integer stamp cost")
    func announce() throws {
        let identity = try Identity(privateKey: Data((1...64).map { UInt8($0) }))
        let appData = AppData.extended(AppData.ext(status: AppData.str("Hiking ⛰️")))
        let raw = try AnnounceBuilder.build(identity: identity, fullName: LXMFDeliveryAnnounce.fullName, appData: appData, stamp: nil)
        let parsed = try Announce(packet: try Packet(raw: raw), requiredStampCost: 0)
        #expect(parsed.isValid)
        #expect(parsed.publicStatus == .text("Hiking ⛰️"))
        #expect(parsed.displayName == "Alice")
        #expect(parsed.stampCostValue == 13)

        let python = AppData.extended([0xcb, 0x40, 0x29, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        let plain = try AnnounceBuilder.build(identity: identity, fullName: LXMFDeliveryAnnounce.fullName, appData: python, stamp: nil)
        let reference = try Announce(packet: try Packet(raw: plain), requiredStampCost: 0)
        #expect(reference.publicStatus == .absent)
        #expect(reference.stampCostValue == 12.5)
    }
}

@Suite("Private personal status fields")
struct PersonalStatusFieldsTests {
    @Test("Status, removal and request round-trip, and photo readers see them as unsupported")
    func roundTrip() throws {
        let status = MsgPackValue.map(try LXMFPersonalStatus.statusFields(revision: 1_800_000_000_123, text: "Busy ⛰️"))
        #expect(LXMFPersonalStatus.parse(fields: status) == .status(revision: 1_800_000_000_123, text: "Busy ⛰️"))
        #expect(LXMFProfilePhoto.parse(fields: status) == .unsupported)
        let removal = MsgPackValue.map(try LXMFPersonalStatus.removalFields(revision: 9))
        #expect(LXMFPersonalStatus.parse(fields: removal) == .removal(revision: 9))
        #expect(LXMFProfilePhoto.parse(fields: removal) == .unsupported)
        let request = MsgPackValue.map(try LXMFPersonalStatus.requestFields(heldRevision: 0))
        #expect(LXMFPersonalStatus.parse(fields: request) == .request(heldRevision: 0))
        // The exact payload bytes: [4, 7, "Away"].
        let data = try #require(try LXMFPersonalStatus.statusFields(revision: 7, text: "Away").last?.value.binaryValue)
        #expect(data == Data([0x93, 0x04, 0x07, 0xa4]) + Data("Away".utf8))
        // Photo payloads are not statuses.
        let photo = MsgPackValue.map(try LXMFProfilePhoto.photoFields(revision: 3, image: Data([1, 2, 3])))
        #expect(LXMFPersonalStatus.parse(fields: photo) == .none)
        #expect(LXMFPersonalStatus.parse(fields: .map([])) == .none)
        #expect(LXMFPersonalStatus.parse(fields: .null) == .none)
    }

    @Test("Out of bounds payloads cannot be built")
    func buildBounds() {
        #expect(throws: LXMFPersonalStatus.BuildError.invalidPayload) { try LXMFPersonalStatus.statusFields(revision: 0, text: "x") }
        #expect(throws: LXMFPersonalStatus.BuildError.invalidPayload) { try LXMFPersonalStatus.statusFields(revision: 1, text: "") }
        #expect(throws: LXMFPersonalStatus.BuildError.invalidPayload) {
            try LXMFPersonalStatus.statusFields(revision: 1, text: String(repeating: "x", count: 51))
        }
        #expect(throws: LXMFPersonalStatus.BuildError.invalidPayload) { try LXMFPersonalStatus.removalFields(revision: 0) }
        #expect(throws: LXMFPersonalStatus.BuildError.invalidPayload) {
            try LXMFPersonalStatus.requestFields(heldRevision: LXMFPersonalStatus.maximumRevision + 1)
        }
    }

    @Test("Malformed status payloads are malformed")
    func malformed() {
        let fields = { (data: Data) -> MsgPackValue in
            .map([
                MsgPackPair(key: .int(0xFB), value: .string(LXMFPersonalStatus.customType)),
                MsgPackPair(key: .int(0xFC), value: .binary(data)),
            ])
        }
        let encode = { (items: [MsgPackValue]) in (try? MsgPack.encode(.array(items))) ?? Data() }
        let cases: [Data] = [
            encode([.int(4)]),
            encode([.int(4), .int(0), .string("x")]),
            encode([.int(4), .int(-1), .string("x")]),
            encode([.int(4), .int(5)]),
            encode([.int(4), .int(5), .binary(Data("bin".utf8))]),
            encode([.int(4), .int(5), .string("")]),
            encode([.int(4), .int(5), .string("   ")]),
            encode([.int(4), .int(5), .string(String(repeating: "x", count: 51))]),
            encode([.int(4), .uint(UInt64.max), .string("x")]),
            encode([.int(5), .int(0)]),
            encode([.int(6), .string("x")]),
            encode([.int(4), .int(5), .string(String(repeating: "x", count: 200))]),
        ]
        for data in cases {
            #expect(LXMFPersonalStatus.parse(fields: fields(data)) == .malformed, "\(data.hex)")
        }
    }

    @Test("The marker at version 2 says statuses are read; version 1 only photos")
    func marker() {
        #expect(LXMFPersonalStatus.carriesMarker(.map(LXMFPersonalStatus.markerFields())))
        #expect(LXMFProfilePhoto.carriesMarker(.map(LXMFPersonalStatus.markerFields())))
        #expect(!LXMFPersonalStatus.carriesMarker(.map(LXMFProfilePhoto.markerFields())))
        #expect(!LXMFPersonalStatus.carriesMarker(.null))
        #expect(!LXMFPersonalStatus.carriesMarker(.map(LXMFDeliveryReceipt.markerFields())))
    }
}

@Suite("Personal status limits")
struct PersonalStatusLimitTests {
    @Test("Line breaks and tabs count as one space each, CRLF included")
    func normalization() {
        #expect(LXMFPersonalStatus.normalized("a\r\nb\rc\nd\te\u{2028}f") == "a b c d e f")
        #expect(LXMFPersonalStatus.byteCount("a\r\nb") == 3)
        #expect(LXMFPersonalStatus.byteCount("⛰️") == 6)
        #expect(LXMFPersonalStatus.byteCount("") == 0)
    }

    @Test("The counter shows from 40 bytes and 50 still fits")
    func counter() {
        #expect(!LXMFPersonalStatus.showsCounter(String(repeating: "a", count: 39)))
        #expect(LXMFPersonalStatus.showsCounter(String(repeating: "a", count: 40)))
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(String(repeating: "a", count: 50)) == 0)
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(String(repeating: "a", count: 51)) == 1)
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(String(repeating: "a", count: 54)) == 4)
    }

    @Test("Trailing characters to remove count whole graphemes, emoji included")
    func graphemes() {
        // 48 bytes and a mountain with its variation selector (6 bytes): one character to remove.
        let mountain = String(repeating: "a", count: 48) + "⛰️"
        #expect(LXMFPersonalStatus.byteCount(mountain) == 54)
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(mountain) == 1)
        // A ZWJ sequence with a skin tone (15 bytes) is one character.
        let astronaut = String(repeating: "a", count: 40) + "🧑🏽‍🚀"
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(astronaut) == 1)
        // Removing must reach the limit: "é" is 2 bytes, so 53 bytes need two of them.
        let accents = String(repeating: "a", count: 47) + "éé" + "\r\n"
        #expect(LXMFPersonalStatus.byteCount(accents) == 52)
        #expect(LXMFPersonalStatus.trailingCharactersToRemove(accents) == 2)
    }

    @Test("The owner's text is normalized, cleaned and trimmed; over the limit it is refused")
    func prepareOwn() {
        #expect(LXMFPersonalStatus.prepareOwn("  Busy\r\nnow\t ") == "Busy now")
        #expect(LXMFPersonalStatus.prepareOwn(" \n\t ") == "")
        #expect(LXMFPersonalStatus.prepareOwn("\u{202E}Away") == "Away")
        #expect(LXMFPersonalStatus.prepareOwn(String(repeating: "a", count: 51)) == nil)
        #expect(LXMFPersonalStatus.prepareOwn(String(repeating: "a", count: 50)) == String(repeating: "a", count: 50))
    }
}

/// Personal status vectors generated by `tools/gen_status_vectors.py`.
struct StatusFixture: Decodable, Sendable {
    /// One LXMF message packed by the reference with status fields.
    struct MessageVector: Decodable, Sendable {
        let name: String
        let kind: String
        let senderPrivateKey: String
        let sourceHash: String
        let destinationHash: String
        let timestamp: Double
        let content: String
        let customData: String?
        let revision: UInt64?
        let text: String?
        let messageHash: String
        let packed: String
    }

    /// Announce application data packed by the reference's msgpack, with the status to read.
    struct AppDataVector: Decodable, Sendable {
        let name: String
        let appData: String
        let status: String?
    }

    /// Our own announce application data, as LXMF reads it.
    struct OwnAppDataVector: Decodable, Sendable {
        let name: String?
        let stampCost: Double?
        let status: String?
        let appData: String
    }

    let customType: String
    let ownAppData: [OwnAppDataVector]
    let messages: [MessageVector]
    let appData: [AppDataVector]

    private static let loaded: Result<StatusFixture, any Error> = Result {
        guard let url = Bundle.module.url(forResource: "status_vectors", withExtension: "json", subdirectory: "Fixtures") else {
            throw FixtureError.missingResource("Fixtures/status_vectors.json")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(StatusFixture.self, from: Data(contentsOf: url))
    }

    /// Returns the vectors, read once from the test bundle.
    static func load() throws -> StatusFixture {
        try loaded.get()
    }
}

@Suite("Personal status reference vectors")
struct PersonalStatusVectorTests {
    @Test("Marker, status, removal and request messages match the reference except for the signature")
    func messages() throws {
        let fixture = try StatusFixture.load()
        #expect(fixture.customType == LXMFPersonalStatus.customType)
        #expect(fixture.messages.count == 6)
        for vector in fixture.messages {
            let signer = try Identity(privateKey: try bytes(vector.senderPrivateKey))
            let fields: [MsgPackPair]
            switch vector.kind {
            case "marker": fields = LXMFPersonalStatus.markerFields()
            case "status":
                fields = try LXMFPersonalStatus.statusFields(
                    revision: try #require(vector.revision), text: try #require(vector.text), isPublic: vector.name == "status_public"
                )
            case "removal": fields = try LXMFPersonalStatus.removalFields(revision: try #require(vector.revision))
            case "request": fields = try LXMFPersonalStatus.requestFields(heldRevision: try #require(vector.revision))
            default:
                Issue.record("unknown kind \(vector.kind)")
                continue
            }
            let message = LXMFMessage(
                destinationHash: try bytes(vector.destinationHash), sourceHash: try bytes(vector.sourceHash),
                timestamp: vector.timestamp, content: vector.content, fields: fields
            )
            let packed = try message.pack(signer: signer)
            let reference = try bytes(vector.packed)
            #expect(packed.bytes.count == reference.count, "length of \(vector.name)")
            #expect(packed.bytes.prefix(32) == reference.prefix(32))
            #expect(packed.bytes.dropFirst(96) == reference.dropFirst(96), "payload of \(vector.name)")
            #expect(packed.hash == (try bytes(vector.messageHash)), "hash \(vector.name)")

            let unpacked = try LXMFMessage.unpack(reference)
            #expect(unpacked.signatureValid(senderPublicKey: signer.publicKey))
            let content = LXMFPersonalStatus.parse(fields: unpacked.fields)
            switch vector.kind {
            case "marker":
                #expect(LXMFPersonalStatus.carriesMarker(unpacked.fields))
                #expect(content == .none)
            case "status":
                #expect(content == .status(
                    revision: try #require(vector.revision), text: try #require(vector.text), isPublic: vector.name == "status_public"
                ))
                #expect(LXMFProfilePhoto.parse(fields: unpacked.fields) == .unsupported)
            case "removal":
                #expect(content == .removal(revision: try #require(vector.revision)))
            default:
                #expect(content == .request(heldRevision: try #require(vector.revision)))
            }
        }
    }

    @Test("Our announce application data with a status, its clear and neither matches the reference")
    func ownAppData() throws {
        let fixture = try StatusFixture.load()
        #expect(fixture.ownAppData.count == 16)
        for vector in fixture.ownAppData {
            let status: PublicStatusExtension = switch vector.status {
            case nil: .absent
            case "": .cleared
            case let text?: .text(text)
            }
            let built = AnnounceBuilder.lxmfDeliveryAppData(displayName: vector.name, stampCost: vector.stampCost, publicStatus: status)
            #expect(built.hex == vector.appData)
            #expect(PublicStatusExtension.parse(appData: built) == status)
        }
        // What a reader would refuse is not announced.
        let plain = AnnounceBuilder.lxmfDeliveryAppData(displayName: "Alice")
        for refused in [PublicStatusExtension.text(""), .text(String(repeating: "y", count: 51)), .invalid] {
            #expect(AnnounceBuilder.lxmfDeliveryAppData(displayName: "Alice", publicStatus: refused) == plain)
        }
    }

    @Test("Announce application data reads the status of the extension only")
    func appData() throws {
        let fixture = try StatusFixture.load()
        #expect(fixture.appData.count == 14)
        for vector in fixture.appData {
            let expected: PublicStatusExtension
            switch vector.status {
            case nil: expected = .absent
            case "": expected = .cleared
            case "invalid": expected = .invalid
            case let text?: expected = .text(text)
            }
            #expect(PublicStatusExtension.parse(appData: try bytes(vector.appData)) == expected, "\(vector.name)")
        }
    }
}
