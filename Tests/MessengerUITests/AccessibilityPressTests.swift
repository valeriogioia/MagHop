// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import SwiftUI
import Testing

/// The buttons and links that VoiceOver reads as one element with words of their own. A press of
/// VoiceOver does what a click does, once. The Mac stands in for iPhone and iPad where the view is theirs.
@Suite("Press of VoiceOver", .serialized)
@MainActor
struct AccessibilityPressTests {
    /// A place with such a button or link.
    enum Place: CaseIterable {
        case theme, macTheme, addressCard, macAddress, relayAddress, contactCard
        case blockedPane, blockedScreen, reportChoice, profilePhoto
        case statusEditor, statusPanel, statusChoice, photoAudience, photoAudienceRow
        case activityEvent, filesSheet, filesPanel, notificationSettings, fileRow
        case chatHeader, chatsStatus, sharedInChat, videoDraft
    }

    /// An app with one chat, and what the presses did.
    @MainActor
    private final class Bench {
        let peer = DemoReferences.maya
        let model: MessengerModel
        let message: StoredMessage
        let event = ActivityEvent(id: 0, date: .now, category: .errors, severity: .error, summary: "Broken", line: "Broken")
        let defaults: UserDefaults
        let pasteboard = NSPasteboard.withUniqueName()
        let status = PersonalStatusEditing()
        /// How often the action of the view ran.
        var presses = 0
        /// The screens the links opened.
        var path: [MainRoute] = []
        private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-press-\(UUID().uuidString)")
        private let suite = "maghop-press-\(UUID().uuidString)"

        /// Creates the app: a message of Maya with two files. The clipboard is one of its own.
        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            let store = try MessengerStore(directory: directory)
            model = MessengerModel(engine: MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16)), store: store)
            let files = LXMFAttachmentFields(files: [
                .init(name: "Trail notes.txt", data: Data("Notes".utf8)), .init(name: "Huts.txt", data: Data("Huts".utf8)),
            ])
            let id = UUID()
            let records = ReceivedAttachments.records(for: files)
            for pair in records { try store.attachmentFiles.write(pair.data, messageID: id, attachmentID: pair.record.id) }
            _ = store.addInbound(InboundMessage(
                messageHash: Data(repeating: 7, count: 32), source: peer, sentAt: .now, receivedAt: .now,
                title: "", content: "Hello", signature: .valid, route: .direct
            ), read: true, id: id, attachments: records.map(\.record))
            message = try #require(store.messages(with: peer).first)
            ContactsModel.shared(for: model).save(peer)
            Clipboard.pasteboard = pasteboard
        }

        /// Gives the clipboard back and removes the data.
        func close() {
            Clipboard.pasteboard = .general
            pasteboard.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        /// Counts a press.
        func press() { presses += 1 }

        /// What the clipboard holds.
        var copied: String? { pasteboard.string(forType: .string) }
    }

    /// A screen with links.
    private struct Links<Root: View>: View {
        let bench: Bench
        let root: Root
        @State private var path: [MainRoute] = []

        /// The screen, and an empty one for every route.
        var body: some View {
            NavigationStack(path: $path) {
                root.navigationDestination(for: MainRoute.self) { _ in Text("Opened") }
            }
            .onChange(of: path) { bench.path = path }
        }
    }

    /// One event of the activity log.
    private struct Event: View {
        let bench: Bench
        @AccessibilityFocusState private var spoken: UInt64?

        /// The row.
        var body: some View {
            ActivityEventRow(
                event: bench.event, context: .empty, open: bench.press, learnMore: {}, copy: {}, openRelated: nil, spoken: $spoken
            )
        }
    }

    /// The draft of a video, before or after it was checked.
    private func video(isReady: Bool, bench: Bench) -> some View {
        var draft = VideoDraft(name: "Lake trail.mov")
        if isReady {
            draft.setSource(VideoSource(
                url: URL(fileURLWithPath: "/dev/null"), name: "Lake trail.mov",
                facts: VideoFacts(duration: 12, geometry: nil, hasAudio: true, hasCaptions: false, size: 1_000)
            ))
        }
        return VideoDraftRow(draft: draft, actions: VideoDraftActions(
            setQuality: { _ in }, shorten: {}, preview: bench.press, remove: {}, prepare: {}
        ))
    }

    /// The view of `place`, the first words of its button, and whether the press did what a click does, once.
    private func scene(_ place: Place, bench: Bench) async -> (view: AnyView, label: String, isDone: @MainActor (AccessibilityStage) async throws -> Bool) {
        let model = bench.model, peer = bench.peer
        let pressedOnce: @MainActor (AccessibilityStage) async throws -> Bool = { _ in bench.presses == 1 }
        func copies(_ text: String) -> @MainActor (AccessibilityStage) async throws -> Bool { { _ in bench.copied == text } }
        func opens(_ route: MainRoute) -> @MainActor (AccessibilityStage) async throws -> Bool { { _ in bench.path == [route] } }
        func shows(_ words: String) -> @MainActor (AccessibilityStage) async throws -> Bool { { try await $0.shows(words) } }
        switch place {
        case .theme:
            return (AnyView(MagHopAppearancePicker(showsSample: false)), "Glass", { _ in bench.defaults.string(forKey: MagHopTheme.key) == "glass" })
        case .macTheme:
            return (AnyView(MacAppearancePicker()), "Glass", { _ in bench.defaults.string(forKey: MagHopTheme.key) == "glass" })
        case .addressCard:
            return (AnyView(AddressCard(address: peer)), "Copy full LXMF address", copies(peer.hex))
        case .macAddress:
            return (AnyView(MacAddressCopyButton(address: peer.hex)), "Copy address", copies(peer.hex))
        case .relayAddress:
            return (AnyView(RelayAddressBlock(destination: peer)), "Relay address, ", copies(peer.hex))
        case .contactCard:
            return (AnyView(MyContactCardView(model: model)), "LXMF address, ", copies(model.contactCard.address))
        case .blockedPane, .blockedScreen:
            _ = await model.block(peer)
            let view = BlockedContactsView(model: model) { bench.path.append($0) }
            return (
                AnyView(view.environment(\.magHopSettingsPane, place == .blockedPane)), "\(model.titleName(peer)), blocked", opens(.chat(peer))
            )
        case .reportChoice:
            return (AnyView(ChoiceRow(title: "Spam", isSelected: false, style: .radio, toggle: bench.press)), "Spam", pressedOnce)
        case .profilePhoto:
            // Without a photo it would open the photo library of this Mac.
            model.ownProfilePhoto = DemoAttachments.trailNotes()
            return (AnyView(MyProfileView(model: model, open: { _ in }, statusEditing: bench.status)), "Edit Photo", shows("Adjust Crop"))
        case .statusEditor:
            bench.status.open(.text, model: model)
            return (AnyView(PersonalStatusEditor(model: model, editing: bench.status)), "Status privacy, ", shows("Who can see my status?"))
        case .statusPanel:
            bench.status.open(.text, model: model)
            return (AnyView(PersonalStatusPanel(model: model, editing: bench.status)), "Who can see it", shows("Done"))
        case .statusChoice:
            return (
                AnyView(StatusAudienceRow(audience: .everyone, isSelected: false, style: .panel, select: bench.press)),
                StatusAudience.everyone.title, pressedOnce
            )
        case .photoAudience:
            return (AnyView(ProfilePhotoPrivacyView(model: model)), ProfilePhotoAudience.nobody.title, { _ in model.profilePhotoAudience == .nobody })
        case .photoAudienceRow:
            return (AnyView(Links(bench: bench, root: ProfilePhotoAudienceRow(model: model))), "Profile Photo", opens(.profilePhotoPrivacy))
        case .activityEvent:
            return (AnyView(Event(bench: bench)), ActivityPresentation.accessibilityLabel(of: bench.event, context: .empty), pressedOnce)
        case .filesSheet:
            let presentation = FilesPresentation(message: bench.message, attachment: nil)
            return (AnyView(FilesPhoneSheet(model: model, presentation: presentation, close: {})), FileNameText.isolated("Huts.txt"), shows("Received"))
        case .filesPanel:
            let presentation = FilesPresentation(message: bench.message, attachment: nil)
            return (AnyView(FilesSheet(model: model, presentation: presentation)), FileNameText.isolated("Huts.txt"), shows("Back"))
        case .notificationSettings:
            let authorization = NotificationAuthorization(fixed: .denied, settingsOpener: bench.press)
            let view = NotificationSettingsView(previews: NotificationPreviewSettings(defaults: bench.defaults), authorization: authorization)
            return (AnyView(view.environment(\.magHopSettingsPane, true)), "Open System Settings", pressedOnce)
        case .fileRow:
            return (
                AnyView(FileAttachmentRow(attachment: bench.message.attachments![0], outgoing: false, open: bench.press)),
                "File ", pressedOnce
            )
        case .chatHeader:
            return (
                AnyView(ChatView(model: model, destination: peer, openContact: bench.press)), "\(model.titleName(peer)), ", pressedOnce
            )
        case .chatsStatus:
            return (AnyView(ChatsConnectionButton(model: model, openConnection: bench.press, refresh: {})), "Disconnected", pressedOnce)
        case .sharedInChat:
            return (AnyView(Links(bench: bench, root: SharedInChatEntry(model: model, destination: peer))), "Shared in chat with", opens(.sharedInChat(peer)))
        case .videoDraft:
            return (AnyView(video(isReady: true, bench: bench)), "Preview video", pressedOnce)
        }
    }

    @Test("A press of VoiceOver does what a click does", arguments: Place.allCases)
    func press(_ place: Place) async throws {
        let bench = try Bench()
        defer { bench.close() }
        let scene = await scene(place, bench: bench)
        let stage = AccessibilityStage(scene.view.defaultAppStorage(bench.defaults))
        defer { stage.close() }
        let element = try #require(try await stage.element(scene.label), "\(scene.label) shows")
        #expect(element.accessibilityRole?() == .button)
        #expect(element.accessibilityPerformPress?() == true)
        var isDone = false
        for _ in 0..<60 where !isDone {
            isDone = try await scene.isDone(stage)
            if !isDone { try await Task.sleep(for: .milliseconds(50)) }
        }
        #expect(isDone, "the press did not do its work")
        // A second run of the action would come now.
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.presses <= 1 && bench.path.count <= 1)
    }

    /// A video that is not checked yet has no preview; VoiceOver says so, and its press does nothing.
    @Test func disabledButtonStaysDisabled() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let stage = AccessibilityStage(video(isReady: false, bench: bench))
        defer { stage.close() }
        let element = try #require(try await stage.element("Preview video"))
        #expect(element.isAccessibilityEnabled?() == false)
        _ = element.accessibilityPerformPress?()
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.presses == 0)
    }
}
#endif
