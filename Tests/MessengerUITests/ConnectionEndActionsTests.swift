// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import Testing

/// The buttons at the end of Connection, in the first setup and outside it.
@Suite("Buttons at the end of Connection")
@MainActor
struct ConnectionEndActionsTests {
    /// Every state of the connection.
    private nonisolated static let phases: [ConnectionPhase] = [
        .connected, .connecting, .off, .localNetworkDenied,
        .delayed(until: .distantFuture, reason: "waiting"), .lost(retryAt: nil, reason: "timed out"),
        .unreachable(retryAt: nil, reason: "timed out"),
    ]

    /// The first setup has nothing to go back to, so every state leads to the chats.
    @Test(arguments: phases)
    func setupAlwaysLeadsToTheChats(_ phase: ConnectionPhase) {
        #expect(ConnectionOverviewView.endActions(for: phase, isFirstSetup: true).contains(.openChats))
        // Without a server there is nothing to connect here.
        #expect(ConnectionOverviewView.endActions(for: phase, isFirstSetup: false, hasServers: false) == [.openChats])
    }

    /// The way out comes last, after what the board has.
    @Test func recoveryComesFirst() {
        #expect(ConnectionOverviewView.endActions(for: .unreachable(retryAt: nil, reason: "timed out"), isFirstSetup: true)
            == [.tryAgain, .editServer, .openChats])
        #expect(ConnectionOverviewView.endActions(for: .localNetworkDenied, isFirstSetup: true)
            == [.openSystemSettings, .chooseAnotherServer, .openChats])
    }

    /// Outside the setup a failure keeps the two buttons of its board, and Back leads to the chats.
    @Test func failuresKeepTwoButtonsOutsideTheSetup() {
        #expect(ConnectionOverviewView.endActions(for: .unreachable(retryAt: nil, reason: "timed out"), isFirstSetup: false)
            == [.tryAgain, .editServer])
        #expect(ConnectionOverviewView.endActions(for: .localNetworkDenied, isFirstSetup: false)
            == [.openSystemSettings, .chooseAnotherServer])
    }

    /// With a radio saved beside the server, every state leads to the chats, after the recovery of the server.
    @Test(arguments: phases)
    func aRadioKeepsTheWayToTheChats(_ phase: ConnectionPhase) {
        let actions = ConnectionOverviewView.endActions(for: phase, isFirstSetup: false, hasRadio: true)
        #expect(actions.last == .openChats)
        #expect(actions == ConnectionOverviewView.endActions(for: phase, isFirstSetup: true))
    }

    #if DEBUG
    /// What is wrong with a server stands at the page without a radio, under the row of the servers while the
    /// radio is away too, and only at the server while the radio works.
    @Test func putsTheNoticeWhereItBelongs() async throws {
        for (board, place, label) in [
            (RadioBoard.serverFailed, ConnectionOverviewView.NoticePlace.servers, "Connected"),
            (.connectingAlone, .row, "Connecting to radio…"), (.bothFailed, .row, "Disconnected"),
        ] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-notice-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = try MessengerStore(directory: directory)
            store.updateSettings(AppSettings(servers: try #require(board.servers), displayName: "Maya"))
            let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
            #expect(ConnectionOverviewView.noticePlace(in: model) == .page)
            model.handle(.connection(.waitingToReconnect(retryAt: Date().addingTimeInterval(30), reason: "timed out")))
            let radio = board.radio()
            model.radio = radio
            for _ in 0 ..< 600 where board != .connectingAlone && radio.state == .connecting { try await Task.sleep(for: .milliseconds(50)) }
            #expect(ConnectionOverviewView.noticePlace(in: model) == place, "\(board)")
            #expect(model.overallLabel(now: Date()) == label, "\(board)")
            radio.remove()
            #expect(ConnectionOverviewView.noticePlace(in: model) == .page && model.overallLabel(now: Date()) == "Server unreachable")
        }
    }

    /// The iPad sheet has Open chats and no Done without a saved server, and after a setup with both routes.
    /// Without support for radios it always has Done.
    @Test func endsTheSheetWithOpenChats() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-sheet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        store.updateSettings(AppSettings(servers: .none, displayName: "Maya"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        #expect(!ConnectionOverviewView.endsSheet(of: model, afterSetup: false))
        model.radio = RadioBoard.noRoutes.radio()
        #expect(ConnectionOverviewView.endsSheet(of: model, afterSetup: false), "a radio alone")
        model.radio?.remove()
        #expect(ConnectionOverviewView.endsSheet(of: model, afterSetup: false), "no route")
        let server = try #require(ServerList(servers: [ServerEntry(name: "Home", host: "192.0.2.10")]))
        store.updateSettings(AppSettings(servers: server, displayName: "Maya"))
        let both = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        both.radio = RadioBoard.firstBoth.radio()
        #expect(both.hasBothRoutes && ConnectionOverviewView.endsSheet(of: both, afterSetup: true))
        #expect(!ConnectionOverviewView.endsSheet(of: both, afterSetup: false))
        both.radio?.remove()
        #expect(!both.hasBothRoutes && !ConnectionOverviewView.endsSheet(of: both, afterSetup: true))
    }
    #endif

    /// The other states have the same buttons in both places.
    @Test(arguments: phases)
    func otherStatesAreTheSame(_ phase: ConnectionPhase) {
        switch phase {
        case .unreachable, .localNetworkDenied: return
        default: break
        }
        #expect(ConnectionOverviewView.endActions(for: phase, isFirstSetup: true)
            == ConnectionOverviewView.endActions(for: phase, isFirstSetup: false))
    }
}
