// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How peers and addresses are written on screen: names, avatar initials, and the abbreviated
/// and full forms of an LXMF address.
public enum PeerPresentation {
    /// The name to show for a peer: its name, or `Unnamed · ` followed by the last four
    /// hexadecimal digits of its address.
    public static func label(name: String?, destination: Data) -> String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "Unnamed · \(destination.hex.suffix(4))"
    }

    /// The avatar text: the first grapheme cluster of each of the first two words of the name
    /// (joined emoji and combining marks stay whole), uppercased; for an unnamed peer, the first
    /// two hexadecimal digits of its address.
    public static func initials(name: String?, destination: Data) -> String {
        let words = (name ?? "")
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
            .prefix(2)
        guard !words.isEmpty else {
            return String(destination.hex.prefix(2)).uppercased()
        }
        return words.compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }

    /// The address under the name in a conversation header: the first eight and the last
    /// seven hexadecimal digits, for example `a1c3e5f7…99bbdcf`.
    public static func standardAddress(_ destination: Data) -> String {
        abbreviate(destination.hex, leading: 8, trailing: 7)
    }

    /// The address at accessibility text sizes: the first and the last four hexadecimal
    /// digits, for example `a1c3…bdcf`.
    public static func compactAddress(_ destination: Data) -> String {
        abbreviate(destination.hex, leading: 4, trailing: 4)
    }

    /// The complete address: 32 lowercase hexadecimal digits without separators.
    public static func fullAddress(_ destination: Data) -> String {
        destination.hex.lowercased()
    }

    /// Keeps the first `leading` and last `trailing` characters, joined by an ellipsis, when
    /// the text is longer than both together.
    private static func abbreviate(_ text: String, leading: Int, trailing: Int) -> String {
        guard text.count > leading + trailing + 1 else { return text }
        return "\(text.prefix(leading))…\(text.suffix(trailing))"
    }
}

extension StoredPeer {
    /// The name to show (see `PeerPresentation.label`).
    public var presentedName: String {
        PeerPresentation.label(name: displayName, destination: destination)
    }

    /// The avatar text (see `PeerPresentation.initials`).
    public var avatarInitials: String {
        PeerPresentation.initials(name: trimmedName, destination: destination)
    }
}
