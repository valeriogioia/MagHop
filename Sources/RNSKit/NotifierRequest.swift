// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The service that alerts a device through Apple, reached over Reticulum (`maghop.notifier`).
///
/// The app has its public key built in, so an announce or a link proof made with another key never
/// passes for the service.
public struct NotifierDestination: Sendable, Equatable {
    /// The full name of the destination.
    public static let fullName = "maghop.notifier"

    /// The 64-byte public key of the service, in the reference layout.
    public let publicKey: Data
    /// The address of the service (16 bytes).
    public let hash: Data

    /// Creates the destination of the service with this public key; nil when the key has another
    /// length than `Identity.keyLength`.
    public init?(publicKey: Data) {
        guard publicKey.count == Identity.keyLength else { return nil }
        self.publicKey = Data(publicKey)
        hash = RNSHash.truncated(RNSHash.nameHash(Self.fullName) + RNSHash.truncated(self.publicKey))
    }
}

/// One request to the service, sent with `LinkInitiator.request(path:data:)`. It always fits one
/// packet.
///
/// The device token, the removal code and the message ids stay out of descriptions and dumps.
public enum NotifierRequest: Sendable, Equatable {
    /// Which of Apple's two push services gave the device token. It works in that one only.
    public enum Environment: Int64, Sendable, Codable, CaseIterable {
        /// Builds from the App Store and TestFlight.
        case production = 0
        /// Builds signed for development.
        case sandbox = 1
    }

    /// Links an address to a device. The link must be identified as the owner of the address.
    case link(address: Data, token: Data, removalCode: Data, environment: Environment)
    /// Removes that link. The code is the only proof: the link must not be identified.
    case remove(address: Data, removalCode: Data)
    /// These messages, which the sender leaves on a relay, get no alert. The link must not be
    /// identified: the service must not learn who writes.
    case silent([Data])

    /// Lengths of a device token that the service accepts. Apple gives no fixed one.
    public static let tokenLengths = 16 ... 200
    /// The length of a removal code.
    public static let removalCodeLength = 32
    /// How many message ids fit one request.
    public static let maximumMessages = 10

    /// The path of the request.
    public var path: String {
        switch self {
        case .link: return "/v1/link"
        case .remove: return "/v1/remove"
        case .silent: return "/v1/silent"
        }
    }

    /// Whether the link has to be identified before the request.
    public var needsIdentity: Bool {
        if case .link = self { return true }
        return false
    }

    /// Whether every element has the length the service accepts. It refuses other requests.
    public var isValid: Bool {
        switch self {
        case .link(let address, let token, let code, _):
            return address.count == RNSHash.truncatedLength && Self.tokenLengths.contains(token.count)
                && code.count == Self.removalCodeLength
        case .remove(let address, let code):
            return address.count == RNSHash.truncatedLength && code.count == Self.removalCodeLength
        case .silent(let ids):
            return (1 ... Self.maximumMessages).contains(ids.count)
                && ids.allSatisfy { $0.count == LXMFPropagationSync.transientIDLength }
        }
    }

    /// The data of the request.
    public var value: MsgPackValue {
        switch self {
        case .link(let address, let token, let code, let environment):
            return .array([.binary(address), .binary(token), .binary(code), .int(environment.rawValue)])
        case .remove(let address, let code):
            return .array([.binary(address), .binary(code)])
        case .silent(let ids):
            return .array([.array(ids.map { .binary($0) })])
        }
    }
}

extension NotifierRequest: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The path only.
    public var description: String { path }
    /// The path only.
    public var debugDescription: String { path }
    /// Nothing for `dump` and string interpolation of values that hold a request.
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// The answer of the service: `[status, seconds]`.
public enum NotifierAnswer: Sendable, Equatable {
    /// The service did what was asked. A removal also says so when it knew no such link.
    case done
    /// The format was wrong.
    case malformed
    /// The link was not identified, or not as the owner of the address.
    case notIdentified
    /// Too many requests: not again before these seconds have passed.
    case tooMany(seconds: TimeInterval)
    /// Not possible now.
    case unavailable
    /// A status that this version does not know.
    case unknown(Int64)

    /// The longest wait the service can ask for: a day.
    public static let maximumWait: TimeInterval = 86_400

    /// Reads an answer; nil when it is none. Elements after the second are ignored. The data is
    /// untrusted.
    public init?(_ response: MsgPackValue) {
        guard let items = response.arrayValue, items.count >= 2,
              let status = items[0].intValue, let seconds = items[1].intValue else { return nil }
        switch status {
        case 0: self = .done
        case 1: self = .malformed
        case 2: self = .notIdentified
        case 3: self = .tooMany(seconds: min(TimeInterval(max(0, seconds)), Self.maximumWait))
        case 4: self = .unavailable
        default: self = .unknown(status)
        }
    }
}
