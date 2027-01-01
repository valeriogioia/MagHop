// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import Testing

/// The one switch of Instant notifications in the app, the words of the design, and the
/// warnings before an identity goes.
@MainActor
@Suite("Instant notifications in the app")
struct InstantNotificationEnvironmentTests {
    @Test("Only a demo run with the mock engine has a service", arguments: [
        [], ["--mock-engine"], ["--mock-engine", "--instant-notifications"],
        ["--mock-engine", "--instant-notifications", "unknown"], ["--instant-notifications", "demo"],
    ])
    func noService(arguments: [String]) {
        let options = MessengerLaunchOptions(arguments: arguments)
        #expect(InstantNotificationEnvironment.service(options: options) == nil)
        let state = InstantNotificationEnvironment.make(options: options)
        #expect(!state.isAvailable)
        #expect(!state.isNoticeDue)
        #expect(state.mayAskForPermission)
        #expect(SystemNotificationPermission.sample == nil)
    }

    private typealias Environment = InstantNotificationEnvironment

    /// A build of iPhone and iPad.
    private func build(isDebug: Bool, isSimulator: Bool = false) -> Environment.Build {
        Environment.Build(isReleased: true, isDebug: isDebug, isSimulator: isSimulator)
    }

    /// The arguments of every kind of run.
    private nonisolated static let runs: [[String]] = [
        [], ["--mock-engine"], ["--instant-notifications", "local"], ["--instant-notifications", "live"],
        ["--mock-engine", "--instant-notifications", "local"], ["--mock-engine", "--instant-notifications", "demo"],
    ]

    @Test("Only a release on a device reaches the service on MagHop's server", arguments: runs)
    func liveService(arguments: [String]) {
        let options = MessengerLaunchOptions(arguments: arguments)
        for isSimulator in [true, false] {
            for hasTrialService in [true, false] {
                let debug = Environment.source(
                    options: options, build: build(isDebug: true, isSimulator: isSimulator), hasTrialService: hasTrialService
                )
                #expect(debug != .live)
            }
        }
        #expect(Environment.source(options: options, build: build(isDebug: false, isSimulator: true), hasTrialService: false) == .none)
        #expect(
            Environment.source(options: options, build: build(isDebug: false), hasTrialService: false)
                == (options.useMockEngine ? .none : .live)
        )
        let mac = Environment.Build(isReleased: false, isDebug: false, isSimulator: false)
        #expect(Environment.source(options: options, build: mac, hasTrialService: false) == .none)
    }

    @Test("A debug build has the feature only when it is asked for", arguments: [
        ([], false, Environment.Source.none), ([], true, .trial), (["--instant-notifications", "local"], false, .trial),
        (["--mock-engine"], true, .none), (["--mock-engine", "--instant-notifications", "on"], true, .demo),
        (["--mock-engine", "--instant-notifications", "local"], false, .none), (["--instant-notifications", "demo"], false, .none),
    ])
    func debugBuild(arguments: [String], hasTrialService: Bool, source: InstantNotificationEnvironment.Source) {
        let options = MessengerLaunchOptions(arguments: arguments)
        #expect(Environment.source(options: options, build: build(isDebug: true), hasTrialService: hasTrialService) == source)
    }

    @Test("iPhone and iPad have the feature, the Mac does not")
    func released() {
        #if os(iOS)
        #expect(Environment.isReleased)
        #else
        #expect(!Environment.isReleased)
        #endif
        #expect(Environment.Build.current.isDebug)
    }

    @Test("A trial app names its own service, never the real one")
    func trialService() throws {
        let relay = "87290cf6a3d02f709acc124fa2ba1cad"
        let trial = try #require(TrialNotifier(info: ["Server": "mac.local:4343", "Relay": relay]))
        #expect(trial.server == NodeEndpoint(host: "mac.local", port: 4343))
        #expect(trial.relay == Data(hex: relay) && trial.publicKey == NotifierKey.local)
        let own = Identity().publicKey
        #expect(TrialNotifier(info: ["Server": "192.0.2.1:4343", "PublicKey": own.hex])?.publicKey == own)
        #expect(TrialNotifier(info: ["Server": "192.0.2.1:4343", "PublicKey": NotifierKey.release.hex]) == nil)
        for info: Any? in [nil, "mac.local:4343", [String: String](), ["Server": "mac.local"], ["Server": "mac.local:0"],
                           ["Server": "mac.local:4343", "PublicKey": "00"]] {
            #expect(TrialNotifier(info: info) == nil)
        }
        #expect(TrialNotifier.current == nil)
    }

    @Test("A demo state without the mock engine gives no service", arguments: InstantNotificationEnvironment.Sample.allCases)
    func demoNeedsTheMockEngine(sample: InstantNotificationEnvironment.Sample) {
        let options = MessengerLaunchOptions(arguments: ["--instant-notifications", sample.rawValue])
        #expect(InstantNotificationEnvironment.sample(options: options) == nil)
        #expect(InstantNotificationEnvironment.service(options: options) == nil)
        let demo = MessengerLaunchOptions(arguments: ["--mock-engine", "--instant-notifications", sample.rawValue])
        #expect(InstantNotificationEnvironment.sample(options: demo) == sample)
    }

    @Test("The Mac has no Instant notifications, not even in a demo run")
    func macHasNone() {
        #if os(macOS)
        for sample in InstantNotificationEnvironment.Sample.allCases {
            let options = MessengerLaunchOptions(arguments: ["--mock-engine", "--instant-notifications", sample.rawValue])
            #expect(InstantNotificationEnvironment.service(options: options) == nil)
        }
        #expect(!InstantNotificationEnvironment.shared.isAvailable)
        #endif
    }

    @Test("The words are those of the design")
    func words() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let design = try String(contentsOf: root.appending(path: "design/shared/instant-notifications.js"), encoding: .utf8)
        typealias Words = InstantNotificationText
        let texts = [
            Words.title, Words.noticeTitle, Words.summary, Words.next, Words.explanation, Words.policy, Words.off, Words.denied,
            Words.pending, Words.removing, Words.otherServers, Words.addServer, Words.identityRemoval,
            SupportContact.privacyPolicyURL.absoluteString, AppLockErasureText.warning,
        ] + Words.sections.flatMap { [$0.title] + $0.paragraphs }
        for text in texts {
            #expect(design.contains(text), "\(text)")
        }
    }

    @Test("The final warnings say that the link goes, only for a linked address")
    func identityWarnings() {
        let sentence = InstantNotificationText.identityRemoval
        let deletion = IdentityDeletionText.alertMessage(suffix: "83ecabeb")
        #expect(!deletion.contains(sentence))
        #expect(IdentityDeletionText.alertMessage(suffix: "83ecabeb", isLinked: true) == deletion + " " + sentence)
        let replacement = IdentityImportText.replaceAlert(currentSuffix: "83ecabeb", newSuffix: "86f319bc")
        #expect(!replacement.contains(sentence))
        #expect(
            IdentityImportText.replaceAlert(currentSuffix: "83ecabeb", newSuffix: "86f319bc", isLinked: true)
                == replacement + " " + sentence
        )
        let erasure = AppLockErasureText.alertMessage(isLinked: false)
        #expect(erasure == AppLockErasureText.warning)
        #expect(AppLockErasureText.alertMessage(isLinked: true) == erasure + " " + sentence)
    }

    @Test("The key of a release belongs to the address of the service, and is not the one of this debug build")
    func keys() throws {
        let release = try #require(NotifierDestination(publicKey: NotifierKey.release))
        #expect(release.hash == Data(hex: "832ab4803d8e7392738ff82c058af694"))
        let debug = try #require(NotifierDestination(publicKey: NotifierKey.current))
        #expect(debug.hash == Data(hex: "5f67d755f87241b8193c380a96899503"))
        #expect(NotifierKey.server.host == "127.0.0.1")
        #expect(NotifierKey.relay == MagHopInbox.destination)
    }

    @Test("The push service of a build follows from its profile; without one it is production", arguments: [
        ("development", NotifierRequest.Environment.sandbox), ("production", .production), (nil, .production),
    ] as [(String?, NotifierRequest.Environment)])
    func pushEnvironment(value: String?, environment: NotifierRequest.Environment) throws {
        let entitlements = value.map { ["aps-environment": $0] } ?? [:]
        let list = try PropertyListSerialization.data(fromPropertyList: ["Entitlements": entitlements], format: .xml, options: 0)
        #expect(PushEnvironment.of(profile: Data([0x30, 0x82, 0xFF]) + list + Data([0x00, 0xA0])) == environment)
        #expect(PushEnvironment.of(profile: Data(list.prefix(60))) == .production)
        #expect(PushEnvironment.of(profile: nil) == .production)
    }

    @Test("Quiet delivery counts as allowed, and an unknown state as no answer")
    func permissions() {
        #expect(NotificationAuthorization.Status.provisional.permission == .allowed)
        #expect(NotificationAuthorization.Status.authorized.permission == .allowed)
        #expect(NotificationAuthorization.Status.denied.permission == .denied)
        #expect(NotificationAuthorization.Status.notRequested.permission == .undecided)
        #expect(NotificationAuthorization.Status.unknown.permission == nil)
    }

    /// Reads a property list of the two apps in `App/`.
    private func appFile(_ path: String) throws -> [String: Any] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "App/" + path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The iPhone app has the push entitlement, the Mac app does not")
    func entitlements() throws {
        #expect(try appFile("MagHop/MagHop.entitlements")["aps-environment"] as? String == "development")
        for name in ["MagHopMac", "MagHopMac-Release"] {
            #expect(try !appFile("MagHopMac/\(name).entitlements").keys.contains { $0.hasSuffix("aps-environment") })
        }
    }

    @Test("The privacy manifest names what the server of Instant notifications keeps", arguments: [
        "UserID", "DeviceID", "OtherUsageData",
    ])
    func privacyManifest(type: String) throws {
        let manifest = try appFile("MagHop/PrivacyInfo.xcprivacy")
        let types = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let entry = try #require(types.first { $0["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataType" + type })
        #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
        #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        #expect(entry["NSPrivacyCollectedDataTypePurposes"] as? [String] == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
    }
}
