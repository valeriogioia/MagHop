// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// File details inside Shared in chat (`mvp-shared-files-*`): the file, its checked preview or its
/// state, and Open, Save and Share… with the same first-open rule as in the conversation. Show in
/// chat stands in the navigation bar, and in the footer when the file has no actions.
struct SharedFileDetails: View {
    /// Opens the original message.
    let showInChat: () -> Void
    @ViewState private var opener: FileOpener
    @ViewState private var export: AttachmentExportRequest?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates the details of `attachment`.
    init(model: MessengerModel, message: StoredMessage, attachment: StoredAttachment, showInChat: @escaping () -> Void) {
        self.showInChat = showInChat
        _opener = ViewState(initialValue: FileOpener(model: model, message: message, attachment: attachment))
    }

    /// The scrolling file above the actions.
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                stage
                    .frame(maxWidth: 412)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 16)
                    // Short content sits in the middle of the stage, as on the boards.
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .quickLookKey(opener)
        .safeAreaInset(edge: .bottom) {
            footer
                .padding(.horizontal, 17)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .background(MagHopSurface.background, ignoresSafeAreaEdges: .bottom)
        }
        .toolbar {
            if hasActions {
                ToolbarItem(placement: .primaryAction) {
                    Button("Show in chat", systemImage: "bubble.left", action: showInChat)
                        .accessibilityHint("Opens the original message in the chat")
                }
            }
        }
        .modifier(FileOpenerHost(opener: opener))
        .modifier(AttachmentExporter(model: opener.model, request: $export, noticeInset: 130))
        #if os(macOS)
        .sheet(isPresented: Binding(
            get: { opener.question != nil },
            set: { if !$0 { opener.declineQuestion() } }
        )) {
            if let question = opener.question {
                FileQuestionPanel(opener: opener, question: question)
            }
        }
        #else
        .disabled(asksInPlace)
        .accessibilityHidden(asksInPlace)
        .overlay { questionCard }
        #endif
    }

    #if os(iOS)
    /// Whether the question is a card over this screen: on iPad, where this screen is a sheet
    /// already and a second one over it does not reliably take the height of its content.
    private var asksInPlace: Bool { !MagHopDevice.isPhone && opener.question != nil }

    /// The question on iPad, over the dimmed file. iPhone asks in an alert.
    @ViewBuilder
    private var questionCard: some View {
        if asksInPlace, let question = opener.question {
            ZStack {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                FileQuestionPanel(opener: opener, question: question, surface: MagHopSurface.group)
                    .fixedSize(horizontal: false, vertical: true)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .frame(maxWidth: 506)
                    .padding(20)
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
    #endif

    /// Whether the footer holds file actions rather than Show in chat.
    private var hasActions: Bool {
        switch opener.state {
        case .missing, .unverified: false
        case .loading, .ready, .opening, .failed: true
        }
    }

    /// The header with the preview, the note without one, or the state.
    @ViewBuilder
    private var stage: some View {
        let header = FileHeader(attachment: opener.attachment, type: opener.inspection?.type)
        VStack(alignment: .leading, spacing: 16) {
            if let notice = opener.state.notice {
                header
                EmptyStateView(systemImage: "exclamationmark.triangle", title: notice.title, message: notice.text)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(opener.state.spokenNotice ?? "")
            } else if opener.state == .opening {
                header
                Text(FileDetailsText.opening)
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .accessibilityLabel(FileDetailsText.spokenOpening(opener.attachment.name))
            } else if opener.preview == .details {
                detailsCard
            } else {
                header
                FileInlinePreview(opener: opener) { note }
            }
        }
    }

    /// The file on a card with the note about the missing preview.
    private var detailsCard: some View {
        RowGroup {
            VStack(alignment: .leading, spacing: 12) {
                FileHeader(attachment: opener.attachment, type: opener.inspection?.type)
                if opener.state != .loading {
                    Divider()
                    note
                }
            }
            .padding(16)
        }
    }

    /// "No inline preview. …" with the way to open the file on this device.
    private var note: some View {
        #if os(macOS)
        let text = FileDetailsText.noPreview + " " + FileDetailsText.quickLookHint
        #else
        let text = FileDetailsText.noPreview
        #endif
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The actions of the state: Open above the others on iPhone, one row at the bottom on iPad
    /// and Mac.
    @ViewBuilder
    private var footer: some View {
        if !hasActions {
            MagHopPrimaryButton(title: "Show in chat", systemImage: "bubble.left", action: showInChat)
                .accessibilityHint("Opens the original message in the chat")
        } else if opener.state == .opening {
            quietButton("Cancel", systemImage: "xmark", action: opener.cancel)
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: 510)
        } else if MagHopDevice.isPhone {
            VStack(spacing: 10) {
                primary
                secondary
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    secondaryButtons
                    primary
                }
                VStack(spacing: 10) {
                    primary
                    secondaryButtons
                }
            }
            .frame(maxWidth: 510)
        }
    }

    /// Open, or Share… after a failure.
    @ViewBuilder
    private var primary: some View {
        if opener.state == .failed {
            MagHopPrimaryButton(title: "Share…", systemImage: "square.and.arrow.up") { request(.share) }
                .modifier(FocusOnAppear())
        } else {
            MagHopPrimaryButton(title: "Open", systemImage: "arrow.up.right.square") { opener.open(FileOpener.Target.primary) }
                .disabled(!opener.state.offersOpen)
        }
    }

    /// Save and Share… side by side, or stacked when they need the room.
    private var secondary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { secondaryButtons }
            VStack(spacing: 10) { secondaryButtons }
        }
    }

    /// The secondary actions of the state.
    @ViewBuilder
    private var secondaryButtons: some View {
        quietButton(AttachmentSaveText.save, systemImage: "square.and.arrow.down") { request(.save) }
            .disabled(!opener.state.offersExport)
        if opener.state != .failed {
            quietButton(FileDetailsText.share, systemImage: "square.and.arrow.up") { request(.share) }
                .disabled(!opener.state.offersExport)
        }
    }

    /// A secondary action on the accent tint (`.sc-action`).
    private func quietButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                // One line where it fits: a row that is too narrow stacks the buttons first.
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
                .background(MagHopThemedStyle.infoFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MagHopThemedStyle.accent)
    }

    /// Starts Save or Share….
    private func request(_ action: AttachmentExportRequest.Action) {
        guard opener.checkCopy() else { return }
        export = AttachmentExportRequest(message: opener.message, attachment: opener.attachment, action: action)
    }
}
