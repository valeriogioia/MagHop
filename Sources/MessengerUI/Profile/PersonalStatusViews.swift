// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The Personal status row of My profile (`mvp-personal-status-*`, first screen), under Display
/// name: the saved note, or "Set a status". The owner's note is never shown to anyone else here.
struct PersonalStatusOwnerRow: View {
    let model: MessengerModel
    /// Opens the editor.
    let edit: () -> Void

    /// The symbol, the title, the note, and the chevron.
    var body: some View {
        let status = model.ownStatus
        Button(action: edit) {
            CardRow(
                systemImage: "bubble.left",
                title: "Personal status",
                subtitle: status.hasText ? PersonalStatusText.isolate(status.text) : "Set a status",
                showsChevron: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit your personal status and who can see it")
    }
}

/// The editor of the owner's personal status (`mvp-personal-status-*` and `mvp-status-limits-*`):
/// free text with Clear and the byte counter, four suggestions that replace the draft, and the
/// audience in Status privacy. Save commits the text and the audience together; Cancel leaves
/// both untouched.
///
/// The counter shows from 40 bytes. Over 50 bytes the whole draft is kept, Save is disabled and
/// the editor says how many trailing characters to remove; VoiceOver hears it once per crossing.
/// The draft is never rewritten while typing, so input composition is left alone.
struct PersonalStatusEditor: View {
    let model: MessengerModel
    /// Closes the editor, after Save or Cancel.
    let close: () -> Void

    /// The draft: text and audience, applied only by Save.
    @ViewState private var draft: PersonalStatusDraft
    /// Whether Status privacy is open.
    @ViewState private var choosesAudience = false
    /// Whether the text field has the keyboard.
    @FocusState private var isTyping: Bool

    /// Creates the editor on the saved status, or on `text` for screenshots.
    init(model: MessengerModel, text: String? = nil, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        var draft = model.makeStatusDraft()
        if let text {
            draft.text = text
        }
        _draft = ViewState(initialValue: draft)
    }

    /// The scrolling form with Save anchored at the bottom.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Personal status")
                            .magHopLargeTitle()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Share a short note with people on MagHop.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        input
                        if let correction = draft.measure.correctionText {
                            Text(correction)
                                .font(.subheadline)
                                .foregroundStyle(MagHopStyle.error)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 4)
                        }
                        note(draft.hintText)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(text: "Suggestions")
                        StatusSuggestionFlow(spacing: 8) {
                            ForEach(MessengerModel.statusSuggestions, id: \.self) { suggestion in
                                StatusSuggestionChip(title: suggestion, isSelected: draft.text == suggestion) {
                                    draft.applySuggestion(suggestion)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(text: "Privacy")
                        RowGroup {
                            Button {
                                isTyping = false
                                choosesAudience = true
                            } label: {
                                CardRow(
                                    systemImage: "lock",
                                    title: "Who can see my status?",
                                    subtitle: draft.audience.title,
                                    showsChevron: true
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            note(draft.deliveryNote)
                            note(PersonalStatusDraft.otherAppsNote)
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(MagHopSurface.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                MagHopPrimaryButton(title: "Save", action: save)
                    .disabled(!draft.canSave)
                    .accessibilityHint(draft.canSave ? "Saves the status and who can see it" : draft.measure.correctionText ?? "")
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, 8)
            }
            .magHopNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: close)
                        .foregroundStyle(MagHopThemedStyle.accent)
                }
            }
            .navigationDestination(isPresented: $choosesAudience) {
                StatusPrivacyView(audience: $draft.audience)
            }
        }
        .onChange(of: draft.measure.fits) { fitted, fits in
            // Announce the crossing once; the correction stays readable on demand.
            if fitted, !fits, let announcement = draft.measure.limitAnnouncement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }

    /// The text field with the counter and Clear, outlined in red over the limit.
    private var input: some View {
        let measure = draft.measure
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Personal status", text: $draft.text, prompt: Text("What’s on your mind?"), axis: .vertical)
                .font(.title3)
                .lineLimit(2...8)
                .focused($isTyping)
                .accessibilityHint(inputHint(measure))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let counter = measure.counterText {
                    Text(counter)
                        .font(.subheadline.weight(measure.fits ? .regular : .semibold))
                        .monospacedDigit()
                        .foregroundStyle(measure.fits ? AnyShapeStyle(.secondary) : AnyShapeStyle(MagHopStyle.error))
                        .accessibilityLabel(measure.fits ? counter : "\(counter), over the limit")
                }
                Spacer(minLength: 0)
                Button("Clear") {
                    draft.clear()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .disabled(draft.text.isEmpty)
                .opacity(draft.text.isEmpty ? 0.4 : 1)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .accessibilityHint("Empties the draft")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(measure.fits ? AnyShapeStyle(MagHopThemedStyle.groupStroke) : AnyShapeStyle(MagHopStyle.error), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            isTyping = true
        }
    }

    /// The field's hint: the counter and the correction, when they show.
    private func inputHint(_ measure: StatusDraftMeasure) -> String {
        [measure.counterText, measure.correctionText].compactMap { $0 }.joined(separator: ". ")
    }

    /// A note under a group.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    /// Commits the text and the audience together, then closes.
    private func save() {
        if model.saveStatusDraft(draft) {
            close()
        }
    }
}

#if os(macOS)
/// Personal status on the Mac (`profile` board, `status` panel of design/macos/prefs.js): the
/// note in one field, Available, Busy, Away, Back later and Clear, the limit line, and Cancel
/// and Save. It edits the same draft as the iPhone editor and saves it with
/// `MessengerModel.saveStatusDraft(_:)`; who sees the status stays in Profile → Sharing, so the
/// saved audience is kept. The limit line shows the byte counter from 40 bytes, "Remove N
/// characters." over 50 (Save is then disabled, the draft is never cut), and the removal notice
/// when Save would clear a saved status. Return saves, Esc cancels and keeps the saved status.
struct MacPersonalStatusEditor: View {
    let model: MessengerModel
    /// Closes the editor, after Save or Cancel.
    let close: () -> Void

    /// The draft: the text, with the saved audience.
    @ViewState private var draft: PersonalStatusDraft
    @FocusState private var focused: Bool

    /// Creates the editor on the saved status, or on `text` for screenshots.
    init(model: MessengerModel, text: String? = nil, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        var draft = model.makeStatusDraft()
        if let text {
            draft.text = text
        }
        _draft = ViewState(initialValue: draft)
    }

    /// The title, the field, the suggestions, the limit line and the actions.
    var body: some View {
        let measure = draft.measure
        MacSettingsPanel(title: "Personal status") {
            TextField("Personal status", text: $draft.text, prompt: Text("What’s on your mind?"))
                .macSettingsPanelTextField(isInvalid: !measure.fits)
                .focused($focused)
                .onSubmit(save)
                .padding(.top, 14)
                .accessibilityHint(limitLine ?? "")
            HStack(spacing: 5) {
                ForEach(MessengerModel.statusSuggestions, id: \.self) { suggestion in
                    Button(suggestion) {
                        draft.applySuggestion(suggestion)
                        focused = true
                    }
                    .buttonStyle(.macPanel(.chip))
                    .accessibilityHint("Replaces your draft")
                }
                Button("Clear") {
                    draft.clear()
                    focused = true
                }
                .buttonStyle(.macPanel(.chip))
                .disabled(draft.text.isEmpty)
                .accessibilityHint("Empties the draft")
            }
            .padding(.top, 12)
            if let limitLine {
                Text(limitLine)
                    .font(.system(size: 12, weight: measure.fits ? .regular : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(measure.fits ? AnyShapeStyle(.secondary) : AnyShapeStyle(MagHopStyle.error))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9)
            }
        } actions: {
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
        }
        .onAppear { focused = true }
        .onChange(of: measure.fits) { fitted, fits in
            // Announce the crossing once; the correction stays readable on demand.
            if fitted, !fits, let announcement = measure.limitAnnouncement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }

    /// The line under the suggestions (`.pref-limit`): the correction over the limit, the
    /// counter from 40 bytes, or the removal notice when Save would clear a saved status; nil
    /// otherwise.
    private var limitLine: String? {
        let measure = draft.measure
        if let correction = measure.correctionText { return correction }
        if let counter = measure.counterText { return counter }
        let clears = draft.original.hasText && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return clears ? draft.hintText : nil
    }

    /// Saves the text with the saved audience, then closes; nothing changes over the limit.
    private func save() {
        guard draft.canSave else { return }
        if model.saveStatusDraft(draft) {
            close()
        }
    }
}
#endif

/// Status privacy (`mvp-personal-status-*`, third screen): "Who can see my status?" with My
/// Contacts, Everyone I chat with and Nobody. The choice changes the editor's draft and applies
/// only when the status is saved; the profile photo audience is independent.
struct StatusPrivacyView: View {
    @Binding var audience: StatusAudience

    /// The title, the three choices, and the notes under them.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Status privacy")
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Only people using MagHop can receive your status.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Who can see my status?")
                    RowGroup {
                        ForEach(Array(StatusAudience.allCases.enumerated()), id: \.element) { index, choice in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            row(choice)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("This choice applies when you save your status. Your profile photo has its own setting.")
                        Text("People you exclude may still see a saved status until their device receives the removal.")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// One choice: its name, its explanation, and a trailing checkmark when selected, read as
    /// one element with its state.
    private func row(_ choice: StatusAudience) -> some View {
        let selected = audience == choice
        return Button {
            audience = choice
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(choice.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(choice.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .opacity(selected ? 1 : 0)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.title)
        .accessibilityHint(choice.explanation)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A suggestion of the editor: an outlined capsule in the accent color, at least 44 points tall.
/// Selecting it replaces the draft; it shows as selected while the draft equals it.
struct StatusSuggestionChip: View {
    let title: String
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.magHopTheme) private var theme

    /// The capsule.
    var body: some View {
        Button(action: select) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .background(isSelected ? AnyShapeStyle(selectedFill) : AnyShapeStyle(MagHopSurface.group), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Replaces your draft")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The fill of the selected chip: the soft accent of the theme.
    private var selectedFill: AnyShapeStyle {
        theme == .pop ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(MagHopStyle.accent.opacity(0.12))
    }
}

/// Lays out the suggestion chips in rows that wrap, so that they stay whole at large text sizes.
struct StatusSuggestionFlow: Layout {
    var spacing: CGFloat = 8

    /// The size of the wrapped rows within the proposed width.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    /// Places each chip on its row, from the leading edge.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// One row of chips.
    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Splits the chips into rows no wider than `width`.
    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

/// How a personal status is rendered: inert plain text in an isolated direction.
enum PersonalStatusText {
    /// Isolates `text` from the direction around it (FSI … PDI).
    static func isolate(_ text: String) -> String {
        "\u{2068}\(text)\u{2069}"
    }
}
