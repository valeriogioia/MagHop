// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// One contact has one avatar color on every screen, from its address alone.
@MainActor
@Suite("Avatar tones")
struct AvatarToneTests {
    /// A contact and the colors it must keep: the fill and the initials in Pop Light, Pop Dark,
    /// Glass Light and Glass Dark.
    struct Known: Sendable, CustomStringConvertible {
        let address: String
        let colors: [[UInt32]]

        /// The address.
        var description: String { address }
    }

    /// Contacts whose colors must not change with an update.
    nonisolated static let known = [
        Known(address: "a1c3e5f7091b2d3f41536577899bbdcf", colors: [
            [0xDDFF29, 0x101114], [0xDDFF29, 0x101114], [0xE0F0E7, 0x2D6B4D], [0x203A2D, 0xA6D9BC],
        ]),
        Known(address: "6d61796163686e6e2a7e10c4b3d95f21", colors: [
            [0xBDDFFF, 0x0B4085], [0x50667D, 0xFFFFFF], [0xE0F0E7, 0x2D6B4D], [0x203A2D, 0xA6D9BC],
        ]),
        Known(address: "00112233445566778899aabbccddeeff", colors: [
            [0xE5DAFA, 0x403765], [0x29616A, 0xFFFFFF], [0xE3ECFC, 0x0B5BD3], [0x22345A, 0xA9C5FF],
        ]),
        Known(address: "ffeeddccbbaa99887766554433221100", colors: [
            [0xE5DAFA, 0x403765], [0x29616A, 0xFFFFFF], [0xF6EAD9, 0x8A5A1E], [0x3C3024, 0xEBCB9B],
        ]),
    ]

    /// The themes and schemes, in the order of `Known.colors`.
    private static let looks: [(theme: MagHopTheme, scheme: ColorScheme)] = [
        (.pop, .light), (.pop, .dark), (.glass, .light), (.glass, .dark),
    ]

    /// The 24-bit sRGB value of a color.
    private func rgb(_ color: Color) -> UInt32 {
        let resolved = color.resolve(in: EnvironmentValues())
        return [resolved.red, resolved.green, resolved.blue].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    /// The 24-bit color a view draws near its top edge, above the initials.
    private func fill(of view: some View, theme: MagHopTheme, scheme: ColorScheme) throws -> UInt32 {
        let renderer = ImageRenderer(content: view.environment(\.magHopTheme, theme).environment(\.colorScheme, scheme))
        let image = try #require(renderer.cgImage)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // The pixel in the middle, a tenth of the height below the top.
        context.draw(image, in: CGRect(
            x: -image.width / 2, y: -(image.height * 9 / 10), width: image.width, height: image.height
        ))
        return pixel.prefix(3).reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// Whether two colors differ by at most the rounding of a color conversion.
    private func isSame(_ first: UInt32, _ second: UInt32) -> Bool {
        [16, 8, 0].allSatisfy { abs(Int(first >> $0 & 255) - Int(second >> $0 & 255)) <= 2 }
    }

    /// Known contacts keep their colors in both themes.
    @Test("Known contacts keep their colors", arguments: known)
    func knownContactsKeepTheirColors(_ contact: Known) throws {
        let address = try #require(Data(hex: contact.address))
        for (look, expected) in zip(Self.looks, contact.colors) {
            let tone = look.theme.avatarTone(for: address, dark: look.scheme == .dark)
            #expect([rgb(tone.fill), rgb(tone.text)] == expected, "\(look.theme.rawValue) \(look.scheme)")
        }
    }

    /// Every avatar of a contact draws the same color: with another name or none, at any size,
    /// with the heavier initials of Chats, and with an open link.
    @Test("Every avatar draws the color of the address", arguments: known)
    func everyAvatarDrawsTheColorOfTheAddress(_ contact: Known) throws {
        let address = try #require(Data(hex: contact.address))
        for (look, expected) in zip(Self.looks, contact.colors) {
            for name in ["Maya Chen", "Luca", nil] {
                let peer = StoredPeer(destination: address, displayName: name)
                for size: CGFloat in [30, 52, 84] {
                    let drawn = [
                        try fill(of: PeerAvatar(peer: peer, size: size), theme: look.theme, scheme: look.scheme),
                        try fill(of: PeerAvatar(peer: peer, size: size, hasHeavyInitials: true), theme: look.theme, scheme: look.scheme),
                        try fill(of: LinkedPeerAvatar(peer: peer, size: size, isLinkOpen: false), theme: look.theme, scheme: look.scheme),
                        try fill(of: LinkedPeerAvatar(peer: peer, size: size, isLinkOpen: true), theme: look.theme, scheme: look.scheme),
                    ]
                    #expect(drawn.allSatisfy { isSame($0, expected[0]) }, "\(look.theme.rawValue) \(look.scheme) \(size): \(drawn)")
                }
            }
        }
    }

    /// The avatar in Pop's dark chat header has the color of the app's scheme, as in Chats.
    @Test("The chat header has the color of the Chats row")
    func theChatHeaderHasTheColorOfTheRow() throws {
        let contact = Self.known[2]
        let address = try #require(Data(hex: contact.address))
        let peer = StoredPeer(destination: address, displayName: "Maya Chen")
        let header = LinkedPeerAvatar(peer: peer, size: 38, isLinkOpen: false, hasHeavyInitials: true, toneScheme: .light)
        #expect(isSame(try fill(of: header, theme: .pop, scheme: .dark), contact.colors[0][0]))
    }

    /// An address without bytes has a tone too.
    @Test("An empty address has the first tone")
    func anEmptyAddressHasTheFirstTone() {
        #expect(rgb(MagHopTheme.pop.avatarTone(for: Data(), dark: false).fill) == 0xE5DAFA)
    }
}
