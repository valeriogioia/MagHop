// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Settings of the randomized hardening tests, read from the environment so
/// that a long run can be started without editing the code:
///
/// - `RNSKIT_FUZZ_ITERATIONS`: inputs per fuzz target (default 300, fast enough for every `swift test`).
/// - `RNSKIT_FUZZ_SEED`: seed of the generator (default `0x5EED`). The same seed gives the same inputs.
/// - `RNSKIT_FUZZ_TRACE`: path of a file that receives the target name and the
///   hexadecimal input before each input is run. After a crash it holds the crashing input.
/// - `RNSKIT_FUZZ_MAX_SECONDS`: longest time one input may take (default 2 seconds).
enum FuzzSettings {
    /// Number of inputs per fuzz target.
    static let iterations: Int = {
        guard let text = ProcessInfo.processInfo.environment["RNSKIT_FUZZ_ITERATIONS"], let value = Int(text), value > 0 else {
            return 300
        }
        return value
    }()

    /// Seed of the generator.
    static let seed: UInt64 = {
        guard let text = ProcessInfo.processInfo.environment["RNSKIT_FUZZ_SEED"] else { return 0x5EED }
        if text.hasPrefix("0x"), let value = UInt64(text.dropFirst(2), radix: 16) { return value }
        return UInt64(text) ?? 0x5EED
    }()

    /// Longest time one input may take, in seconds.
    static let maxSecondsPerInput: Double = {
        guard let text = ProcessInfo.processInfo.environment["RNSKIT_FUZZ_MAX_SECONDS"], let value = Double(text) else {
            return 2
        }
        return value
    }()

    /// Path of the trace file, if any.
    static let tracePath = ProcessInfo.processInfo.environment["RNSKIT_FUZZ_TRACE"]
}

/// Writes the input about to run to the trace file, so that a crash can be reproduced.
final class FuzzTrace: @unchecked Sendable {
    private let handle: FileHandle?
    private let lock = NSLock()

    /// Opens the trace file for one target. Each target gets its own file
    /// (`<path>.<target>`), so parallel tests do not overwrite each other.
    init(target: String) {
        guard let path = FuzzSettings.tracePath else {
            handle = nil
            return
        }
        let file = "\(path).\(target)"
        FileManager.default.createFile(atPath: file, contents: nil)
        handle = FileHandle(forWritingAtPath: file)
    }

    /// Records the input that is about to run, replacing the previous one.
    func record(_ iteration: Int, _ input: Data) {
        guard let handle else { return }
        lock.lock()
        defer { lock.unlock() }
        let line = Data("\(iteration) \(input.hex)\n".utf8)
        try? handle.truncate(atOffset: 0)
        try? handle.write(contentsOf: line)
        try? handle.synchronize()
    }
}

/// The seed inputs of the fuzz targets: every hexadecimal string found in the
/// reference fixtures (packets, frames, MessagePack values, tokens, messages).
enum FuzzCorpus {
    /// Every hexadecimal value of every fixture file, decoded.
    static let all: [Data] = {
        var found: [Data] = []
        for name in ["vectors", "lxmf_vectors", "opportunistic_vectors", "link_vectors"] {
            guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            collectHex(json, into: &found)
        }
        var seen = Set<Data>()
        return found.filter { seen.insert($0).inserted }
    }()

    /// The fixture object of one file, for the targets that need keys.
    static func json(_ name: String) -> [String: Any] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    /// Adds every string of `value` that is a non-empty hexadecimal byte string.
    private static func collectHex(_ value: Any, into found: inout [Data]) {
        switch value {
        case let text as String:
            if text.count >= 2, let data = Data(hex: text) {
                found.append(data)
            }
        case let array as [Any]:
            for item in array {
                collectHex(item, into: &found)
            }
        case let object as [String: Any]:
            for key in object.keys.sorted() {
                collectHex(object[key]!, into: &found)
            }
        default:
            break
        }
    }
}

/// Mutations of valid inputs that tend to reach the edge cases of parsers:
/// bit flips, truncation, extension, length fields rewritten to extreme
/// values, splicing, and hostile MessagePack and HDLC headers.
struct FuzzMutator {
    var generator: SeededGenerator
    let corpus: [Data]

    /// Byte values that often sit on a boundary of some parser.
    static let interestingBytes: [UInt8] = [
        0x00, 0x01, 0x0F, 0x10, 0x1F, 0x20, 0x3F, 0x40, 0x7D, 0x7E, 0x7F, 0x80, 0x81, 0x8F, 0x90, 0x9F,
        0xA0, 0xBF, 0xC0, 0xC1, 0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xCB, 0xCF, 0xD3, 0xD4, 0xD8,
        0xD9, 0xDA, 0xDB, 0xDC, 0xDD, 0xDE, 0xDF, 0xE0, 0xFE, 0xFF,
    ]

    /// Big-endian integers that often overflow length arithmetic.
    static let interestingWords: [UInt64] = [
        0, 1, 0x7F, 0x80, 0xFF, 0x100, 0x7FFF, 0x8000, 0xFFFF, 0x10000, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFF,
        0x7FFF_FFFF_FFFF_FFFF, 0x8000_0000_0000_0000, 0xFFFF_FFFF_FFFF_FFFF,
    ]

    /// MessagePack headers that declare huge or deeply nested values.
    static let hostileHeaders: [[UInt8]] = [
        [0xDD, 0xFF, 0xFF, 0xFF, 0xFF], [0xDF, 0xFF, 0xFF, 0xFF, 0xFF], [0xDC, 0xFF, 0xFF], [0xDE, 0xFF, 0xFF],
        [0xC6, 0xFF, 0xFF, 0xFF, 0xFF], [0xDB, 0xFF, 0xFF, 0xFF, 0xFF], [0xC9, 0xFF, 0xFF, 0xFF, 0xFF, 0x01],
        [0xC6, 0x7F, 0xFF, 0xFF, 0xFF], [0xDB, 0x80, 0x00, 0x00, 0x00], [0xC7, 0xFF, 0x01], [0xD8, 0x01],
        [UInt8](repeating: 0x91, count: 40), [UInt8](repeating: 0x81, count: 40),
        [UInt8](repeating: 0xDC, count: 1) + [0x00, 0x20] + [UInt8](repeating: 0x9F, count: 32),
        [0x7E], [0x7D], [0x7D, 0x7E], [0x7E, 0x7E], [0xC1], [0xEF, 0xBB, 0xBF],
    ]

    /// Creates a mutator over a corpus with a seeded generator.
    init(seed: UInt64, corpus: [Data]) {
        generator = SeededGenerator(seed: seed)
        self.corpus = corpus.isEmpty ? [Data()] : corpus
    }

    /// A random integer in `range`.
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &generator)
    }

    /// True with probability `percent` / 100.
    mutating func chance(_ percent: Int) -> Bool {
        int(0 ... 99) < percent
    }

    /// A random element of the corpus.
    mutating func seedInput() -> Data {
        corpus[int(0 ... corpus.count - 1)]
    }

    /// The next input: usually a mutated corpus entry, sometimes random bytes.
    mutating func next() -> Data {
        if chance(8) {
            return generator.data(count: int(0 ... 600))
        }
        var bytes = [UInt8](seedInput())
        for _ in 0 ..< int(1 ... 4) {
            mutate(&bytes)
        }
        return Data(bytes)
    }

    /// Applies one random mutation in place.
    mutating func mutate(_ bytes: inout [UInt8]) {
        switch int(0 ... 11) {
        case 0 where !bytes.isEmpty:
            let index = int(0 ... bytes.count - 1)
            bytes[index] ^= 1 << UInt8(int(0 ... 7))
        case 1 where !bytes.isEmpty:
            bytes[int(0 ... bytes.count - 1)] = Self.interestingBytes[int(0 ... Self.interestingBytes.count - 1)]
        case 2:
            bytes = Array(bytes.prefix(int(0 ... bytes.count)))
        case 3:
            bytes = Array(bytes.dropFirst(int(0 ... bytes.count)))
        case 4:
            bytes += [UInt8](generator.data(count: int(1 ... 64)))
        case 5:
            let index = int(0 ... bytes.count)
            bytes.insert(contentsOf: [UInt8](generator.data(count: int(1 ... 16))), at: index)
        case 6 where !bytes.isEmpty:
            let start = int(0 ... bytes.count - 1)
            let end = min(bytes.count, start + int(1 ... 32))
            bytes.removeSubrange(start ..< end)
        case 7 where !bytes.isEmpty:
            let sizes = [1, 2, 4, 8]
            let size = sizes[int(0 ... 3)]
            let word = chance(20) ? UInt64(max(0, bytes.count + int(-2 ... 2))) :Self.interestingWords[int(0 ... Self.interestingWords.count - 1)]
            let start = int(0 ... bytes.count - 1)
            for offset in 0 ..< size where start + offset < bytes.count {
                bytes[start + offset] = UInt8(truncatingIfNeeded: word >> UInt64((size - 1 - offset) * 8))
            }
        case 8:
            let other = [UInt8](seedInput())
            let cut = int(0 ... bytes.count)
            let otherCut = int(0 ... other.count)
            bytes = Array(bytes.prefix(cut)) + Array(other.dropFirst(otherCut))
        case 9 where !bytes.isEmpty:
            let start = int(0 ... bytes.count - 1)
            let end = min(bytes.count, start + int(1 ... 64))
            bytes.insert(contentsOf: bytes[start ..< end], at: int(0 ... bytes.count))
        case 10:
            let header = Self.hostileHeaders[int(0 ... Self.hostileHeaders.count - 1)]
            bytes.insert(contentsOf: header, at: int(0 ... bytes.count))
        default:
            if !bytes.isEmpty {
                bytes[int(0 ... bytes.count - 1)] = UInt8(truncatingIfNeeded: generator.next())
            } else {
                bytes.append(UInt8(truncatingIfNeeded: generator.next()))
            }
        }
    }
}

/// Runs a fuzz target over `FuzzSettings.iterations` inputs and returns the
/// slowest input and its duration. The target must return or throw: a crash
/// stops the test process, and the trace file then holds the input.
///
/// - Parameters:
///   - name: Name of the target, used for the trace file and the seed.
///   - corpus: Seed inputs to mutate.
///   - extraSeed: Mixed into the seed so that targets draw different inputs.
///   - makeInput: Optional transformation of each mutated input, for targets
///     that wrap it (for example in a valid outer layer).
///   - body: The code under test.
func runFuzz(
    _ name: String,
    corpus: [Data],
    extraSeed: UInt64,
    makeInput: ((inout FuzzMutator) -> Data)? = nil,
    _ body: (Data, inout FuzzMutator) throws -> Void
) rethrows -> (input: Data, seconds: Double) {
    var mutator = FuzzMutator(seed: FuzzSettings.seed &* 0x9E37_79B9 &+ extraSeed, corpus: corpus)
    let trace = FuzzTrace(target: name)
    var slowest = (input: Data(), seconds: 0.0)
    let clock = ContinuousClock()
    for iteration in 0 ..< FuzzSettings.iterations {
        let input = makeInput.map { $0(&mutator) } ?? mutator.next()
        trace.record(iteration, input)
        let start = clock.now
        try body(input, &mutator)
        let elapsed = clock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        if seconds > slowest.seconds {
            slowest = (input, seconds)
        }
    }
    return slowest
}
