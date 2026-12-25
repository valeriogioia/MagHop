// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import QuickLook
import SwiftUI

// The parts File details, the Files list and Shared in chat are built from.

/// Gives a screen everything an opener needs: it reads the copy, shows Quick Look and, on iPhone,
/// asks "Open this file?" in a system alert, and it ends pending work when the screen goes away.
struct FileOpenerHost: ViewModifier {
    @Bindable var opener: FileOpener
    @Environment(\.scenePhase) private var scenePhase

    /// The screen with the system's viewer and question.
    func body(content: Content) -> some View {
        content
            .task(id: opener.attachment.id) { await opener.load() }
            // The copy can go while the app is in the background.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { opener.checkCopy() }
            }
            .quickLookPreview($opener.quickLookFile)
            #if os(iOS)
            .modifier(FileQuestionAlert(opener: opener))
            #endif
            .onDisappear {
                opener.cancel()
                VoiceNotePlayer.shared.stop(key: AudioFileBubbleContent.key(for: opener.attachment))
                #if os(macOS)
                opener.quickLookFile = nil
                #endif
            }
    }
}

#if os(iOS)
/// "Open this file?" in a system alert on iPhone, with Cancel as its default button.
private struct FileQuestionAlert: ViewModifier {
    let opener: FileOpener
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The app's accent.
    private var accent: Color {
        theme == .pop ? theme.palette(for: scheme).accent : MagHopStyle.accent
    }

    /// The screen under the alert. The system fills the default button with the UIKit tint, which
    /// is the accent of the asset catalog, and would draw its label in the SwiftUI tint on top:
    /// so the alert gets the accent as its UIKit tint and no SwiftUI tint, and the screen keeps
    /// its own.
    func body(content: Content) -> some View {
        content
            .tint(accent)
            .alert(
                FileOpenQuestion.title,
                isPresented: Binding(
                    get: { MagHopDevice.isPhone && opener.question != nil },
                    set: { if !$0 { opener.declineQuestion() } }
                ),
                presenting: MagHopDevice.isPhone ? opener.question : nil
            ) { _ in
                Button(FileOpenQuestion.cancel, role: .cancel) { opener.declineQuestion() }
                    .keyboardShortcut(.defaultAction)
                Button(FileOpenQuestion.confirm) { opener.confirm() }
            } message: { question in
                Text(verbatim: question.message)
            }
            .tint(nil)
            .onChange(of: accent, initial: true) {
                UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(accent)
            }
    }
}
#endif

/// Moves the VoiceOver and the keyboard focus to a control when it appears: Share…, which takes
/// the place of Open after a failure.
struct FocusOnAppear: ViewModifier {
    @AccessibilityFocusState private var isSpoken: Bool
    @FocusState private var isFocused: Bool

    /// The control with both focus bindings.
    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .accessibilityFocused($isSpoken)
            .task {
                isFocused = true
                isSpoken = true
            }
    }
}

extension View {
    /// Space for Quick Look on the Mac: the file has the keyboard focus when it appears, and a
    /// focused control inside keeps Space for itself. Nothing on iPhone and iPad.
    @ViewBuilder
    func quickLookKey(_ opener: FileOpener) -> some View {
        #if os(macOS)
        modifier(QuickLookKey(opener: opener))
        #else
        self
        #endif
    }
}

#if os(macOS)
/// See `View.quickLookKey(_:)`.
private struct QuickLookKey: ViewModifier {
    let opener: FileOpener
    @FocusState private var isFocused: Bool

    /// The focusable file.
    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(.space) {
                guard opener.state.offersOpen else { return .ignored }
                opener.open(.quickLook)
                return .handled
            }
            .onAppear { isFocused = true }
            // The viewer had the keyboard; the same file gets it back.
            .onChange(of: opener.quickLookFile) { _, file in
                if file == nil { isFocused = true }
            }
    }
}
#endif

/// The document tile of a file on the accent tint: 74 × 80 pt on the iPhone screen, and 52 × 60 pt
/// with the extension in the iPad and Mac panels (`.wf-doc`).
struct FileTile: View {
    let name: String
    /// Whether this is the panels' tile.
    var isCompact = false

    /// The symbol on its tile.
    var body: some View {
        Image(systemName: FileAttachmentRow.symbol(for: name))
            .font(.system(size: isCompact ? 26 : 32))
            .foregroundStyle(MagHopThemedStyle.accent)
            .offset(y: isCompact ? -5 : 0)
            .frame(width: isCompact ? 52 : 74, height: isCompact ? 60 : 80)
            .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: isCompact ? 13 : 20, style: .continuous))
            .overlay(alignment: .bottom) {
                if isCompact {
                    Text(verbatim: FileTypeBadge.label(for: name))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MagHopThemedStyle.actionText)
                        .padding(.horizontal, 4)
                        .background(MagHopThemedStyle.action, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .padding(.bottom, 8)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The tile, the full name and "GPX track · 38 KB" of the iPad and Mac panels (`.wf-file`).
struct FilePanelHeader: View {
    let attachment: StoredAttachment
    /// The type found in the bytes; nil until they were read, and for a missing copy.
    let type: FileType?
    /// Replaces the type and the size, for a missing file in the list.
    var note: String?

    /// The tile beside the two lines.
    var body: some View {
        HStack(spacing: 15) {
            FileTile(name: attachment.name, isCompact: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(FileNameText.wrapping(attachment.name))
                    .accessibilityLabel(FileNameText.isolated(attachment.name))
                    .font(FilePanelFont.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text(note ?? FileDetailsText.typeAndSize(type, size: attachment.size))
                    .font(FilePanelFont.text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The text sizes of the panels: the Mac's fixed sizes, and text styles on iPad.
enum FilePanelFont {
    #if os(macOS)
    static let title = Font.system(size: 14.5, weight: .semibold)
    static let text = Font.system(size: 13)
    static let hint = Font.system(size: 12)
    #else
    static let title = Font.headline
    static let text = Font.subheadline
    static let hint = Font.subheadline
    #endif
}

/// The tinted box of the panels: the state of the handoff, or the reasons of the question.
struct FilePanelBox<Content: View>: View {
    var isWarning = false
    @ViewBuilder let content: () -> Content

    /// The content in a rounded box as wide as the panel.
    var body: some View {
        content()
            .font(FilePanelFont.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(
                isWarning ? AnyShapeStyle(MagHopTone.warningFill) : AnyShapeStyle(MagHopThemedStyle.mutedFill),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
    }
}

/// A panel of the files flow on iPad and Mac: the title with Close, a body that scrolls when it
/// is taller than the room, and the actions on the trailing edge with the way back to the list
/// on the leading one.
struct FilePanel<Content: View, Actions: View>: View {
    let title: String
    let close: () -> Void
    /// Returns to the Files list; nil when the panel was not opened from it.
    var back: (() -> Void)?
    /// The fill of the iPad panel: the sheet's own, or a card's over a sheet.
    var surface = MagHopSurface.background
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    /// The natural height of the body.
    @ViewState private var contentHeight: CGFloat = 0

    #if os(macOS)
    /// The tallest body before it scrolls.
    private let maximumHeight: CGFloat = 440

    /// The Mac panel at the board's width.
    var body: some View {
        MacPanel(title: title, close: close) {
            scroller
        } footer: {
            footer
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
    #else
    /// The tallest body before it scrolls.
    private let maximumHeight: CGFloat = 520

    /// The iPad panel: a 64 pt title row with a round Close, as wide as the board or the sheet.
    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 72)
                .frame(maxWidth: .infinity, minHeight: 64)
                .overlay(alignment: .leading) {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .background(MagHopThemedStyle.mutedFill, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .padding(.leading, 16)
                }
            Divider()
            scroller
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { footer }
                VStack(alignment: .trailing, spacing: 8) {
                    actions()
                    backLink
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 13)
        }
        .frame(idealWidth: 506, maxWidth: .infinity)
        .background(surface.ignoresSafeArea())
    }
    #endif

    /// The body, as tall as its content up to the limit.
    private var scroller: some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Before the first measure the ideal height, so that a sheet opens at its final size.
        .frame(height: contentHeight > 0 ? min(contentHeight, maximumHeight) : nil)
        .frame(maxHeight: maximumHeight)
    }

    /// The way back and the actions.
    @ViewBuilder
    private var footer: some View {
        backLink
        Spacer(minLength: 0)
        actions()
    }

    /// "Files", back to the list.
    @ViewBuilder
    private var backLink: some View {
        if let back {
            Button(FileDetailsText.filesTitle, action: back)
                .buttonStyle(.macPanel(.link))
                .accessibilityLabel("Back")
                // Voice Control also takes the word on the button.
                .accessibilityInputLabels(["Back", FileDetailsText.filesTitle])
        }
    }
}

extension View {
    /// Sizes the sheet of a panel to its content: on the Mac a plain sheet follows the content
    /// as it grows, which `.fitted` does not. On iPad the content keeps its own height, so that
    /// the sheet follows it both ways, and nothing lighter shows around it meanwhile.
    func filePanelSizing() -> some View {
        #if os(macOS)
        self
        #else
        fixedSize(horizontal: false, vertical: true)
            .presentationSizing(.fitted)
            .presentationBackground(MagHopSurface.background)
        #endif
    }

    /// Runs `action` for Escape while the view is on screen.
    func onEscape(perform action: @escaping () -> Void) -> some View {
        background {
            Button("", action: action)
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.plain)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

/// "Open this file?" as a panel, on iPad and Mac: the file, the sender and every reason, then
/// Cancel, which Return and Escape choose, and Open.
struct FileQuestionPanel: View {
    let opener: FileOpener
    let question: FileOpenQuestion
    /// The fill, for a card over a sheet on iPad; the Mac panel keeps its own.
    var surface = MagHopSurface.background

    /// The question.
    var body: some View {
        FilePanel(title: FileOpenQuestion.title, close: opener.declineQuestion, surface: surface) {
            VStack(alignment: .leading, spacing: 12) {
                FilePanelHeader(attachment: opener.attachment, type: opener.inspection?.type)
                Divider()
                FileSenderLine(sender: opener.sender)
                FilePanelBox(isWarning: true) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(MagHopTone.warningText)
                            .accessibilityHidden(true)
                        Text(question.explanation)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } actions: {
            Button(FileOpenQuestion.cancel, action: opener.declineQuestion)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
            Button(FileOpenQuestion.confirm, action: opener.confirm)
                .buttonStyle(.macPanel(.plain))
        }
        .onEscape(perform: opener.declineQuestion)
    }
}

/// "From **Maya Chen**" in the panels.
struct FileSenderLine: View {
    let sender: String

    /// The line.
    var body: some View {
        Text("\(Text("From").foregroundStyle(.secondary)) \(Text(FileNameText.isolated(sender)).fontWeight(.medium))")
            .font(FilePanelFont.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}
