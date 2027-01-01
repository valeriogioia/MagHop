// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS) && DEBUG
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The radio boards in the Connection pane of the Mac's Settings, and those of the first setup in its
/// window, in a window that is never shown. With
/// `MAGHOP_PICTURES` set to a folder their pictures are written there, to be laid beside the boards.
@Suite("Radio screens on the Mac")
@MainActor
struct MacRadioScreenTests {
    /// The width of the pane beside the sidebar.
    private static let size = CGSize(width: MacLayout.settingsWindow.width - MacLayout.settingsSidebar, height: 700)

    /// The size of the setup's window on its boards.
    private static let setupSize = CGSize(width: 626, height: 828)

    /// Every board of the setup and of the details draws its screen.
    @Test(arguments: RadioBoard.allCases.filter { ![.bluetoothOff, .notAllowed, .pairing, .forgotten].contains($0) })
    func draws(_ board: RadioBoard) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-radio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let store = try MessengerStore(directory: directory)
        var settings = store.settings
        settings.displayName = "Maya"
        // The first setup with nothing chosen yet has no server to connect to.
        if !board.isFirstSetup || board.isWithoutServers || board == .firstBoth {
            settings.servers = try #require(ServerList(servers: [ServerEntry(name: "Prometheus One", host: "one.example", port: 4242)]))
        }
        store.updateSettings(settings)
        let model = MessengerModel(engine: engine, store: store)
        let status = board.hasFailedServer
            ? ConnectionStatus.waitingToReconnect(retryAt: Date().addingTimeInterval(600), reason: "timed out") : .connected
        for server in model.engineServers { model.handle(.serverStatus(id: server.id, status)) }
        model.handle(.connection(status))
        model.radio = board.radio()
        let setup = try #require(model.radioSetup)
        board.prepare(setup)
        let first = model.settings.servers.primary
        if board.isWithoutServers || board.hasFailedServer { await board.prepare(model) }
        #expect(model.settings.servers.isEmpty == board.isWithoutServers)
        RadioBoard.confirmsRemoval = false

        let size = board.isFirstSetup ? Self.setupSize : Self.size
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let question = await question(of: board, server: first.id, model: model, setup: setup)
        let host = NSHostingView(rootView: Pane(
            model: model, path: board.routes(server: first.id), question: question, setup: board.isFirstSetup ? board.rawValue : nil
        ))
        window.contentView = host
        defer { window.contentView = nil }
        // A refused frequency needs a second attempt of the radio.
        for _ in 0..<(board == .unsupportedFrequency ? 40 : 12) {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
        }

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(try inkedRows(of: bitmap) > 20, "\(board) is empty")
        if let folder = ProcessInfo.processInfo.environment["MAGHOP_PICTURES"] {
            let file = URL(fileURLWithPath: folder).appendingPathComponent("mac-\(board.rawValue.dropFirst("radio-".count)).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: file)
        }
    }

    /// The question of a board that asks before a removal, once its radio has its state.
    private func question(of board: RadioBoard, server: UUID, model: MessengerModel, setup: RadioSetupModel) async -> MacRemoveSheet? {
        switch board {
        case .remove, .removeOnlyRadio:
            return MacRemoveSheet(
                title: "Remove radio?", message: setup.removalWarning(hasServers: !model.settings.servers.isEmpty),
                action: "Remove", remove: {}, close: {}
            )
        case .removeLast, .removeLastListening, .removeLastAway:
            for _ in 0..<100 where model.radio?.isReady != true && model.radio?.failure == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            let message = ServersModel(model: model).lastServerWarning(for: server) ?? ""
            return MacRemoveSheet(title: "Remove last server?", message: message, action: "Remove", remove: {}, close: {})
        default:
            return nil
        }
    }

    /// How many rows of pixels have text in them.
    private func inkedRows(of bitmap: NSBitmapImageRep) throws -> Int {
        let data = try #require(bitmap.bitmapData)
        return stride(from: 0, to: bitmap.pixelsHigh, by: 2).count { y in
            (0..<bitmap.pixelsWide).contains { x in
                let pixel = data + y * bitmap.bytesPerRow + x * 4
                return pixel[0] < 170 && pixel[1] < 170 && pixel[2] < 170 && pixel[3] > 200
            }
        }
    }

    /// The Connection pane with its path.
    private struct Pane: View {
        let model: MessengerModel
        @ViewState var path: [MainRoute]
        /// The question before a removal, which is a sheet with a window of its own.
        let question: MacRemoveSheet?
        /// The `--screen` value of a step of the first setup, which takes the place of the pane.
        let setup: String?

        /// The pane, or the first setup as its window has it.
        var body: some View {
            if let setup {
                OnboardingFlow(model: model, screen: setup) { _ in }
                    .frame(maxWidth: 560)
                    .environment(\.magHopTheme, .pop)
                    .environment(\.colorScheme, .light)
                    .environment(\.displayScale, 2)
                    .frame(width: MacRadioScreenTests.setupSize.width, height: MacRadioScreenTests.setupSize.height)
                    .background(MagHopSurface.background)
            } else {
                pane
            }
        }

        /// The stack, as in the Settings window.
        private var pane: some View {
            NavigationStack(path: $path) {
                MacRouteView(route: .connection, model: model, path: $path)
                    .macRouteDestinations(model: model, path: $path)
            }
            .overlay { question }
            .environment(\.magHopSettingsPane, true)
            .environment(\.magHopSettingsRowSymbols, true)
            .environment(\.magHopTheme, .pop)
            .environment(\.colorScheme, .light)
            .environment(\.displayScale, 2)
            .background(MagHopSurface.background)
            .frame(width: MacRadioScreenTests.size.width, height: MacRadioScreenTests.size.height)
        }
    }
}
#endif
