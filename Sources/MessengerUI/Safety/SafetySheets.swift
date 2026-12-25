// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// A confirmation of the safety flows (RM-064), shown as a bottom sheet sized to its content
/// (`blConfirm`, `blDelete`, `bcUnblock`, `bcConfirm` boards).
enum SafetyRequest: Identifiable, Equatable {
    /// Block a person: "Block Luca?" (`blConfirm`).
    case block(Data)
    /// Block an address entered in Block by address: "Block this address?" (`bcConfirm`).
    case blockAddress(Data)
    /// Unblock: "Unblock Luca?" with the full address (`bcUnblock`).
    case unblock(Data)
    /// Delete chat: its own local confirmation (`blDelete`).
    case deleteChat(Data)

    /// The destination concerned.
    var destination: Data {
        switch self {
        case .block(let destination), .blockAddress(let destination), .unblock(let destination), .deleteChat(let destination):
            return destination
        }
    }

    /// A stable identity for `sheet(item:)`.
    var id: String {
        switch self {
        case .block(let destination): return "block-\(destination.hex)"
        case .blockAddress(let destination): return "block-address-\(destination.hex)"
        case .unblock(let destination): return "unblock-\(destination.hex)"
        case .deleteChat(let destination): return "delete-\(destination.hex)"
        }
    }
}

/// What a confirmed safety request did, for the screen that asked.
enum SafetyOutcome: Equatable {
    /// The block is in effect.
    case blocked(Data)
    /// The block was removed.
    case unblocked(Data)
    /// The chat's local messages are gone.
    case deleted(Data)
}

/// The texts of the safety confirmations, from the boards.
enum SafetyText {
    /// The body of Block Luca? (`blConfirm`).
    static func blockMessage(name: String) -> [String] {
        [
            "You won’t get messages or calls from \(name). You’ll stop sharing your photo and status with this address.",
            "Your chat history stays here. \(name) won’t be notified.",
        ]
    }

    /// The body of Block this address? (`bcConfirm`).
    static let blockAddressMessage = "You won’t receive messages or calls from this address. You’ll stop sharing your photo and status. They won’t be notified."

    /// The body of Unblock Luca? (`bcUnblock`).
    static let unblockMessage = "You can exchange new messages and calls. Your privacy settings apply again. Messages missed while blocked won’t return."

    /// The body of Delete chat with Luca? (`blDelete`).
    static let deleteMessage = "This permanently removes this conversation’s messages and attachments from this device. Your contact and blocking settings stay the same."

    /// The address in two lines of 16 digits, as the confirmations show it.
    static func twoLineAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count == 32 else { return hex }
        return "\(hex.prefix(16))\n\(hex.suffix(16))"
    }
}

/// A bottom sheet that confirms a block, an unblock or a delete. The change runs only on the
/// confirming button; a change that could not be saved keeps the sheet open with the reason and
/// Try again, and nothing is claimed before it is durable. Cancel is the default action.
struct SafetyConfirmationSheet: View {
    let model: MessengerModel
    let request: SafetyRequest
    /// Called after the change applied, before the sheet closes.
    let completed: (SafetyOutcome) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Whether the change is running.
    @ViewState private var isWorking = false
    /// The reason the last attempt failed, if it did.
    @ViewState private var failure: String?
    /// The measured height of the content, for the detent.
    @ViewState private var contentHeight: CGFloat = 320

    /// The sheet.
    var body: some View {
        #if os(macOS)
        macSheet
        #else
        touchSheet
        #endif
    }

    #if os(macOS)
    /// The Mac confirmation (audit 14): one title, the explanation, and Cancel and the change
    /// as a trailing group of native buttons; Esc cancels and Return does not confirm.
    private var macSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(macTitle)
                .font(.system(size: 17, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let address = macAddress {
                Text(SafetyText.twoLineAddress(address))
                    .font(.system(.callout, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .textSelection(.enabled)
                    .accessibilityLabel(Text("Address \(Text(verbatim: address.hex).speechSpellsOutCharacters())"))
            }
            ForEach(macParagraphs, id: \.self) { paragraph in
                Text(paragraph)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            failureText
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(role: macIsDestructive ? .destructive : nil) {
                    Task { await run() }
                } label: {
                    Text(failure != nil ? "Try again" : macConfirmTitle)
                }
                .buttonStyle(.borderedProminent)
                .tint(macIsDestructive ? Color.red : MagHopStyle.accent)
                .accessibilityLabel(failure != nil ? "Try again" : macConfirmLabel)
            }
            .controlSize(.large)
            .disabled(isWorking)
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 420)
        .background(MagHopSurface.group.ignoresSafeArea())
        .interactiveDismissDisabled(isWorking)
    }

    /// The title of the Mac confirmation.
    private var macTitle: String {
        switch request {
        case .block: "Block \(name)?"
        case .deleteChat: "Delete chat with \(name)?"
        case .blockAddress: "Block this address?"
        case .unblock: "Unblock \(name)?"
        }
    }

    /// The full address the Mac confirmation shows, for the address flows.
    private var macAddress: Data? {
        switch request {
        case .blockAddress(let destination), .unblock(let destination): destination
        case .block, .deleteChat: nil
        }
    }

    /// The explanation of the Mac confirmation.
    private var macParagraphs: [String] {
        switch request {
        case .block: SafetyText.blockMessage(name: name)
        case .deleteChat: [SafetyText.deleteMessage]
        case .blockAddress: [SafetyText.blockAddressMessage]
        case .unblock: [SafetyText.unblockMessage]
        }
    }

    /// The confirming button's title.
    private var macConfirmTitle: String {
        switch request {
        case .block: "Block \(name)"
        case .deleteChat: "Delete chat"
        case .blockAddress: "Block"
        case .unblock: "Unblock"
        }
    }

    /// The confirming button's spoken label.
    private var macConfirmLabel: String {
        switch request {
        case .block: "Block \(name)"
        case .deleteChat: "Delete chat with \(name)"
        case .blockAddress(let destination): "Block address ending \(destination.hex.suffix(4))"
        case .unblock: "Unblock \(name)"
        }
    }

    /// Whether the change is shown as destructive (all but Unblock).
    private var macIsDestructive: Bool {
        if case .unblock = request { return false }
        return true
    }
    #endif

    /// The touch sheet sized to its content.
    private var touchSheet: some View {
        ScrollView {
            content
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(MagHopSurface.group.ignoresSafeArea())
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(min(contentHeight + 12, 700)), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isWorking)
    }

    /// The name of the destination, as the conversation shows it.
    private var name: String {
        model.titleName(request.destination)
    }

    /// The title, the explanation and the actions of the request.
    @ViewBuilder
    private var content: some View {
        switch request {
        case .block:
            leadingLayout(title: "Block \(name)?", paragraphs: SafetyText.blockMessage(name: name)) {
                softButton("Block \(name)", destructive: true, label: "Block \(name)") { await run() }
                softButton("Cancel", destructive: false) { dismiss() }
            }
        case .deleteChat:
            leadingLayout(title: "Delete chat with \(name)?", paragraphs: [SafetyText.deleteMessage]) {
                softButton("Delete chat", destructive: true, label: "Delete chat with \(name)") { await run() }
                softButton("Cancel", destructive: false) { dismiss() }
            }
        case .blockAddress(let destination):
            centeredLayout(title: "Block this address?", address: destination, message: SafetyText.blockAddressMessage) {
                Image(systemName: "nosign")
                    .font(.system(size: 30))
                    .foregroundStyle(MagHopThemedStyle.accent)
            } actions: {
                softButton("Block", destructive: true, label: "Block address ending \(destination.hex.suffix(4))") { await run() }
                MagHopSecondaryButton(title: "Cancel") { dismiss() }
            }
        case .unblock(let destination):
            centeredLayout(title: "Unblock \(name)?", address: destination, message: SafetyText.unblockMessage) {
                PeerAvatar(peer: model.peerWithAlias(destination), size: 44, tones: .candidates)
            } actions: {
                outlinedButton("Unblock", label: "Unblock \(name)") { await run() }
                MagHopSecondaryButton(title: "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    /// Block and Delete chat: a leading title, paragraphs and two filled actions.
    private func leadingLayout<Actions: View>(
        title: String, paragraphs: [String], @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title2.weight(theme.titleWeight))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ForEach(paragraphs, id: \.self) { paragraph in
                Text(paragraph)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            failureText
            VStack(spacing: 8) {
                actions()
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Unblock and Block this address: a centered mark, the title, the full address in two
    /// lines (read digit by digit by VoiceOver), the explanation and the actions.
    private func centeredLayout<Mark: View, Actions: View>(
        title: String, address: Data, message: String,
        @ViewBuilder mark: () -> Mark, @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 12) {
            mark()
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(theme.titleWeight))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(SafetyText.twoLineAddress(address))
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(.center)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(Text("Address \(Text(verbatim: address.hex).speechSpellsOutCharacters())"))
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            failureText
            VStack(spacing: 4) {
                actions()
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    /// The reason the change failed, with the previous state kept.
    @ViewBuilder
    private var failureText: some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(MagHopTone.badText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A full-width soft button: red for a destructive change, the accent tint for Cancel.
    private func softButton(
        _ title: String, destructive: Bool, label: String? = nil, action: @escaping () async -> Void
    ) -> some View {
        let shown = destructive && failure != nil ? "Try again" : title
        return Button {
            Task { await action() }
        } label: {
            Text(shown)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
                .foregroundStyle(destructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(MagHopThemedStyle.accent))
                .background(
                    destructive ? AnyShapeStyle(MagHopTone.badFill) : AnyShapeStyle(MagHopThemedStyle.infoFill),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityLabel(destructive && failure != nil ? "Try again" : (label ?? title))
    }

    /// The outlined Unblock button of `bcUnblock`.
    private func outlinedButton(_ title: String, label: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Text(failure != nil ? "Try again" : title)
                .font(.headline)
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
                .overlay { Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityLabel(failure != nil ? "Try again" : label)
    }

    /// Applies the request; closes the sheet and announces the result once it is durable.
    private func run() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let destination = request.destination
        let shownName = name
        switch request {
        case .block, .blockAddress:
            let result = await model.block(destination)
            guard result.isInEffect else {
                failure = Self.failureText(result, verb: "block")
                return
            }
            if case .blockAddress = request {
                announce("Address blocked.")
            } else {
                announce("\(shownName) blocked.")
            }
            completed(.blocked(destination))
        case .unblock:
            let result = await model.unblock(destination)
            guard result.isInEffect else {
                failure = Self.failureText(result, verb: "unblock")
                return
            }
            announce("\(shownName) unblocked.")
            completed(.unblocked(destination))
        case .deleteChat:
            switch await model.deleteChat(with: destination) {
            case .deleted:
                announce("Chat deleted.")
                completed(.deleted(destination))
            case .failed(let message):
                failure = message
                return
            }
        }
        dismiss()
    }

    /// The text of a block change that did not apply.
    static func failureText(_ result: BlockChangeResult, verb: String) -> String {
        switch result {
        case .invalid: return "This address can’t be blocked."
        case .failed: return "Couldn’t \(verb) on this device. Nothing changed. Try again."
        case .changed, .unchanged: return ""
        }
    }

    /// Posts one polite VoiceOver announcement.
    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// The "Blocked" pill of contact details and pickers (`blDetail`, `bcContacts`): the symbol
/// and the word, never color alone.
struct BlockedLabel: View {
    /// Whether the pill has an outline, as under the name in contact details.
    var outlined = false

    /// The pill.
    var body: some View {
        Label("Blocked", systemImage: "nosign")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, outlined ? 12 : 0)
            .padding(.vertical, outlined ? 5 : 0)
            .overlay {
                if outlined {
                    Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                }
            }
    }
}

/// Where a report starts: the reported destination, and the held message for Report message.
struct ReportStart: Identifiable, Equatable {
    let destination: Data
    var message: UUID?
    /// The report state to open at once, for screenshots.
    var screenshot: SafetyScreenshot?

    /// A stable identity for `sheet(item:)`.
    var id: String {
        destination.hex + (message?.uuidString ?? "")
    }
}

extension View {
    /// Presents the safety confirmations and the report flow of a screen.
    ///
    /// - Parameters:
    ///   - model: The app model.
    ///   - request: The confirmation to show.
    ///   - report: The report to compose.
    ///   - completed: Called after a confirmed change applied.
    func safetyPresentations(
        model: MessengerModel,
        request: Binding<SafetyRequest?>,
        report: Binding<ReportStart?>,
        completed: @escaping (SafetyOutcome) -> Void = { _ in }
    ) -> some View {
        self
            .sheet(item: request) { request in
                SafetyConfirmationSheet(model: model, request: request, completed: completed)
                    .magHopAppearance()
            }
            .sheet(item: report) { start in
                ReportFlowView(model: model, start: start)
                    .magHopAppearance()
            }
    }
}
