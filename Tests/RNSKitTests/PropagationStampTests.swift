// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("LXMF propagation stamps")
struct PropagationStampTests {
    @Test("Work block expansion matches RNS.Stamps.stamp_workblock")
    func workblockExpansion() throws {
        let fixture = try PropagationFixture.load()
        let material = try bytes(fixture.stamps.material)
        #expect(LXMFPropagationStamp.workblock(material: material, expandRounds: 0) == material)
        #expect(LXMFPropagationStamp.workblock(material: material, expandRounds: -3) == material)
        for vector in fixture.stamps.expansions {
            let workblock = LXMFPropagationStamp.workblock(material: offsetSlice(material), expandRounds: vector.rounds)
            #expect(workblock.count == vector.length, "\(vector.rounds) rounds")
            #expect(Data(workblock.prefix(64)) == (try bytes(vector.head)), "\(vector.rounds) rounds")
            #expect(Data(workblock.suffix(64)) == (try bytes(vector.tail)), "\(vector.rounds) rounds")
            #expect(RNSHash.full(workblock) == (try bytes(vector.sha256)), "\(vector.rounds) rounds")
        }
    }

    @Test("Searching in the reference order finds the reference stamps")
    func searchMatchesReference() throws {
        let fixture = try PropagationFixture.load()
        for vector in fixture.messages {
            let transientID = try bytes(vector.transientId)
            let found = try #require(Stamp.search(
                material: transientID, cost: vector.propagationCost, prefix: try bytes(vector.propagationStampPrefix)
            ))
            #expect(found.stamp == (try bytes(vector.propagationStamp)), "\(vector.name)")
            #expect(found.rounds == vector.propagationStampRounds, "\(vector.name)")
            #expect(found.value == vector.propagationStampValue, "\(vector.name)")
            #expect(LXMFPropagationStamp.value(transientID: transientID, stamp: found.stamp) == vector.propagationStampValue)
        }
    }

    @Test("Validation gives the verdicts and values of LXStamper.validate_pn_stamp")
    func validationVerdicts() throws {
        let fixture = try PropagationFixture.load()
        for vector in fixture.messages {
            let stamped = try bytes(vector.stamped)
            for check in vector.stampChecks {
                let result = LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: check.cost)
                #expect((result != nil) == check.valid, "\(vector.name) at \(check.cost)")
                #expect(result?.value == check.value, "\(vector.name) at \(check.cost)")
                if let result {
                    #expect(result.transientID == (try bytes(vector.transientId)))
                    #expect(result.lxmfData == (try bytes(vector.lxmfData)))
                    #expect(result.stamp == (try bytes(vector.propagationStamp)))
                    #expect(!result.usedLegacyWorkblock)
                }
            }
            // The node's own threshold accepts it.
            let threshold = max(0, vector.propagationCost - vector.propagationFlexibility)
            #expect(LXMFPropagationStamp.validate(stampedData: offsetSlice(stamped), minimumCost: threshold) != nil)
        }
    }

    @Test("A stamp made over the legacy work block is accepted, with its legacy value")
    func legacyWorkblock() throws {
        let fixture = try PropagationFixture.load()
        let legacy = fixture.stamps.legacy
        let stamped = try bytes(legacy.lxmfData) + (try bytes(legacy.stamp))
        let result = try #require(LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: legacy.cost))
        #expect(result.usedLegacyWorkblock)
        #expect(result.value == legacy.value)
        #expect(result.transientID == (try bytes(legacy.transientId)))
        #expect(LXMFPropagationStamp.value(transientID: result.transientID, stamp: result.stamp) == legacy.nonExpandedValue)
        #expect(LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: legacy.cost, allowLegacy: false) == nil)
        #expect((LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: legacy.value) != nil) == legacy.validAtValue)
        #expect((LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: legacy.value + 1.0 / 256) != nil) == legacy.validAboveValue)
    }

    @Test("Data too short to hold a message and a stamp is refused before validation")
    func lengthChecks() throws {
        let fixture = try PropagationFixture.load()
        for check in fixture.stamps.lengthChecks {
            let data = try bytes(check.data)
            #expect((LXMFPropagationStamp.validate(stampedData: data, minimumCost: 0) != nil) == check.validAtZero, "\(data.count) bytes")
        }
        #expect(LXMFPropagationStamp.validate(stampedData: Data(), minimumCost: 0) == nil)
    }

    @Test("Generated stamps validate at the requested cost")
    func generation() async throws {
        let transientID = RNSHash.full(Data("generation test".utf8))
        let result = try await LXMFPropagationStamp.generate(transientID: transientID, cost: 9.5, workerCount: 2)
        #expect(result.stamp.count == LXMFPropagationStamp.length)
        #expect(result.value >= 9.5)
        let stamped = Data(repeating: 0x11, count: 150)
        let stampedID = RNSHash.full(stamped)
        let stamp = try await LXMFPropagationStamp.generate(transientID: stampedID, cost: 8).stamp
        let validated = try #require(LXMFPropagationStamp.validate(stampedData: stamped + stamp, minimumCost: 8, allowLegacy: false))
        #expect(validated.transientID == stampedID)
        await #expect(throws: Stamp.GenerationError.invalidCost) {
            try await LXMFPropagationStamp.generate(transientID: transientID, cost: 101)
        }
    }
}
