// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Known aspects")
struct KnownAspectTests {
    @Test("Name hashes equal the ones the reference computes")
    func nameHashesMatchReference() throws {
        let vectors = try Vectors.load()
        #expect(Set(vectors.nameHashes.keys) == Set(KnownAspect.allCases.map(\.rawValue)))
        for aspect in KnownAspect.allCases {
            let expected = try #require(vectors.nameHashes[aspect.rawValue], "reference hash of \(aspect.rawValue)")
            #expect(aspect.nameHash.hex == expected, "name hash of \(aspect.rawValue)")
            #expect(aspect.nameHash.count == RNSHash.nameHashLength)
            #expect(RNSHash.nameHash(aspect.rawValue).hex == expected, "RNSHash.nameHash of \(aspect.rawValue)")
        }
    }

    @Test("Raw values are the full destination names")
    func rawValues() {
        #expect(KnownAspect.lxmfDelivery.rawValue == "lxmf.delivery")
        #expect(KnownAspect.lxmfPropagation.rawValue == "lxmf.propagation")
        #expect(KnownAspect.nomadNetworkNode.rawValue == "nomadnetwork.node")
        #expect(KnownAspect.lxstTelephony.rawValue == "lxst.telephony")
        #expect(KnownAspect.allCases.count == 4)
    }

    @Test("An aspect is found by the name hash of the reference")
    func lookupByNameHash() throws {
        let vectors = try Vectors.load()
        for (name, hash) in vectors.nameHashes {
            let aspect = KnownAspect(nameHash: try bytes(hash))
            #expect(aspect?.rawValue == name, "lookup of \(name)")
            #expect(KnownAspect(nameHash: offsetSlice(try bytes(hash)))?.rawValue == name, "lookup of \(name) by slice")
        }
        for aspect in KnownAspect.allCases {
            #expect(KnownAspect(nameHash: aspect.nameHash) == aspect)
        }
    }

    @Test("Name hashes are distinct")
    func nameHashesAreDistinct() {
        #expect(Set(KnownAspect.allCases.map(\.nameHash)).count == KnownAspect.allCases.count)
    }

    @Test("Unknown or malformed name hashes match no aspect")
    func unknownNameHashes() throws {
        #expect(KnownAspect(nameHash: Data()) == nil)
        #expect(KnownAspect(nameHash: Data(repeating: 0, count: 10)) == nil)
        #expect(KnownAspect(nameHash: RNSHash.nameHash("lxmf.unknown")) == nil)
        #expect(KnownAspect(nameHash: RNSHash.nameHash("LXMF.DELIVERY")) == nil)
        for aspect in KnownAspect.allCases {
            let hash = aspect.nameHash
            #expect(KnownAspect(nameHash: hash.dropLast()) == nil, "9 bytes of \(aspect.rawValue)")
            #expect(KnownAspect(nameHash: hash + Data([0x00])) == nil, "11 bytes of \(aspect.rawValue)")
            #expect(KnownAspect(nameHash: flipping(hash, at: 9)) == nil, "one bit off \(aspect.rawValue)")
            // The full SHA-256 is not a name hash.
            #expect(KnownAspect(nameHash: RNSHash.full(Data(aspect.rawValue.utf8))) == nil)
        }
    }

    @Test("Announces of the reference are attributed to the right aspect")
    func announceAspects() throws {
        let vectors = try Vectors.load()
        var seen = Set<String>()
        for vector in vectors.announces {
            #expect(KnownAspect(nameHash: try bytes(vector.nameHash))?.rawValue == vector.aspect, "aspect of \(vector.name)")
            seen.insert(vector.aspect)
        }
        #expect(seen == Set(KnownAspect.allCases.map(\.rawValue)), "the vectors cover every known aspect")
    }
}
