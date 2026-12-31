// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import SwiftUI
import Testing

@Suite("Screens pushed as routes")
struct RoutePushTests {
    private let maya = Data(repeating: 0xEE, count: 16)

    /// The screens that may be pushed outside the path of their stack, by the file that does,
    /// because nothing in them pushes a `MainRoute`. SwiftUI never shows a route pushed over a
    /// screen that is not in the path: Delivery path did not open from the contact details of an
    /// active peer.
    private static let leaves: Set<String> = [
        "AppLockSettingsView AppLockFlowView",
        "ConnectionView ServerFormView",
        "IdentityBackupViews BackupPasswordStage",
        // Save opens the chat there, not the contact details.
        "MacAddContactPanel ReviewContactView",
        "PersonalStatusViews StatusPrivacyView",
        "ServerDetailView ServerFormView",
        "ServerListView ServerFormView",
        "VoiceNoteSettingsView TranscriptionLanguageSettingsView",
    ]

    #if os(macOS)
    /// Reads the sources: a screen that leads further must be a `MainRoute`.
    @Test("Only screens that lead no further are pushed outside the path")
    func onlyLeavesAreOutsideThePath() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/MessengerUI")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let push = #/(?:NavigationLink\s*|navigationDestination\((?:item|isPresented):[^{]*\)\s*)\{(?:\s*\w+\s+in\b)?\s*(\w+)/#
        var pushed: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in source.matches(of: push) {
                pushed.insert("\(file.deletingPathExtension().lastPathComponent) \(match.1)")
            }
        }
        #expect(pushed.subtracting(Self.leaves).isEmpty, "Make these a MainRoute, or list them if they lead no further")
        #expect(Self.leaves.subtracting(pushed).isEmpty, "No longer there")
    }
    #endif

    /// A second tap while the screen comes in does not open it twice.
    @MainActor
    @Test func pushesEachScreenOnce() {
        var path: [MainRoute] = [.connection]
        let pushRoute = PushRoute(on: Binding(get: { path }, set: { path = $0 }))
        pushRoute(.contact(maya, offersMessage: true))
        pushRoute(.contact(maya, offersMessage: true))
        pushRoute(.deliveryPath(maya))
        #expect(path == [.connection, .contact(maya, offersMessage: true), .deliveryPath(maya)])
    }

    /// A radio that is on closes its setup and its settings in one step, back to Connection.
    @MainActor
    @Test func leavesTheRadioSetup() {
        var path: [MainRoute] = [
            .settings, .connection, .radio, .radioSetup(.method), .radioSetup(.wifi), .radioSetup(.settings), .radioSetup(.review),
        ]
        let pushRoute = PushRoute(on: Binding(get: { path }, set: { path = $0 }))
        pushRoute.leave { [.radioSetup(.review), .radioSetup(.settings)].contains($0) }
        #expect(path.last == .radioSetup(.wifi))
        pushRoute.leave { $0.isRadio }
        #expect(path == [.settings, .connection])
        pushRoute.leave { $0.isRadio }
        #expect(path == [.settings, .connection])
    }

    /// The details of an active peer stay over Connection, and not beside a chat, in every
    /// layout and while iPhone Duo opens and closes.
    @Test func peerDetailsStayOverConnection() {
        let path: [MainRoute] = [.connection, .contact(maya, offersMessage: true), .deliveryPath(maya)]
        let routes = SplitRoutes(path: path)
        #expect(routes.sheet == 0..<3)
        #expect(routes.contact == nil)
        var place = DuoOverlayPlace()
        for isSplit in [false, true, false] {
            place.follow(path, isSplit: isSplit)
            #expect(!place.usesSheet(path, isSplit: isSplit))
            #expect(place.fillsDisplay(path, isSplit: isSplit) == isSplit)
        }
    }
}
