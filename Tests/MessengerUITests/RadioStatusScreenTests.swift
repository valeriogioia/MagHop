// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS) && DEBUG
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// Chats, Connection and Message info with a saved radio, read as VoiceOver does (design/radio/README.md, Server
/// and radio together, and design/radio-send/README.md, Text with no saved server). With `MAGHOP_PICTURES` set to
/// a folder their pictures are written there.
@Suite("Status with a server and a radio", .serialized)
@MainActor
struct RadioStatusScreenTests {
    /// Writes the picture of an open stage.
    private func picture(_ name: String, of stage: AccessibilityStage) throws {
        guard let folder = ProcessInfo.processInfo.environment["MAGHOP_PICTURES"] else { return }
        let host = try #require(stage.window.contentView)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// A model with the server of a board, which timed out, and its radio.
    private func model(of board: RadioBoard, in directory: URL) async throws -> MessengerModel {
        let store = try MessengerStore(directory: directory)
        store.updateSettings(AppSettings(servers: try #require(board.servers), displayName: "Maya"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        let status = ConnectionStatus.waitingToReconnect(retryAt: Date().addingTimeInterval(600), reason: "timed out")
        for server in model.engineServers { model.handle(.serverStatus(id: server.id, status)) }
        model.handle(.connection(status))
        let radio = board.radio()
        model.radio = radio
        for _ in 0 ..< 600 where board != .connectingAlone && radio.state == .connecting { try await Task.sleep(for: .milliseconds(50)) }
        return model
    }

    /// A folder for the data of one test.
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("maghop-status-\(UUID().uuidString)")
    }

    /// Each note and each action names its way, in the layout of iPhone and in that of the Mac. Once the radio
    /// works, the server only reads Disconnected.
    @Test(arguments: [RadioBoard.connectingAlone, .bothFailed, .serverFailed], [false, true])
    func connectionNamesTheWays(_ board: RadioBoard, isMac: Bool) async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try await model(of: board, in: directory)
        let stage = AccessibilityStage(NavigationStack {
            ConnectionOverviewView(model: model, openChats: {}, editServer: {}, chooseServer: {})
        }.environment(\.magHopSettingsPane, isMac))
        defer { stage.close() }
        let status = [RadioBoard.connectingAlone: "Connecting to radio…", .bothFailed: "Disconnected"][board] ?? "Connected"
        #expect(try await stage.shows(status))
        #expect(try await stage.shows("Open chats"))
        try picture("connection-\(isMac ? "mac" : "phone")-\(board.rawValue)", of: stage)
        // On the Mac the note is part of the row of its server.
        let server = try #require(model.settings.servers.servers.first).label
        let row = try #require(try await stage.element(isMac ? server : "TCP servers, 1 saved, Disconnected"))
        let words = row.accessibilityLabel?() ?? ""
        #expect(words.contains("Disconnected") && !words.contains("unreachable"), "\(words)")
        if isMac {
            #expect(words.contains("The server did not respond.") == (board != .serverFailed), "\(words)")
            #expect(try await stage.shows(board == .serverFailed ? "Radio only · 0 of 1 TCP server connected" : "0 of 1 TCP server connected"))
        } else if board == .serverFailed {
            #expect(try await stage.lacks("TCP servers. The server did not respond."))
        } else {
            #expect(try await stage.shows("TCP servers. The server did not respond."))
        }
        switch board {
        case .bothFailed:
            #expect(try await stage.shows("RNode Alba. The radio stopped responding."))
            #expect(try await stage.shows("Reconnect, RNode Alba"))
            #expect(try await stage.shows("Try again, server"))
            #expect(try await stage.shows("Edit server"))
            #expect(try await stage.lacks("Retry now"))
        default:
            #expect(try await stage.lacks("Try again"))
            #expect(try await stage.lacks("Retry now"))
        }
    }

    /// The status in Chats is Connecting during the first attempt of the radio, on every device.
    @Test func chatsSaysConnecting() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try await model(of: .connectingAlone, in: directory)
        let stage = AccessibilityStage(ChatsView(model: model) { _ in })
        defer { stage.close() }
        #expect(try await stage.element("Connecting", isExact: true) != nil)
        try picture("chats-first-attempt", of: stage)
        let mac = AccessibilityStage(MacChatsStatus(model: model, isCompact: false) {})
        defer { mac.close() }
        #expect(try await mac.element("Connecting", isExact: true) != nil)
        model.radio?.remove()
        #expect(try await stage.element("Disconnected", isExact: true) != nil)
    }

    /// Message info explains what a text waits for, in the words of the design.
    @Test(arguments: [
        (RadioSendBoard.textAwayInfo, "Reconnect your radio or add a server in Connection before the deadline."),
        (.textServerInfo, "MagHop can retry before the deadline if a server connects or your radio hears from your contact."),
    ])
    func messageInfoExplainsTheWait(_ board: RadioSendBoard, hint: String) async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        RadioSendBoard.seed(store, now: Date())
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "192.0.2.10", port: 4_242), displayName: "Ada"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        RadioSendBoard.addRadio(to: model, for: board)
        await board.prepare(model)
        let id = try #require(model.messages(with: RadioSendBoard.peer).last).id
        let stage = AccessibilityStage(NavigationStack {
            MessageInfoView(model: model, destination: RadioSendBoard.peer, messageID: id)
        })
        defer { stage.close() }
        #expect(try await stage.shows(hint))
        try picture("message-info-\(board == .textAwayInfo ? "radio-away" : "server-away")", of: stage)
    }
}
#endif
