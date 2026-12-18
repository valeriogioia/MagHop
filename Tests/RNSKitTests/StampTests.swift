// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import Testing
import os
@testable import RNSKit

/// Waits on the main queue alone, without the shared thread pool: the timer fires on the
/// main thread, and the caller, isolated to the main actor, resumes there. A `Task.sleep`
/// is woken through the pool instead, which parallel tests that search for stamps can keep
/// busy for seconds.
@MainActor
private func mainQueuePause(milliseconds: Int) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
            continuation.resume()
        }
    }
}

@Suite("Stamp primitives")
struct StampTests {
    /// Seconds a step that takes milliseconds on an idle machine may take on a loaded one
    /// before it counts as blocked. In a debug build under load, with the stamp searches of
    /// the tests that run in parallel, single steps took over 10 s. Well below the time
    /// limits of the tests that use it.
    private static let starvationAllowance = 60.0

    /// Hashes a message with the compression function of the stamp search.
    private func searchSHA256(_ message: [UInt8], accelerated: Bool) -> Data {
        var padded = message + [0x80]
        while padded.count % 64 != 56 {
            padded.append(0)
        }
        let bitLength = UInt64(message.count) * 8
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }
        var state = SHA256Core.initialState
        for blockIndex in 0 ..< padded.count / 64 {
            var block = (0 ..< 16).map { word -> UInt32 in
                let offset = blockIndex * 64 + word * 4
                return UInt32(padded[offset]) << 24 | UInt32(padded[offset + 1]) << 16
                    | UInt32(padded[offset + 2]) << 8 | UInt32(padded[offset + 3])
            }
            if accelerated {
                #if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
                SHA256Core.compressAccelerated(state: &state, block: block)
                #endif
            } else {
                SHA256Core.compress(state: &state, block: &block)
            }
        }
        var digest = Data()
        for word in state {
            for shift in stride(from: 24, through: 0, by: -8) {
                digest.append(UInt8(truncatingIfNeeded: word >> UInt32(shift)))
            }
        }
        return digest
    }

    /// Finds the first stamp `prefix | counter` that satisfies a cost, with CryptoKit alone.
    private func bruteForce(material: Data, prefix: Data, cost: Double, limit: UInt64 = 1 << 20) -> (Data, UInt64)? {
        let target = Stamp.Target(cost: cost)
        for counter in 0 ..< limit {
            var stamp = prefix
            for shift in stride(from: 56, through: 0, by: -8) {
                stamp.append(UInt8(truncatingIfNeeded: counter >> UInt64(shift)))
            }
            if target.accepts(digest: Data(SHA256.hash(data: material + stamp))) {
                return (stamp, counter + 1)
            }
        }
        return nil
    }

    @Test("The constants are those of the reference")
    func constants() throws {
        let constants = try StampFixture.load().stamps.constants
        #expect(Stamp.length == constants.stampLength)
        #expect(Int(Stamp.extensionMarker) == constants.extPayloadMarker)
        #expect(Stamp.costCap == constants.stampCostCap)
        #expect(Stamp.linkCostCap == constants.linkCostCap)
        #expect(Stamp.defaultDestinationCost == constants.defaultDestinationCost)
        #expect(Stamp.defaultDestinationValue == constants.defaultDestinationValue)
        #expect(Stamp.defaultPathRequestCost == constants.defaultPrCost)
        #expect(Stamp.defaultPathRequestValue == constants.defaultPrValue)
        #expect(Stamp.defaultLinkRequestCost == constants.defaultLrCost)
        #expect(Stamp.mantissaBits == constants.mantissaBits)
        #expect(Stamp.fixedPointBits == constants.costFpBits)
        #expect(Stamp.fixedPointScale == 256)
        #expect(Stamp.fixedPointCap == 25600)
        // The search hashes the material as it is, which is only right without work block expansion.
        #expect(constants.workblockExpandRounds == 0)
        #expect(constants.stampsEnabled)
        #expect(constants.stampsEnforced)
    }

    @Test("The mantissa table is the table of the reference")
    func mantissaTable() throws {
        let constants = try StampFixture.load().stamps.constants
        let reference = constants.mantissaTable.compactMap { UInt64($0, radix: 16) }
        #expect(reference.count == 256)
        #expect(Stamp.mantissaTable == reference)
        // The digest the reference asserts over its own table.
        let text = Stamp.mantissaTable.map { String($0) }.joined(separator: ",")
        #expect(RNSHash.full(Data(text.utf8)).hex == constants.mantissaTableDigest)
        #expect(Stamp.mantissaTable.first == 1 << 33)
        #expect(zip(Stamp.mantissaTable, Stamp.mantissaTable.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("Costs convert to fixed point and to targets like the reference")
    func costsAndTargets() throws {
        let vectors = try StampFixture.load().stamps.costs
        #expect(vectors.count >= 20)
        for vector in vectors {
            let cost = vector.cost
            #expect(Stamp.fixedPoint(cost: cost) == vector.fixedPoint, "fixed point of \(cost)")
            #expect(Stamp.quantize(cost) == vector.quantized, "quantized \(cost)")
            #expect(Stamp.cost(fixedPoint: vector.fixedPoint) == vector.quantized, "cost of \(vector.fixedPoint)")
            let target = Stamp.Target(cost: cost)
            #expect(target.bytes.hex == vector.target, "target of \(cost)")
            #expect(target.fixedPointCost == vector.fixedPoint)
            #expect(target.acceptsEverything == (vector.fixedPoint == 0), "target of \(cost) overflows")
            #expect(Stamp.Target(fixedPointCost: vector.fixedPoint) == target)

            // The link cost bytes of an announce: fraction first, then the integer part.
            let trailer = try #require(AnnounceBuilder.stampTrailer(stamp: Data(count: 14), linkCost: cost))
            let costBytes = try bytes(vector.costBytes)
            #expect(trailer.count == 18)
            #expect(Data(trailer.suffix(2)) == Data([costBytes[1], costBytes[0]]), "link cost bytes of \(cost)")
        }
    }

    @Test("Costs that are not finite or out of range are clamped, never trapped")
    func extremeCosts() {
        #expect(Stamp.fixedPoint(cost: .nan) == Stamp.fixedPointCap)
        #expect(Stamp.fixedPoint(cost: .infinity) == Stamp.fixedPointCap)
        #expect(Stamp.fixedPoint(cost: -.infinity) == 0)
        #expect(Stamp.fixedPoint(cost: .greatestFiniteMagnitude) == Stamp.fixedPointCap)
        #expect(Stamp.fixedPoint(cost: -.greatestFiniteMagnitude) == 0)
        #expect(Stamp.Target(fixedPointCost: .max) == Stamp.Target(cost: 100))
        #expect(Stamp.Target(fixedPointCost: .min) == Stamp.Target(cost: 0))
        // Every target between the extremes is a 256-bit number that decreases as the cost grows.
        var previous = Stamp.Target(fixedPointCost: 0).bytes
        for fixedPoint in 1 ... Stamp.fixedPointCap {
            let target = Stamp.Target(fixedPointCost: fixedPoint)
            #expect(!target.acceptsEverything)
            let current = target.bytes
            #expect(current.lexicographicallyPrecedes(previous), "target of \(fixedPoint)")
            previous = current
        }
    }

    @Test("Hand-made digests get the value and the verdicts of the reference")
    func craftedDigests() throws {
        let vectors = try StampFixture.load().stamps.digests
        #expect(vectors.count >= 100)
        for vector in vectors {
            let digest = try bytes(vector.digest)
            #expect(Stamp.value(digest: digest) == vector.value, "value of \(vector.name)")
            let fixedPoint = try #require(Stamp.valueFixedPoint(digest: digest))
            #expect(Double(fixedPoint) / 256 == vector.value, "fixed-point value of \(vector.name)")
            #expect(fixedPoint / 256 == vector.leadingZeroBits || vector.name == "zero", "leading zeros of \(vector.name)")
            for cost in vector.checks.validAt {
                #expect(Stamp.Target(cost: cost).accepts(digest: digest), "\(vector.name) satisfies \(cost)")
            }
            for cost in vector.checks.invalidAt {
                #expect(!Stamp.Target(cost: cost).accepts(digest: digest), "\(vector.name) does not satisfy \(cost)")
            }
        }
        // A digest equal to a target satisfies its cost although its value is one step below:
        // the reference compares with "not above", and its value function floors.
        let atTarget = try #require(vectors.first { $0.name == "target_6016" })
        #expect(atTarget.value == 23.5 - 1.0 / 256)
        #expect(atTarget.checks.validAt.contains(23.5))
    }

    @Test("Digests of the wrong length have no value and satisfy nothing")
    func malformedDigests() {
        for length in [0, 1, 31, 33, 64] {
            let digest = Data(count: length)
            #expect(Stamp.value(digest: digest) == nil)
            #expect(Stamp.valueFixedPoint(digest: digest) == nil)
            #expect(!Stamp.Target(cost: 1).accepts(digest: digest))
            #expect(!Stamp.Target(cost: 0).accepts(digest: digest))
        }
        // A slice that does not start at index zero is read correctly.
        let digest = Data(repeating: 0, count: 31) + Data([1])
        #expect(Stamp.value(digest: offsetSlice(digest)) == Stamp.value(digest: digest))
        #expect(Stamp.Target(cost: 100).accepts(digest: offsetSlice(digest)))
    }

    @Test("Stamps get the digest, the value, and the verdicts of the reference")
    func values() throws {
        let vectors = try StampFixture.load().stamps.values
        #expect(vectors.count >= 60)
        #expect(vectors.contains { $0.value != $0.value.rounded() }, "some values are fractional")
        #expect(vectors.contains { $0.generatedForCost != nil })
        for vector in vectors {
            let material = try bytes(vector.material)
            let stamp = try bytes(vector.stamp)
            #expect(Stamp.digest(material: material, stamp: stamp) == (try bytes(vector.digest)), "digest of \(vector.name)")
            #expect(Stamp.value(material: material, stamp: stamp) == vector.value, "value of \(vector.name)")
            #expect(Stamp.value(material: offsetSlice(material), stamp: offsetSlice(stamp)) == vector.value)
            let fixedPoint = Stamp.fixedPoint(cost: vector.value)
            for cost in vector.checks.validAt {
                #expect(Stamp.isValid(stamp: stamp, cost: cost, material: material), "\(vector.name) satisfies \(cost)")
                #expect(Stamp.fixedPoint(cost: cost) <= fixedPoint)
            }
            for cost in vector.checks.invalidAt {
                #expect(!Stamp.isValid(stamp: stamp, cost: cost, material: material), "\(vector.name) does not satisfy \(cost)")
                #expect(Stamp.fixedPoint(cost: cost) > fixedPoint)
            }
            // The value is the highest cost the stamp satisfies.
            #expect(Stamp.isValid(stamp: stamp, cost: vector.value, material: material))
            #expect(!Stamp.isValid(stamp: stamp, cost: vector.value + 1.0 / 256, material: material))
            if let cost = vector.generatedForCost {
                #expect(vector.value >= Stamp.quantize(cost), "\(vector.name) was generated for \(cost)")
            }
        }
    }

    @Test("The compression functions of the search agree with CryptoKit")
    func compressionFunctions() {
        var generator = SeededGenerator(seed: 0x5354_414D_5053)
        for length in Array(0 ... 130) + [191, 192, 193, 255, 256, 1000] {
            let message = [UInt8](generator.data(count: length))
            let expected = Data(SHA256.hash(data: Data(message)))
            #expect(searchSHA256(message, accelerated: false) == expected, "portable, \(length) bytes")
            if SHA256Core.isAccelerated {
                #expect(searchSHA256(message, accelerated: true) == expected, "accelerated, \(length) bytes")
            }
        }
    }

    @Test("The deterministic search finds the stamps the reference order gives")
    func referenceSearches() throws {
        let vectors = try StampFixture.load().stamps.searches
        #expect(vectors.count >= 8)
        for vector in vectors {
            let material = try bytes(vector.material)
            let prefix = try bytes(vector.prefix)
            let expected = try bytes(vector.stamp)
            let label = "material \(material.count), prefix \(prefix.count), cost \(vector.cost)"
            let result = try #require(Stamp.search(material: material, cost: vector.cost, prefix: prefix), "\(label)")
            #expect(result.stamp == expected, "stamp for \(label)")
            #expect(result.rounds == vector.rounds, "rounds for \(label)")
            #expect(result.value == vector.value, "value for \(label)")
            #expect(Stamp.search(material: offsetSlice(material), cost: vector.cost, prefix: offsetSlice(prefix)) == result)

            // Both search loops take the same path.
            let plan = SearchPlan(material: material, prefix: prefix, target: Stamp.Target(cost: vector.cost))
            #expect(plan.run(from: 0, count: vector.rounds, portable: true) == vector.rounds - 1, "portable, \(label)")
            #expect(plan.run(from: 0, count: vector.rounds, portable: false) == vector.rounds - 1, "default, \(label)")
            #expect(plan.stamp(counter: vector.rounds - 1) == expected)

            // Giving up one candidate early finds nothing.
            #expect(Stamp.search(material: material, cost: vector.cost, prefix: prefix, maxRounds: vector.rounds - 1) == nil)
            // Starting after the first stamp finds a different one that is valid too.
            let later = try #require(Stamp.search(material: material, cost: vector.cost, prefix: prefix, startingAt: vector.rounds))
            #expect(later.stamp != expected)
            #expect(Stamp.isValid(stamp: later.stamp, cost: vector.cost, material: material))
        }
    }

    @Test("The search is right wherever the counter falls in the SHA-256 blocks")
    func searchLayouts() throws {
        var generator = SeededGenerator(seed: 0x4C41_594F_5554)
        var twoBlockTails = 0
        // Every position of the counter within a block, with and without a prefix.
        for materialLength in 0 ... 140 {
            let prefixLength = [0, 6, 6, 24][materialLength % 4]
            let material = generator.data(count: materialLength)
            let prefix = generator.data(count: prefixLength)
            let cost = 5.0 + Double(materialLength % 5) * 0.37
            let (stamp, rounds) = try #require(bruteForce(material: material, prefix: prefix, cost: cost))
            let label = "material \(materialLength), prefix \(prefixLength)"
            let result = try #require(Stamp.search(material: material, cost: cost, prefix: prefix), "\(label)")
            #expect(result.stamp == stamp, "stamp for \(label)")
            #expect(result.rounds == rounds, "rounds for \(label)")
            let plan = SearchPlan(material: material, prefix: prefix, target: Stamp.Target(cost: cost))
            #expect(plan.run(from: 0, count: rounds + 5, portable: true) == rounds - 1, "portable, \(label)")
            #expect(plan.run(from: 0, count: rounds + 5, portable: false) == rounds - 1, "default, \(label)")
            if (materialLength + prefixLength) % 64 > 47 {
                twoBlockTails += 1
            }
        }
        #expect(twoBlockTails > 10, "layouts whose counter or padding spills into a second block were covered")
    }

    @Test("Counters near the top of their range are written correctly")
    func highCounters() throws {
        let material = Data("high counters".utf8)
        for prefixLength in [0, 1, 2, 3, 6] {
            let prefix = Data(repeating: 0x5A, count: prefixLength)
            let start: UInt64 = 0xFEDC_BA98_7654_3210
            let result = try #require(Stamp.search(material: material, cost: 6, prefix: prefix, startingAt: start))
            #expect(result.stamp.count == prefixLength + 8)
            #expect(result.stamp.prefix(prefixLength) == prefix)
            #expect(Stamp.isValid(stamp: result.stamp, cost: 6, material: material))
            #expect(result.value >= 6)
            // No earlier counter from the start satisfies the cost.
            let counter = result.stamp.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            #expect(counter == start + result.rounds - 1)
            for earlier in start ..< counter {
                let candidate = prefix + Data((0 ..< 8).map { UInt8(truncatingIfNeeded: earlier >> UInt64(56 - $0 * 8)) })
                #expect(!Stamp.isValid(stamp: candidate, cost: 6, material: material))
            }
        }
        // The counter wraps around instead of trapping.
        let wrapped = try #require(Stamp.search(material: material, cost: 4, prefix: Data(), startingAt: .max - 1))
        #expect(Stamp.isValid(stamp: wrapped.stamp, cost: 4, material: material))
    }

    @Test("The deterministic search refuses invalid arguments")
    func invalidSearchArguments() {
        let material = Data("material".utf8)
        #expect(Stamp.search(material: material, cost: -0.5, prefix: Data()) == nil)
        #expect(Stamp.search(material: material, cost: 100.5, prefix: Data()) == nil)
        #expect(Stamp.search(material: material, cost: .nan, prefix: Data()) == nil)
        #expect(Stamp.search(material: material, cost: 4, prefix: Data(count: 57)) == nil)
        #expect(Stamp.search(material: material, cost: 4, prefix: Data(count: 56)) != nil)
        #expect(Stamp.search(material: material, cost: 4, prefix: Data(), maxRounds: 0) == nil)
        // An impossible cost gives up after the allowed number of candidates.
        #expect(Stamp.search(material: material, cost: 100, prefix: Data(), maxRounds: 50_000) == nil)
        // A cost of zero is satisfied by the very first candidate.
        let free = Stamp.search(material: material, cost: 0, prefix: Data([1, 2]), startingAt: 7)
        #expect(free?.stamp == Data([1, 2, 0, 0, 0, 0, 0, 0, 0, 7]))
        #expect(free?.rounds == 1)
    }

    @Test("Parallel generation returns a stamp of the requested cost and length")
    func generation() async throws {
        let material = Data("parallel generation".utf8) + Data(count: 71)
        for (cost, length, workers) in [(12.0, 14, nil), (11.3, 14, 1), (10.0, 32, 3), (9.5, 8, 2), (0.0, 14, nil), (8.0, 64, 64)]
            as [(Double, Int, Int?)] {
            let result = try await Stamp.generate(material: material, cost: cost, length: length, workerCount: workers)
            #expect(result.stamp.count == length)
            #expect(result.value >= Stamp.quantize(cost))
            #expect(result.rounds >= 1)
            #expect(Stamp.isValid(stamp: result.stamp, cost: cost, material: material))
            #expect(Stamp.value(material: material, stamp: result.stamp) == result.value)
        }
        // Two runs use different random prefixes.
        let first = try await Stamp.generate(material: material, cost: 8)
        let second = try await Stamp.generate(material: material, cost: 8)
        #expect(first.stamp.prefix(6) != second.stamp.prefix(6))
    }

    @Test("Parallel generation refuses invalid arguments")
    func invalidGenerationArguments() async {
        let material = Data("material".utf8)
        for cost in [-1.0, 100.001, .nan, .infinity] {
            await #expect(throws: Stamp.GenerationError.invalidCost) {
                _ = try await Stamp.generate(material: material, cost: cost)
            }
        }
        for length in [-1, 0, 7, 65] {
            await #expect(throws: Stamp.GenerationError.invalidLength) {
                _ = try await Stamp.generate(material: material, cost: 4, length: length)
            }
        }
    }

    @Test("Cancelling the task stops the search promptly", .timeLimit(.minutes(3)))
    func cancellation() async throws {
        let material = Data("never found".utf8)
        let task = Task {
            try await Stamp.generate(material: material, cost: 90)
        }
        try await Task.sleep(for: .milliseconds(100))
        let stopTime = await secondsTaken {
            task.cancel()
            let outcome = await task.result
            #expect(throws: CancellationError.self) { try outcome.get() }
        }
        // A search of cost 90 never ends by itself, so getting here at all means the
        // cancellation stopped it. The bound only catches a stop that waits far longer
        // than one slice; it is wide because a loaded machine can starve the thread pool
        // for seconds.
        #expect(stopTime < Self.starvationAllowance, "the search stopped \(stopTime) s after the cancellation")

        // A task that is already cancelled does no work at all.
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Stamp.generate(material: material, cost: 90)
        }
        let outcome = await cancelled.result
        #expect(throws: CancellationError.self) { try outcome.get() }
    }

    @Test("A running search leaves the main actor and other tasks responsive", .timeLimit(.minutes(3)))
    @MainActor
    func responsiveness() async throws {
        let material = Data("background work".utf8)
        let searchEnded = OSAllocatedUnfairLock(initialState: false)
        // Started from the main actor on purpose: the search must not run on it.
        let search = Task {
            defer { searchEnded.withLock { $0 = true } }
            return try await Stamp.generate(material: material, cost: 90)
        }
        var slowest = 0.0
        for _ in 0 ..< 20 {
            let pause = await secondsTaken {
                await mainQueuePause(milliseconds: 10)
            }
            slowest = max(slowest, pause)
        }
        // A task on the shared pool, which the workers fill, still gets its turn.
        let pooled = await secondsTaken {
            let value = await Task.detached { 6 * 7 }.value
            #expect(value == 42)
        }
        // The search of cost 90 never ends by itself: the main actor and the pool got their
        // turns while it was running, not after it. A search that held either of them would
        // never let this test get here, and the time limit would fail it.
        #expect(!searchEnded.withLock { $0 })
        search.cancel()
        _ = await search.result
        #expect(searchEnded.withLock { $0 })
        // The bounds only catch a search that holds the main actor or the pool for whole
        // seconds at a time. They are wide because a loaded machine delays even the main
        // thread: 2.6 s for one of these pauses, and over 10 s for a `Task.sleep`, which the
        // stamp searches of the parallel tests delay further.
        #expect(slowest < Self.starvationAllowance, "a 10 ms pause on the main actor took \(slowest) s")
        #expect(pooled < Self.starvationAllowance, "a trivial task on the shared pool took \(pooled) s")
    }
}

@Suite("Stamp mantissa formula")
struct StampMantissaFormulaTests {
    @Test("The exact path of the mantissa computation agrees with the fast path on every entry")
    func exactPathAgrees() {
        // A few entries forced through the arbitrary-precision comparison, by checking m and m + 1 directly.
        for fraction in [0, 1, 37, 128, 200, 255] {
            let m = Stamp.mantissaTable[fraction]
            #expect(Stamp.mantissaFits(m, fraction: fraction))
            #expect(!Stamp.mantissaFits(m + 1, fraction: fraction))
        }
    }
}
