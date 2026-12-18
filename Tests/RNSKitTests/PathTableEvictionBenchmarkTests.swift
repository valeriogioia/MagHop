// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// Measures what a full path table (`PathTable.defaultCapacity` entries) costs for each new
/// destination: one eviction per announce. The numbers are printed so they can be recorded in
/// `CHANGELOG.md`; the bound only catches a gross regression.
@Suite("Path table eviction at capacity")
struct PathTableEvictionBenchmarkTests {
    /// A 16-byte destination made from `index`.
    static func destination(_ index: Int) -> Data {
        var bytes = [UInt8](repeating: 0xC3, count: 16)
        bytes[0] = UInt8(truncatingIfNeeded: index >> 16)
        bytes[1] = UInt8(truncatingIfNeeded: index >> 8)
        bytes[2] = UInt8(truncatingIfNeeded: index)
        return Data(bytes)
    }

    /// A 10-byte random hash whose last 5 bytes carry `emitted`.
    static func randomHash(_ emitted: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0x11, count: 5)
        for shift in stride(from: 32, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: emitted >> UInt64(shift)))
        }
        return Data(bytes)
    }

    @Test("1000 new destinations into a full table evict within bounds")
    func evictAtCapacity() {
        let capacity = PathTable.defaultCapacity
        var table = PathTable(unusedPathLinger: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<capacity {
            table.learn(
                destination: Self.destination(index), randomHash: Self.randomHash(UInt64(index)), announceHops: index % 6,
                receivedFrom: nil, on: "alpha", connection: 1, at: start.addingTimeInterval(Double(index))
            )
            if index % 3 == 0 {
                table.markUsed(Self.destination(index), at: start)
            }
        }
        #expect(table.count == capacity)
        let begin = DispatchTime.now().uptimeNanoseconds
        for index in capacity..<(capacity + 1000) {
            table.learn(
                destination: Self.destination(index), randomHash: Self.randomHash(UInt64(index)), announceHops: 1,
                receivedFrom: nil, on: "alpha", connection: 1, at: start.addingTimeInterval(Double(index))
            )
        }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000_000
        #expect(table.count == capacity)
        // Never-used paths go first, oldest first: the first never-used ones are gone, every used one stays.
        #expect(table.path(to: Self.destination(1), at: start) == nil)
        #expect(table.path(to: Self.destination(0), at: start) != nil)
        #expect(table.path(to: Self.destination(capacity + 999), at: start) != nil)
        print("PATHEVICT capacity=\(capacity) inserts=1000 total=\(seconds)s perInsert=\(seconds / 1000 * 1_000_000)us")
        // 30 s strict (MAGHOP_STRICT_TIMING=1); doubled elsewhere for loaded machines and CI.
        #expect(seconds < (ProcessInfo.processInfo.environment["MAGHOP_STRICT_TIMING"] == nil ? 60 : 30))
    }
}
