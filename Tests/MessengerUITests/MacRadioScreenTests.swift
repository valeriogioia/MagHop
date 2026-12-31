// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS) && DEBUG
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The radio boards in the Connection pane of the Mac's Settings, in a window that is never shown. With
/// `MAGHOP_PICTURES` set to a folder their pictures are written there, to be laid beside the boards.
@Suite("Radio screens on the Mac")
@MainActor
struct MacRadioScreenTests {
    /// The width of the pane beside the sidebar.
    private static let size = CGSize(width: MacLayout.settingsWindow.width - MacLayout.settingsSidebar, height: 700)

    /// Every board of the setup and of the details draws its screen.
    @Test(arguments: RadioBoard.allCases.filter { $0.isWithoutRadio || !$0.routes.isEmpty || $0 == .bluetooth || $0 == .unresponsive })
    func draws(_ board: RadioBoard) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-radio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        for server in model.engineServers { model.handle(.serverStatus(id: server.id, .connected)) }
        model.handle(.connection(.connected))
        model.radio = board.radio()
        let setup = try #require(model.radioSetup)
        board.prepare(setup)
        RadioBoard.confirmsRemoval = false

        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Pane(model: model, path: board.routes, asksForRemoval: board == .remove))
        window.contentView = host
        defer { window.contentView = nil }
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
        }

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(Self.size.width) * 2, pixelsHigh: Int(Self.size.height) * 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = Self.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(try inkedRows(of: bitmap) > 20, "\(board) is empty")
        if let folder = ProcessInfo.processInfo.environment["MAGHOP_PICTURES"] {
            let file = URL(fileURLWithPath: folder).appendingPathComponent("mac-\(board.rawValue.dropFirst("radio-".count)).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: file)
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
        /// Whether to draw the question before the radio is removed, which is a sheet with a window of its own.
        let asksForRemoval: Bool

        /// The stack, as in the Settings window.
        var body: some View {
            NavigationStack(path: $path) {
                MacRouteView(route: .connection, model: model, path: $path)
                    .macRouteDestinations(model: model, path: $path)
            }
            .overlay { if asksForRemoval { MacRemoveRadioSheet(name: "RNode Alba", remove: {}, close: {}) } }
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
