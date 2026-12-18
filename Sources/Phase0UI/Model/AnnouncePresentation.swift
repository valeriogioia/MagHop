// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the avatar of an announce shows.
enum AnnounceAvatar: Equatable, Sendable {
    /// The initials of the display name.
    case initials(String)
    /// A server icon, for propagation nodes.
    case propagationNode
    /// A question mark, for destinations without a name.
    case unnamed
}

/// The result of the checks made on an announce.
enum AnnounceValidity: Equatable, Sendable {
    case valid
    /// The signature does not match the announced public key.
    case invalidSignature
    /// The address is not the one derived from the announced public key.
    case addressMismatch
    /// The announce failed validation for another reason.
    case invalid

    /// Short label that describes the result.
    var label: String {
        switch self {
        case .valid: "Valid signature"
        case .invalidSignature: "Invalid signature"
        case .addressMismatch: "Address mismatch"
        case .invalid: "Invalid announce"
        }
    }
}

/// How an announce is described on screen. Keeps this logic out of the views.
extension Announce {
    /// The display name cleaned for showing, or nil when the announce carries none.
    var cleanedDisplayName: String? {
        Formatting.cleanedName(displayName)
    }

    /// Whether the destination is an LXMF propagation node.
    var isPropagationNode: Bool {
        aspect == .lxmfPropagation
    }

    /// Whether the title is a real name or a known role, rather than the "Unnamed" filler.
    var hasTitle: Bool {
        cleanedDisplayName != nil || isPropagationNode
    }

    /// The name to show for the destination.
    var title: String {
        if let name = cleanedDisplayName {
            return name
        }
        return isPropagationNode ? "Propagation node" : "Unnamed"
    }

    /// What the avatar shows.
    var avatar: AnnounceAvatar {
        if isPropagationNode {
            return .propagationNode
        }
        guard let name = cleanedDisplayName else { return .unnamed }
        let initials = Formatting.initials(for: name)
        return initials.isEmpty ? .unnamed : .initials(initials)
    }

    /// The result of the signature and address checks.
    var validity: AnnounceValidity {
        if !signatureValid {
            return .invalidSignature
        }
        if !destinationHashValid {
            return .addressMismatch
        }
        return isValid ? .valid : .invalid
    }

    /// The shortened address followed by the hop count, for example `a3f1…9c2e · 2 hops`.
    var addressLine: String {
        "\(Formatting.shortAddress(destinationHash)) · \(Formatting.hops(hops))"
    }
}
