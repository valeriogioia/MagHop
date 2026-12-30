// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
import Foundation
import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// The personal status in the rows of "Active peers", laid out on the Mac.
@MainActor
@Suite("Personal status in the active peer rows", .serialized)
struct ActivePeerStatusRowTests {
    /// The rows of the active peers of a model, as Connection shows them.
    private struct Rows: View {
        let search: ActivePeerSearchModel
        let peers: ActivePeerActionsModel
        let now: Date
        var maxHeight: CGFloat?
        @FocusState private var keyboard: ActivePeerFocus?
        @AccessibilityFocusState private var voiceOver: ActivePeerFocus?

        /// The group, which follows the model.
        var body: some View {
            ActivePeersGroup(
                results: search.results(now: now), now: now, peers: peers,
                focus: ActivePeerListFocus(keyboard: $keyboard, voiceOver: $voiceOver), maxHeight: maxHeight
            ) { _ in false }
        }
    }

    /// A connected model with people heard one after the other.
    @MainActor
    private final class People {
        let model: MessengerModel
        let now = Date()
        private let directory: URL
        private var revision: UInt64 = 0

        /// Hears `count` people, the first one last.
        init(_ count: Int) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-peer-rows-\(UUID().uuidString)")
            let engine = MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16))
            model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory))
            model.handle(.serverStatus(id: model.settings.servers.primary.id, .connected))
            model.handle(.connection(.connected))
            for index in 0..<count { hear(index, secondsAgo: Double(index) * 1_500 / Double(count)) }
        }

        /// The address of a person.
        func address(_ index: Int) -> Data {
            Data([UInt8(index >> 8), UInt8(index & 0xFF)] + [UInt8](repeating: 0x5C, count: 14))
        }

        /// An announce of a person.
        func hear(_ index: Int, secondsAgo: Double) {
            let at = now.addingTimeInterval(-secondsAgo)
            model.handle(.peer(PeerAnnouncement(
                destination: address(index), displayName: "Person \(index)", identityHash: Data(repeating: 0xEE, count: 16), heardAt: at,
                hops: 1, rawPacket: Data("announce".utf8) + address(index)
            )))
            model.handle(.heard(destination: address(index), server: model.settings.servers.primary.id, at: at))
        }

        /// A private status of a person; nil takes it back.
        func note(_ text: String?, of index: Int) {
            revision += 1
            model.handle(.statusMessage(IncomingStatusMessage(
                source: address(index), payload: text.map { .status(revision: revision, text: $0) } ?? .removal(revision: revision),
                receivedAt: now, route: .direct
            )))
        }

        /// The rows as a view.
        func rows(maxHeight: CGFloat? = nil) -> some View {
            let contacts = ContactsModel.shared(for: model)
            return Rows(
                search: ActivePeerSearchModel(contacts: contacts), peers: ActivePeerActionsModel(contacts: contacts), now: now,
                maxHeight: maxHeight
            )
        }

        /// Forgets the stored people.
        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    /// The height of the rows at `width`.
    private func height(_ people: People, width: CGFloat, size: DynamicTypeSize = .large, isPane: Bool = true) -> CGFloat {
        let view = people.rows().frame(width: width).environment(\.dynamicTypeSize, size).environment(\.magHopSettingsPane, isPane)
        return NSHostingView(rootView: view).fittingSize.height
    }

    private static let long = "On the trail until sunset. Back this evening. Yes."

    /// A missing or withdrawn status leaves no space. One line of any length takes the same, and
    /// a long one does not turn the columns of a wide row into the narrow layout.
    @Test(arguments: [CGFloat(560), 300])
    func oneLine(width: CGFloat) throws {
        let people = try People(1)
        defer { people.remove() }
        let without = height(people, width: width)
        people.note("Away", of: 0)
        let short = height(people, width: width)
        people.note(Self.long, of: 0)
        #expect(height(people, width: width) == short)
        // A wide row has room for the note in its usual height.
        if width == 560 { #expect(short - without <= 4) }
        people.note(nil, of: 0)
        #expect(height(people, width: width) == without)
    }

    /// At the largest text the whole status shows, on as many lines as it needs.
    @Test func wrapsAtTheLargestText() throws {
        let people = try People(1)
        defer { people.remove() }
        people.note("Away", of: 0)
        let short = height(people, width: 300, size: .accessibility3, isPane: false)
        people.note(Self.long, of: 0)
        #expect(height(people, width: 300, size: .accessibility3, isPane: false) > short + 10)
    }

    /// The card beside the list of an open or half-open iPhone Duo shows all of the status, until
    /// it is withdrawn.
    @Test("The card of iPhone Duo shows the whole status", arguments: [false, true])
    func duoCard(isWide: Bool) throws {
        let people = try People(1)
        defer { people.remove() }
        let contacts = ContactsModel.shared(for: people.model)
        let peers = ActivePeerActionsModel(contacts: contacts)
        peers.open(try #require(ActivePeerSearchModel(contacts: contacts).results(now: people.now).matches.first).row)
        let height = {
            let card = ActivePeerCard(peers: peers, isWide: isWide) { _, _ in }.frame(width: isWide ? 620 : 350)
            return NSHostingView(rootView: card).fittingSize.height
        }
        let without = height()
        people.note(Self.long, of: 0)
        #expect(height() > without + 10)
        people.note(nil, of: 0)
        #expect(height() == without)
    }

    /// 1,000 people, half of them with a status, while announces arrive: what each one costs, with
    /// the layout of the window, and what a new status costs.
    @Test func manyPeople() async throws {
        let people = try People(1_000)
        defer { people.remove() }
        for index in stride(from: 0, to: 1_000, by: 2) { people.note("On a hike \(index)", of: index) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 700), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        /// The median of the milliseconds that each run of `change` takes, with its layout.
        func median(_ change: (Int) -> Void) async -> Double {
            var times: [Double] = []
            for index in 0..<60 {
                let start = DispatchTime.now().uptimeNanoseconds
                change(index)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                await Task.yield()
            }
            return times.sorted()[times.count / 2]
        }

        let opening = await median { _ in
            window.contentView = NSHostingView(rootView: people.rows(maxHeight: 600).environment(\.magHopSettingsPane, true))
        }
        let announce = await median { people.hear(500 + $0, secondsAgo: -Double($0) / 1_000) }
        let status = await median { people.note("Back at \($0)", of: 500 + $0) }
        print(String(format: "active peer rows over 1,000 people: opening %.1f ms, announce %.1f ms, status %.1f ms", opening, announce, status))
        #expect(opening > 0 && announce > 0 && status > 0)
    }
}
#endif
