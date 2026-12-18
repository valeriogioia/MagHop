// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

/// Jobs that run only on request, because they generate propagation stamps at
/// the costs real nodes ask for. Each one is enabled by an environment variable.
///
/// Cross-validation, Swift to Python: build deposits here, then let the
/// reference check them as a propagation node and the recipient would.
///
///     RNSKIT_PN_EXPORT=/tmp/swift-deposits.json swift test -Xswiftc -O --filter PropagationToolTests
///     tools/.venv/bin/python tools/gen_propagation_vectors.py --validate /tmp/swift-deposits.json
///
/// Benchmark of propagation stamp generation, with the number of runs per cost:
///
///     RNSKIT_PN_STAMP_BENCH=20 swift test -Xswiftc -O --filter PropagationToolTests
@Suite("Propagation tools", .serialized)
struct PropagationToolTests {
    /// Where to write the deposits for the reference, when requested.
    static let exportPath = ProcessInfo.processInfo.environment["RNSKIT_PN_EXPORT"]
    /// Number of benchmark runs per cost, when requested.
    static let benchmarkRuns = ProcessInfo.processInfo.environment["RNSKIT_PN_STAMP_BENCH"].flatMap { Int($0) }

    /// One deposit handed to the reference.
    struct ExportedDeposit: Encodable {
        let name: String
        let container: String
        let transientId: String
        let nodeStampCost: Double
        let nodeFlexibility: Double
        let recipientPrivateKey: String
        let ratchetPrivateKey: String?
        let senderPublicKey: String
        let messageHash: String
        let content: String
        let messageStampCost: Double?
        let stampValue: Double
        let generationSeconds: Double
    }

    struct Export: Encodable {
        let generator: String
        let deposits: [ExportedDeposit]
    }

    /// Node information for a cost and flexibility, as LXMF 1.3.2 announces it.
    static func node(cost: Double, flexibility: Double) throws -> LXMFPropagationNodeInfo {
        try LXMFPropagationNodeInfo(appData: try MsgPack.encode(.array([
            .bool(false), .int(1_796_900_000), .bool(true), .int(256), .int(10240),
            .array([.int(Int64(cost.rounded(.up))), .int(Int64(flexibility.rounded(.up))), .int(24)]),
            .map([MsgPackPair(key: .int(0xFE), value: .string("lxmd")), MsgPackPair(key: .int(0), value: .string("1.3.2"))]),
            .array([.double(cost), .double(flexibility), .double(23.2)]),
        ])))
    }

    @Test("Export deposits built here for the reference", .enabled(if: exportPath != nil))
    func exportDeposits() async throws {
        let path = try #require(Self.exportPath)
        let sender = Identity()
        let cases: [(name: String, content: String, cost: Double, flexibility: Double, ratchet: Bool, messageCost: Double?)] = [
            ("default_cost", "Deposited by RNSKit at the default node cost.", 22.5, 3, false, nil),
            ("integer_cost_16", "Deposited at cost 16.", 16, 3, false, nil),
            ("ratchet_fractional", "Encrypted to a ratchet, fractional cost.", 18.75, 0.5, true, nil),
            ("message_stamp", "With a message stamp for the recipient.", 17, 0, false, 8),
            ("large_resource", String(repeating: "Propagated as a resource. ", count: 120), 15, 1, false, nil),
        ]
        var deposits: [ExportedDeposit] = []
        for entry in cases {
            let recipientIdentity = Identity()
            let ratchetPrivate = entry.ratchet ? Curve25519.KeyAgreement.PrivateKey() : nil
            let recipient = LXMFRecipient(
                destinationHash: recipientIdentity.destinationHash(for: .lxmfDelivery), publicKey: recipientIdentity.publicKey,
                ratchet: ratchetPrivate?.publicKey.rawRepresentation, stampCost: entry.messageCost, displayName: nil,
                pathHops: 1, receivedFrom: recipientIdentity.destinationHash(for: .lxmfDelivery)
            )
            let message = LXMFMessage(
                destinationHash: recipient.destinationHash, sourceHash: sender.destinationHash(for: .lxmfDelivery),
                content: entry.content
            )
            var messageStamp: Data?
            if let cost = entry.messageCost {
                messageStamp = try await LXMFMessage.generateStamp(messageID: try message.hash(), cost: cost).stamp
            }
            let node = try Self.node(cost: entry.cost, flexibility: entry.flexibility)
            let start = Date()
            let deposit = try await LXMFPropagationDeposit.prepare(
                message: message, signer: sender, recipient: recipient, messageStamp: messageStamp, node: node
            )
            let seconds = Date().timeIntervalSince(start)
            deposits.append(ExportedDeposit(
                name: entry.name,
                container: deposit.container.hex,
                transientId: deposit.transientID.hex,
                nodeStampCost: entry.cost,
                nodeFlexibility: entry.flexibility,
                recipientPrivateKey: recipientIdentity.privateKey.hex,
                ratchetPrivateKey: ratchetPrivate?.rawRepresentation.hex,
                senderPublicKey: sender.publicKey.hex,
                messageHash: try message.hash().hex,
                content: entry.content,
                messageStampCost: entry.messageCost,
                stampValue: deposit.stampValue,
                generationSeconds: seconds
            ))
            print("PN-EXPORT \(entry.name): cost \(entry.cost), value \(deposit.stampValue), "
                + "\(deposit.container.count) bytes as \(deposit.representation), \(String(format: "%.3f", seconds)) s")
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Export(generator: "PropagationToolTests", deposits: deposits)).write(to: URL(fileURLWithPath: path))
    }

    @Test("Benchmark propagation stamp generation", .enabled(if: benchmarkRuns != nil))
    func benchmark() async throws {
        let runs = max(Self.benchmarkRuns ?? 1, 1)
        let cores = ProcessInfo.processInfo.activeProcessorCount
        for (workers, costs) in [(cores, [13.0, 16, 18, 20, 22.5, 24, 26]), (1, [13.0, 16, 18, 20])] {
            for cost in costs {
                var seconds: [Double] = []
                var rounds: UInt64 = 0
                for run in 0 ..< runs {
                    let transientID = RNSHash.full(Data("benchmark \(cost) \(run) \(UUID())".utf8))
                    let start = Date()
                    let result = try await LXMFPropagationStamp.generate(transientID: transientID, cost: cost, workerCount: workers)
                    seconds.append(Date().timeIntervalSince(start))
                    rounds += result.rounds
                    #expect(result.value >= cost)
                }
                let total = seconds.reduce(0, +)
                let mean = total / Double(runs)
                let sorted = seconds.sorted()
                let median = sorted[sorted.count / 2]
                let rate = Double(rounds) / max(total, 1e-9)
                print("PN-BENCH workers=\(workers) cost=\(cost) runs=\(runs) mean=\(String(format: "%.3f", mean))s "
                    + "median=\(String(format: "%.3f", median))s max=\(String(format: "%.3f", sorted.last ?? 0))s "
                    + "rate=\(String(format: "%.1f", rate / 1e6))M hashes/s")
            }
        }
    }
}
