// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Announce stamps, identities, and announce creation")
struct AnnounceStampTests {
    /// Parses raw bytes as an announce judged at a required stamp cost.
    private func parse(_ raw: Data, cost: Double) throws -> Announce {
        try Announce(packet: try Packet(raw: raw), requiredStampCost: cost)
    }

    /// The identity of the fixtures whose private key is known.
    private func fixtureIdentity() throws -> Identity {
        try Identity(privateKey: try bytes(try StampFixture.load().identityKeys.privateKey))
    }

    // MARK: - Python to Swift

    @Test("Every reference announce gets the stamp value and the verdict of the reference")
    func referenceAnnounces() throws {
        let vectors = try Vectors.load()
        let cost = vectors.settings.destinationCost
        var stamped = 0
        for vector in vectors.announces {
            let name = vector.name
            let announce = try parse(try bytes(vector.raw), cost: cost)
            #expect(announce.requiredStampCost == cost)
            #expect(announce.isValid == vector.valid, "signature verdict of \(name)")
            #expect(announce.isAccepted == vector.validWithStampsEnforced, "verdict with stamps enforced of \(name)")
            #expect(announce.stampValue == vector.stampValue, "stamp value of \(name)")
            #expect(announce.stampSatisfies(cost: cost) == vector.stamped, "stamp of \(name) at the required cost")
            if vector.stamped {
                stamped += 1
                let value = try #require(vector.stampValue)
                #expect(announce.stampStatus == .valid(value: value), "stamp status of \(name)")
                #expect(announce.destinationStamp?.leadingZeroBits == Int(value.rounded(.down)))
                #expect(announce.stampSatisfies(cost: value))
                #expect(!announce.stampSatisfies(cost: value + 1.0 / 256))
            } else {
                #expect(announce.stampStatus == .missing, "stamp status of \(name)")
                #expect(!announce.isAccepted)
            }
            if vectors.settings.referenceDefaultStampSettings {
                // The same verdict from the initializer and the property that assume the reference defaults.
                let byDefault = try Announce(packet: try Packet(raw: try bytes(vector.raw)))
                #expect(byDefault == announce)
                #expect(byDefault.requiredStampCost == 23.5)
                #expect(byDefault.isAcceptedByDefaultNode == vector.validWithStampsEnforced, "default verdict of \(name)")
                #expect(byDefault.isAccepted == byDefault.isAcceptedByDefaultNode)
            }
        }
        #expect(stamped >= 10)
    }

    @Test("Announces are judged like the reference at costs around the value of their stamp")
    func announcesAtThresholds() throws {
        let fixture = try StampFixture.load()
        #expect(fixture.stampAnnounces.count >= 15)
        var verdicts: [String: Int] = [:]
        for vector in fixture.stampAnnounces {
            let raw = try bytes(vector.raw)
            for check in vector.checks {
                let label = "\(vector.name) at cost \(check.cost)"
                let announce = try parse(raw, cost: check.cost)
                verdicts[check.signal, default: 0] += 1

                #expect(announce.isValid, "signature of \(label)")
                #expect(announce.destinationHash == (try bytes(vector.destinationHash)))
                #expect(announce.isAccepted == check.accepted, "verdict of \(label)")
                #expect(announce.stampSatisfies(cost: check.cost) == check.accepted, "stamp of \(label)")
                #expect(announce.stampValue == check.stampValue, "stamp value of \(label)")
                switch check.signal {
                case "valid":
                    #expect(announce.stampStatus == .valid(value: try #require(check.stampValue)), "status of \(label)")
                case "invalid_stamp":
                    #expect(announce.stampStatus == .insufficient(value: try #require(check.stampValue)), "status of \(label)")
                case "no_stamp":
                    #expect(announce.stampStatus == .missing, "status of \(label)")
                    #expect(announce.destinationStamp == nil, "trailer of \(label)")
                default:
                    Issue.record("unknown signal \(check.signal) in \(label)")
                }

                // The trailer leaves the application data only when the stamp satisfies the cost.
                #expect(announce.appData == (try bytes(vector.appDataWire)), "wire app data of \(label)")
                #expect(announce.appDataWithoutStamp == (try bytes(check.appData)), "app data of \(label)")
                #expect((announce.appDataWithoutStamp.count < announce.appData.count) == check.stampRemoved,
                        "stamp removal of \(label)")
                if check.stampRemoved {
                    #expect(announce.destinationStamp?.linkCost == check.linkRequestCost, "link cost of \(label)")
                }

                if check.referenceDefault, fixture.stamps.constants.configuredDestinationCost == 23.5 {
                    #expect(check.cost == Stamp.defaultDestinationCost)
                    let byDefault = try Announce(packet: try Packet(raw: raw))
                    #expect(byDefault.isAcceptedByDefaultNode == check.accepted, "default verdict of \(vector.name)")
                    #expect(byDefault.isAccepted == check.accepted)
                }
                if check.cost == 23.5 {
                    #expect(announce.isAcceptedByDefaultNode == check.accepted, "default verdict of \(label)")
                }
            }
            if let name = vector.displayName, let value = vector.stampValue {
                #expect(try parse(raw, cost: value).displayName == name, "display name of \(vector.name)")
                #expect(vector.checks.contains { $0.cost == value && $0.accepted })
                #expect(vector.checks.contains { $0.cost == value + 1.0 / 256 && !$0.accepted })
            }
        }
        // All three outcomes of the reference are covered.
        #expect(verdicts["valid", default: 0] > 20)
        #expect(verdicts["invalid_stamp", default: 0] > 20)
        #expect(verdicts["no_stamp", default: 0] > 10)
    }

    @Test("The flags byte of the stamp trailer is ignored and weak stamps stay in the application data")
    func trailerDetails() throws {
        let fixture = try StampFixture.load()
        let flagged = try fixture.stampAnnounce(named: "crafted_nonzero_flags")
        let plain = try fixture.stampAnnounce(named: "crafted_reference_layout")
        let flaggedAnnounce = try parse(try bytes(flagged.raw), cost: 0)
        let plainAnnounce = try parse(try bytes(plain.raw), cost: 0)
        #expect(flaggedAnnounce.destinationStamp?.flags == 0x5A)
        #expect(plainAnnounce.destinationStamp?.flags == 0)
        #expect(flaggedAnnounce.stampValue == plainAnnounce.stampValue)
        #expect(flaggedAnnounce.isAccepted)
        #expect(plainAnnounce.destinationStamp?.linkCost == 12.5)
        #expect(plainAnnounce.displayName == "Crafted")

        // At a cost of zero any well-formed trailer is removed, even one whose stamp is all zeros.
        let zero = try fixture.stampAnnounce(named: "crafted_zero_stamp")
        let free = try parse(try bytes(zero.raw), cost: 0)
        #expect(free.isAccepted)
        #expect(free.displayName == "Crafted")
        // At the default cost it is plain application data, and the name is no longer valid UTF-8.
        let strict = try Announce(packet: try Packet(raw: try bytes(zero.raw)))
        #expect(!strict.isAccepted)
        #expect(!strict.isAcceptedByDefaultNode)
        #expect(strict.isValid)
        #expect(strict.appDataWithoutStamp == strict.appData)
        #expect(strict.displayName == nil)
        #expect(strict.destinationStamp != nil)
    }

    // MARK: - Identity

    @Test("An identity loads the private key of the reference and derives its public key and hashes")
    func identityKeys() throws {
        let keys = try StampFixture.load().identityKeys
        let privateKey = try bytes(keys.privateKey)
        let identity = try Identity(privateKey: privateKey)
        #expect(identity.publicKey.hex == keys.publicKey)
        #expect(identity.privateKey == privateKey)
        #expect(identity.hash.hex == keys.identityHash)
        #expect(keys.destinationHashes.count == KnownAspect.allCases.count)
        for aspect in KnownAspect.allCases {
            #expect(identity.destinationHash(for: aspect).hex == keys.destinationHashes[aspect.rawValue])
            #expect(identity.destinationHash(fullName: aspect.rawValue) == identity.destinationHash(for: aspect))
        }
        #expect(try Identity(privateKey: offsetSlice(privateKey)) == identity)

        // The signature made by the reference verifies, and so do our own.
        let message = try bytes(keys.message)
        let signature = try bytes(keys.signature)
        #expect(identity.verify(signature: signature, for: message))
        #expect(!identity.verify(signature: signature, for: message + Data([0])))
        #expect(!identity.verify(signature: flipping(signature, at: 10), for: message))
        #expect(!identity.verify(signature: Data(signature.dropLast()), for: message))
        let ours = try identity.sign(message)
        #expect(ours.count == 64)
        #expect(identity.verify(signature: ours, for: message))
    }

    @Test("New identities are random, export their keys, and never print the private key")
    func newIdentities() throws {
        let first = Identity()
        let second = Identity()
        #expect(first != second)
        #expect(first.privateKey.count == 64)
        #expect(first.publicKey.count == 64)
        #expect(first.hash == RNSHash.truncated(first.publicKey))
        let reloaded = try Identity(privateKey: first.privateKey)
        #expect(reloaded == first)
        #expect(reloaded.publicKey == first.publicKey)
        #expect(second.verify(signature: try first.sign(Data("x".utf8)), for: Data("x".utf8)) == false)

        for text in ["\(first)", String(describing: first), String(reflecting: first), "\([first])"] {
            #expect(text.contains(first.hash.hex))
            #expect(!text.contains(first.privateKey.hex))
            #expect(!text.contains(first.privateKey.prefix(32).hex))
            #expect(!text.contains(first.privateKey.suffix(32).hex))
        }
        var dumped = ""
        dump(first, to: &dumped)
        #expect(!dumped.contains(first.privateKey.prefix(32).hex))

        for length in [0, 32, 63, 65, 128] {
            #expect(throws: Identity.KeyError.invalidLength) {
                _ = try Identity(privateKey: Data(count: length))
            }
        }
    }

    // MARK: - Announce creation

    @Test("LXMF delivery application data is built byte for byte like LXMF builds it")
    func lxmfApplicationData() throws {
        let vectors = try StampFixture.load().lxmfAppData
        #expect(vectors.count >= 12)
        for vector in vectors {
            let built = AnnounceBuilder.lxmfDeliveryAppData(displayName: vector.displayName, stampCost: vector.stampCost)
            let label = "name \(vector.displayName ?? "nil"), cost \(vector.stampCost.map { "\($0)" } ?? "nil")"
            #expect(built.hex == vector.appData, "app data for \(label)")
        }
        #expect(AnnounceBuilder.lxmfDeliveryAppData(displayName: "N", stampCost: .nan).hex == "94c4014ec09100c0")
        #expect(AnnounceBuilder.lxmfDeliveryAppData(displayName: "N", stampCost: .infinity).hex == "94c4014ec09100c0")
    }

    @Test("The MessagePack encoder writes what the encoder of the reference writes")
    func messagePackEncoding() throws {
        let vectors = try Vectors.load()
        var checked = 0
        for vector in vectors.msgpack where vector.name != "float32_1_5" {
            // The reference never writes single precision, so that vector is decode-only.
            #expect(try MsgPack.encode(vector.value.value).hex == vector.packed, "encoding of \(vector.name)")
            checked += 1
        }
        #expect(checked >= 60)
    }

    @Test("Rebuilding a reference announce from its parts gives the same bytes around a new signature")
    func rebuiltReferenceAnnounces() throws {
        let fixture = try StampFixture.load()
        var rebuilt = 0
        for vector in fixture.stampAnnounces {
            guard let stampHex = vector.stamp, let value = vector.stampValue else { continue }
            let raw = try bytes(vector.raw)
            let identity = try Identity(privateKey: try bytes(vector.privateKey))
            #expect(identity.publicKey.hex == vector.publicKey)
            #expect(identity.destinationHash(fullName: vector.fullName).hex == vector.destinationHash)

            let wireAppData = try bytes(vector.appDataWire)
            let appData = Data(wireAppData.dropLast(Announce.DestinationStamp.length))
            let ours = try AnnounceBuilder.build(
                identity: identity,
                fullName: vector.fullName,
                appData: appData,
                stamp: try bytes(stampHex),
                emitted: Date(timeIntervalSince1970: TimeInterval(vector.emitted)),
                randomPrefix: try bytes(vector.randomHash).prefix(5)
            )
            // header (19) | public key (64) | name hash (10) | random hash (10) | signature (64) | app data
            let signature = 103 ..< 167
            #expect(ours.count == raw.count, "length of \(vector.name)")
            #expect(ours.prefix(signature.lowerBound) == raw.prefix(signature.lowerBound), "bytes before the signature of \(vector.name)")
            #expect(ours.suffix(from: signature.upperBound) == raw.suffix(from: signature.upperBound),
                    "bytes after the signature of \(vector.name)")

            let announce = try parse(ours, cost: value)
            #expect(announce.isValid, "our signature of \(vector.name)")
            #expect(announce.isAccepted)
            #expect(announce.stampValue == value)
            #expect(announce.displayName == vector.displayName)
            #expect(announce.emittedAt == Date(timeIntervalSince1970: TimeInterval(vector.emitted)))
            rebuilt += 1
        }
        #expect(rebuilt >= 7)
    }

    @Test("A stamped announce built from scratch parses, validates, and is judged by its stamp")
    func builtAnnounces() async throws {
        let identity = Identity()
        let cost = 10.0
        let stamp = try await AnnounceBuilder.generateStamp(identity: identity, fullName: "lxmf.delivery", value: cost)
        #expect(stamp.stamp.count == Stamp.length)
        #expect(stamp.value >= cost)
        let material = AnnounceBuilder.stampMaterial(identity: identity, fullName: "lxmf.delivery")
        #expect(material.count == 90)
        #expect(Stamp.isValid(stamp: stamp.stamp, cost: cost, material: material))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let appData = AnnounceBuilder.lxmfDeliveryAppData(displayName: "Zoë 🛰", stampCost: 12.5)
        let raw = try AnnounceBuilder.build(
            identity: identity, fullName: "lxmf.delivery", appData: appData, stamp: stamp.stamp, emitted: now
        )
        let packet = try Packet(raw: raw)
        #expect(packet.packetType == .announce)
        #expect(packet.headerType == .header1)
        #expect(packet.destinationType == .single)
        #expect(packet.transportType == .broadcast)
        #expect(!packet.contextFlag)
        #expect(packet.hops == 0)
        #expect(packet.context == 0)

        let announce = try Announce(packet: packet, requiredStampCost: cost)
        #expect(announce.isValid)
        #expect(announce.isAccepted)
        #expect(announce.stampStatus == .valid(value: stamp.value))
        #expect(announce.stampMaterial == material)
        #expect(announce.destinationHash == identity.destinationHash(for: .lxmfDelivery))
        #expect(announce.publicKey == identity.publicKey)
        #expect(announce.aspect == .lxmfDelivery)
        #expect(announce.ratchet == nil)
        #expect(announce.emittedAt == now)
        #expect(announce.appDataWithoutStamp == appData)
        #expect(announce.displayName == "Zoë 🛰")
        #expect(announce.stampCostValue == 12.5)
        #expect(announce.stampCost == 13)
        #expect(announce.destinationStamp?.linkCost == Stamp.defaultLinkRequestCost)
        #expect(announce.destinationStamp?.flags == 0)
        // The verdict of a default node follows from the value alone.
        #expect(announce.isAcceptedByDefaultNode == (stamp.value >= Stamp.defaultDestinationCost))
        #expect(try Announce(packet: packet).isAccepted == (stamp.value >= Stamp.defaultDestinationCost))
        // One step above the value of the stamp the announce is refused.
        let stricter = try Announce(packet: packet, requiredStampCost: stamp.value + 1.0 / 256)
        #expect(!stricter.isAccepted)
        #expect(stricter.stampStatus == .insufficient(value: stamp.value))
        #expect(stricter.isValid)

        // The same stamp serves every announce of the destination: new app data, new time, new signature.
        let later = try AnnounceBuilder.build(
            identity: identity, fullName: "lxmf.delivery", appData: Data("Other".utf8), stamp: stamp.stamp,
            linkCost: 0, emitted: now.addingTimeInterval(60), pathResponse: true
        )
        let laterAnnounce = try parse(later, cost: cost)
        #expect(laterAnnounce.isAccepted)
        #expect(laterAnnounce.stampValue == stamp.value)
        #expect(laterAnnounce.displayName == "Other")
        #expect(laterAnnounce.destinationStamp?.linkCost == 0)
        #expect(try Packet(raw: later).context == AnnounceBuilder.pathResponseContext)

        // The stamp of one destination is worthless for another destination of the same identity.
        let other = try AnnounceBuilder.build(identity: identity, fullName: "nomadnetwork.node", appData: Data("Node".utf8), stamp: stamp.stamp)
        let otherAnnounce = try parse(other, cost: cost)
        #expect(otherAnnounce.isValid)
        #expect(otherAnnounce.aspect == .nomadNetworkNode)
        #expect(otherAnnounce.isAccepted == Stamp.isValid(
            stamp: stamp.stamp, cost: cost, material: AnnounceBuilder.stampMaterial(identity: identity, fullName: "nomadnetwork.node")
        ))

        // Without a stamp the announce is valid but no node that enforces stamps takes it.
        let bare = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", appData: appData, stamp: nil)
        let bareAnnounce = try parse(bare, cost: cost)
        #expect(bareAnnounce.isValid)
        #expect(bareAnnounce.stampStatus == .missing)
        #expect(!bareAnnounce.isAccepted)
        #expect(!bareAnnounce.isAcceptedByDefaultNode)
        #expect(bareAnnounce.displayName == "Zoë 🛰")
        let empty = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: nil)
        #expect(empty.count == 167)
        #expect(try parse(empty, cost: 0).isValid)
    }

    @Test("A deliberately weakened stamp is refused although the signature is valid")
    func weakenedStamp() throws {
        let identity = try fixtureIdentity()
        let material = AnnounceBuilder.stampMaterial(identity: identity, fullName: "lxmf.delivery")
        let cost = 11.0
        let found = try #require(Stamp.search(material: material, cost: cost, prefix: Data([0x52, 0x4E, 0x53, 0x4B, 0x69, 0x74])))
        let good = try parse(try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: found.stamp), cost: cost)
        #expect(good.isAccepted)

        // The candidate right before the stamp in the search order does not satisfy the cost.
        var weak = found.stamp
        weak[weak.count - 1] = weak[weak.count - 1] &- 1
        #expect(found.rounds > 1 || weak.last == 0xFF)
        #expect(!Stamp.isValid(stamp: weak, cost: cost, material: material))
        let bad = try parse(try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: weak), cost: cost)
        #expect(bad.isValid)
        #expect(!bad.isAccepted)
        #expect(!bad.isAcceptedByDefaultNode)
        #expect(bad.stampStatus == .insufficient(value: Stamp.value(material: material, stamp: weak)))
        #expect(bad.destinationStamp?.stamp == weak)
    }

    @Test("The announce builder refuses arguments it cannot encode")
    func builderErrors() throws {
        let identity = try fixtureIdentity()
        let stamp = Data(count: Stamp.length)
        #expect(throws: AnnounceBuilder.BuildError.invalidName) {
            _ = try AnnounceBuilder.build(identity: identity, fullName: "", stamp: stamp)
        }
        for length in [0, 13, 15, 32] {
            #expect(throws: AnnounceBuilder.BuildError.invalidStamp) {
                _ = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: Data(count: length))
            }
            #expect(AnnounceBuilder.stampTrailer(stamp: Data(count: length)) == nil)
        }
        #expect(throws: AnnounceBuilder.BuildError.invalidRandomPrefix) {
            _ = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: stamp, randomPrefix: Data(count: 4))
        }
        // 19 bytes of header, 148 of fixed payload, 18 of trailer: 299 bytes of app data still fit in 484.
        let largest = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", appData: Data(count: 299), stamp: stamp)
        #expect(largest.count == AnnounceBuilder.maximumPacketLength)
        #expect(throws: AnnounceBuilder.BuildError.tooLarge(485)) {
            _ = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", appData: Data(count: 300), stamp: stamp)
        }
        // Emission times outside the 40 bits of the field are clamped.
        let early = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: nil, emitted: Date(timeIntervalSince1970: -5))
        #expect(try parse(early, cost: 0).emittedAt == nil)
        let late = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", stamp: nil, emitted: .distantFuture)
        #expect(try parse(late, cost: 0).isValid)
        // A slice with a non-zero start index is accepted as a stamp and as app data.
        let sliced = try AnnounceBuilder.build(
            identity: identity, fullName: "lxmf.delivery", appData: offsetSlice(Data("Name".utf8)), stamp: offsetSlice(stamp)
        )
        #expect(try parse(sliced, cost: 0).displayName == "Name")
    }

    // MARK: - Path requests

    @Test("Path requests are parsed and their stamps judged like the reference")
    func pathRequests() throws {
        let fixture = try StampFixture.load()
        #expect(fixture.pathRequests.count >= 10)
        var stamped = 0
        for vector in fixture.pathRequests {
            let name = vector.name
            let packet = try Packet(raw: try bytes(vector.raw))
            #expect(packet.destinationHash == PathRequest.controlDestinationHash, "destination of \(name)")
            #expect(packet.packetType == .data)
            #expect(packet.destinationType == .plain)
            #expect(packet.data == (try bytes(vector.data)))
            let request = PathRequest(data: packet.data)
            guard let expected = vector.parsed else {
                #expect(request == nil, "\(name) is refused")
                continue
            }
            let parsed = try #require(request, "\(name) is parsed")
            #expect(parsed.destinationHash.hex == expected.destinationHash, "destination hash of \(name)")
            #expect(parsed.transportID?.hex == expected.transportId, "transport id of \(name)")
            #expect(parsed.tag.hex == expected.tag, "tag of \(name)")
            #expect(parsed.extensionFlags.map(Int.init) == expected.extFlags, "flags of \(name)")
            #expect(parsed.stamp?.hex == expected.stamp, "stamp of \(name)")
            #expect(parsed.stampValue == expected.stampValue, "stamp value of \(name)")
            #expect(parsed.isAcceptedByDefaultNode == expected.acceptedByDefault, "default verdict of \(name)")
            #expect(parsed.stampSatisfies() == expected.acceptedByDefault)
            for cost in expected.checks.validAt {
                #expect(parsed.stampSatisfies(cost: cost), "\(name) satisfies \(cost)")
            }
            for cost in expected.checks.invalidAt {
                #expect(!parsed.stampSatisfies(cost: cost), "\(name) does not satisfy \(cost)")
            }
            #expect(PathRequest(data: offsetSlice(packet.data)) == parsed)

            // A stamped request with zero flags is rebuilt byte for byte.
            if let stamp = parsed.stamp, let transportID = parsed.transportID, parsed.extensionFlags == 0 {
                stamped += 1
                let rebuilt = PathRequest.packet(
                    destinationHash: parsed.destinationHash, transportID: transportID, tag: parsed.tag, stamp: stamp
                )
                #expect(rebuilt == packet.raw, "rebuilt packet of \(name)")
                #expect(PathRequest.stampMaterial(destinationHash: parsed.destinationHash, tag: parsed.tag) == parsed.stampMaterial)
            }
        }
        #expect(stamped >= 5)
        #expect(fixture.pathRequests.contains { $0.parsed?.acceptedByDefault == true })
        #expect(fixture.pathRequests.contains { $0.parsed?.stamp != nil && $0.parsed?.acceptedByDefault == false })
        #expect(fixture.pathRequests.contains { $0.parsed == nil })
    }

    @Test("A path request stamped from scratch is one a default node processes")
    func builtPathRequest() async throws {
        var generator = SeededGenerator(seed: 0x5041_5448)
        let destinationHash = generator.data(count: 16)
        let transportID = generator.data(count: 16)
        let tag = generator.data(count: 16)
        let stamp = try await PathRequest.generateStamp(destinationHash: destinationHash, tag: tag)
        #expect(stamp.value >= Stamp.quantize(Stamp.defaultPathRequestValue))
        let raw = try #require(PathRequest.packet(destinationHash: destinationHash, transportID: transportID, tag: tag, stamp: stamp.stamp))
        #expect(raw.count == 19 + PathRequest.stampedLength)
        let request = try #require(PathRequest(data: try Packet(raw: raw).data))
        #expect(request.destinationHash == destinationHash)
        #expect(request.transportID == transportID)
        #expect(request.tag == tag)
        #expect(request.extensionFlags == 0)
        #expect(request.stamp == stamp.stamp)
        #expect(request.stampValue == stamp.value)
        #expect(request.isAcceptedByDefaultNode)

        // The stamp is bound to the destination and to the tag.
        let otherTag = try #require(PathRequest(data: destinationHash + transportID + generator.data(count: 16)
            + Data([0xC1, 0x00]) + stamp.stamp))
        #expect(otherTag.stampSatisfies() == Stamp.isValid(stamp: stamp.stamp, cost: 15.8, material: otherTag.stampMaterial))

        // Arguments of the wrong length give nothing.
        #expect(PathRequest.packet(destinationHash: Data(count: 15), transportID: transportID, tag: tag, stamp: stamp.stamp) == nil)
        #expect(PathRequest.packet(destinationHash: destinationHash, transportID: Data(count: 17), tag: tag, stamp: stamp.stamp) == nil)
        #expect(PathRequest.packet(destinationHash: destinationHash, transportID: transportID, tag: Data(), stamp: stamp.stamp) == nil)
        #expect(PathRequest.packet(destinationHash: destinationHash, transportID: transportID, tag: tag, stamp: Data(count: 13)) == nil)
    }

    @Test("Path request payloads of any length and content never trap")
    func pathRequestFuzzing() {
        var generator = SeededGenerator(seed: 0x4655_5A5A)
        for length in 0 ... 100 {
            for _ in 0 ..< 4 {
                var data = generator.data(count: length)
                if length == 64, generator.next() % 2 == 0 {
                    data[48] = 0xC1
                }
                let request = PathRequest(data: offsetSlice(data))
                #expect((request != nil) == [32, 48, 64].contains(length))
                if let request {
                    _ = request.stampValue
                    _ = request.isAcceptedByDefaultNode
                    #expect(request.stampSatisfies(cost: 0) == (request.stamp != nil))
                }
            }
        }
    }
}
