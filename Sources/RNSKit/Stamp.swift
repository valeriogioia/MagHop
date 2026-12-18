// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
#if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
import _Builtin_intrinsics.arm.neon
#endif

/// Proof-of-work stamps of Reticulum 1.6 and later ("network stamps").
///
/// A stamp is a short byte string that, hashed together with some material,
/// gives a SHA-256 digest that is numerically small. The work is:
///
///     digest = SHA-256(material | stamp)
///
/// The material is used as it is: the reference implementation calls its
/// work block expansion with zero rounds for announces, path requests, and
/// link requests (`RNS.Stamps.stamp_workblock(material, expand_rounds=0)`).
///
/// Costs and values are fixed-point numbers with 8 fractional bits, so they
/// are multiples of 1/256. A stamp satisfies a cost when its digest, read as a
/// big-endian 256-bit integer, is not above the target of that cost
/// (`RNS.Stamps.stamp_valid`). The value of a stamp is the highest cost on that
/// grid that it satisfies (`RNS.Stamps.stamp_value`).
///
/// Everything here is compatible with `RNS/Stamps.py` of Reticulum 1.6.2 and
/// is checked against it by the vectors of `tools/gen_vectors.py`.
public enum Stamp {
    // MARK: - Reference constants

    /// Length in bytes of the stamps carried by announces and path requests (`RNS.Identity.STAMPLENGTH`).
    public static let length = 14
    /// First byte of the extension that carries a stamp (`RNS.Identity.EXTPAYLOADMARKER`).
    public static let extensionMarker: UInt8 = 0xC1
    /// Highest cost of any stamp (`RNS.Transport.STAMP_COST_CAP`).
    public static let costCap = 100.0
    /// Highest cost a destination can require on link requests (`RNS.Transport.LINK_COST_CAP`).
    public static let linkCostCap = 40.0
    /// Cost that a node requires on announces by default (`RNS.Transport.DESTINATION_COST`).
    public static let defaultDestinationCost = 23.5
    /// Value that a node gives to the stamps of its own announces by default (`RNS.Transport.DESTINATION_VALUE`).
    public static let defaultDestinationValue = 25.0
    /// Cost that a node requires on path requests by default (`RNS.Transport.PR_COST`).
    public static let defaultPathRequestCost = 15.8
    /// Value that a node gives to the stamps of its own path requests by default (`RNS.Transport.PR_VALUE`).
    public static let defaultPathRequestValue = 15.8
    /// Cost that a destination requires on link requests by default (`RNS.Transport.LR_COST`).
    public static let defaultLinkRequestCost = 12.5

    /// Number of fractional bits of a fixed-point cost (`RNS.Stamps.COST_FP_BITS`).
    public static let fixedPointBits = 8
    /// One whole unit of cost in fixed point (`RNS.Stamps.COST_FP`).
    public static let fixedPointScale = 1 << fixedPointBits
    /// Highest fixed-point cost.
    public static let fixedPointCap = Int(costCap) * fixedPointScale
    /// Number of mantissa bits of the table entries, not counting the leading one (`RNS.Stamps.MANTISSA_BITS`).
    public static let mantissaBits = 33

    /// Target mantissas, `floor(2^33 * 2^(f/256))` for `f` in `0...255`.
    ///
    /// Entry `f` is the largest integer `m` with `m^256 <= 2^(33*256 + f)`,
    /// which is the exact definition of `floor(2^(33 + f/256))`. It is computed
    /// once with exact integer arithmetic by `computeMantissa(_:)`, so no
    /// floating-point rounding can creep in. The test suite checks the result
    /// bit for bit against the reference table digest.
    public static let mantissaTable: [UInt64] = (0 ..< 256).map(computeMantissa)

    /// Computes `floor(2^(33 + f/256))` exactly.
    ///
    /// A `Double` estimate is accurate to about 1e-5 at this scale (the
    /// exponent `f/256` is exact in binary, and `pow` is accurate to an ulp),
    /// so when its fractional part is clear of an integer by `0.001` the floor
    /// is certain. Otherwise the candidate is settled by comparing `m^256`
    /// with `2^(33*256 + f)` in arbitrary precision.
    ///
    /// - Parameter fraction: The fractional exponent `f`, in `0...255`.
    /// - Returns: The mantissa, between `2^33` and `2^34`.
    static func computeMantissa(_ fraction: Int) -> UInt64 {
        /// Whether `m^256 <= 2^(33*256 + fraction)`.
        func fits(_ m: UInt64) -> Bool { mantissaFits(m, fraction: fraction) }
        let estimate = Double(1 << mantissaBits) * pow(2, Double(fraction) / 256)
        let remainder = estimate - estimate.rounded(.down)
        if remainder > 0.001, remainder < 0.999 { return UInt64(estimate) }
        var m = UInt64(estimate.rounded(.down))
        while !fits(m) { m -= 1 }
        while fits(m + 1) { m += 1 }
        return m
    }

    /// Whether `m^256 <= 2^(33*256 + fraction)`, compared exactly.
    ///
    /// - Parameters:
    ///   - m: The candidate mantissa.
    ///   - fraction: The fractional exponent `f`, in `0...255`.
    static func mantissaFits(_ m: UInt64, fraction: Int) -> Bool {
        let exponent = mantissaBits * 256 + fraction
        var power = ExactNatural(m)
        for _ in 0 ..< 8 { power = power * power }
        return power.bitLength <= exponent || (power.bitLength == exponent + 1 && power.isPowerOfTwo)
    }

    /// A minimal arbitrary-precision natural number, for `computeMantissa(_:)` only.
    private struct ExactNatural {
        /// Little-endian 32-bit limbs.
        var limbs: [UInt32]

        /// Creates the number from a 64-bit value.
        init(_ value: UInt64) {
            limbs = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
            normalize()
        }

        /// Creates the number from limbs.
        private init(limbs: [UInt32]) {
            self.limbs = limbs
            normalize()
        }

        /// Drops leading zero limbs.
        private mutating func normalize() {
            while limbs.count > 1, limbs.last == 0 { limbs.removeLast() }
        }

        /// Number of significant bits.
        var bitLength: Int {
            guard let top = limbs.last, top != 0 else { return 0 }
            return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
        }

        /// Whether the number is an exact power of two.
        var isPowerOfTwo: Bool {
            limbs.dropLast().allSatisfy { $0 == 0 } && (limbs.last ?? 0).nonzeroBitCount == 1
        }

        /// Schoolbook product.
        static func * (lhs: ExactNatural, rhs: ExactNatural) -> ExactNatural {
            var result = [UInt32](repeating: 0, count: lhs.limbs.count + rhs.limbs.count)
            for (i, a) in lhs.limbs.enumerated() {
                var carry: UInt64 = 0
                for (j, b) in rhs.limbs.enumerated() {
                    let sum = UInt64(a) * UInt64(b) + UInt64(result[i + j]) + carry
                    result[i + j] = UInt32(truncatingIfNeeded: sum)
                    carry = sum >> 32
                }
                result[i + rhs.limbs.count] = UInt32(carry)
            }
            return ExactNatural(limbs: result)
        }
    }

    // MARK: - Fixed-point costs

    /// Converts a cost to fixed point, rounding to the nearest 1/256 and
    /// clamping to `0...fixedPointCap` (`RNS.Stamps.cost_to_fp`).
    ///
    /// A cost that is not a number converts to the cap, the strictest value.
    public static func fixedPoint(cost: Double) -> Int {
        guard !cost.isNaN else { return fixedPointCap }
        let scaled = (cost * Double(fixedPointScale) + 0.5).rounded(.down)
        if scaled <= 0 { return 0 }
        if scaled >= Double(fixedPointCap) { return fixedPointCap }
        return Int(scaled)
    }

    /// Converts a fixed-point cost to a number (`RNS.Stamps.cost_from_fp`).
    public static func cost(fixedPoint: Int) -> Double {
        Double(fixedPoint) / Double(fixedPointScale)
    }

    /// Rounds a cost to the 1/256 grid and clamps it to the cap (`RNS.Stamps.quantize_cost`).
    public static func quantize(_ cost: Double) -> Double {
        self.cost(fixedPoint: fixedPoint(cost: cost))
    }

    /// The largest digest that satisfies a cost.
    public struct Target: Sendable, Equatable {
        /// The fixed-point cost this target belongs to.
        public let fixedPointCost: Int
        /// The target as eight big-endian 32-bit words, most significant first.
        /// Meaningless when `acceptsEverything` is true.
        let words: [UInt32]
        /// True for a cost of zero, whose target is 2^256: every digest satisfies it.
        public let acceptsEverything: Bool

        /// Computes the target of a cost (`RNS.Stamps.target_from_cost`).
        public init(cost: Double) {
            self.init(fixedPointCost: Stamp.fixedPoint(cost: cost))
        }

        /// Computes the target of a fixed-point cost (`RNS.Stamps.target_from_fp`).
        ///
        /// The cost is clamped to `0...fixedPointCap`.
        public init(fixedPointCost: Int) {
            let cost = min(max(fixedPointCost, 0), Stamp.fixedPointCap)
            // target = (TAB[f] << i) >> MANTISSA_BITS, with i and f the quotient and
            // the remainder of (256 * 256 - cost) / 256. The cap keeps i at 156 or
            // more, so the shift is always to the left and nothing is lost.
            let distance = 256 * Stamp.fixedPointScale - cost
            let exponent = distance / Stamp.fixedPointScale
            let mantissa = Stamp.mantissaTable[distance % Stamp.fixedPointScale]
            let shift = exponent - Stamp.mantissaBits
            var words = [UInt32](repeating: 0, count: 8)
            var overflow = false
            for bit in 0 ... Stamp.mantissaBits where mantissa >> UInt64(bit) & 1 == 1 {
                let position = shift + bit
                if position >= 256 {
                    overflow = true
                } else {
                    words[7 - position / 32] |= 1 << UInt32(position % 32)
                }
            }
            self.fixedPointCost = cost
            self.words = words
            self.acceptsEverything = overflow
        }

        /// The target as a big-endian integer of 33 bytes. Only a cost of zero uses the first byte.
        public var bytes: Data {
            var out = Data(capacity: 33)
            out.append(acceptsEverything ? 1 : 0)
            for word in words {
                let value = acceptsEverything ? 0 : word
                out.append(UInt8(truncatingIfNeeded: value >> 24))
                out.append(UInt8(truncatingIfNeeded: value >> 16))
                out.append(UInt8(truncatingIfNeeded: value >> 8))
                out.append(UInt8(truncatingIfNeeded: value))
            }
            return out
        }

        /// True when a SHA-256 digest is not above the target.
        ///
        /// Returns false when `digest` is not 32 bytes long.
        public func accepts(digest: Data) -> Bool {
            guard digest.count == 32 else { return false }
            if acceptsEverything { return true }
            let bytes = [UInt8](digest)
            for index in 0 ..< 8 {
                let word = UInt32(bytes[index * 4]) << 24 | UInt32(bytes[index * 4 + 1]) << 16
                    | UInt32(bytes[index * 4 + 2]) << 8 | UInt32(bytes[index * 4 + 3])
                if word != words[index] { return word < words[index] }
            }
            return true
        }
    }

    // MARK: - Value and validation

    /// The digest that carries the work of a stamp: SHA-256(material | stamp).
    public static func digest(material: Data, stamp: Data) -> Data {
        var hasher = SHA256()
        hasher.update(data: material)
        hasher.update(data: stamp)
        return Data(hasher.finalize())
    }

    /// Fixed-point value of a digest (`RNS.Stamps.stamp_value` before the final division).
    ///
    /// Returns nil when `digest` is not 32 bytes long.
    public static func valueFixedPoint(digest: Data) -> Int? {
        guard digest.count == 32 else { return nil }
        let bytes = [UInt8](digest)
        var leadingZeros = 0
        for byte in bytes {
            if byte == 0 {
                leadingZeros += 8
            } else {
                leadingZeros += byte.leadingZeroBitCount
                break
            }
        }
        // The reference returns 256 for a digest of zero.
        guard leadingZeros < 256 else { return 256 * fixedPointScale }

        // The 34 bits that start at the leading one, padded with zeros when the
        // digest ends first: the mantissa normalized to the scale of the table.
        var mantissa: UInt64 = 0
        for offset in 0 ... mantissaBits {
            let bit = leadingZeros + offset
            mantissa <<= 1
            if bit < 256 {
                mantissa |= UInt64(bytes[bit / 8] >> UInt8(7 - bit % 8) & 1)
            }
        }

        // Number of table entries at or below the mantissa (bisect_right).
        var low = 0
        var high = mantissaTable.count
        while low < high {
            let middle = (low + high) / 2
            if mantissaTable[middle] <= mantissa {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return (leadingZeros + 1) * fixedPointScale - low
    }

    /// Value of a digest (`RNS.Stamps.stamp_value`).
    ///
    /// Returns nil when `digest` is not 32 bytes long.
    public static func value(digest: Data) -> Double? {
        valueFixedPoint(digest: digest).map(cost(fixedPoint:))
    }

    /// Value of a stamp for some material (`RNS.Stamps.stamp_value`).
    ///
    /// The value is a multiple of 1/256. A stamp satisfies every cost that is
    /// not above its value.
    public static func value(material: Data, stamp: Data) -> Double {
        cost(fixedPoint: valueFixedPoint(digest: digest(material: material, stamp: stamp)) ?? 0)
    }

    /// True when a stamp satisfies a cost for some material (`RNS.Stamps.stamp_valid`).
    ///
    /// The cost is rounded to the nearest 1/256 and clamped to `0...costCap` first.
    public static func isValid(stamp: Data, cost: Double, material: Data) -> Bool {
        Target(cost: cost).accepts(digest: digest(material: material, stamp: stamp))
    }

    // MARK: - Generation

    /// A stamp found by a search.
    public struct SearchResult: Sendable, Equatable {
        /// The stamp.
        public let stamp: Data
        /// Value of the stamp for the material of the search.
        public let value: Double
        /// Number of candidates that were hashed, over every worker.
        public let rounds: UInt64
    }

    public enum GenerationError: Error, Equatable {
        /// The cost is not a number within `0...costCap`.
        case invalidCost
        /// The stamp length is outside `minimumGeneratedLength...maximumGeneratedLength`.
        case invalidLength
    }

    /// Shortest stamp that the search can produce: the 8-byte counter alone.
    public static let minimumGeneratedLength = 8
    /// Longest stamp that the search can produce.
    public static let maximumGeneratedLength = 64
    /// Highest number of parallel workers of `generate`.
    public static let maximumWorkerCount = 64

    /// Number of candidates a worker hashes between two cancellation checks.
    static let roundsPerSlice: UInt64 = 1 << 14

    /// Searches for a stamp of at least the given cost on every available core.
    ///
    /// The stamp is `length - 8` random bytes followed by a counter of 8 bytes.
    /// Each worker counts through its own part of the counter space.
    ///
    /// The work runs in child tasks on the global concurrent executor, never on
    /// the caller's actor, and the workers yield between slices of a few
    /// milliseconds, so other tasks keep running. Cancel the calling task to
    /// stop the search: it then throws `CancellationError` within one slice.
    ///
    /// The expected number of hashes is `2^cost`. The time of a single search
    /// varies widely around its mean (it is exponentially distributed): one run
    /// in twenty takes three times the mean or longer.
    ///
    /// - Parameters:
    ///   - material: The bytes the stamp is bound to.
    ///   - cost: The cost to satisfy, within `0...costCap`.
    ///   - length: Length of the stamp in bytes. Announces and path requests use `Stamp.length`.
    ///   - workerCount: Number of parallel workers. Defaults to the number of active cores.
    ///   - priority: Priority of the workers. Defaults to the priority of the caller.
    ///     A priority below the caller's has little effect, because Swift raises the
    ///     priority of child tasks that a task is waiting for. To search at a low
    ///     priority, call `generate` from a task that has that priority.
    public static func generate(
        material: Data,
        cost: Double,
        length: Int = Stamp.length,
        workerCount: Int? = nil,
        priority: TaskPriority? = nil
    ) async throws -> SearchResult {
        guard cost >= 0, cost <= costCap else { throw GenerationError.invalidCost }
        guard (minimumGeneratedLength ... maximumGeneratedLength).contains(length) else {
            throw GenerationError.invalidLength
        }
        try Task.checkCancellation()

        var random = SystemRandomNumberGenerator()
        let prefix = Data((0 ..< length - 8).map { _ in UInt8.random(in: .min ... .max, using: &random) })
        let plan = SearchPlan(material: material, prefix: prefix, target: Target(cost: cost))
        let workers = min(max(workerCount ?? ProcessInfo.processInfo.activeProcessorCount, 1), maximumWorkerCount)

        let (found, rounds) = await withTaskGroup(of: (UInt64?, UInt64).self) { group in
            for worker in 0 ..< workers {
                group.addTask(priority: priority) {
                    // The top byte of the counter keeps the workers apart.
                    var counter = UInt64(worker) << 56
                    var rounds: UInt64 = 0
                    while !Task.isCancelled {
                        if let hit = plan.run(from: counter, count: roundsPerSlice) {
                            return (hit, rounds + (hit &- counter) + 1)
                        }
                        counter &+= roundsPerSlice
                        rounds += roundsPerSlice
                        await Task.yield()
                    }
                    return (nil, rounds)
                }
            }
            var found: UInt64?
            var total: UInt64 = 0
            for await (hit, rounds) in group {
                total += rounds
                if let hit, found == nil {
                    found = hit
                    group.cancelAll()
                }
            }
            return (found, total)
        }

        guard let found else { throw CancellationError() }
        let stamp = plan.stamp(counter: found)
        return SearchResult(stamp: stamp, value: value(material: material, stamp: stamp), rounds: rounds)
    }

    /// Searches for a stamp on the calling thread, in a fixed order.
    ///
    /// The candidates are `prefix` followed by a big-endian counter of 8 bytes,
    /// tried in increasing order from `start`. The result is the first candidate
    /// that satisfies the cost, so the same arguments always give the same stamp.
    ///
    /// This call blocks until it finds a stamp or gives up. Use `generate` from
    /// application code.
    ///
    /// - Parameters:
    ///   - material: The bytes the stamp is bound to.
    ///   - cost: The cost to satisfy, within `0...costCap`.
    ///   - prefix: The first bytes of the stamp, at most `maximumGeneratedLength - 8` bytes.
    ///   - start: First counter value to try.
    ///   - maxRounds: Number of candidates after which the search gives up.
    /// - Returns: The stamp, or nil when the arguments are invalid or no stamp was found in `maxRounds` candidates.
    public static func search(
        material: Data,
        cost: Double,
        prefix: Data,
        startingAt start: UInt64 = 0,
        maxRounds: UInt64 = .max
    ) -> SearchResult? {
        guard cost >= 0, cost <= costCap, prefix.count <= maximumGeneratedLength - 8 else { return nil }
        let plan = SearchPlan(material: material, prefix: prefix, target: Target(cost: cost))
        var counter = start
        var remaining = maxRounds
        while remaining > 0 {
            let slice = min(remaining, roundsPerSlice)
            if let hit = plan.run(from: counter, count: slice) {
                let stamp = plan.stamp(counter: hit)
                let rounds = maxRounds - remaining + (hit &- counter) + 1
                return SearchResult(stamp: stamp, value: value(material: material, stamp: stamp), rounds: rounds)
            }
            counter &+= slice
            remaining -= slice
        }
        return nil
    }
}

// MARK: - Search

/// Everything a search needs, computed once: the SHA-256 state after the bytes
/// that never change, the padded rest of the message, and the target.
///
/// The message is `material | prefix | counter`. Only the 8 counter bytes at the
/// end change between candidates, so the blocks in front of the block that
/// holds the first counter byte are hashed once. A candidate then costs one
/// compression (two when the counter or the padding runs into a second block).
struct SearchPlan: Sendable {
    /// SHA-256 state after the constant blocks.
    private let midstate: [UInt32]
    /// The remaining one or two blocks as big-endian words, padded, with the counter bytes zero.
    private let tail: [UInt32]
    /// Number of blocks in `tail`.
    private let blockCount: Int
    /// Index in `tail` of the word that holds the first counter byte.
    private let counterWord: Int
    /// Number of bits of that word in front of the counter.
    private let counterShift: UInt64
    /// The target of the search.
    private let target: Stamp.Target
    /// The stamp bytes in front of the counter.
    private let prefix: Data

    /// Prepares a search for stamps `prefix | counter` over `material`.
    init(material: Data, prefix: Data, target: Stamp.Target) {
        var constant = [UInt8](material)
        constant.append(contentsOf: prefix)
        let messageLength = constant.count + 8
        let hashedBlocks = constant.count / 64

        var state = SHA256Core.initialState
        constant.withUnsafeBufferPointer { bytes in
            var block = [UInt32](repeating: 0, count: 16)
            for index in 0 ..< hashedBlocks {
                for word in 0 ..< 16 {
                    block[word] = SHA256Core.word(bytes, at: index * 64 + word * 4)
                }
                SHA256Core.compress(state: &state, block: &block)
            }
        }

        // The rest: constant bytes, counter, padding bit, zeros, message length in bits.
        var rest = [UInt8](constant[(hashedBlocks * 64)...])
        let counterOffset = rest.count
        rest.append(contentsOf: [UInt8](repeating: 0, count: 8))
        rest.append(0x80)
        while rest.count % 64 != 56 {
            rest.append(0)
        }
        let bitLength = UInt64(messageLength) * 8
        for shift in stride(from: 56, through: 0, by: -8) {
            rest.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }

        self.midstate = state
        self.tail = rest.withUnsafeBufferPointer { bytes in
            (0 ..< bytes.count / 4).map { SHA256Core.word(bytes, at: $0 * 4) }
        }
        self.blockCount = rest.count / 64
        self.counterWord = counterOffset / 4
        self.counterShift = UInt64(counterOffset % 4) * 8
        self.target = target
        self.prefix = Data(prefix)
    }

    /// The stamp for a counter value.
    func stamp(counter: UInt64) -> Data {
        var stamp = prefix
        for shift in stride(from: 56, through: 0, by: -8) {
            stamp.append(UInt8(truncatingIfNeeded: counter >> UInt64(shift)))
        }
        return stamp
    }

    /// Hashes `count` candidates starting at the counter value `start`.
    ///
    /// Returns the first counter value whose digest is not above the target, or
    /// nil when there is none among the candidates. Nothing is allocated on the
    /// heap in here.
    ///
    /// - Parameter portable: True to use the portable compression function even
    ///   where the SHA-256 instructions of the processor are available. For tests.
    func run(from start: UInt64, count: UInt64, portable: Bool = false) -> UInt64? {
        guard count > 0 else { return nil }
        if target.acceptsEverything { return start }
        return midstate.withUnsafeBufferPointer { midstate -> UInt64? in
            tail.withUnsafeBufferPointer { tail -> UInt64? in
                target.words.withUnsafeBufferPointer { target -> UInt64? in
                    SHA256Core.roundConstants.withUnsafeBufferPointer { constants -> UInt64? in
                        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 8 + 32) { scratch -> UInt64? in
                            guard let scratch = scratch.baseAddress, let midstate = midstate.baseAddress,
                                  let tail = tail.baseAddress, let target = target.baseAddress,
                                  let constants = constants.baseAddress else { return nil }
                            #if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
                            if !portable {
                                return runAccelerated(
                                    from: start, count: count, words: scratch,
                                    midstate: midstate, tail: tail, target: target, constants: constants
                                )
                            }
                            #endif
                            return runPortable(
                                from: start, count: count, state: scratch, words: scratch + 8,
                                midstate: midstate, tail: tail, target: target, constants: constants
                            )
                        }
                    }
                }
            }
        }
    }

    /// The search loop on the portable compression function.
    ///
    /// `state` points to 8 words and `words` to 32 words of scratch space.
    @inline(__always)
    private func runPortable(
        from start: UInt64,
        count: UInt64,
        state: UnsafeMutablePointer<UInt32>,
        words: UnsafeMutablePointer<UInt32>,
        midstate: UnsafePointer<UInt32>,
        tail: UnsafePointer<UInt32>,
        target: UnsafePointer<UInt32>,
        constants: UnsafePointer<UInt32>
    ) -> UInt64? {
        let wordCount = blockCount * 16
        let counterWord = counterWord
        let counterShift = counterShift
        let twoBlocks = blockCount > 1
        let firstTargetWord = target[0]
        var counter = start
        var remaining = count
        while remaining > 0 {
            // The compression function overwrites the block, so start from a fresh copy.
            state.update(from: midstate, count: 8)
            words.update(from: tail, count: wordCount)
            // Write the counter, big-endian, over the two or three words it covers.
            words[counterWord] |= UInt32(truncatingIfNeeded: counter >> (32 + counterShift))
            words[counterWord + 1] = UInt32(truncatingIfNeeded: counter >> counterShift)
            if counterShift != 0 {
                words[counterWord + 2] |= UInt32(truncatingIfNeeded: counter << (32 - counterShift))
            }
            SHA256Core.compressPortable(state: state, block: words, constants: constants)
            if twoBlocks {
                SHA256Core.compressPortable(state: state, block: words + 16, constants: constants)
            }
            // Almost every candidate fails on the first word.
            if state[0] <= firstTargetWord {
                var index = 0
                while index < 7, state[index] == target[index] {
                    index += 1
                }
                if state[index] <= target[index] {
                    return counter
                }
            }
            counter &+= 1
            remaining -= 1
        }
        return nil
    }

    #if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
    /// The search loop on the SHA-256 instructions of the processor.
    ///
    /// `words` points to 32 words of scratch space.
    @inline(__always)
    private func runAccelerated(
        from start: UInt64,
        count: UInt64,
        words: UnsafeMutablePointer<UInt32>,
        midstate: UnsafePointer<UInt32>,
        tail: UnsafePointer<UInt32>,
        target: UnsafePointer<UInt32>,
        constants: UnsafePointer<UInt32>
    ) -> UInt64? {
        let counterWord = counterWord
        let counterShift = counterShift
        let twoBlocks = blockCount > 1
        let firstTargetWord = target[0]
        let initialLow = UnsafeRawPointer(midstate).loadUnaligned(as: SIMD4<UInt32>.self)
        let initialHigh = UnsafeRawPointer(midstate).loadUnaligned(fromByteOffset: 16, as: SIMD4<UInt32>.self)
        // This compression function leaves the block alone: copy it once and
        // rewrite only the counter words for each candidate.
        words.update(from: tail, count: blockCount * 16)
        let firstBase = tail[counterWord]
        let lastBase = tail[counterWord + 2]
        var counter = start
        var remaining = count
        while remaining > 0 {
            words[counterWord] = firstBase | UInt32(truncatingIfNeeded: counter >> (32 + counterShift))
            words[counterWord + 1] = UInt32(truncatingIfNeeded: counter >> counterShift)
            if counterShift != 0 {
                words[counterWord + 2] = lastBase | UInt32(truncatingIfNeeded: counter << (32 - counterShift))
            }
            var low = initialLow
            var high = initialHigh
            SHA256Core.compressAccelerated(low: &low, high: &high, block: words, constants: constants)
            if twoBlocks {
                SHA256Core.compressAccelerated(low: &low, high: &high, block: words + 16, constants: constants)
            }
            // Almost every candidate fails on the first word.
            if low[0] <= firstTargetWord {
                var accepted = true
                for index in 0 ..< 8 {
                    let word = index < 4 ? low[index] : high[index - 4]
                    if word != target[index] {
                        accepted = word < target[index]
                        break
                    }
                }
                if accepted {
                    return counter
                }
            }
            counter &+= 1
            remaining -= 1
        }
        return nil
    }
    #endif
}

/// The SHA-256 compression function, for the stamp search.
///
/// CryptoKit hashes whole messages and cannot restart from a saved state
/// without copying its context, which costs far more than the hash itself for
/// messages this short. Everything that is not the search uses CryptoKit.
///
/// There are two implementations: one in plain Swift, and one on the SHA-256
/// instructions that every 64-bit Apple processor has, about ten times faster.
enum SHA256Core {
    /// True when the search uses the SHA-256 instructions of the processor.
    static var isAccelerated: Bool {
        #if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
        return true
        #else
        return false
        #endif
    }

    /// Initial hash state.
    static let initialState: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    /// Round constants.
    static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    /// Reads a big-endian 32-bit word. The caller checks the bounds.
    static func word(_ bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }

    /// Rotates a word to the right.
    @inline(__always)
    private static func rotate(_ value: UInt32, _ count: UInt32) -> UInt32 {
        value >> count | value << (32 - count)
    }

    /// Mixes one block of 16 words into an 8-word state. The block is overwritten.
    static func compress(state: inout [UInt32], block: inout [UInt32]) {
        guard state.count == 8, block.count == 16 else { return }
        state.withUnsafeMutableBufferPointer { state in
            block.withUnsafeMutableBufferPointer { block in
                roundConstants.withUnsafeBufferPointer { constants in
                    guard let state = state.baseAddress, let block = block.baseAddress,
                          let constants = constants.baseAddress else { return }
                    compressPortable(state: state, block: block, constants: constants)
                }
            }
        }
    }

    /// Mixes the 16 words at `block` into the 8 words at `state`, in plain Swift.
    ///
    /// The block is used as the rolling message schedule and is overwritten.
    @inline(__always)
    static func compressPortable(
        state: UnsafeMutablePointer<UInt32>,
        block: UnsafeMutablePointer<UInt32>,
        constants: UnsafePointer<UInt32>
    ) {
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        var round = 0
        while round < 64 {
            let word: UInt32
            if round < 16 {
                word = block[round]
            } else {
                let w15 = block[(round &+ 1) & 15]
                let w2 = block[(round &+ 14) & 15]
                let s0 = rotate(w15, 7) ^ rotate(w15, 18) ^ (w15 >> 3)
                let s1 = rotate(w2, 17) ^ rotate(w2, 19) ^ (w2 >> 10)
                word = block[round & 15] &+ s0 &+ block[(round &+ 9) & 15] &+ s1
                block[round & 15] = word
            }
            let t1 = h &+ (rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)) &+ ((e & f) ^ (~e & g))
                &+ constants[round] &+ word
            let t2 = (rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)) &+ ((a & b) ^ (a & c) ^ (b & c))
            h = g
            g = f
            f = e
            e = d &+ t1
            d = c
            c = b
            b = a
            a = t1 &+ t2
            round &+= 1
        }
        state[0] &+= a
        state[1] &+= b
        state[2] &+= c
        state[3] &+= d
        state[4] &+= e
        state[5] &+= f
        state[6] &+= g
        state[7] &+= h
    }

    #if arch(arm64) && canImport(Darwin) && canImport(_Builtin_intrinsics)
    /// Mixes the 16 words at `block` into a state held in two vectors, `low`
    /// for the first four words and `high` for the last four, with the SHA-256
    /// instructions of the processor. The block is not modified.
    @inline(__always)
    static func compressAccelerated(
        low: inout SIMD4<UInt32>,
        high: inout SIMD4<UInt32>,
        block: UnsafePointer<UInt32>,
        constants: UnsafePointer<UInt32>
    ) {
        let message = UnsafeRawPointer(block)
        let table = UnsafeRawPointer(constants)
        var m0 = message.loadUnaligned(as: SIMD4<UInt32>.self)
        var m1 = message.loadUnaligned(fromByteOffset: 16, as: SIMD4<UInt32>.self)
        var m2 = message.loadUnaligned(fromByteOffset: 32, as: SIMD4<UInt32>.self)
        var m3 = message.loadUnaligned(fromByteOffset: 48, as: SIMD4<UInt32>.self)
        var a = low
        var e = high
        var offset = 0
        // Rounds 0 to 47, four at a time. After its four rounds each vector of
        // the message is replaced by the four schedule words 16 rounds ahead.
        while offset < 192 {
            var sum = m0 &+ table.loadUnaligned(fromByteOffset: offset, as: SIMD4<UInt32>.self)
            var saved = a
            a = vsha256hq_u32(a, e, sum)
            e = vsha256h2q_u32(e, saved, sum)
            m0 = vsha256su1q_u32(vsha256su0q_u32(m0, m1), m2, m3)

            sum = m1 &+ table.loadUnaligned(fromByteOffset: offset + 16, as: SIMD4<UInt32>.self)
            saved = a
            a = vsha256hq_u32(a, e, sum)
            e = vsha256h2q_u32(e, saved, sum)
            m1 = vsha256su1q_u32(vsha256su0q_u32(m1, m2), m3, m0)

            sum = m2 &+ table.loadUnaligned(fromByteOffset: offset + 32, as: SIMD4<UInt32>.self)
            saved = a
            a = vsha256hq_u32(a, e, sum)
            e = vsha256h2q_u32(e, saved, sum)
            m2 = vsha256su1q_u32(vsha256su0q_u32(m2, m3), m0, m1)

            sum = m3 &+ table.loadUnaligned(fromByteOffset: offset + 48, as: SIMD4<UInt32>.self)
            saved = a
            a = vsha256hq_u32(a, e, sum)
            e = vsha256h2q_u32(e, saved, sum)
            m3 = vsha256su1q_u32(vsha256su0q_u32(m3, m0), m1, m2)

            offset += 64
        }
        // Rounds 48 to 63: the schedule is complete.
        var sum = m0 &+ table.loadUnaligned(fromByteOffset: 192, as: SIMD4<UInt32>.self)
        var saved = a
        a = vsha256hq_u32(a, e, sum)
        e = vsha256h2q_u32(e, saved, sum)

        sum = m1 &+ table.loadUnaligned(fromByteOffset: 208, as: SIMD4<UInt32>.self)
        saved = a
        a = vsha256hq_u32(a, e, sum)
        e = vsha256h2q_u32(e, saved, sum)

        sum = m2 &+ table.loadUnaligned(fromByteOffset: 224, as: SIMD4<UInt32>.self)
        saved = a
        a = vsha256hq_u32(a, e, sum)
        e = vsha256h2q_u32(e, saved, sum)

        sum = m3 &+ table.loadUnaligned(fromByteOffset: 240, as: SIMD4<UInt32>.self)
        saved = a
        a = vsha256hq_u32(a, e, sum)
        e = vsha256h2q_u32(e, saved, sum)

        low &+= a
        high &+= e
    }

    /// Mixes one block of 16 words into an 8-word state with the SHA-256
    /// instructions of the processor. For tests.
    static func compressAccelerated(state: inout [UInt32], block: [UInt32]) {
        guard state.count == 8, block.count == 16 else { return }
        var low = SIMD4<UInt32>(state[0], state[1], state[2], state[3])
        var high = SIMD4<UInt32>(state[4], state[5], state[6], state[7])
        block.withUnsafeBufferPointer { block in
            roundConstants.withUnsafeBufferPointer { constants in
                guard let block = block.baseAddress, let constants = constants.baseAddress else { return }
                compressAccelerated(low: &low, high: &high, block: block, constants: constants)
            }
        }
        state = [low[0], low[1], low[2], low[3], high[0], high[1], high[2], high[3]]
    }
    #endif
}
