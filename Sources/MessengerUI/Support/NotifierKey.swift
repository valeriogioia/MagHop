// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// The services of Instant notifications: their public keys, their servers and their relays. A build
/// knows only its own: debug builds never reach the real service.
enum NotifierKey {
    #if DEBUG
    /// The service of a trial app, or else the one that `tools/local` of maghop-notifier runs on this
    /// Mac, against a stand-in for Apple.
    static var current: Data { TrialNotifier.current?.publicKey ?? local }
    /// Its server.
    static var server: NodeEndpoint { TrialNotifier.current?.server ?? NodeEndpoint(host: "127.0.0.1", port: 4343) }
    /// The relay it watches.
    static var relay: Data { TrialNotifier.current?.relay ?? MagHopInbox.destination }
    /// The key of `tools/local`. Its private key is public.
    static let local = Data(hex: """
    07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c\
    e7f162a10bec559afea195e4dce84b69568d5d2cb0963eb446c0685e2b17f2f0
    """) ?? Data()
    #else
    /// The service on MagHop's server.
    static let current = release
    /// MagHop's server.
    static let server = DefaultServer.endpoint
    /// The relay it watches.
    static let relay = MagHopInbox.destination
    #endif

    /// The key of the service on MagHop's server, for release builds. In a debug build it is here
    /// only so that a test can check it, and nothing connects with it.
    static let release = Data(hex: """
    24c2417fd93a0beb032a5f608da9b1455ae864ad3ad80e8d53d5c6056409b428\
    d518bb7a079d81ff83671354eade315a01c8c9594b0660835fb898ef91d306d5
    """) ?? Data()
}

#if DEBUG
/// The notification service of a trial app, which is installed beside MagHop under another bundle id:
/// Apple's keys are bound to that id, so it needs a service of its own. Its Info.plist names it:
///
///     MagHopTrialNotifier = { Server = "mac.local:4343"; Relay = "<32 digits>"; PublicKey = "<128 digits>" }
///
/// It says only where that service is. The servers and the relays of the app stay as everywhere. Without
/// `PublicKey` it is the one of `tools/local`. The key of the real service is refused.
struct TrialNotifier: Equatable {
    /// The entry of Info.plist.
    static let infoKey = "MagHopTrialNotifier"
    /// The one of this app; nil in every other.
    static let current = TrialNotifier(info: Bundle.main.object(forInfoDictionaryKey: infoKey))

    /// The server for a removal after the identity was deleted.
    let server: NodeEndpoint
    /// The relay the service watches; nil keeps the MagHop inbox.
    let relay: Data?
    /// The public key of the service.
    let publicKey: Data

    /// Reads the entry; nil when it is missing or not complete.
    init?(info: Any?) {
        guard let info = info as? [String: String], let address = info["Server"]?.split(separator: ":"), address.count == 2,
              let port = UInt16(address[1]), port > 0 else { return nil }
        server = NodeEndpoint(host: String(address[0]), port: port)
        relay = info["Relay"].flatMap { Data(hex: $0) }
        if let key = info["PublicKey"] {
            guard let data = Data(hex: key), NotifierDestination(publicKey: data) != nil, data != NotifierKey.release else { return nil }
            publicKey = data
        } else {
            publicKey = NotifierKey.local
        }
    }
}
#endif

/// Which of Apple's push services the token of this build works in.
enum PushEnvironment {
    /// The one of this build. An app from the App Store has no provisioning profile in it, and
    /// uses production; the simulator has none either, and uses the sandbox.
    static var current: NotifierRequest.Environment {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        return of(profile: profile.flatMap { try? Data(contentsOf: $0) })
        #endif
    }

    /// The one that a provisioning profile allows: production without a profile, or without an
    /// answer in it. The profile is signed data around a property list.
    static func of(profile: Data?) -> NotifierRequest.Environment {
        guard let profile, let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound ..< profile.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound ..< end.upperBound], format: nil),
              let entitlements = (list as? [String: Any])?["Entitlements"] as? [String: Any] else { return .production }
        return entitlements["aps-environment"] as? String == "development" ? .sandbox : .production
    }
}
