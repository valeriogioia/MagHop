// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif

/// The sheet about a file and our radio (design/radio-send/README.md).
@Suite("Radio file sheet")
@MainActor
struct RadioFileSheetTests {
    /// What the sheet asks, which a test can change.
    @Observable @MainActor
    final class Asked {
        var question: RadioFileQuestion?

        /// Creates the holder of a question.
        init(_ question: RadioFileQuestion?) { self.question = question }
    }

    /// A question about a file that waits until the end of 24 hours, or about a draft.
    private static func question(large: Bool = false, server: Bool = true, isSent: Bool = true) -> RadioFileQuestion {
        var question = RadioFileQuestion(item: .file, size: 680_000, isTooLarge: large, hasServer: server)
        if isSent { question.deadline = Date(timeIntervalSince1970: 1_000_000 + 24 * 3600) }
        return question
    }

    /// Nothing larger than the limit goes by radio, whatever changed while the sheet was open.
    @Test func answersOnlyWhatIsPossibleNow() throws {
        let asked = Asked(Self.question())
        let request = try #require(RadioFileRequest { _ in asked.question } answer: { _ in })
        #expect(request.allows(byRadio: true) && request.allows(byRadio: false))
        asked.question = Self.question(large: true)
        #expect(!request.allows(byRadio: true) && request.allows(byRadio: false))
        asked.question = Self.question(server: false)
        #expect(request.allows(byRadio: true) && !request.allows(byRadio: false))
        asked.question = Self.question(large: true, server: false)
        #expect(!request.allows(byRadio: true) && !request.allows(byRadio: false))
        asked.question = nil
        #expect(!request.allows(byRadio: true) && !request.allows(byRadio: false))
        #expect(RadioFileRequest { _ in asked.question } answer: { _ in } == nil)
    }

    /// A server that ends the question about a draft leads to Send and says so. A radio that is gone, and
    /// Back to draft, lead to the field; an answer leads nowhere.
    @Test func returnsToTheDraft() {
        let server = RadioFileRequest.End.obsolete.focusInDraft(isConnected: true)
        #expect(server?.target == .send && server?.text == "Server available. Your draft is ready to send.")
        for (end, isConnected) in [(RadioFileRequest.End.obsolete, false), (.dismissed, true), (.dismissed, false)] {
            let next = end.focusInDraft(isConnected: isConnected)
            #expect(next?.target == .composer && next?.text == nil)
        }
        #expect(RadioFileRequest.End.chosen.focusInDraft(isConnected: true) == nil)
    }

    /// The filled answer has the colors of the design, dark on lime and on blue in the dark looks.
    @Test(arguments: [
        (MagHopTheme.pop, ColorScheme.dark, 0xDDFF29, 0x101114), (.glass, .dark, 0x80AEFF, 0x10141C),
        (.pop, .light, 0x0A32E5, 0xFFFFFF), (.glass, .light, 0x164FB2, 0xFFFFFF),
    ])
    func colors(theme: MagHopTheme, scheme: ColorScheme, fill: Int, text: Int) {
        let colors = RadioFileButtonStyle.colors(theme, scheme)
        #expect(Self.hex(colors.fill) == fill && Self.hex(colors.text) == text)
    }

    /// A color as 0xRRGGBB.
    private static func hex(_ color: Color) -> Int {
        let value = color.resolve(in: EnvironmentValues())
        return [value.red, value.green, value.blue].reduce(0) { $0 << 8 | Int(($1 * 255).rounded()) }
    }

    #if os(macOS)
    /// The sheet draws every case, and closes by itself when a server is there again. With `MAGHOP_PICTURES` set
    /// to a folder the pictures are written there.
    @Test(arguments: [false, true], [false, true])
    func drawsAndCloses(large: Bool, server: Bool) async throws {
        for (theme, scheme) in [(MagHopTheme.pop, ColorScheme.light), (.pop, .dark), (.glass, .light), (.glass, .dark)] {
            let asked = Asked(Self.question(large: large, server: server))
            let request = try #require(RadioFileRequest { _ in asked.question } answer: { _ in })
            var ends: [RadioFileRequest.End] = []
            let sheet = RadioFileSheet(request: request) { ends.append($0) }
                .environment(\.radioFileSheetTime, Date(timeIntervalSince1970: 1_000_000))
                .environment(\.magHopTheme, theme)
                .environment(\.colorScheme, scheme)
                .environment(\.displayScale, 2)
            let host = NSHostingView(rootView: sheet)
            let size = host.fittingSize
            #expect(size.width == 426 && (220 ... 330).contains(size.height), "\(size)")
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = host
            defer { window.contentView = nil }
            for _ in 0 ..< 4 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(ends.isEmpty)
            if let folder = ProcessInfo.processInfo.environment["MAGHOP_PICTURES"] {
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let name = "sheet-\(large ? "large" : "send")-\(server ? "server" : "alone")-\(theme)-\(scheme).png"
                try bitmap.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
            }
            asked.question = nil
            for _ in 0 ..< 100 where ends.isEmpty {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(ends == [.obsolete])
        }
    }

    /// The last server is removed while the question is open: it stays, without Wait for server, and has it
    /// again with a new server.
    @Test func followsTheServersWhileOpen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-review-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        RadioSendBoard.seed(store, now: Date())
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "192.0.2.10", port: 4_242), displayName: "Ada"))
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        RadioSendBoard.addRadio(to: model)
        model.restartServerGrace()
        await RadioSendBoard.review.prepare(model)
        let id = try #require(model.messages(with: RadioSendBoard.peer).last).id
        /// What the message asks.
        func question() -> RadioFileQuestion? {
            model.messages(with: RadioSendBoard.peer).first { $0.id == id }.flatMap { model.radioDecision(for: $0) }
        }
        for _ in 0 ..< 400 where question() == nil { try await Task.sleep(for: .milliseconds(50)) }
        let request = try #require(RadioFileRequest { _ in question() } answer: { _ in })
        #expect(request.allows(byRadio: true) && request.allows(byRadio: false))
        let servers = ServersModel(model: model)
        for server in servers.servers { #expect(await servers.remove(server.id).isSaved) }
        #expect(model.settings.servers.isEmpty && request.allows(byRadio: true) && !request.allows(byRadio: false))
        #expect(request.current()?.cancelTitle == "Decide later")
        #expect(await servers.add(ServerDraft(name: "Cabin", host: "192.0.2.20")).isSaved)
        #expect(request.allows(byRadio: true) && request.allows(byRadio: false))
    }

    /// Review is in the chat under the message that asks, and no question opens by itself.
    /// Without a saved server a message that waits for one says what is missing.
    @Test(arguments: [RadioSendBoard.review, .reviewLarge, .waiting])
    func reviewIsInTheChat(_ board: RadioSendBoard) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-review-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        RadioSendBoard.seed(store, now: Date())
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16)), store: store)
        RadioSendBoard.addRadio(to: model)
        model.restartServerGrace()
        await board.prepare(model)
        let id = try #require(model.messages(with: RadioSendBoard.peer).last).id
        let isWaiting = board == .waiting
        if isWaiting { model.settings.servers = .none }
        /// What the message asks.
        func question() -> RadioFileQuestion? {
            model.messages(with: RadioSendBoard.peer).first { $0.id == id }.flatMap { model.radioDecision(for: $0) }
        }
        for _ in 0 ..< 400 where question() == nil && !isWaiting { try await Task.sleep(for: .milliseconds(50)) }
        #expect(question()?.isTooLarge == (isWaiting ? nil : board == .reviewLarge) && question()?.name == (isWaiting ? nil : "Trail map.pdf"))
        for (theme, width) in [(MagHopTheme.pop, 640.0), (.glass, 330)] {
            let size = CGSize(width: width, height: 620)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ChatView(model: model, destination: RadioSendBoard.peer)
                .environment(\.magHopTheme, theme).environment(\.colorScheme, .light).environment(\.displayScale, 2))
            window.contentView = host
            defer { window.contentView = nil }
            for _ in 0 ..< 10 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(window.attachedSheet == nil && (question() == nil) == isWaiting)
            if let folder = ProcessInfo.processInfo.environment["MAGHOP_PICTURES"] {
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("chat-\(board.rawValue)-\(theme).png"))
            }
        }
    }
    #endif
}
