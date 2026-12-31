// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// The public keys of the services of Instant notifications. A build knows only its own: debug
/// builds never reach the real service.
enum NotifierKey {
    #if DEBUG
    /// The service that `tools/local` of maghop-notifier runs on this Mac, against a stand-in for
    /// Apple. Its private key is public.
    static let current = Data(hex: """
    07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c\
    e7f162a10bec559afea195e4dce84b69568d5d2cb0963eb446c0685e2b17f2f0
    """) ?? Data()
    /// Its server.
    static let server = NodeEndpoint(host: "127.0.0.1", port: 4343)
    #else
    /// The service on MagHop's server.
    static let current = release
    /// MagHop's server.
    static let server = DefaultServer.endpoint
    #endif

    /// The key of the service on MagHop's server, for release builds. In a debug build it is here
    /// only so that a test can check it, and nothing connects with it.
    static let release = Data(hex: """
    24c2417fd93a0beb032a5f608da9b1455ae864ad3ad80e8d53d5c6056409b428\
    d518bb7a079d81ff83671354eade315a01c8c9594b0660835fb898ef91d306d5
    """) ?? Data()
}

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
