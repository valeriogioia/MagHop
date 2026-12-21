// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore

/// Reads the device backup flag of items in tests.
enum BackupFlag {
    /// The backup flag of an item, read without cached values.
    static func isExcluded(_ url: URL) throws -> Bool {
        var url = URL(fileURLWithPath: url.path)
        url.removeAllCachedResourceValues()
        return try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false
    }

    /// The flags of `plan`, by standardized path.
    static func flags(_ plan: [DeviceBackupLocations.Flag]) -> [String: Bool] {
        Dictionary(plan.map { ($0.url.standardizedFileURL.path, $0.excluded) }, uniquingKeysWith: { first, _ in first })
    }

    /// The flag `plan` gives the item at `url`, or nil when it leaves the item out.
    static func planned(_ url: URL, in plan: [DeviceBackupLocations.Flag]) -> Bool? {
        flags(plan)[url.standardizedFileURL.path]
    }

    /// Waits until every item reads with its expected flag, `true` for excluded, and has kept
    /// it for one second, or until `timeout` seconds have passed. Returns whether the flags
    /// settled; assert them afterwards.
    ///
    /// On macOS the backup flags are eventually consistent: a system service applies the
    /// writes again after `setResourceValues` returns, so for a few hundred milliseconds
    /// (longer while many tests write flags at once) an item can show an earlier state, even
    /// excluded again after it already read as included, before it settles on the last one.
    /// There is no completion signal. An item also reads as excluded while a directory above it
    /// is excluded. Check the rule on `DeviceBackupLocations.plan(included:)` instead where you
    /// can.
    @discardableResult
    static func waitUntilSettled(_ expected: [(url: URL, excluded: Bool)], timeout: TimeInterval = 15) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var settledSince: Date?
        while Date() < deadline {
            let matches = try expected.allSatisfy { try isExcluded($0.url) == $0.excluded }
            if !matches {
                settledSince = nil
            } else if let since = settledSince {
                if Date().timeIntervalSince(since) >= 1 { return true }
            } else {
                settledSince = Date()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}
