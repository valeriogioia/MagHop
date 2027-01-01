// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Compose and submit a report (`mvp-report-compose` and `mvp-report-delivery` boards):
/// Report this message? (from a held message), the reason with an optional note, the message
/// selection, the review of every field that is sent, then Submit report, which goes straight
/// to the MagHop report service.
///
/// The reason step discloses that moderators see the reporter's MagHop address. The review keeps
/// Your MagHop address (the active identity) and Reported LXMF address (the selected destination)
/// in separate read-only rows, and explains that the identity public key and signature verify the
/// report and that moderators may reply over LXMF. Submit report stays in place and disabled
/// while submitting; the confirmation appears only after the service accepted the report.
/// Failures keep the draft and offer Try again (the same report id), Review report and, when
/// the address is not blocked, Block now. Nothing is retried in the background.
struct ReportFlowView: View {
    /// The steps before the result.
    enum Step: Equatable {
        case message
        case reason
        case select
        case review
    }

    let model: MessengerModel
    let start: ReportStart

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopTheme) private var theme
    @ViewState private var step: Step
    @ViewState private var draft: ReportDraft
    /// Whether the outcome of the last submission is on screen.
    @ViewState private var showsResult = false
    /// Whether a chosen message was hidden and taken out since the last review.
    @ViewState private var lostMessage = false
    /// Block now, after a failure.
    @ViewState private var blockRequest: SafetyRequest?
    /// Whether the local block retry after acceptance is running.
    @ViewState private var isRetryingBlock = false
    @AccessibilityFocusState private var titleFocused: Bool

    /// Creates the flow; the model's preserved draft is loaded when it appears.
    init(model: MessengerModel, start: ReportStart) {
        self.model = model
        self.start = start
        _step = ViewState(initialValue: start.message == nil ? .reason : .message)
        _draft = ViewState(initialValue: ReportDraft(destination: start.destination, highlightedMessageID: start.message))
    }

    private var destination: Data { start.destination }

    /// The name of the reported person, as the conversation shows it.
    private var name: String { model.titleName(destination) }

    /// The submission state of this report.
    private var state: ReportSubmissionState { model.reportStates[destination] ?? .idle }

    private var isSubmitting: Bool { state == .submitting }

    /// The current screen in a navigation bar with Back, Report and Cancel; on the Mac, one
    /// title and a footer with Back leading and Cancel with the step's action trailing.
    var body: some View {
        chrome
            .interactiveDismissDisabled(isSubmitting)
            .onAppear {
                draft = model.startReport(about: destination, message: start.message)
                applyScreenshot()
            }
            .onChange(of: draft) { _, updated in
                if !model.updateReportDraft(updated) { reviewAgain() }
            }
            .onChange(of: hasHiddenChoice) { _, isHidden in
                if isHidden { reviewAgain() }
            }
            .sheet(item: $blockRequest) { request in
                SafetyConfirmationSheet(model: model, request: request) { _ in }
                    .magHopAppearance()
            }
    }

    #if os(macOS)
    /// The Mac sheet (audit 14): the step's own title only, Back in the footer, Cancel beside
    /// the step's action, Esc to cancel (never while submitting).
    private var chrome: some View {
        screen
            .environment(\.reportFooterChrome, ReportFooterChrome(
                back: backAction,
                cancel: showsCancel ? { cancel() } : nil
            ))
            .modifier(MacSettingsSwitches(isOn: true))
            .background(MagHopSurface.background.ignoresSafeArea())
            .frame(width: 500)
            .frame(minHeight: 420, idealHeight: 600)
            .onExitCommand {
                if showsCancel { cancel() }
            }
    }
    #else
    /// The touch stack with Back and Cancel in the navigation bar.
    private var chrome: some View {
        NavigationStack {
            screen
                .background(MagHopSurface.background.ignoresSafeArea())
                .navigationTitle("Report")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    if let back = backAction {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(action: back) {
                                Image(systemName: "chevron.left")
                            }
                            .backArrowTint()
                            .accessibilityLabel("Back")
                        }
                    }
                    if showsCancel {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Cancel") {
                                cancel()
                            }
                        }
                    }
                }
        }
    }
    #endif

    /// Cancel: the draft is discarded and the flow closes.
    private func cancel() {
        model.discardReportDraft(about: destination)
        dismiss()
    }

    /// Whether Cancel shows: not while submitting, not on the confirmation.
    private var showsCancel: Bool {
        if isSubmitting { return false }
        if showsResult, case .submitted = state { return false }
        return true
    }

    /// The Back action of the current screen, if it has one.
    private var backAction: (() -> Void)? {
        if isSubmitting { return nil }
        if showsResult {
            if case .submitted = state { return nil }
            #if os(macOS)
            // Review report is on the same line.
            return nil
            #else
            return { showsResult = false; step = .review }
            #endif
        }
        switch step {
        case .message: return nil
        case .reason: return start.message == nil ? nil : { go(.message) }
        case .select: return { go(.reason) }
        case .review: return { go(hasReportableMessages ? .select : .reason) }
        }
    }

    /// Moves to a step and focuses its title for VoiceOver.
    private func go(_ next: Step) {
        step = next
        titleFocused = true
    }

    /// Whether a chosen message is hidden now, as a contact card that is not verified.
    private var hasHiddenChoice: Bool {
        var kept = draft
        return kept.removeHiddenMessages(in: model.messages(with: destination))
    }

    /// Takes the hidden messages out of the choice, and goes back to the selection from the review: only
    /// what the user has seen there is sent. A report on its way went out as it was reviewed.
    private func reviewAgain() {
        guard !isSubmitting, draft.removeHiddenMessages(in: model.messages(with: destination)) else { return }
        lostMessage = true
        AccessibilityNotification.Announcement(ReportDraft.hiddenMessageNotice).post()
        if showsResult || step == .review {
            showsResult = false
            go(.select)
        }
    }

    private var hasReportableMessages: Bool {
        !model.reportableMessages(about: destination).isEmpty
    }

    /// The screen for the step or the result.
    @ViewBuilder
    private var screen: some View {
        if showsResult, case .failed(let error) = state {
            failureScreen(error)
        } else if showsResult, case .submitted(_, let block) = state {
            sentScreen(block: block)
        } else {
            switch step {
            case .message: messageScreen
            case .reason: reasonScreen
            case .select: selectScreen
            case .review: reviewScreen
            }
        }
    }

    // MARK: - Steps

    /// Report this message? with the held message, before it is included.
    private var messageScreen: some View {
        let message = model.reportableMessages(about: destination).first { $0.id == draft.highlightedMessageID }
        let canInclude = message?.canBeEvidence ?? true
        let helper = canInclude ? "Choose whether to include this message in your report."
            : "This message can’t be included. You can still report \(ContactsModel.shared(for: model).name(for: destination) ?? "the sender") and choose other messages."
        let without = ScreenAction(title: "Continue without message") {
            if let id = draft.highlightedMessageID {
                draft.selectedMessageIDs.remove(id)
            }
            go(.reason)
        }
        return ReportScreen(title: "Report this message?", message: helper, titleFocus: $titleFocused) {
            if let message {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: Self.origin(of: message, name: name, time: time(message)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let reason = message.withheldContactReason {
                        SharedContactPlaceholder(reason: reason)
                            .padding(.top, 4)
                    } else {
                        ProseWithAddresses(message.text)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .reportCard()
                .accessibilityElement(children: .combine)
            }
            if canInclude {
                ReportHint("You can change your selection before sending.")
            }
        } footer: {
            if canInclude {
                ScreenActions(
                    primary: ScreenAction(title: "Include this message") {
                        draft.includeHighlightedMessage()
                        go(.reason)
                    },
                    secondary: without
                )
            } else {
                ScreenActions(primary: without)
            }
        }
    }

    /// The reason and the optional note.
    private var reasonScreen: some View {
        ReportScreen(title: "Report \(name)", message: "MagHop moderators will see your address and can reply to you.", titleFocus: $titleFocused) {
            ContactSection(title: "Reason") {
                RowGroup {
                    ForEach(Array(ReportReason.allCases.enumerated()), id: \.element) { index, reason in
                        if index > 0 { ContactRowDivider() }
                        ChoiceRow(title: reason.title, isSelected: draft.reason == reason, style: .radio) {
                            draft.reason = reason
                        }
                    }
                }
            }
            ContactSection(title: "Note (optional)") {
                TextField("Note", text: $draft.note, prompt: Text("Add context for support"), axis: .vertical)
                    .lineLimit(3...8)
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    #endif
                    .padding(14)
                    .reportCard(fill: MagHopSurface.field)
                    .accessibilityLabel("Note, optional")
                if draft.note.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > AbuseReport.maximumNoteLength {
                    ReportError(ReportBuildError.noteTooLong(length: 0).message)
                }
            }
        } footer: {
            ScreenActions(primary: ScreenAction(title: "Continue", isEnabled: draft.canReview) {
                go(hasReportableMessages ? .select : .review)
            })
        }
    }

    /// The opt-in selection of received messages.
    private var selectScreen: some View {
        let messages = model.reportableMessages(about: destination)
        let count = draft.selectedMessageIDs.count
        return ReportScreen(title: "Include messages?", message: "Only selected messages go with your report. You can continue with none.", titleFocus: $titleFocused) {
            ContactSection(title: "Messages from \(name)") {
                RowGroup {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if index > 0 { ContactRowDivider() }
                        if let reason = message.withheldContactReason {
                            hiddenMessage(message, reason: reason)
                        } else {
                            ChoiceRow(
                                title: message.text.isEmpty ? "Attachment" : message.text,
                                detail: Self.origin(of: message, name: name, time: time(message)),
                                isSelected: draft.selectedMessageIDs.contains(message.id),
                                style: .checkbox
                            ) {
                                if draft.selectedMessageIDs.contains(message.id) {
                                    draft.selectedMessageIDs.remove(message.id)
                                } else {
                                    draft.selectedMessageIDs.insert(message.id)
                                }
                                AccessibilityNotification.Announcement(Self.countText(draft.selectedMessageIDs.count)).post()
                            }
                        }
                    }
                }
            }
            ReportHint(Self.countText(count))
            if lostMessage {
                ReportError(ReportDraft.hiddenMessageNotice)
            }
        } footer: {
            ScreenActions(primary: ScreenAction(title: "Review report") {
                lostMessage = false
                go(.review)
            })
        }
    }

    /// A message that cannot be chosen, with the reason in place of its text and no checkbox.
    private func hiddenMessage(_ message: StoredMessage, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SharedContactPlaceholder(reason: reason)
            Text(verbatim: Self.origin(of: message, name: name, time: time(message)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 12, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "No messages selected", "1 message selected", "3 messages selected".
    static func countText(_ count: Int) -> String {
        switch count {
        case 0: return "No messages selected"
        case 1: return "1 message selected"
        default: return "\(count) messages selected"
        }
    }

    /// The review of everything that is sent, the local block choice and Submit report.
    private var reviewScreen: some View {
        let built = model.reviewReport(about: destination)
        let blocked = model.isBlocked(destination)
        return ReportScreen(title: "Review report", message: "We include your public key and signature to verify this report.", titleFocus: $titleFocused) {
            payload
            ReportHint(ReportPreview.signingNotice)
            if case .failure(let error) = built {
                ReportError(error.message)
            }
            ContactSection(title: "On this device") {
                if blocked {
                    RowGroup {
                        ContactRow(systemImage: "lock", title: "Already blocked", subtitle: "This address stays blocked on this device.", showsChevron: false)
                            .accessibilityElement(children: .combine)
                    }
                } else if isSubmitting {
                    RowGroup {
                        ContactRow(
                            systemImage: draft.alsoBlock ? "lock" : "person.text.rectangle",
                            title: draft.alsoBlock ? "Block after submission" : "Keep unblocked",
                            subtitle: name,
                            showsChevron: false
                        )
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    RowGroup {
                        Toggle(isOn: $draft.alsoBlock) {
                            Text("Also block \(name)")
                                .font(.body.weight(.semibold))
                        }
                        .magHopSwitch()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 58)
                    }
                    ReportHint("If enabled, this device blocks messages and calls after submission. \(name) won’t be notified.")
                }
            }
        } footer: {
            ScreenActions(primary: ScreenAction(
                title: isSubmitting ? "Submitting…" : "Submit report",
                isEnabled: !isSubmitting && canSubmit(built),
                hint: isSubmitting ? "Submitting report" : "Sends the reviewed details to MagHop moderators"
            ) {
                submit()
            })
        }
        .disabled(isSubmitting)
    }

    /// Whether the reviewed report can be built and submitted.
    private func canSubmit(_ built: Result<AbuseReport, ReportBuildError>) -> Bool {
        if case .success = built { return true }
        return false
    }

    /// The fields that are sent, exactly as reviewed.
    private var payload: some View {
        let selected = model.reportableMessages(about: destination)
            .filter { draft.selectedMessageIDs.contains($0.id) && $0.canBeEvidence }
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 0) {
            PayloadLine(label: "To", value: "MagHop moderators")
            ContactRowDivider()
            PayloadBlock(label: "Your MagHop address") {
                AddressText(address: model.ownDestination)
                Text("Moderators can reply to this address.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ContactRowDivider()
            PayloadBlock(label: "Reported LXMF address") {
                AddressText(address: destination)
            }
            ContactRowDivider()
            PayloadLine(label: "Reason", value: draft.reason?.title ?? "")
            if !note.isEmpty {
                ContactRowDivider()
                PayloadBlock(label: "Your note") {
                    ProseWithAddresses(note)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ContactRowDivider()
            PayloadBlock(label: "Messages") {
                if selected.isEmpty {
                    Text("None included")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(selected) { message in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(time(message))
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                ProseWithAddresses(message.text.isEmpty ? "Attachment" : message.text)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .reportCard()
    }

    /// Submit report (or Try again): one submission, never repeated by itself.
    private func submit() {
        guard !isSubmitting else { return }
        guard model.updateReportDraft(draft) else { return reviewAgain() }
        Task {
            AccessibilityNotification.Announcement("Submitting report.").post()
            let result = await model.submitReport(about: destination)
            // Nothing went out: a chosen message was hidden in the last moment.
            guard result != .idle else { return reviewAgain() }
            showsResult = true
            switch result {
            case .submitted(_, let block):
                let blockedNow = model.isBlocked(destination)
                var text = "Report submitted. " + (blockedNow ? "\(name) is blocked." : "\(name) remains unblocked.")
                if case .failed? = block { text = "Report submitted. Couldn’t block \(name)." }
                AccessibilityNotification.Announcement(text).post()
            case .failed(let error):
                AccessibilityNotification.Announcement("\(error.title). \(error.message)").post()
            case .idle, .submitting:
                break
            }
            titleFocused = true
        }
    }

    // MARK: - Results

    /// Couldn't submit report or You're offline, with the draft kept.
    private func failureScreen(_ error: ReportSubmissionError) -> some View {
        let blocked = model.isBlocked(destination)
        return ReportScreen(
            title: error.title, message: error.message,
            hero: error.isOffline ? "wifi.exclamationmark" : "exclamationmark.bubble", titleFocus: $titleFocused
        ) {
            RowGroup {
                ContactRow(systemImage: "doc", title: "Report not submitted", subtitle: "Your choices are still here.", showsChevron: false)
                    .accessibilityElement(children: .combine)
                if blocked {
                    ContactRowDivider()
                    ContactRow(systemImage: "lock", title: "\(name) is still blocked", subtitle: "This block applies on this device.", showsChevron: false)
                        .accessibilityElement(children: .combine)
                }
            }
        } footer: {
            ScreenActions(
                primary: ScreenAction(title: isSubmitting ? "Submitting…" : "Try again", isEnabled: !isSubmitting) {
                    submit()
                },
                secondary: ScreenAction(title: "Review report") {
                    showsResult = false
                    go(.review)
                },
                tertiary: blocked ? nil : ScreenAction(title: "Block now", spokenTitle: "Block \(name) now") {
                    blockRequest = .block(destination)
                }
            )
        }
    }

    /// Report submitted, with the local block state shown separately.
    private func sentScreen(block: BlockChangeResult?) -> some View {
        let blocked = model.isBlocked(destination)
        let blockFailed: Bool = { if case .failed? = block { return !blocked } else { return false } }()
        return ReportScreen(
            title: "Report submitted", message: "A moderator can reply to your MagHop address. \(name) won’t be notified.",
            hero: "checkmark.circle", titleFocus: $titleFocused
        ) {
            RowGroup {
                if blocked {
                    ContactRow(systemImage: "lock", title: "\(name) is blocked", subtitle: "This block applies on this device.", showsChevron: false)
                        .accessibilityElement(children: .combine)
                } else if blockFailed {
                    ContactRow(
                        systemImage: "exclamationmark.triangle", title: "Couldn’t block \(name)",
                        subtitle: "Your report was submitted. The block wasn’t saved on this device.", showsChevron: false
                    )
                    .accessibilityElement(children: .combine)
                } else {
                    ContactRow(systemImage: "person.text.rectangle", title: "\(name) stays unblocked", subtitle: "Your local block list is unchanged.", showsChevron: false)
                        .accessibilityElement(children: .combine)
                }
            }
        } footer: {
            if blockFailed {
                ScreenActions(secondary: ScreenAction(title: "Try blocking again", isEnabled: !isRetryingBlock) {
                    guard !isRetryingBlock else { return }
                    isRetryingBlock = true
                    Task {
                        let result = await model.retryBlockAfterReport(about: destination)
                        isRetryingBlock = false
                        if result.isInEffect {
                            AccessibilityNotification.Announcement("\(name) blocked.").post()
                        }
                    }
                })
            }
            ScreenActions(primary: ScreenAction(title: "Done") {
                model.finishReport(about: destination)
                dismiss()
            })
        }
    }

    /// Fills the draft and opens the step of a screenshot (`--screen report-…`).
    private func applyScreenshot() {
        guard let screenshot = start.screenshot, let target = screenshot.reportStep else { return }
        if target != .message {
            draft.reason = .spam
        }
        if target == .review, let held = model.reportableMessages(about: destination).dropFirst().first {
            draft.selectedMessageIDs = [held.id]
        }
        step = target
        if screenshot.submitsReport {
            submit()
        }
    }

    /// Who wrote `message` and when. A contact card shows its text here, because the text goes with the
    /// report; one that is not verified shows only that, and cannot be chosen.
    static func origin(of message: StoredMessage, name: String, time: String) -> String {
        "\(name) · \(time)"
    }

    /// The time of a message, as the conversation shows it.
    private func time(_ message: StoredMessage) -> String {
        Formatting.messageTime(message.date, now: Date())
    }
}


/// A screen of the report flow: an optional hero, the large title with helper text, scrolling
/// content, and the actions pinned at the bottom.
private struct ReportScreen<Content: View, Footer: View>: View {
    let title: String
    let message: String
    var hero: String?
    var titleFocus: AccessibilityFocusState<Bool>.Binding
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    /// Creates the screen.
    init(
        title: String, message: String, hero: String? = nil, titleFocus: AccessibilityFocusState<Bool>.Binding,
        @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.title = title
        self.message = message
        self.hero = hero
        self.titleFocus = titleFocus
        self.content = content
        self.footer = footer
    }

    #if os(macOS)
    @Environment(\.reportFooterChrome) private var chrome

    /// The Mac screen: the title once, the scrolling content, and one footer row with Back
    /// leading and Cancel with the step's actions trailing.
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let hero {
                        ContactHero(systemImage: hero)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.system(size: 17, weight: .bold))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityFocused(titleFocus)
                        Text(message)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            HStack(spacing: 10) {
                if let back = chrome.back {
                    Button("Back", action: back)
                        .buttonStyle(.macPanel(.plain))
                }
                Spacer(minLength: 0)
                // Compact actions in a trailing group (design/macos/README.md, setup and lock).
                HStack(spacing: 8) {
                    if let cancel = chrome.cancel {
                        Button("Cancel", action: cancel)
                            .buttonStyle(.macPanel(.plain))
                            .keyboardShortcut(.cancelAction)
                    }
                    footer()
                }
                .environment(\.magHopPanelActions, true)
                .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }
    #else
    /// The scrolling content above the actions.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                if let hero {
                    ContactHero(systemImage: hero)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused(titleFocus)
                    Text(message)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                footer()
            }
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.vertical, 8)
            .background(MagHopSurface.background)
        }
    }
    #endif
}

#if os(macOS)
/// Back and Cancel of the Mac report sheet, which each step's footer row shows.
struct ReportFooterChrome {
    var back: (() -> Void)?
    var cancel: (() -> Void)?
}

extension EnvironmentValues {
    /// Back and Cancel of the Mac report sheet.
    @Entry var reportFooterChrome = ReportFooterChrome()
}
#endif

/// A radio or checkbox row: the symbol carries the state, VoiceOver reads it as selected.
struct ChoiceRow: View {
    /// The control's look.
    enum Style {
        case radio
        case checkbox
    }

    let title: String
    var detail: String?
    let isSelected: Bool
    let style: Style
    let toggle: () -> Void

    /// The row.
    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.secondary))
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    ProseWithAddresses(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 12, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([detail, title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The symbol of the state.
    private var symbol: String {
        switch style {
        case .radio: return isSelected ? "largecircle.fill.circle" : "circle"
        case .checkbox: return isSelected ? "checkmark.square.fill" : "square"
        }
    }
}

/// A label and a value on one line of the review card.
private struct PayloadLine: View {
    let label: String
    let value: String

    /// The line.
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.body)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// A label above a value in the review card.
private struct PayloadBlock<Value: View>: View {
    let label: String
    @ViewBuilder let value: () -> Value

    /// The block.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            value()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A full address in monospaced digits, read digit by digit by VoiceOver.
struct AddressText: View {
    let address: Data

    /// The text.
    var body: some View {
        Text(ContactFormatting.wrappingAddress(address))
            .font(.system(.callout, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, .leftToRight)
            .textSelection(.enabled)
            .accessibilityLabel(Text(verbatim: address.hex).speechSpellsOutCharacters())
    }
}

/// A secondary paragraph of the report and safety screens.
struct ReportHint: View {
    let text: String

    /// Creates the hint.
    init(_ text: String) {
        self.text = text
    }

    /// The paragraph.
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// A validation message in the error color.
struct ReportError: View {
    let text: String

    /// Creates the message.
    init(_ text: String) {
        self.text = text
    }

    /// The message.
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(MagHopTone.badText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

extension View {
    /// The rounded group surface with its outline, as the review card and the note field use.
    func reportCard(fill: MagHopThemedStyle = MagHopSurface.group) -> some View {
        self
            .background(fill, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                    .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
            }
    }
}
