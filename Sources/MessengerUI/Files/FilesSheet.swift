// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// What the files sheet of a conversation shows.
struct FilesPresentation: Identifiable {
    /// A fresh id per presentation.
    let id = UUID()
    /// The message with the files.
    let message: StoredMessage
    /// The file to show; nil for the list of all files of the message (Files…).
    let attachment: StoredAttachment?
    /// The file already chosen from the list, for screenshots.
    var picked: StoredAttachment?
}

/// File details over the conversation, and the Files list of a message with several files. On
/// iPhone it is a sheet with its own navigation; on iPad and Mac a panel.
struct FilesSheet: View {
    let model: MessengerModel
    let presentation: FilesPresentation
    @Environment(\.dismiss) private var dismiss

    /// The sheet of the device.
    var body: some View {
        if MagHopDevice.isPhone {
            FilesPhoneSheet(model: model, presentation: presentation, close: { dismiss() })
        } else {
            FilesPanel(model: model, presentation: presentation, close: { dismiss() })
                .filePanelSizing()
        }
    }
}

/// The files of a message in order, with the type of each found in its bytes.
@MainActor
@Observable
final class FilesListModel {
    let model: MessengerModel
    let message: StoredMessage
    /// The files, in attachment order.
    let files: [StoredAttachment]
    /// The types found so far, by attachment id.
    private var types: [UUID: FileType] = [:]

    /// Creates the list of `message`.
    init(model: MessengerModel, message: StoredMessage) {
        self.model = model
        self.message = message
        files = FileExport.files(of: message)
    }

    /// Reads the files one after the other, off the main actor.
    func load() async {
        for file in files where types[file.id] == nil {
            let url = model.attachmentURL(file, of: message)
            let type = await Task.detached(priority: .utility) { FileCopy(file, at: url)?.inspection.type }.value
            guard !Task.isCancelled else { return }
            types[file.id] = type
        }
    }

    /// Whether the copy of `file` is here.
    func isAvailable(_ file: StoredAttachment) -> Bool {
        model.hasLocalCopy(file, of: message)
    }

    /// The type of `file`; nil until it was read, and once its copy is gone, whatever an earlier
    /// read found.
    func type(of file: StoredAttachment) -> FileType? {
        isAvailable(file) ? types[file.id] : nil
    }

    /// A row for VoiceOver: name, type, size and availability.
    func spokenRow(_ file: StoredAttachment) -> String {
        FileDetailsText.spokenRow(name: file.name, type: type(of: file), size: file.size, isAvailable: isAvailable(file))
    }
}

// MARK: - iPhone

/// The iPhone sheet: File details with Back, or the Files list with File details pushed on it, so
/// Back returns to the same row.
private struct FilesPhoneSheet: View {
    let model: MessengerModel
    let presentation: FilesPresentation
    let close: () -> Void

    @ViewState private var list: FilesListModel
    @ViewState private var path: [StoredAttachment.ID] = []
    @ViewState private var detent: PresentationDetent
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates the sheet, with the list at half height.
    init(model: MessengerModel, presentation: FilesPresentation, close: @escaping () -> Void) {
        self.model = model
        self.presentation = presentation
        self.close = close
        _list = ViewState(initialValue: FilesListModel(model: model, message: presentation.message))
        _path = ViewState(initialValue: presentation.picked.map { [$0.id] } ?? [])
        _detent = ViewState(initialValue: presentation.attachment == nil && presentation.picked == nil ? .medium : .large)
    }

    /// The navigation of the sheet.
    var body: some View {
        NavigationStack(path: $path) {
            if let attachment = presentation.attachment {
                FileDetailsScreen(model: model, message: presentation.message, attachment: attachment)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Back", systemImage: "chevron.left", action: close)
                        }
                    }
            } else {
                filesList
            }
        }
        .presentationDetents(presentation.attachment == nil && !typeSize.isAccessibilitySize ? [.medium, .large] : [.large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    /// The rows: name and size, or that the file is gone.
    private var filesList: some View {
        ScrollView {
            RowGroup {
                ForEach(Array(list.files.enumerated()), id: \.element.id) { index, file in
                    if index > 0 { Divider().padding(.leading, 16) }
                    Button {
                        detent = .large
                        path = [file.id]
                    } label: {
                        CardRow(
                            systemImage: FileAttachmentRow.symbol(for: file.name), title: FileNameText.isolated(file.name),
                            subtitle: list.isAvailable(file) ? AttachmentSizeText.item(file.size) : FileDetailsText.missing, showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(list.spokenRow(file))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the file details")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle(FileDetailsText.filesTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Close", systemImage: "xmark", action: close)
            }
        }
        .task { await list.load() }
        .navigationDestination(for: StoredAttachment.ID.self) { id in
            if let file = list.files.first(where: { $0.id == id }) {
                FileDetailsScreen(model: model, message: presentation.message, attachment: file)
            }
        }
    }
}

/// File details on iPhone (`mvp-file-open-*`): the tile, the name, the type and the size, who sent
/// it and when, the inline preview or the state, and the actions in the bottom safe area.
struct FileDetailsScreen: View {
    @ViewState private var opener: FileOpener
    @ViewState private var export: AttachmentExportRequest?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates the screen of `attachment`.
    init(model: MessengerModel, message: StoredMessage, attachment: StoredAttachment) {
        _opener = ViewState(initialValue: FileOpener(model: model, message: message, attachment: attachment))
    }

    /// The scrolling details above the fixed actions.
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                summary
                // At the largest text sizes the rows would push the notice below the actions.
                if typeSize.isAccessibilitySize { notice }
                RowGroup {
                    fact("From", systemImage: "bubble.left", value: FileNameText.isolated(opener.sender))
                    Divider().padding(.leading, 16)
                    fact(isOutgoing ? "Sent" : "Received", systemImage: "clock", value: Self.day(opener.message.date))
                }
                if !typeSize.isAccessibilitySize { notice }
                if opener.state.notice == nil {
                    FileInlinePreview(opener: opener) {
                        if opener.state != .loading {
                            Text(FileDetailsText.noPreview)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { footer }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle(FileDetailsText.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .modifier(FileOpenerHost(opener: opener))
        .modifier(AttachmentExporter(model: opener.model, request: $export, noticeInset: 130))
    }

    /// What happened to the file, if anything did.
    @ViewBuilder
    private var notice: some View {
        if let notice = opener.state.notice {
            FileNotice(title: notice.title, text: notice.text)
        }
    }

    /// Whether we sent the file.
    private var isOutgoing: Bool { opener.message.direction == .outbound }

    /// "Today at 09:40".
    static func day(_ date: Date) -> String {
        MessageInfo.describe(date, now: .now, explicitDate: false, calendar: .current, locale: .current)
    }

    /// The tile, which large text sizes leave out, the full name, and "Word document · 84 KB".
    private var summary: some View {
        VStack(spacing: 5) {
            if !typeSize.isAccessibilitySize {
                FileTile(name: opener.attachment.name)
                    .padding(.bottom, 10)
            }
            Text(FileNameText.wrapping(opener.attachment.name))
                .accessibilityLabel(FileNameText.isolated(opener.attachment.name))
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(FileDetailsText.typeAndSize(opener.inspection?.type, size: opener.attachment.size))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// A row with its value on the trailing edge, or under the title at large text sizes.
    private func fact(_ title: String, systemImage: String, value: String) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.system(size: 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            layout {
                Text(title)
                    .font(.body.weight(.semibold))
                if !isLarge { Spacer(minLength: 8) }
                Text(value)
                    .font(isLarge ? .body : .subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(isLarge ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isLarge { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 51)
        .accessibilityElement(children: .combine)
    }

    /// Open above Save to Files and Share…; Share… first after a failure; nothing for a file that
    /// cannot leave its record.
    @ViewBuilder
    private var footer: some View {
        switch opener.state {
        case .missing, .unverified:
            EmptyView()
        case .loading, .ready, .opening, .failed:
            VStack(spacing: 6) {
                if opener.state == .failed {
                    MagHopPrimaryButton(title: "Share…") { request(.share) }
                        .modifier(FocusOnAppear())
                } else {
                    MagHopPrimaryButton(title: opener.state == .opening ? "Opening…" : "Open") { opener.open(.quickLook) }
                        .disabled(!opener.state.offersOpen)
                }
                secondaryActions
                    // Hidden while opening, without moving the button above.
                    .opacity(opener.state.offersExport ? 1 : 0)
                    .disabled(!opener.state.offersExport)
                    .accessibilityHidden(!opener.state.offersExport)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            // Down to the edge of the screen by itself: extending into the safe area got lost when
            // the state changed, and the content showed below the actions.
            .background { Rectangle().fill(MagHopSurface.background).padding(.bottom, -80) }
        }
    }

    /// Save to Files and Share…, side by side or stacked when they need the room.
    private var secondaryActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { secondaryButtons }
            VStack(spacing: 4) { secondaryButtons }
        }
    }

    /// The quiet buttons.
    @ViewBuilder
    private var secondaryButtons: some View {
        quietButton(AttachmentSaveText.save, systemImage: "folder") { request(.save) }
        if opener.state != .failed {
            quietButton(FileDetailsText.share, systemImage: "square.and.arrow.up") { request(.share) }
        }
    }

    /// A text button with a symbol in the accent color (`.ma-flat`).
    private func quietButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MagHopThemedStyle.accent)
    }

    /// Starts Save to Files or Share….
    private func request(_ action: AttachmentExportRequest.Action) {
        guard opener.checkCopy() else { return }
        export = AttachmentExportRequest(message: opener.message, attachment: opener.attachment, action: action)
    }
}

/// The state of a file under its details on iPhone (`.fd-notice`): the info symbol, the title and
/// what to do.
struct FileNotice: View {
    let title: String
    let text: String

    /// The two lines beside the symbol.
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(text)")
    }
}

// MARK: - iPad and Mac

/// The files flow in one panel: the list, the details of a file, and the question before it
/// opens. Going back shows the list where it was, with the chosen row focused.
private struct FilesPanel: View {
    let model: MessengerModel
    let presentation: FilesPresentation
    let close: () -> Void

    @ViewState private var list: FilesListModel
    @ViewState private var picked: StoredAttachment?
    /// The row that was open last.
    @FocusState private var focusedRow: UUID?
    @AccessibilityFocusState private var spokenRow: UUID?

    /// Creates the panel.
    init(model: MessengerModel, presentation: FilesPresentation, close: @escaping () -> Void) {
        self.model = model
        self.presentation = presentation
        self.close = close
        _list = ViewState(initialValue: FilesListModel(model: model, message: presentation.message))
        _picked = ViewState(initialValue: presentation.attachment ?? presentation.picked)
    }

    /// The list, or the file.
    var body: some View {
        if let picked {
            FileDetailsPanel(
                model: model, message: presentation.message, attachment: picked, close: close,
                back: presentation.attachment == nil ? { show(nil, after: picked) } : nil
            )
            .id(picked.id)
        } else {
            FilePanel(title: FileDetailsText.filesTitle, close: close) {
                VStack(spacing: 0) {
                    ForEach(Array(list.files.enumerated()), id: \.element.id) { index, file in
                        if index > 0 { Divider() }
                        row(file)
                    }
                }
            } actions: {
                Button("Done", action: close)
                    .buttonStyle(.macPanel(.main))
                    .keyboardShortcut(.defaultAction)
            }
            .onEscape(perform: close)
            .task { await list.load() }
        }
    }

    /// Opens `file`, or returns to the list at the row of `previous`. The focus scrolls the row
    /// into view.
    private func show(_ file: StoredAttachment?, after previous: StoredAttachment? = nil) {
        picked = file
        guard let previous else { return }
        Task { @MainActor in
            focusedRow = previous.id
            spokenRow = previous.id
        }
    }

    /// One file with its type and size, or that it is gone.
    private func row(_ file: StoredAttachment) -> some View {
        Button {
            show(file)
        } label: {
            HStack(spacing: 8) {
                FilePanelHeader(attachment: file, type: list.type(of: file), note: list.isAvailable(file) ? nil : FileDetailsText.missing)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedRow, equals: file.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(list.spokenRow(file))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the file details")
        .accessibilityFocused($spokenRow, equals: file.id)
    }
}

/// File details on iPad and Mac: the file, the sender, the inline preview or the state, and the
/// actions in the footer.
private struct FileDetailsPanel: View {
    let close: () -> Void
    let back: (() -> Void)?
    @ViewState private var opener: FileOpener
    @ViewState private var export: AttachmentExportRequest?

    /// Creates the panel of `attachment`; `back` returns to the Files list.
    init(model: MessengerModel, message: StoredMessage, attachment: StoredAttachment, close: @escaping () -> Void, back: (() -> Void)?) {
        self.close = close
        self.back = back
        _opener = ViewState(initialValue: FileOpener(model: model, message: message, attachment: attachment))
    }

    /// The details, or the question in their place.
    var body: some View {
        Group {
            if let question = opener.question {
                FileQuestionPanel(opener: opener, question: question)
            } else {
                details
            }
        }
        .modifier(FileOpenerHost(opener: opener))
        .modifier(AttachmentExporter(model: opener.model, request: $export, noticeInset: 76))
    }

    /// The panel of the file.
    private var details: some View {
        FilePanel(title: FileDetailsText.title, close: close, back: opener.state == .opening ? nil : back) {
            VStack(alignment: .leading, spacing: 12) {
                FilePanelHeader(attachment: opener.attachment, type: opener.inspection?.type)
                Divider()
                FileSenderLine(sender: opener.sender)
                FileStageContent(opener: opener)
            }
            .quickLookKey(opener)
        } actions: {
            actions
        }
        .onEscape {
            if opener.state == .opening { opener.cancel() } else if let back { back() } else { close() }
        }
    }

    /// The footer of each state.
    @ViewBuilder
    private var actions: some View {
        switch opener.state {
        case .loading, .ready:
            Group {
                Button(AttachmentSaveText.save) { request(.save) }
                Button(FileDetailsText.share) { request(.share) }
            }
            .buttonStyle(.macPanel(.plain))
            .disabled(!opener.state.offersExport)
            Button(FileDetailsText.open) { opener.open(FileOpener.Target.primary) }
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .disabled(!opener.state.offersOpen)
        case .opening:
            Button("Cancel", action: opener.cancel)
                .buttonStyle(.macPanel(.plain))
        case .failed:
            Button(AttachmentSaveText.save) { request(.save) }
                .buttonStyle(.macPanel(.plain))
            Button(FileDetailsText.share) { request(.share) }
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .modifier(FocusOnAppear())
        case .missing, .unverified:
            Button("Done", action: close)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
        }
    }

    /// Starts Save or Share….
    private func request(_ action: AttachmentExportRequest.Action) {
        guard opener.checkCopy() else { return }
        export = AttachmentExportRequest(message: opener.message, attachment: opener.attachment, action: action)
    }
}

/// What stands under the sender in a panel: the preview with its hints, or a box with the state.
struct FileStageContent: View {
    let opener: FileOpener

    /// The content of the state.
    var body: some View {
        if let notice = opener.state.notice {
            FilePanelBox {
                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.title).fontWeight(.semibold)
                    Text(notice.text)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(opener.state.spokenNotice ?? "")
        } else if opener.state == .opening {
            FilePanelBox {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                    Text(FileDetailsText.opening)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FileDetailsText.spokenOpening(opener.attachment.name))
        } else {
            FileInlinePreview(opener: opener) {
                if opener.state != .loading {
                    hint(FileDetailsText.noPreview, font: FilePanelFont.text)
                }
            }
            #if os(macOS)
            hint(FileDetailsText.quickLookHint, font: FilePanelFont.hint)
            #endif
        }
    }

    /// A line of secondary text.
    private func hint(_ text: String, font: Font) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
