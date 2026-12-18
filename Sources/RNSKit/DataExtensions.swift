// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

extension Data {
    /// Lowercase hexadecimal representation.
    public var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// Creates data from a hexadecimal string; returns nil when the string is not valid.
    public init?(hex: String) {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        /// Converts one ASCII hexadecimal digit to its value.
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: return nil
            }
        }
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            bytes.append(hi << 4 | lo)
            i += 2
        }
        self.init(bytes)
    }

    /// Copied subsequence whose indices start again from zero.
    ///
    /// The caller must check that `offset + length` does not exceed `count`.
    func slice(_ offset: Int, _ length: Int) -> Data {
        let start = startIndex + offset
        return Data(self[start ..< start + length])
    }

    /// Everything from `offset` onwards, with indices that start again from zero.
    ///
    /// The caller must check that `offset` does not exceed `count`.
    func suffix(from offset: Int) -> Data {
        Data(self[(startIndex + offset)...])
    }
}

/// Reticulum hash functions.
public enum RNSHash {
    /// Length in bytes of truncated hashes (destination and identity addresses).
    public static let truncatedLength = 16
    /// Length in bytes of the hash of a destination name.
    public static let nameHashLength = 10

    /// Full SHA-256 hash (32 bytes).
    public static func full(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    /// SHA-256 hash truncated to `truncatedLength` bytes.
    public static func truncated(_ data: Data) -> Data {
        Data(full(data).prefix(truncatedLength))
    }

    /// Hash of the full name of a destination, for example "lxmf.delivery".
    public static func nameHash(_ fullName: String) -> Data {
        Data(full(Data(fullName.utf8)).prefix(nameHashLength))
    }
}
