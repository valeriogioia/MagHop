// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Finds the complete LXMF addresses in a text, so that a screen can show them in monospaced digits
/// and break them only where that helps to compare them. The text comes from the network and is
/// untrusted: it is only looked at and never changes.
public enum AddressesInText {
    /// Longer texts are left as they are, so a huge message never stalls the chat.
    public static let maxScannedLength = MessageLinks.maxScannedLength
    /// At most this many addresses per text; the rest stay ordinary text.
    public static let maxAddresses = 100

    /// The addresses in `text`, in order: exactly 32 hexadecimal digits that are not a part of a longer
    /// word or number.
    public static func ranges(in text: String) -> [Range<String.Index>] {
        let digits = ContactAddress.digitCount
        let bytes = text.utf8
        guard bytes.count >= digits, bytes.count <= maxScannedLength else { return [] }
        var found: [Range<String.Index>] = []
        // The word being read: where it starts, its length, and whether it has hexadecimal digits only.
        var start = bytes.startIndex
        var length = 0
        var isHex = true
        var index = bytes.startIndex
        while true {
            let byte = index < bytes.endIndex ? bytes[index] : nil
            if let byte, isWordCharacter(byte) {
                if length == 0 { start = index }
                length += 1
                isHex = isHex && isHexDigit(byte)
            } else {
                if length == digits, isHex {
                    found.append(start ..< index)
                    if found.count == maxAddresses { return found }
                }
                length = 0
                isHex = true
            }
            guard index < bytes.endIndex else { return found }
            index = bytes.index(after: index)
        }
    }

    /// Whether a byte is an ASCII letter, a digit or an underscore.
    private static func isWordCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "_"): true
        default: false
        }
    }

    /// Whether a byte is a hexadecimal digit, in either case.
    private static func isHexDigit(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "F"), UInt8(ascii: "a")...UInt8(ascii: "f"): true
        default: false
        }
    }
}
