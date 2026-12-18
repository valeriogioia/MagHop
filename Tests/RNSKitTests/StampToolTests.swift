// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Testing
@testable import RNSKit

/// Jobs that run only on request, because they generate stamps at the real
/// network cost. Each one is enabled by an environment variable.
///
/// Cross-validation, Swift to Python: build announces and path requests here,
/// then let the reference implementation judge them.
///
///     RNSKIT_STAMP_EXPORT=/tmp/swift-announces.json swift test -Xswiftc -O --filter StampToolTests
///     tools/.venv/bin/python tools/validate_swift_announces.py /tmp/swift-announces.json
///
/// Benchmark of stamp generation, with the number of runs per cost:
///
///     RNSKIT_STAMP_BENCH=31 swift test -Xswiftc -O --filter StampToolTests
///
/// `-Xswiftc -O` rather than `-c release`: the tests use `@testable import`,
/// which a release build of the library does not allow. Without optimisation
/// the search is many times slower and these jobs take minutes.
@Suite("Stamp tools", .serialized)
struct StampToolTests {
    /// Where to write the announces for the reference, when requested.
    static let exportPath = ProcessInfo.processInfo.environment["RNSKIT_STAMP_EXPORT"]
    /// Number of benchmark runs per cost, when requested.
    static let benchmarkRuns = ProcessInfo.processInfo.environment["RNSKIT_STAMP_BENCH"].flatMap { Int($0) }

    /// One announce handed to the reference, with what this library expects it to answer.
    struct ExportedAnnounce: Encodable {
        let name: String
        let raw: String
        let fullName: String
        let privateKey: String
        let publicKey: String
        let identityHash: String
        let destinationHash: String
        let displayName: String?
        let lxmfStampCost: Double?
        let stamp: String?
        let stampValue: Double?
        let targetValue: Double?
        let linkCost: Double?
        let emitted: Int
        let signatureValid: Bool
        /// Verdict of this library for a node with default settings (cost 23.5).
        let acceptedByDefault: Bool
        /// Verdict of this library for a node that requires a cost of 25.
        let acceptedAtHigherCost: Bool
        /// "valid", "invalid_stamp", "no_stamp", or "invalid" for a bad signature.
        let signal: String
        /// True for the one announce per destination that a transport instance should take a path from.
        let primary: Bool
        let generationSeconds: Double?
        let generationRounds: UInt64?
    }

    /// One path request handed to the reference.
    struct ExportedPathRequest: Encodable {
        let name: String
        let raw: String
        let destinationHash: String
        let transportId: String
        let tag: String
        let stamp: String
        let stampValue: Double
        let acceptedByDefault: Bool
    }

    /// A message signed here, for the reference to verify.
    struct ExportedSignature: Encodable {
        let privateKey: String
        let publicKey: String
        let message: String
        let signature: String
    }

    struct Export: Encodable {
        let generator: String
        let cores: Int
        let announces: [ExportedAnnounce]
        let pathRequests: [ExportedPathRequest]
        let signatures: [ExportedSignature]
    }

    /// Describes an announce for the reference, with the verdicts of this library.
    private func describe(
        name: String,
        raw: Data,
        identity: Identity,
        fullName: String,
        displayName: String?,
        lxmfStampCost: Double? = nil,
        targetValue: Double? = nil,
        linkCost: Double? = nil,
        primary: Bool = false,
        generation: (seconds: Double, rounds: UInt64)? = nil
    ) throws -> ExportedAnnounce {
        let announce = try Announce(packet: try Packet(raw: raw))
        let signal: String
        if !announce.isValid {
            signal = "invalid"
        } else {
            switch announce.stampStatus {
            case .valid: signal = "valid"
            case .insufficient: signal = "invalid_stamp"
            case .missing: signal = "no_stamp"
            }
        }
        return ExportedAnnounce(
            name: name,
            raw: raw.hex,
            fullName: fullName,
            privateKey: identity.privateKey.hex,
            publicKey: identity.publicKey.hex,
            identityHash: identity.hash.hex,
            destinationHash: identity.destinationHash(fullName: fullName).hex,
            displayName: displayName,
            lxmfStampCost: lxmfStampCost,
            stamp: announce.destinationStamp?.stamp.hex,
            stampValue: announce.stampValue,
            targetValue: targetValue,
            linkCost: linkCost,
            emitted: Int(announce.emittedAt?.timeIntervalSince1970 ?? 0),
            signatureValid: announce.isValid,
            acceptedByDefault: announce.isAcceptedByDefaultNode,
            acceptedAtHigherCost: announce.isValid && announce.stampSatisfies(cost: 25),
            signal: signal,
            primary: primary,
            generationSeconds: generation?.seconds,
            generationRounds: generation?.rounds
        )
    }

    @Test(
        "Export announces and path requests built by this library for the reference to judge",
        .enabled(if: exportPath != nil),
        .timeLimit(.minutes(20))
    )
    func exportForReference() async throws {
        let path = try #require(Self.exportPath)
        var announces: [ExportedAnnounce] = []
        var signatures: [ExportedSignature] = []

        // Throwaway identities. Their private keys are exported so that the
        // reference can load them and derive the same public keys and hashes.
        let plans: [(label: String, target: Double, displayName: String?, lxmfCost: Double?, linkCost: Double)] = [
            ("alice", 23.5, "Alice (Swift)", nil, 12.5),
            ("zoe", 23.5, "Zoë Åström 𝛑 测试", 8, 12.5),
            ("carol", 23.5, "Carol", 12.5, 0),
            ("dave", 25.0, "Dave (Swift, 25)", nil, 12.5),
            ("erin", 25.0, "Érin §", 16, 12.5),
            ("frank", 25.0, nil, nil, 40),
        ]
        for (index, plan) in plans.enumerated() {
            let identity = Identity()
            let fullName = "lxmf.delivery"
            var generated: Stamp.SearchResult?
            let seconds = try await secondsTaken {
                generated = try await AnnounceBuilder.generateStamp(identity: identity, fullName: fullName, value: plan.target)
            }
            let stamp = try #require(generated)
            let appData = AnnounceBuilder.lxmfDeliveryAppData(displayName: plan.displayName, stampCost: plan.lxmfCost)
            let raw = try AnnounceBuilder.build(
                identity: identity, fullName: fullName, appData: appData, stamp: stamp.stamp, linkCost: plan.linkCost
            )
            let primary = try describe(
                name: "\(plan.label)_stamped_\(plan.target)", raw: raw, identity: identity, fullName: fullName,
                displayName: plan.displayName, lxmfStampCost: plan.lxmfCost, targetValue: plan.target,
                linkCost: plan.linkCost, primary: true, generation: (seconds, stamp.rounds)
            )
            #expect(primary.signal == "valid")
            #expect(primary.acceptedByDefault)
            announces.append(primary)

            // The same announce with one bit of the stamp flipped, signed again:
            // a valid signature over a stamp that is worth nothing.
            var weakStamp = stamp.stamp
            weakStamp[index % weakStamp.count] ^= 0x10
            let weak = try AnnounceBuilder.build(
                identity: identity, fullName: fullName, appData: appData, stamp: weakStamp, linkCost: plan.linkCost
            )
            announces.append(try describe(
                name: "\(plan.label)_weakened_stamp", raw: weak, identity: identity, fullName: fullName,
                displayName: plan.displayName, lxmfStampCost: plan.lxmfCost, linkCost: plan.linkCost
            ))

            if index == 0 {
                // No stamp at all, as Reticulum before 1.6 announces.
                let bare = try AnnounceBuilder.build(identity: identity, fullName: fullName, appData: appData, stamp: nil)
                announces.append(try describe(
                    name: "\(plan.label)_unstamped", raw: bare, identity: identity, fullName: fullName,
                    displayName: plan.displayName
                ))
                // A good stamp under a signature that does not verify.
                var forged = raw
                forged[19 + 84 + 7] ^= 0x01
                announces.append(try describe(
                    name: "\(plan.label)_bad_signature", raw: forged, identity: identity, fullName: fullName,
                    displayName: plan.displayName, lxmfStampCost: plan.lxmfCost, linkCost: plan.linkCost
                ))
                // The stamp of lxmf.delivery under an announce of another destination of the same identity.
                let misplaced = try AnnounceBuilder.build(
                    identity: identity, fullName: "nomadnetwork.node", appData: Data("Misplaced".utf8), stamp: stamp.stamp
                )
                announces.append(try describe(
                    name: "\(plan.label)_stamp_of_other_destination", raw: misplaced, identity: identity,
                    fullName: "nomadnetwork.node", displayName: "Misplaced", linkCost: 12.5
                ))
            }
            if index == 3 {
                // A second destination of the same identity needs a stamp of its own.
                let nodeName = "nomadnetwork.node"
                let nodeStamp = try await AnnounceBuilder.generateStamp(identity: identity, fullName: nodeName, value: 25)
                let node = try AnnounceBuilder.build(
                    identity: identity, fullName: nodeName, appData: Data("Swift Nøde".utf8), stamp: nodeStamp.stamp
                )
                announces.append(try describe(
                    name: "\(plan.label)_nomadnetwork_node", raw: node, identity: identity, fullName: nodeName,
                    displayName: "Swift Nøde", targetValue: 25, linkCost: 12.5, primary: true
                ))
                // The lxmf.delivery announce again, as a path response.
                let response = try AnnounceBuilder.build(
                    identity: identity, fullName: fullName, appData: appData, stamp: stamp.stamp, pathResponse: true
                )
                announces.append(try describe(
                    name: "\(plan.label)_path_response", raw: response, identity: identity, fullName: fullName,
                    displayName: plan.displayName, lxmfStampCost: plan.lxmfCost, targetValue: plan.target, linkCost: 12.5
                ))
            }

            let message = Data("signed by RNSKit, identity \(index) ß".utf8)
            signatures.append(ExportedSignature(
                privateKey: identity.privateKey.hex, publicKey: identity.publicKey.hex,
                message: message.hex, signature: try identity.sign(message).hex
            ))
        }

        var pathRequests: [ExportedPathRequest] = []
        var random = SystemRandomNumberGenerator()
        for index in 0 ..< 4 {
            let destinationHash = Data((0 ..< 16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
            let transportID = Data((0 ..< 16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
            let tag = Data((0 ..< 16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
            let stamp = try await PathRequest.generateStamp(destinationHash: destinationHash, tag: tag)
            for weakened in [false, true] {
                var stampBytes = stamp.stamp
                if weakened {
                    stampBytes[index] ^= 0x04
                }
                let raw = try #require(PathRequest.packet(
                    destinationHash: destinationHash, transportID: transportID, tag: tag, stamp: stampBytes
                ))
                let request = try #require(PathRequest(data: try Packet(raw: raw).data))
                pathRequests.append(ExportedPathRequest(
                    name: "path_request_\(index)\(weakened ? "_weakened" : "")",
                    raw: raw.hex,
                    destinationHash: destinationHash.hex,
                    transportId: transportID.hex,
                    tag: tag.hex,
                    stamp: stampBytes.hex,
                    stampValue: try #require(request.stampValue),
                    acceptedByDefault: request.isAcceptedByDefaultNode
                ))
            }
        }

        let export = Export(
            generator: "RNSKit StampToolTests.exportForReference",
            cores: ProcessInfo.processInfo.activeProcessorCount,
            announces: announces,
            pathRequests: pathRequests,
            signatures: signatures
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(export).write(to: URL(fileURLWithPath: path))
        print("Wrote \(announces.count) announces and \(pathRequests.count) path requests to \(path)")
    }

    /// Median of a list of numbers.
    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    @Test("Benchmark stamp generation", .enabled(if: benchmarkRuns != nil), .timeLimit(.minutes(60)))
    func benchmark() async throws {
        let runs = max(try #require(Self.benchmarkRuns), 1)
        let cores = ProcessInfo.processInfo.activeProcessorCount
        var generator = SeededGenerator(seed: 0x42_454E_4348)
        print("stamp benchmark: \(cores) active cores, SHA-256 instructions \(SHA256Core.isAccelerated ? "used" : "not used")")

        // Raw speed of one thread, on the layout of an announce (90 bytes of material, 14-byte stamp).
        let material = generator.data(count: 90)
        let plan = SearchPlan(material: material, prefix: generator.data(count: 6), target: Stamp.Target(cost: 100))
        for (label, portable, count) in [("plain Swift", true, UInt64(4_000_000)), ("SHA-256 instructions", false, UInt64(40_000_000))] {
            guard portable || SHA256Core.isAccelerated else { continue }
            var best = Double.infinity
            for _ in 0 ..< 3 {
                let seconds = await secondsTaken {
                    #expect(plan.run(from: 0, count: count, portable: portable) == nil)
                }
                best = min(best, seconds)
            }
            print(String(format: "single thread, %@: %.2f Mh/s (%.1f ns per hash)", label, Double(count) / best / 1e6, best / Double(count) * 1e9))
        }

        let settings: [(cost: Double, priority: TaskPriority?, workers: Int?, label: String)] = [
            (23.5, nil, nil, "all cores"),
            (25.0, nil, nil, "all cores"),
            (25.0, nil, 1, "1 worker"),
            (25.0, .background, nil, "all cores, background priority"),
            (25.0, .background, 1, "1 worker, background priority"),
        ]
        for setting in settings {
            var seconds: [Double] = []
            var rounds: [Double] = []
            for _ in 0 ..< runs {
                let runMaterial = generator.data(count: 90)
                var result: Stamp.SearchResult?
                let elapsed = try await secondsTaken {
                    result = try await Stamp.generate(
                        material: runMaterial, cost: setting.cost, workerCount: setting.workers, priority: setting.priority
                    )
                }
                let found = try #require(result)
                #expect(Stamp.isValid(stamp: found.stamp, cost: setting.cost, material: runMaterial))
                seconds.append(elapsed)
                rounds.append(Double(found.rounds))
            }
            let totalSeconds = seconds.reduce(0, +)
            let rate = rounds.reduce(0, +) / totalSeconds
            let workers = Double(setting.workers ?? cores)
            print(String(
                format: "cost %.1f, %@: %d runs, median %.3f s, min %.3f s, max %.3f s, mean %.3f s, "
                    + "%.1f Mh/s in total, %.1f Mh/s per worker, mean rounds %.1f M (expected %.1f M)",
                setting.cost, setting.label, runs, median(seconds), seconds.min() ?? .nan, seconds.max() ?? .nan,
                totalSeconds / Double(runs), rate / 1e6, rate / workers / 1e6,
                rounds.reduce(0, +) / Double(runs) / 1e6, pow(2, setting.cost) / 1e6
            ))
        }
    }
}
