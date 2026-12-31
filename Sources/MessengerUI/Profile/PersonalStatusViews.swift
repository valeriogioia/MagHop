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
                showsChevron: true,
                subtitleTint: status.hasText ? .primary : nil
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit your personal status and who can see it")
    }
}

/// Who can see the owner's status, in the profile on iPad and in Settings → Privacy on iPhone Duo. It
/// opens the editor, whose Save applies a new choice.
struct StatusPrivacyRow: View {
    let model: MessengerModel
    /// Opens the editor at Status privacy.
    let edit: () -> Void

    /// The symbol, the title, the audience, and the chevron.
    var body: some View {
        Button(action: edit) {
            CardRow(systemImage: "bubble.left", title: "Status privacy", showsChevron: true, value: model.ownStatus.audience.title)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Who can see your personal status")
    }
}

/// The editor of the owner's personal status (`mvp-personal-status-*` and `mvp-status-limits-*`):
/// free text with Clear and the byte counter, who can read it right below, and four suggestions
/// that replace the draft. Status privacy only changes the draft. Save commits the text and the
/// audience together; Cancel leaves both untouched.
///
/// The counter shows from 40 bytes. Over 50 bytes the whole draft is kept, Save is disabled and
/// the editor says how many trailing characters to remove; VoiceOver hears it once per crossing.
/// The draft is never rewritten while typing, so input composition is left alone.
///
/// iPhone Duo has Save at the top (design/duo/README.md, Public status). On its open display the
/// choices of Status privacy stand beside the draft, and half open the suggestions stand below the
/// fold. A fold keeps the draft and saves nothing.
struct PersonalStatusEditor: View {
    let model: MessengerModel
    /// The draft: text and audience, applied only by Save.
    @Bindable var editing: PersonalStatusEditing

    /// Whether Status privacy is open.
    @ViewState private var choosesAudience = false
    /// Whether the text field has the keyboard.
    @FocusState private var isTyping: Bool
    /// The width of the editor, which gives the choices their own column on an open iPhone Duo.
    @ViewState private var width: CGFloat = 0
    @Environment(\.isDuo) private var isDuo
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Creates the editor of an open draft.
    init(model: MessengerModel, editing: PersonalStatusEditing) {
        self.model = model
        self.editing = editing
        _choosesAudience = ViewState(initialValue: editing.startsAtAudience)
    }

    /// The draft as it is now.
    private var draft: PersonalStatusDraft { editing.draft }

    /// Whether the choices of Status privacy stand beside the draft.
    private var showsChoicesBeside: Bool {
        isDuo && width >= 2 * Self.columnWidth && !typeSize.isAccessibilitySize
    }

    /// The least width of one of the two columns.
    private static let columnWidth: CGFloat = 400

    /// The scrolling form with Save anchored at the bottom, or at the top on iPhone Duo.
    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                form
                if showsChoicesBeside {
                    // Each column keeps its inset, so neither text nor choices meet the fold.
                    StatusPrivacyView(audience: draft.audience, isBesideDraft: true) { editing.draft.audience = $0 }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
                width = newWidth
                if showsChoicesBeside { choosesAudience = false }
            }
            .background(MagHopSurface.background.ignoresSafeArea())
            .magHopNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: editing.close)
                        .foregroundStyle(MagHopThemedStyle.accent)
                }
                if isDuo {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .disabled(!draft.canSave)
                            .accessibilityHint(draft.saveDescription)
                    }
                }
            }
            .navigationDestination(isPresented: $choosesAudience) {
                StatusPrivacyView(audience: draft.audience) { choice in
                    editing.draft.audience = choice
                    choosesAudience = false
                }
                .standsAboveFold()
            }
        }
        // A swipe never drops a changed draft.
        .interactiveDismissDisabled(draft.hasChanges)
        .onChange(of: choosesAudience) { _, isOpen in
            if !isOpen { editing.startsAtAudience = false }
        }
        .onChange(of: draft.measure.fits) { fitted, fits in
            // Announce the crossing once; the correction stays readable on demand.
            if fitted, !fits, let announcement = draft.measure.limitAnnouncement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }

    /// The draft with its audience and notes, then the suggestions.
    private var form: some View {
        DuoFoldingPage(
            spacing: MagHopStyle.groupGap,
            insets: EdgeInsets(top: 8, leading: MagHopStyle.screenInset, bottom: 24, trailing: MagHopStyle.screenInset)
        ) {
            Text("Personal status")
                .magHopLargeTitle()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    input
                    Divider()
                    audienceRow
                }
                .background(MagHopSurface.field, in: groupShape)
                .overlay {
                    groupShape.strokeBorder(
                        draft.measure.fits ? AnyShapeStyle(MagHopThemedStyle.groupStroke) : AnyShapeStyle(MagHopStyle.error), lineWidth: 1
                    )
                }
                if let correction = draft.measure.correctionText {
                    Text(correction)
                        .font(.subheadline)
                        .foregroundStyle(MagHopStyle.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                if !isDuo { note(draft.hintText) }
                if let delay = draft.delayNote {
                    note(delay)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Suggestions")
                StatusSuggestionFlow(spacing: 8) {
                    ForEach(MessengerModel.statusSuggestions, id: \.self) { suggestion in
                        StatusSuggestionChip(title: suggestion, isSelected: draft.text == suggestion) {
                            editing.draft.applySuggestion(suggestion)
                        }
                    }
                }
                // The board of iPhone Duo has it at the end.
                if isDuo { note(draft.hintText) }
            }
            .startsBelowFold()
        } footer: {
            if !isDuo {
                MagHopPrimaryButton(title: "Save", action: save)
                    .disabled(!draft.canSave)
                    .accessibilityHint(draft.saveDescription)
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, 8)
                    // Opaque with Reduce Transparency.
                    .background(MagHopSurface.background.opacity(reduceTransparency ? 1 : 0.94))
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// The outline around the draft and its audience.
    private var groupShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
    }

    /// Who can read the draft, which opens Status privacy unless its choices stand beside it.
    private var audienceRow: some View {
        Button {
            isTyping = false
            choosesAudience = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                if typeSize.isAccessibilitySize {
                    // Above large text, which needs the whole line.
                    Image(systemName: draft.audience.symbol(.editor))
                        .font(.system(size: 24))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .padding(.leading, 16)
                        .padding(.top, 14)
                }
                CardRow(
                    systemImage: typeSize.isAccessibilitySize ? nil : draft.audience.symbol(.editor),
                    title: draft.audience.title,
                    subtitle: isDuo ? draft.audience.wideSummary : draft.audience.summary,
                    showsChevron: !showsChoicesBeside
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!showsChoicesBeside)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status privacy, \(draft.audience.title). \(draft.audience.summary)")
        .accessibilityAddTraits(showsChoicesBeside ? [] : .isButton)
        .accessibilityRemoveTraits(showsChoicesBeside ? .isButton : [])
    }

    /// The text field with the counter and Clear.
    private var input: some View {
        let measure = draft.measure
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Personal status", text: $editing.draft.text, prompt: Text("What’s on your mind?"), axis: .vertical)
                .font(.title3)
                .lineLimit(2...8)
                .focused($isTyping)
                .accessibilityHint(draft.fieldDescription)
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
                    editing.draft.clear()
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
        .contentShape(Rectangle())
        .onTapGesture {
            isTyping = true
        }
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
            editing.close()
        }
    }
}

/// Where the Personal status editor opens. Each presentation is made for its page, so it never shows
/// the page of the one before.
enum PersonalStatusPage: Identifiable {
    /// The text.
    case text
    /// Status privacy, over the text.
    case audience

    var id: Self { self }
}

/// The Personal status editor while it is open, with its draft. It lives outside the profile, which is
/// built again when an iPad window changes between its layouts, so the editor comes back with what was
/// changed in it.
@MainActor
@Observable
final class PersonalStatusEditing {
    /// The page at which the editor was opened; nil while it is closed.
    var page: PersonalStatusPage?
    /// Whether the editor shows Status privacy first: until a choice was made there.
    var startsAtAudience = false
    /// The text and the audience, applied only by Save.
    var draft = PersonalStatusDraft(OwnPersonalStatus())

    /// Opens the editor on the saved status of `model`, or on `text` for screenshots.
    func open(_ page: PersonalStatusPage, model: MessengerModel, text: String? = nil) {
        draft = model.makeStatusDraft()
        if let text {
            draft.text = text
        }
        startsAtAudience = page == .audience
        self.page = page
    }

    /// Closes the editor, after Save or Cancel, or when the profile was left.
    func close() {
        page = nil
    }
}

#if os(iOS)
extension View {
    /// Presents the Personal status editor: over the whole display on iPhone, where it splits at the
    /// fold of a Duo by itself (`DuoFoldingPage`), and as a sheet on iPad, where the panes of Settings
    /// show a `PersonalStatusPanel` and a narrow window the editor of iPhone.
    func personalStatusEditor(
        _ page: Binding<PersonalStatusPage?>, @ViewBuilder editor: @escaping () -> some View
    ) -> some View {
        /// The page in the presentation of iPhone, or in the one of iPad.
        func presented(onPhone: Bool) -> Binding<PersonalStatusPage?> {
            Binding(get: { MagHopDevice.isPhone == onPhone ? page.wrappedValue : nil }, set: { page.wrappedValue = $0 })
        }
        return fullScreenCover(item: presented(onPhone: true)) { _ in
            editor()
                .measuresDuoFold()
                .modifier(TestedDuoPoseFrame())
        }
        .sheet(item: presented(onPhone: false)) { _ in editor() }
    }
}
#endif

/// Personal status on the Mac and in the Settings panes of iPad (`status-edit`, `status-privacy` and
/// `status-clear` boards, design/shared/status-wide.js): the note with Clear, who can see it, the note about an old public
/// status, Available, Busy, Away and Back later, and Cancel and Save. It edits the same draft as the
/// iPhone editor and saves it with `MessengerModel.saveStatusDraft(_:)`.
///
/// Status privacy takes the place of the editor in the panel. Done puts the choice in the draft and
/// Cancel leaves it, so nothing is shared before Save. Profile → Sharing opens it first; its Cancel
/// closes the panel. Return saves, Esc cancels. On iPad the text follows the text size.
struct PersonalStatusPanel: View {
    let model: MessengerModel
    /// The draft: the text and the audience, applied only by Save.
    @Bindable var editing: PersonalStatusEditing

    /// The choice in Status privacy while that is open.
    @ViewState private var choice: StatusAudience?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates the editor of an open draft.
    init(model: MessengerModel, editing: PersonalStatusEditing) {
        self.model = model
        self.editing = editing
        _choice = ViewState(initialValue: editing.startsAtAudience ? editing.draft.audience : nil)
    }

    /// The draft as it is now.
    private var draft: PersonalStatusDraft { editing.draft }

    /// The editor or Status privacy.
    var body: some View {
        Group {
            if let choice {
                privacy(choice)
            } else {
                editor
            }
        }
        // A tap beside the panel never drops a changed draft.
        .interactiveDismissDisabled(draft.hasChanges || choice.map { $0 != draft.audience } == true)
    }

    /// The title with Clear, the field, the audience, the notes, the suggestions and the actions.
    private var editor: some View {
        let measure = draft.measure
        return MacSettingsPanel(title: "Personal status") {
            TextField("Personal status", text: $editing.draft.text, prompt: Text("What’s on your mind?"), axis: .vertical)
                .lineLimit(2...4)
                .macSettingsPanelTextField(isInvalid: !measure.fits)
                .focused($focused)
                .onSubmit(save)
                .padding(.top, 14)
                .accessibilityHint(draft.fieldDescription)
            if let limitLine = measure.correctionText ?? measure.counterText {
                Text(limitLine)
                    .font((MagHopDevice.isMac ? Font.system(size: 12) : .subheadline).weight(measure.fits ? .regular : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(measure.fits ? AnyShapeStyle(.secondary) : AnyShapeStyle(MagHopStyle.error))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9)
            }
            audienceRow
                .padding(.top, 12)
            MacSettingsPanelNote(text: draft.clearsSaved ? draft.hintText : draft.audience.wideSummary)
            if let delay = draft.delayNote {
                Divider()
                    .padding(.top, 10)
                MacSettingsPanelNote(text: delay)
            }
            StatusSuggestionFlow(spacing: MagHopDevice.isMac ? 5 : 6) {
                ForEach(MessengerModel.statusSuggestions, id: \.self) { suggestion in
                    Button(suggestion) {
                        editing.draft.applySuggestion(suggestion)
                        returnToText()
                    }
                    .buttonStyle(.macPanel(.chip))
                    .accessibilityHint("Replaces your draft")
                }
            }
            .padding(.top, 14)
        } accessory: {
            Button("Clear") {
                editing.draft.clear()
                returnToText()
            }
            .buttonStyle(.macPanel(.link))
            .disabled(draft.text.isEmpty)
            .accessibilityHint("Empties the draft")
        } actions: {
            Button("Cancel", action: editing.close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
                .accessibilityHint(draft.saveDescription)
        }
        .onAppear(perform: returnToText)
        .onChange(of: measure.fits) { fitted, fits in
            // Announce the crossing once; the correction stays readable on demand.
            if fitted, !fits, let announcement = measure.limitAnnouncement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
    }

    /// Puts the cursor in the text on the Mac. On iPad that is left to a tap: the keyboard would cover
    /// a part of the window.
    private func returnToText() {
        #if os(macOS)
        focused = true
        #endif
    }

    /// "Who can see it" with the audience of the draft, which opens Status privacy. Large text on iPad
    /// has the audience below.
    private var audienceRow: some View {
        let isLarge = typeSize.isAccessibilitySize && !MagHopDevice.isMac
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return Button {
            focused = false
            choice = draft.audience
        } label: {
            layout {
                Text("Who can see it")
                    .foregroundStyle(Color.primary)
                if !isLarge { Spacer(minLength: 8) }
                HStack(spacing: 8) {
                    Image(systemName: draft.audience.symbol(.panel))
                    Text(draft.audience.title)
                        .fontWeight(.semibold)
                    Image(systemName: "chevron.right")
                        .font(MagHopDevice.isMac ? .system(size: 11, weight: .semibold) : .footnote.weight(.semibold))
                }
            }
            .font(MagHopDevice.isMac ? .system(size: 13) : .callout)
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(maxWidth: .infinity, minHeight: MagHopDevice.isMac ? 28 : MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Who can see it")
        .accessibilityValue("\(draft.audience.title). \(draft.audience.wideSummary)")
        .accessibilityAddTraits(.isButton)
    }

    /// Status privacy: the choices with their explanations, then Cancel and Done.
    private func privacy(_ selected: StatusAudience) -> some View {
        MacSettingsPanel(title: "Status privacy") {
            VStack(spacing: 0) {
                ForEach(StatusAudience.choices, id: \.self) { audience in
                    if audience != StatusAudience.choices.first {
                        Divider().padding(.horizontal, 13)
                    }
                    StatusAudienceRow(audience: audience, isSelected: audience == selected, style: .panel) {
                        choice = audience
                    }
                }
            }
            .background(MagHopSurface.background, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
            }
            .padding(.top, 14)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Status privacy")
            MacSettingsPanelNote(text: StatusAudience.encryptionNote)
        } actions: {
            Button("Cancel") {
                // Straight from the profile, it closes the panel.
                if editing.startsAtAudience { editing.close() } else { choice = nil }
            }
            .buttonStyle(.macPanel(.plain))
            .keyboardShortcut(.cancelAction)
            Button("Done") {
                editing.draft.audience = selected
                editing.startsAtAudience = false
                choice = nil
            }
            .buttonStyle(.macPanel(.main))
            .keyboardShortcut(.defaultAction)
            .accessibilityHint("Returns to your status. Save applies the choice.")
        }
    }

    /// Saves the text and the audience, then closes; nothing changes over the limit.
    private func save() {
        guard draft.canSave else { return }
        if model.saveStatusDraft(draft) {
            editing.close()
        }
    }
}

/// Status privacy (`mvp-personal-status-*`, third screen): "Who can see my status?" with Everyone,
/// My Contacts, Everyone I chat with and Nobody. A choice goes to the editor's draft and applies only
/// when the status is saved; the profile photo audience is independent.
struct StatusPrivacyView: View {
    /// The audience of the draft.
    let audience: StatusAudience
    /// Whether it stands beside the draft, on an open iPhone Duo.
    var isBesideDraft = false
    /// Puts a choice in the draft.
    let choose: (StatusAudience) -> Void

    /// The title, the four choices, and the notes under them.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                if isBesideDraft {
                    title.font(.title2.weight(.bold))
                } else {
                    title.magHopLargeTitle()
                }
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Who can see my status?")
                    RowGroup {
                        ForEach(StatusAudience.choices, id: \.self) { choice in
                            if choice != StatusAudience.choices.first {
                                Divider()
                            }
                            StatusAudienceRow(audience: choice, isSelected: choice == audience, style: .screen) {
                                choose(choice)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(StatusAudience.encryptionNote)
                        Text("Your choice applies when you save your status. Your photo has its own setting.")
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

    /// The title of the screen, or of the column.
    private var title: some View {
        Text("Status privacy")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

extension StatusAudience {
    /// The places with a symbol for the audience.
    enum SymbolPlace {
        /// Beside the draft on iPhone and iPad: only what is public has its own symbol.
        case editor
        /// The choices of the Status privacy screen.
        case choices
        /// The panel of the Mac and iPad, and Profile → Sharing.
        case panel
    }

    /// The symbol of the audience on the boards.
    func symbol(_ place: SymbolPlace) -> String {
        switch self {
        case .everyone: return "globe"
        case .contacts:
            switch place {
            case .editor: return "lock"
            case .choices: return "person.text.rectangle"
            case .panel: return "person"
            }
        case .chats: return place == .editor ? "lock" : "bubble.left"
        case .nobody: return "lock"
        }
    }
}

/// One choice of Status privacy: its symbol, its name and its explanation, and whether it is
/// selected, read as one element.
struct StatusAudienceRow: View {
    /// How the row is drawn.
    enum Style {
        /// The screen of iPhone and iPad, with a checkmark.
        case screen
        /// The panel of the Mac and iPad, with a radio button.
        case panel
    }

    let audience: StatusAudience
    let isSelected: Bool
    let style: Style
    let select: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The whole row as one target. Large text has the symbol above it and the whole line.
    var body: some View {
        let isPanel = style == .panel
        // The text of the Mac has fixed sizes.
        let isMacPanel = isPanel && MagHopDevice.isMac
        let isLarge = typeSize.isAccessibilitySize && !isMacPanel
        let symbol = Image(systemName: audience.symbol(isPanel ? .panel : .choices))
            .font(.system(size: isLarge ? 24 : isPanel ? 16 : 18))
            .foregroundStyle(MagHopThemedStyle.accent)
        Button(action: select) {
            HStack(alignment: isPanel ? .center : .top, spacing: 12) {
                if !isLarge {
                    symbol
                        .frame(width: isPanel ? 20 : 26)
                        .padding(.top, isPanel ? 0 : 2)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if isLarge { symbol }
                    Text(audience.title)
                        .font(isMacPanel ? .system(size: 13, weight: .semibold) : isPanel ? .callout.weight(.semibold) : .body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(audience.explanation)
                        .font(isMacPanel ? .system(size: 12) : .subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: isPanel ? (isSelected ? "largecircle.fill.circle" : "circle") : "checkmark")
                    .font(isLarge ? .system(size: 24, weight: .semibold) : isPanel ? .system(size: isMacPanel ? 17 : 20) : .body.weight(.semibold))
                    .foregroundStyle(isPanel && !isSelected ? AnyShapeStyle(.secondary) : AnyShapeStyle(MagHopThemedStyle.accent))
                    .opacity(isPanel || isSelected ? 1 : 0)
                    .padding(.top, isPanel ? 0 : 2)
            }
            .padding(.horizontal, isPanel ? 13 : 16)
            .padding(.vertical, isMacPanel ? 9 : isPanel ? 14 : 12)
            .frame(maxWidth: .infinity, minHeight: isMacPanel ? 0 : MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(audience.title)
        .accessibilityHint(audience.explanation)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
