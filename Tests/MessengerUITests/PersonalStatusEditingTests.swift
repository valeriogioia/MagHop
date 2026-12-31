// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
#endif
import Foundation
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

@MainActor
@Suite("The Personal status editor while it is open")
struct PersonalStatusEditingTests {
    /// A model with a saved status.
    private func makeModel() throws -> MessengerModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StatusEditing-\(UUID().uuidString)")
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16)), store: try MessengerStore(directory: folder)
        )
        model.saveOwnStatus(text: "Saved", audience: .contacts)
        return model
    }

    /// Each opening starts on the saved status, at the page asked for.
    @Test func opening() throws {
        let model = try makeModel()
        let editing = PersonalStatusEditing()
        #expect(editing.page == nil)
        editing.open(.audience, model: model)
        #expect(editing.page == .audience && editing.startsAtAudience)
        #expect(editing.draft == model.makeStatusDraft())
        editing.draft.text = "Dropped"
        editing.close()
        #expect(editing.page == nil && model.ownStatus.text == "Saved")
        editing.open(.text, model: model)
        #expect(editing.page == .text && !editing.startsAtAudience && editing.draft.text == "Saved")
        editing.open(.text, model: model, text: "Asked for")
        #expect(editing.draft.text == "Asked for" && editing.draft.hasChanges)
    }

    #if os(macOS)
    /// Both editors, built and built again, keep the text and the audience: an iPad window that
    /// becomes narrow has the one of iPhone, and a wide one the panel.
    @Test func buildingAgain() throws {
        let model = try makeModel()
        let editing = PersonalStatusEditing()
        editing.open(.text, model: model)
        editing.draft.text = "Unsaved words"
        editing.draft.audience = .everyone
        for _ in 0..<2 {
            show(PersonalStatusPanel(model: model, editing: editing))
            show(PersonalStatusEditor(model: model, editing: editing))
        }
        #expect(editing.page == .text)
        #expect(editing.draft.text == "Unsaved words" && editing.draft.audience == .everyone)
        #expect(model.ownStatus.text == "Saved" && model.ownStatus.audience == .contacts)
    }

    /// Lays out a view once in a window that is not shown.
    private func show(_ view: some View) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 512, height: 600), styleMask: [], backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.contentView = nil
    }
    #endif
}
