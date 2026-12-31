// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The panel of a server that can't be reached, on iPad and Mac.
@Suite("Panel of a server that can't be reached")
@MainActor
struct ConnectionIssuePanelTests {
    private let server = ServerEntry(name: "Demo Server", host: "192.0.2.10", port: 4242)

    /// It shows for the two problems, and stays while the app connects to a changed server.
    @Test func whenItShows() throws {
        let issue = try #require(ConnectionIssue(phase: .unreachable(retryAt: nil, reason: "timed out"), server: server))
        #expect(ConnectionIssuePanel.isShown(issue: issue, phase: .unreachable(retryAt: nil, reason: "timed out"), wasShown: false))
        #expect(ConnectionIssuePanel.isShown(issue: nil, phase: .connecting, wasShown: true))
        #expect(!ConnectionIssuePanel.isShown(issue: nil, phase: .connecting, wasShown: false))
        for phase in [ConnectionPhase.connected, .off, .lost(retryAt: nil, reason: "reset")] {
            #expect(!ConnectionIssuePanel.isShown(issue: nil, phase: phase, wasShown: true))
        }
    }

    /// Local access off names the settings of the system.
    @Test func messages() throws {
        let denied = try #require(ConnectionIssue(phase: .localNetworkDenied, server: server))
        #if os(macOS)
        #expect(ConnectionIssuePanel.message(of: denied)
            == "Allow Local Network access in System Settings to reach this server, or choose another server.")
        #endif
        let silent = try #require(ConnectionIssue(phase: .unreachable(retryAt: nil, reason: "timed out"), server: server))
        #expect(ConnectionIssuePanel.message(of: silent) == ConnectionPhase.unreachableNotice)
    }

    /// What was typed as public name comes back when the screen is built again.
    @Test func nameBeingTyped() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NameEditing-\(UUID().uuidString)")
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16)), store: try MessengerStore(directory: folder)
        )
        let editing = DisplayNameEditing()
        #expect(editing.form(for: model).displayName == model.settings.displayName)
        editing.text = "Unsaved name"
        #expect(editing.form(for: model).displayName == "Unsaved name")
        #expect(model.settings.displayName != "Unsaved name")
    }
}
