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

    @Test("The service on this Mac is asked for with the real engine")
    func localService() {
        let options = MessengerLaunchOptions(arguments: ["--instant-notifications", "local"])
        #expect(!options.useMockEngine)
        #expect(options.instantNotifications == "local")
        #expect(InstantNotificationEnvironment.usesLocalService(options: options))
        #expect(InstantNotificationEnvironment.sample(options: options) == nil)
        #expect(!InstantNotificationEnvironment.usesLocalService(options: MessengerLaunchOptions(arguments: [])))
    }

    @Test("A demo state without the mock engine gives no service", arguments: InstantNotificationEnvironment.Sample.allCases)
    func demoNeedsTheMockEngine(sample: InstantNotificationEnvironment.Sample) {
        let options = MessengerLaunchOptions(arguments: ["--instant-notifications", sample.rawValue])
        #expect(InstantNotificationEnvironment.sample(options: options) == nil)
        #expect(!InstantNotificationEnvironment.usesLocalService(options: options))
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
        #expect(!InstantNotificationEnvironment.isReleased)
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
}
