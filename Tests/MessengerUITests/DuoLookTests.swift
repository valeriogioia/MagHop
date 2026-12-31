// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif

/// The look of iPhone Duo (design/duo/README.md, Components and states), against the values of
/// design/ipad/shared/base.css with design/duo/duo.css over it. `ConversationColorsTests` has the
/// colors of the other devices.
@MainActor
@Suite("iPhone Duo look")
struct DuoLookTests {
    /// The design's values for a theme in a color scheme.
    struct Look: Sendable, CustomTestStringConvertible {
        let theme: MagHopTheme
        let scheme: ColorScheme
        /// `--sent` and `--sent-ink`.
        let sent, sentInk: UInt32
        /// `--primary`, the fill of Send.
        let primary: UInt32
        /// `--chosen`, the selected chat.
        let chosen: UInt32
        /// `--bg`, `--ink` and `--muted`: the canvas with the header, and its text.
        let canvas, ink, muted: UInt32

        /// The name in the results.
        var testDescription: String { "\(theme.rawValue) \(scheme == .dark ? "dark" : "light")" }

        static let all = [
            Look(theme: .pop, scheme: .light, sent: 0x0A32E5, sentInk: 0xFFFFFF, primary: 0x0A32E5, chosen: 0x0A32E5,
                 canvas: 0xFAF9F5, ink: 0x101114, muted: 0x525562),
            Look(theme: .pop, scheme: .dark, sent: 0x0A32E5, sentInk: 0xFFFFFF, primary: 0xDDFF29, chosen: 0x0A32E5,
                 canvas: 0x101114, ink: 0xFAFAFA, muted: 0xBEC1CE),
            Look(theme: .glass, scheme: .light, sent: 0x145BBC, sentInk: 0xFFFFFF, primary: 0x164FB2, chosen: 0x145BBC,
                 canvas: 0xFCFCFF, ink: 0x121820, muted: 0x526174),
            Look(theme: .glass, scheme: .dark, sent: 0x204D8E, sentInk: 0xFFFFFF, primary: 0x164FB2, chosen: 0x22559C,
                 canvas: 0x10141C, ink: 0xEDF2FB, muted: 0xA8B7CC),
        ]
    }

    /// The environment of a view in this look, on iPhone Duo in `arrangement`.
    private func environment(_ look: Look, _ arrangement: DuoArrangement? = .single) -> EnvironmentValues {
        var values = EnvironmentValues()
        values.magHopTheme = look.theme
        values.colorScheme = look.scheme
        values.isDuo = true
        values.duoArrangement = arrangement
        return values
    }

    /// The 24-bit sRGB value of a color.
    private func rgb(_ color: Color, in environment: EnvironmentValues) -> UInt32 {
        let resolved = color.resolve(in: environment)
        return [resolved.red, resolved.green, resolved.blue].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    /// The WCAG contrast ratio of `text`, drawn with `opacity`, on `background`.
    private func contrast(_ text: UInt32, opacity: Double = 1, on background: UInt32) -> Double {
        /// The channels of a color, from 0 to 1.
        func channels(_ rgb: UInt32) -> [Double] {
            [16, 8, 0].map { Double((rgb >> UInt32($0)) & 255) / 255 }
        }
        /// The relative luminance of channels.
        func luminance(_ channels: [Double]) -> Double {
            zip(channels, [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                sum + part.1 * (part.0 <= 0.04045 ? part.0 / 12.92 : pow((part.0 + 0.055) / 1.055, 2.4))
            }
        }
        let below = channels(background)
        let drawn = zip(channels(text), below).map { $0 * opacity + $1 * (1 - opacity) }
        let (a, b) = (luminance(drawn), luminance(below))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("Bubbles, Send, the selected chat and the header have the design's colors", arguments: Look.all)
    func designColors(look: Look) {
        let environment = environment(look)
        let colors = environment.conversationColors
        #expect(rgb(colors.outgoingFill, in: environment) == look.sent)
        #expect(rgb(colors.outgoingText, in: environment) == look.sentInk)
        #expect(rgb(colors.action, in: environment) == look.primary)
        #expect(rgb(PadSelection.fill(theme: look.theme, scheme: look.scheme), in: environment) == look.chosen)
        let palette = look.theme.palette(for: look.scheme)
        #expect(rgb(palette.canvas, in: environment) == look.canvas)
        #expect(rgb(palette.ink, in: environment) == look.ink)
        #expect(rgb(palette.muted, in: environment) == look.muted)
        // The header is neutral: Pop draws the canvas, Glass leaves the system's bar.
        #expect(!colors.hasDarkHeader)
        if look.theme == .pop {
            #expect(rgb(colors.header, in: environment) == look.canvas)
            #expect(rgb(colors.headerText, in: environment) == look.ink)
        } else {
            #expect(colors.header.resolve(in: environment).opacity == 0)
        }
    }

    @Test("Text stands out with at least 4.5:1", arguments: Look.all)
    func contrasts(look: Look) {
        let environment = environment(look)
        let secondary = Double(environment.conversationColors.outgoingSecondary.resolve(in: environment).opacity)
        #expect(contrast(look.sentInk, on: look.sent) >= 4.5)
        #expect(contrast(look.sentInk, opacity: secondary, on: look.sent) >= 4.5)
        #expect(contrast(0xFFFFFF, on: look.chosen) >= 4.5)
        #expect(contrast(look.ink, on: look.canvas) >= 4.5)
        #expect(contrast(look.muted, on: look.canvas) >= 4.5)
    }

    @Test("Folding and opening never change a color", arguments: Look.all)
    func colorsStay(look: Look) {
        let half = CGRect(x: 0, y: 0, width: 669, height: 475)
        let poses: [DuoArrangement?] = [
            nil, .single, .columns(listWidth: 381, gap: 0),
            .seated(DuoSeats(above: half, below: half.offsetBy(dx: 0, dy: 475))),
        ]
        let bubbles = poses.map { pose in
            let environment = environment(look, pose)
            return rgb(environment.conversationColors.outgoingFill, in: environment)
        }
        #expect(Set(bubbles) == [look.sent])
    }

    @Test("The rows have the sizes of the design on iPhone Duo and their own elsewhere")
    func rowSizes() {
        for theme in MagHopTheme.allCases {
            let closed = ChatRowSizes(theme: theme, isDuo: true, isSplit: false)
            #expect(closed.avatar + 2 * closed.margin == 70 && closed.hasSeparators)
            let open = ChatRowSizes(theme: theme, isDuo: true, isSplit: true)
            #expect(open.avatar + 2 * open.margin == 65 && !open.hasSeparators)
            for isSplit in [false, true] {
                let other = ChatRowSizes(theme: theme, isDuo: false, isSplit: isSplit)
                #expect(other.avatar == theme.listAvatarSize && other.margin == (theme == .pop ? 11 : 9) && other.hasSeparators)
            }
        }
    }

    #if os(macOS)
    @Test("The rule between two columns stands at the edge and crosses nothing")
    func columnRuleStands() throws {
        let renderer = ImageRenderer(
            content: Color.white.frame(width: 80, height: 60).overlay(alignment: .leading) { ColumnRule() }
                .environment(\.colorScheme, .light)
        )
        let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        /// Whether the rule is drawn at a point.
        func isRuled(_ x: Int, _ y: Int) -> Bool {
            (image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 1) < 0.99
        }
        for y in [1, 30, 58] { #expect(isRuled(0, y), "height \(y)") }
        #expect(!(0..<60).contains { isRuled(40, $0) })
    }

    /// A conversation with or without a sheet over it.
    struct Covered: View {
        /// What the test changes.
        @MainActor @Observable final class Cover {
            var isOn = true
        }

        let model: MessengerModel
        let destination: Data
        let cover: Cover

        var body: some View {
            NavigationStack { ChatView(model: model, destination: destination) }
                .environment(\.windowLayout, .columns)
                .environment(\.isDuo, true)
                .environment(\.isConversationCovered, cover.isOn)
        }
    }

    @Test("A sheet over the conversation keeps its messages unread")
    func coveredConversationStaysUnread() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-duo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        let peer = Data(repeating: 1, count: 16)
        func receive(_ number: UInt8) {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(number) * 60)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: number, count: 32), source: peer,
                sentAt: sent, receivedAt: sent, title: "", content: "Trail \(number)", signature: .valid, route: .direct
            )))
        }
        func wait(until isDone: () -> Bool) async throws {
            for _ in 0..<50 where !isDone() { try await Task.sleep(for: .milliseconds(100)) }
        }
        var unread: Int { model.peers.first { $0.destination == peer }?.unreadCount ?? 0 }
        receive(1)
        let cover = Covered.Cover()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 570, height: 669), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Covered(model: model, destination: peer, cover: cover))
        defer { window.contentView = nil }

        // The device opened with a sheet over the chat: nothing there was seen.
        try await Task.sleep(for: .seconds(1))
        #expect(model.activeConversation == nil)
        #expect(unread == 1)

        // The sheet closes: now it is read, and stays read.
        cover.isOn = false
        try await wait { model.activeConversation == peer }
        #expect(model.activeConversation == peer)
        receive(2)
        #expect(unread == 0)

        // Another sheet opens over it.
        cover.isOn = true
        try await wait { model.activeConversation == nil }
        receive(3)
        #expect(unread == 1)
    }

    /// A conversation half open, with or without the keyboard.
    struct Seated: View {
        /// What the test changes.
        @MainActor @Observable final class Keyboard {
            var isOpen = false
        }

        let model: MessengerModel
        let destination: Data
        let keyboard: Keyboard
        let anchors: ConversationAnchors

        var body: some View {
            let seats = DuoSeats(above: CGRect(x: 0, y: 0, width: 669, height: 455), below: CGRect(x: 0, y: 495, width: 669, height: 456))
            NavigationStack { ChatView(model: model, destination: destination) }
                // The system keyboard ends the free space at the fold.
                .safeAreaPadding(.bottom, keyboard.isOpen ? 496 : 0)
                .environment(\.isDuo, true)
                .environment(\.conversationAnchors, anchors)
                .environment(\.duoSeating, DuoSeating(seats: seats, availableEnd: keyboard.isOpen ? 455 : 951))
        }
    }

    @Test(
        "Typing half open keeps the end of the conversation in view, with the message from below the fold",
        arguments: [false, true]
    )
    func typingHalfOpenKeepsTheEnd(losesReport: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-duo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        let peer = Data(repeating: 1, count: 16)
        for number in UInt8(1)...30 {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(number) * 60)
            // The latest one is tall, so the end is far away unless the thread follows it.
            let text = number == 30 ? (1...12).map { "Stop \($0)" }.joined(separator: "\n") : "Trail \(number)"
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: number, count: 32), source: peer,
                sentAt: sent, receivedAt: sent, title: "", content: text, signature: .valid, route: .direct
            )))
        }
        model.openConversation(with: peer)
        model.closeConversation(with: peer)
        let keyboard = Seated.Keyboard(), anchors = ConversationAnchors()
        /// Whether the thread was last at its end.
        var isAtEnd: Bool? {
            anchors.armRestore(for: peer)
            return anchors.takeRestore(for: peer)?.isNearBottom
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 669, height: 951), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // The reading position misses the reports near the end, up to and including the first one at
        // the end: the chat stands there and keeps an older place, as on a busy Mac.
        var isLosing = losesReport, lost = 0, distanceToEnd = CGFloat.infinity
        window.contentView = NSHostingView(
            rootView: Seated(model: model, destination: peer, keyboard: keyboard, anchors: anchors)
                .environment(\.takesReadingReport) { viewport in
                    distanceToEnd = viewport.distanceToEnd
                    guard isLosing, viewport.distanceToEnd <= 1900 else { return true }
                    lost += 1
                    isLosing = !ConversationViewport.endDistances.contains(viewport.distanceToEnd)
                    return false
                }
        )
        defer { window.contentView = nil }
        // The end is the position from the start; the chat arrives there once the rows are built,
        // which takes long while other tests hold the main actor.
        for _ in 0..<600 where !ConversationViewport.endDistances.contains(distanceToEnd) || isLosing {
            // nil until the opening starts.
            #expect(isAtEnd != false)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(ConversationViewport.endDistances.contains(distanceToEnd) && isAtEnd == true)
        #expect(!isLosing && (lost > 0) == losesReport)
        // A chat that opens keeps its place for a second at least; a lost report counts after that.
        try await Task.sleep(for: .milliseconds(1_500))
        #expect(isAtEnd == true)

        for isOpen in [true, false, true] {
            keyboard.isOpen = isOpen
            // Longer than the position is held.
            try await Task.sleep(for: .seconds(2))
            #expect(isAtEnd == true, "keyboard open: \(isOpen)")
        }
    }

    /// Everything VoiceOver finds in a view, without what a found element contains.
    private func spoken(in element: Any) -> [(label: String, isSelected: Bool)] {
        // The elements of SwiftUI answer the accessibility methods without declaring the protocol.
        let element = element as AnyObject
        if let label = element.accessibilityLabel?(), !label.isEmpty {
            return [(label, element.isAccessibilitySelected?() ?? false)]
        }
        return (element.accessibilityChildren?() ?? []).flatMap(spoken)
    }

    @Test("Half open, VoiceOver reads the conversation, then the latest message, then the text field")
    func seatedReadingOrder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-duo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        let peer = Data(repeating: 1, count: 16)
        for number in UInt8(1)...4 {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(number) * 60)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: number, count: 32), source: peer,
                sentAt: sent, receivedAt: sent, title: "", content: "Trail \(number)", signature: .valid, route: .direct
            )))
        }
        model.openConversation(with: peer)
        let host = NSHostingView(rootView: Seated(
            model: model, destination: peer, keyboard: Seated.Keyboard(), anchors: ConversationAnchors()
        ))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 669, height: 951), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        var labels: [String] = []
        for _ in 0..<50 where labels.filter({ $0.contains("Trail") }).count < 4 {
            host.layoutSubtreeIfNeeded()
            labels = spoken(in: host).map(\.label)
            try await Task.sleep(for: .milliseconds(100))
        }
        let order = labels.compactMap { label in
            ["Trail 1", "Trail 2", "Trail 3", "Trail 4"].first(where: label.contains) ?? (label == "Message" ? label : nil)
        }
        #expect(order == ["Trail 1", "Trail 2", "Trail 3", "Trail 4", "Message"])
    }

    @Test("VoiceOver reads a chat as one element, with its selection", arguments: [DynamicTypeSize.large, .accessibility3])
    func rowIsOneElement(textSize: DynamicTypeSize) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-duo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
        for peer in UInt8(1)...2 {
            let sent = Date(timeIntervalSince1970: 1_700_000_000 + Double(peer) * 60)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: peer, count: 32), source: Data(repeating: peer, count: 16),
                sentAt: sent, receivedAt: sent, title: "", content: "Trail \(peer)", signature: .valid, route: .direct
            )))
        }
        let host = NSHostingView(rootView: NavigationStack {
            ChatsView(model: model, selection: Data(repeating: 1, count: 16)) { _ in }
        }
        .environment(\.windowLayout, .columns)
        .environment(\.isDuo, true)
        .environment(\.dynamicTypeSize, textSize))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 381, height: 1_400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        // SwiftUI builds the elements only for an app that an assistive technology asks.
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
        var elements: [(label: String, isSelected: Bool)] = []
        for _ in 0..<50 where elements.isEmpty {
            host.layoutSubtreeIfNeeded()
            elements = spoken(in: host).filter { $0.label.contains("Trail") }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(elements.count == 2)
        for peer in 1...2 {
            let row = try #require(elements.first { $0.label.contains("Trail \(peer)") })
            #expect(row.label.contains("1 unread message"))
            #expect(row.isSelected == (peer == 1))
        }
    }
    #endif
}
