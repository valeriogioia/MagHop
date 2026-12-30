// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import MessengerUI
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

    @Test("Quiet delivery counts as allowed, and an unknown state as no answer")
    func permissions() {
        #expect(NotificationAuthorization.Status.provisional.permission == .allowed)
        #expect(NotificationAuthorization.Status.authorized.permission == .allowed)
        #expect(NotificationAuthorization.Status.denied.permission == .denied)
        #expect(NotificationAuthorization.Status.notRequested.permission == .undecided)
        #expect(NotificationAuthorization.Status.unknown.permission == nil)
    }
}
