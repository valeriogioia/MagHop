// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A question about a file and our radio, with what follows from the answer.
struct RadioFileRequest: Identifiable {
    /// How the question ended.
    enum End {
        /// The user chose a way.
        case chosen
        /// The user put it off, or keeps the draft.
        case dismissed
        /// There is nothing to ask any more, for example because a server is there again.
        case obsolete

        /// Where VoiceOver goes once the question about a draft is gone, and what it says then; nil when the
        /// draft was sent. When a server ended the question that is Send: only another press of it sends the
        /// draft. Without a server it ended for another reason, for example because the radio is gone.
        func focusInDraft(isConnected: Bool) -> (target: ChatFocus, text: String?)? {
            switch self {
            case .chosen: nil
            case .obsolete where isConnected: (.send, RadioFileQuestion.serverReturned)
            case .dismissed, .obsolete: (.composer, nil)
            }
        }
    }

    let id = UUID()
    /// What is asked when the sheet opens.
    let question: RadioFileQuestion
    /// What is to be asked at this moment; nil when there is nothing any more.
    let current: @MainActor () -> RadioFileQuestion?
    /// Takes the answer: whether the message goes by radio, or else waits for a server.
    let answer: @MainActor (_ byRadio: Bool) -> Void
    /// Called once the sheet is gone, to put the focus back.
    var closed: @MainActor (End) -> Void = { _ in }

    /// Creates the request, or nil when there is nothing to ask.
    ///
    /// - Parameters:
    ///   - current: What is to be asked; its argument is whether the question is on screen already.
    ///   - answer: Takes the answer.
    ///   - closed: Called once the sheet is gone.
    @MainActor
    init?(
        about current: @escaping @MainActor (_ isOpen: Bool) -> RadioFileQuestion?, answer: @escaping @MainActor (_ byRadio: Bool) -> Void,
        closed: @escaping @MainActor (End) -> Void = { _ in }
    ) {
        guard let question = current(false) else { return nil }
        self.question = question
        self.current = { current(true) }
        self.answer = answer
        self.closed = closed
    }

    /// Whether an answer is possible now. The radio or the servers may have changed while the sheet was open.
    @MainActor
    func allows(byRadio: Bool) -> Bool {
        guard let question = current() else { return false }
        return byRadio ? !question.isTooLarge : question.hasServer
    }
}

extension View {
    /// Shows Send by radio? or File too large for radio while there is a request
    /// (design/radio-send/README.md).
    func radioFileSheet(_ request: Binding<RadioFileRequest?>) -> some View {
        modifier(RadioFileSheetPresenter(request: request))
    }
}

/// Presents the sheet, and tells the request how it ended.
private struct RadioFileSheetPresenter: ViewModifier {
    @Binding var request: RadioFileRequest?
    /// The request whose sheet is open, and how it ends.
    @ViewState private var open: (request: RadioFileRequest, end: RadioFileRequest.End)?

    /// The screen with the sheet.
    func body(content: Content) -> some View {
        content.sheet(item: $request) {
            let ended = open
            open = nil
            ended.map { $0.request.closed($0.end) }
        } content: { asked in
            RadioFileSheet(request: asked) { end in
                // The first end counts: an answer also makes the question obsolete.
                guard request?.id == asked.id else { return }
                open = (asked, end)
                request = nil
            }
            .onAppear { open = (asked, .dismissed) }
        }
    }
}

/// The question itself: the radio's symbol, why it is asked, what can be done, and the answers. It is as
/// high as its content on iPhone and iPad, and a window sheet on the Mac.
struct RadioFileSheet: View {
    let request: RadioFileRequest
    /// Closes the sheet.
    let close: (RadioFileRequest.End) -> Void

    /// What the sheet shows. It follows the radio and the servers, and stays while the sheet leaves.
    @ViewState private var question: RadioFileQuestion
    /// The measured height of the content, for the detent.
    @ViewState private var contentHeight: CGFloat = 420
    @AccessibilityFocusState private var spokenFocus: Choice?
    @FocusState private var focus: Choice?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The time of the words about the deadline; fixed in tests.
    @Environment(\.radioFileSheetTime) private var fixedTime

    /// The answers, for the focus.
    private enum Choice {
        case wait
        case radio
        case cancel
    }

    /// Creates the sheet of a request.
    init(request: RadioFileRequest, close: @escaping (RadioFileRequest.End) -> Void) {
        self.request = request
        self.close = close
        _question = ViewState(wrappedValue: request.question)
    }

    /// The sheet, which closes by itself when there is nothing to ask any more.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let current = request.current()
            sheet(now: fixedTime ?? context.date)
                .onChange(of: current, initial: true) { _, current in
                    if let current { question = current } else { close(.obsolete) }
                }
        }
        .task { await announce() }
    }

    /// The sheet with the size of the device.
    @ViewBuilder
    private func sheet(now: Date) -> some View {
        #if os(macOS)
        VStack(spacing: 0) {
            texts(now: now)
            macChoices.padding(.top, 22)
        }
        .padding(EdgeInsets(top: 23, leading: 23, bottom: 23, trailing: 23))
        .frame(width: 426)
        .background(MagHopSurface.group.ignoresSafeArea())
        .onExitCommand { close(.dismissed) }
        #else
        let isLarge = typeSize.isAccessibilitySize
        ScrollView {
            VStack(spacing: 0) {
                texts(now: now)
                touchChoices.padding(.top, 20)
            }
            // Below it iPhone has the room of the home indicator.
            .padding(EdgeInsets(top: 28, leading: 22, bottom: MagHopDevice.isPhone ? 0 : 16, trailing: 22))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: MagHopDevice.isPhone ? nil : 410, idealHeight: MagHopDevice.isPhone ? nil : contentHeight)
        .background(MagHopSurface.group.ignoresSafeArea())
        .presentationSizing(.fitted)
        .presentationDetents(isLarge ? [.large] : [.height(contentHeight)])
        .presentationDragIndicator(.hidden)
        #endif
    }

    /// The symbol, the title and the two sentences.
    private func texts(now: Date) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 54, height: 54)
                .background(theme.palette(for: scheme).softAccent, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Text(question.title)
                .font(.title3.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Group {
                Text(question.reason)
                Text(question.advice(now: now))
            }
            .font(MagHopDevice.isMac ? .system(size: 13) : .subheadline)
            .magHopSupportingText()
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Answers

    /// The answer that needs no radio and is taken by Return; nil without a saved server.
    @ViewBuilder
    private var waitButton: some View {
        if question.hasServer {
            Button(RadioFileQuestion.waitTitle) { answer(byRadio: false) }
                .buttonStyle(RadioFileButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .modifier(ChoiceFocus(choice: .wait, focus: $focus, spoken: $spokenFocus))
        }
    }

    /// The answer that sends this message by radio, where that can work.
    @ViewBuilder
    private var radioButton: some View {
        if !question.isTooLarge {
            Button(RadioFileQuestion.radioTitle) { answer(byRadio: true) }
                .buttonStyle(RadioFileButtonStyle(kind: question.hasServer ? .secondary : .primary))
                .modifier(ChoiceFocus(choice: .radio, focus: $focus, spoken: $spokenFocus))
        }
    }

    /// The answer that changes nothing. It is the only one, and taken by Return, for a file that can go no way.
    private var cancelButton: some View {
        Button(question.cancelTitle) { close(.dismissed) }
            .buttonStyle(RadioFileButtonStyle(kind: isOnlyChoice ? .primary : .cancel))
            .keyboardShortcut(isOnlyChoice ? .defaultAction : .cancelAction)
            .modifier(ChoiceFocus(choice: .cancel, focus: $focus, spoken: $spokenFocus))
    }

    /// Whether nothing can be chosen.
    private var isOnlyChoice: Bool { question.isTooLarge && !question.hasServer }

    #if os(macOS)
    /// The answers side by side, the default one at the trailing edge.
    private var macChoices: some View {
        HStack(spacing: 7) {
            if isOnlyChoice { Spacer(minLength: 0) }
            cancelButton.fixedSize(horizontal: isOnlyChoice, vertical: false)
            radioButton
            waitButton
        }
    }
    #else
    /// The answers one above the other, the default one first.
    private var touchChoices: some View {
        VStack(spacing: 4) {
            waitButton
            radioButton
            if !isOnlyChoice {
                Rectangle().fill(ConversationStyle.hairline).frame(height: 1)
            }
            cancelButton
        }
    }
    #endif

    /// Takes an answer that is still possible. Otherwise the sheet shows what is to be asked now.
    private func answer(byRadio: Bool) {
        guard request.allows(byRadio: byRadio) else { return }
        close(.chosen)
        request.answer(byRadio)
    }

    /// Puts the focus on the answer that sends nothing by radio, and reads the question once.
    private func announce() async {
        let first: Choice = question.hasServer ? .wait : .cancel
        focus = first
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        spokenFocus = first
        var text = AttributedString("\(question.title). \(question.reason) \(question.advice(now: fixedTime ?? Date()))")
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }

    /// Lets the keyboard and VoiceOver reach an answer.
    private struct ChoiceFocus: ViewModifier {
        let choice: Choice
        let focus: FocusState<Choice?>.Binding
        let spoken: AccessibilityFocusState<Choice?>.Binding

        /// The button with both kinds of focus.
        func body(content: Content) -> some View {
            content.focused(focus, equals: choice).accessibilityFocused(spoken, equals: choice)
        }
    }
}

/// The answers of `RadioFileSheet`: 50 pt high and stacked on touch devices, 32 pt high and side by side
/// on the Mac. The filled one brings its own text color, dark on the lime of Pop Dark and on the blue of
/// Glass Dark, and never the tint of the system.
struct RadioFileButtonStyle: ButtonStyle {
    /// The looks of an answer.
    enum Kind {
        /// Filled.
        case primary
        /// In the accent color.
        case secondary
        /// The one that changes nothing.
        case cancel
    }

    let kind: Kind
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The fill of the primary answer and the text on it.
    static func colors(_ theme: MagHopTheme, _ scheme: ColorScheme) -> (fill: Color, text: Color) {
        let palette = theme.palette(for: scheme)
        return theme == .glass && scheme == .dark ? (palette.accent, palette.canvas) : (palette.action, palette.actionText)
    }

    /// The label with its fill, dimmed while pressed.
    func makeBody(configuration: Configuration) -> some View {
        let colors = Self.colors(theme, scheme)
        let isMac = MagHopDevice.isMac
        let shape = RoundedRectangle(cornerRadius: isMac ? 9 : 25, style: .continuous)
        configuration.label
            .font(isMac ? .system(size: 13, weight: .semibold) : .headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(kind == .primary ? AnyShapeStyle(colors.text)
                : isMac && kind == .cancel ? AnyShapeStyle(.primary) : AnyShapeStyle(MagHopThemedStyle.accent))
            .padding(EdgeInsets(top: isMac ? 0 : 8, leading: 12, bottom: isMac ? 0 : 8, trailing: 12))
            .frame(maxWidth: .infinity, minHeight: isMac ? 32 : kind == .primary ? 50 : MagHopStyle.minimumTarget)
            .background {
                if kind == .primary {
                    shape.fill(colors.fill)
                } else if isMac {
                    shape.strokeBorder(ConversationStyle.hairline, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension EnvironmentValues {
    /// The time that `RadioFileSheet` takes for now, so that a drawing of it does not change; nil for the
    /// present time.
    @Entry var radioFileSheetTime: Date?
}
