// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Why a typed, pasted, or scanned LXMF address was rejected.
public enum ContactAddressError: Error, Equatable, Sendable {
    /// Nothing was entered.
    case empty
    /// The entry holds a character that is not a hexadecimal digit.
    case notHexadecimal
    /// The entry holds only hexadecimal digits, but not 32 of them.
    case wrongLength(digits: Int)
    /// The entry is the user's own address.
    case ownAddress

    /// The message shown under the field.
    public var message: String {
        switch self {
        case .empty:
            return "Enter an LXMF address."
        case .notHexadecimal:
            return "Use only the digits 0–9 and the letters a–f."
        case .wrongLength(let digits):
            return "Enter exactly \(ContactAddress.digitCount) hexadecimal digits. This entry has \(digits)."
        case .ownAddress:
            return "This is your own address. Enter another destination."
        }
    }
}

/// Parsing of LXMF addresses (`lxmf.delivery` destination hashes) entered by the user.
///
/// An address is 16 bytes, written as 32 hexadecimal digits. Entries are accepted in mixed case,
/// with surrounding whitespace, and wrapped in angle brackets as Reticulum tools print them
/// (`<e3d1…474e>`); they are normalized to lowercase.
public enum ContactAddress {
    /// Number of hexadecimal digits of an address.
    public static let digitCount = 32
    /// Number of bytes of an address.
    public static let byteCount = 16

    /// The entry without surrounding whitespace and angle brackets, in lowercase.
    public static func normalized(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("<"), value.hasSuffix(">"), value.count >= 2 {
            value = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.lowercased()
    }

    /// Parses an entry into a destination hash.
    ///
    /// - Parameters:
    ///   - text: The typed, pasted, or decoded text.
    ///   - ownDestination: The user's own address, rejected with `.ownAddress`; nil to accept any.
    /// - Returns: The 16-byte destination, or the reason the entry was rejected.
    public static func parse(_ text: String, ownDestination: Data? = nil) -> Result<Data, ContactAddressError> {
        let value = normalized(text)
        guard !value.isEmpty else { return .failure(.empty) }
        guard isHexadecimal(value) else { return .failure(.notHexadecimal) }
        guard value.count == digitCount, let destination = Data(hex: value), destination.count == byteCount else {
            return .failure(.wrongLength(digits: value.count))
        }
        if let ownDestination, destination == ownDestination {
            return .failure(.ownAddress)
        }
        return .success(destination)
    }

    /// Whether every character of a lowercase string is one of `0-9a-f`.
    static func isHexadecimal(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "0"..."9", "a"..."f": return true
            default: return false
            }
        }
    }
}

/// Decoding of QR code payloads that carry an LXMF address.
///
/// Accepted payloads, in any letter case and with surrounding whitespace:
/// - a plain address of 32 hexadecimal digits, for example `e3d185ed67fd403da17679540299474e`;
/// - `lxmf://<address>`;
/// - `lxma://<address>` and `lxma://<address>:<anything>` (the contact code of other LXMF clients, whose part
///   after the colon is the public key): only the address is taken.
///
/// Anything else is unsupported and is never opened or acted on.
public enum ContactQRCode {
    /// What a QR payload holds.
    public enum Payload: Equatable, Sendable {
        /// An LXMF address (16 bytes).
        case destination(Data)
        /// Something that is not a supported LXMF code.
        case unsupported
    }

    /// Longest payload considered, in UTF-8 bytes; longer ones are unsupported.
    public static let maximumPayloadLength = 2048

    /// Decodes a QR payload.
    public static func parse(_ payload: String) -> Payload {
        guard payload.utf8.count <= maximumPayloadLength else { return .unsupported }
        let value = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = value.lowercased()
        let candidate: Substring
        if lowered.hasPrefix("lxmf://") {
            candidate = value.dropFirst("lxmf://".count)
        } else if lowered.hasPrefix("lxma://") {
            let rest = value.dropFirst("lxma://".count)
            candidate = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? rest
        } else {
            candidate = Substring(value)
        }
        let hex = candidate.lowercased()
        guard hex.count == ContactAddress.digitCount, ContactAddress.isHexadecimal(hex),
              let destination = Data(hex: hex), destination.count == ContactAddress.byteCount else {
            return .unsupported
        }
        return .destination(destination)
    }
}
