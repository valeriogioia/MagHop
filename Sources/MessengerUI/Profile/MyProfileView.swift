// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import PhotosUI
import SwiftUI

/// The state of My profile asked by `--screen`, for screenshots.
enum ProfileScreenshot: String {
    /// Crop Photo open on the sample photo.
    case crop = "profile-crop"
    /// The Edit Photo sheet open.
    case edit = "profile-edit"
    /// "Remove profile photo?" open.
    case remove = "profile-remove"
    /// The Personal status editor open on a sample note.
    case status = "status-edit"
    /// The Personal status editor open on a note over the limit.
    case statusOver = "status-over"
    /// Status privacy, opened from the editor.
    case statusPrivacy = "status-privacy"
    /// The Personal status editor after Clear.
    case statusClear = "status-clear"
    /// My profile with a status for everyone.
    case statusEveryone = "status-everyone"
    /// My profile with a status for contacts.
    case statusContacts = "status-contacts"
    /// My profile with a status for the people of the chats.
    case statusChats = "status-chats"
    /// My profile with a status that stays on the device.
    case statusNobody = "status-nobody"
    /// My profile without a status.
    case statusEmpty = "status-empty"

    /// The saved status of the board; nil for the boards of the photo.
    var savedStatus: OwnPersonalStatus? {
        switch self {
        case .crop, .edit, .remove: return nil
        case .status, .statusPrivacy, .statusClear, .statusEveryone:
            return OwnPersonalStatus(text: StartingStatus.text, audience: .everyone)
        case .statusOver, .statusContacts: return OwnPersonalStatus(text: "On a hike 🏔️", audience: .contacts)
        case .statusChats: return OwnPersonalStatus(text: "On a hike 🏔️", audience: .chats)
        case .statusNobody: return OwnPersonalStatus(text: "Back Monday", audience: .nobody)
        case .statusEmpty: return OwnPersonalStatus()
        }
    }
}

/// My profile, from Settings → Edit profile (`mvp-profile-photo-*`, `mvp-profile-edit-*`): the
/// owner's photo or initials with one Add Photo or Edit Photo action, the public display name,
/// the Personal status (`mvp-personal-status-*`), My contact card, and the Profile Photo audience.
///
/// Add Photo opens the system photo picker for one image (it needs no access to the library).
/// The picked photo is made upright and stripped of metadata, then Crop Photo opens; Use Photo
/// commits, Cancel changes nothing. Edit Photo offers Choose New Photo, Adjust Crop and Remove
/// Photo; removal asks first. The original in Photos is never changed.
///
/// In the Mac Settings window, and beside the sidebar of Settings on iPad, the pane follows the
/// `profile` board instead: Public name and Personal status with their values, Sharing with Status
/// privacy, which opens the status editor, and the photo audience as a menu, and Show my code.
struct MyProfileView: View {
    @Bindable var model: MessengerModel
    /// Opens a route (Display name, My contact card).
    let open: (MainRoute) -> Void
    /// The Personal status editor, which outlives this view when an iPad window changes its layout.
    @Bindable var statusEditing: PersonalStatusEditing
    /// A state to show at once, for screenshots.
    var screenshot: ProfileScreenshot?
    #if DEBUG && os(macOS)
    /// The state that Settings → Profile shows at once on the Mac.
    static var macScreenshot: ProfileScreenshot?
    #endif

    /// Whether the system photo picker is open.
    @ViewState private var isPicking = false
    /// The item picked in the system picker.
    @ViewState private var pickedItem: PhotosPickerItem?
    /// The photo being cropped, if Crop Photo is open.
    @ViewState private var cropping: CropSession?
    /// Whether the Edit Photo sheet is open.
    @ViewState private var isEditing = false
    /// Whether "Remove profile photo?" is open.
    @ViewState private var confirmsRemoval = false
    /// Whether "Couldn't use this photo" is open.
    @ViewState private var pickFailed = false
    /// Whether a picked photo is being prepared.
    @ViewState private var isPreparing = false
    /// Whether this profile may present the open Personal status editor: at once after a tap, and in a
    /// profile that was built again only when the sheet of Settings under it has its size.
    @ViewState private var presentsStatus = false
    /// Whether the Mac Public name editor is open.
    @ViewState private var editsName = false
    /// The VoiceOver focus, returned to the photo action after a sheet, a cancel, or a removal.
    @AccessibilityFocusState private var focusesPhotoAction: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane
    #if os(iOS)
    @Environment(\.isPadSettingsPane) private var isPadPane
    #endif

    /// A photo in Crop Photo.
    struct CropSession: Identifiable {
        let id = UUID()
        let source: ProfilePhotoSource
        let crop: ProfilePhotoCrop
    }

    /// The space around the screen: the grid of the Mac Settings pane, or the screen's own.
    private var insets: EdgeInsets {
        guard settingsPane else { return EdgeInsets(top: 8, leading: 20, bottom: 24, trailing: 20) }
        return EdgeInsets(
            top: MagHopStyle.settingsPaneTop, leading: MagHopStyle.settingsLeadingInset, bottom: 24,
            trailing: MagHopStyle.settingsTrailingInset
        )
    }

    /// Whether the status is edited in a panel, as on the boards of iPad: Settings shows its panes. A
    /// narrow iPad window has the editor of iPhone, and so has iPhone Duo.
    private var showsPanel: Bool {
        #if os(iOS)
        isPadPane && !MagHopDevice.isPhone
        #else
        false
        #endif
    }

    /// Whether the profile has the layout of its board on iPad and Mac: a pane of Settings. A narrow iPad
    /// window keeps the arrangement of iPhone.
    private var isPane: Bool { settingsPane || showsPanel }

    /// The avatar, its action, and the two sections.
    var body: some View {
        DuoFoldingPage(spacing: 22, insets: insets) {
            Text(isPane ? "Profile" : "My profile")
                .magHopLargeTitle()
                .accessibilityAddTraits(.isHeader)
            if isPane {
                // The pane's horizontal identity row and the board's groups (review 11).
                identityRow
                paneSections
            } else {
                photoHeader
                    .frame(maxWidth: .infinity)
                section("Profile") {
                    RowGroup {
                        Button {
                            open(.displayName)
                        } label: {
                            CardRow(
                                systemImage: "person.text.rectangle", title: "Display name",
                                subtitle: model.settings.displayName.isEmpty ? "Not set" : model.settings.displayName,
                                showsChevron: true
                            )
                        }
                        .buttonStyle(.plain)
                        Divider().magHopGroupDividerInsets(leading: 56)
                        PersonalStatusOwnerRow(model: model) {
                            openStatus(.text)
                        }
                        if !MagHopDevice.isPhone {
                            // iPad has it as a row at every width; on iPhone it is in the editor.
                            Divider().magHopGroupDividerInsets(leading: 56)
                            StatusPrivacyRow(model: model) { openStatus(.audience) }
                        }
                        Divider().magHopGroupDividerInsets(leading: 56)
                        Button {
                            open(.myCard)
                        } label: {
                            CardRow(systemImage: "qrcode.viewfinder", title: "My contact card", showsChevron: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(model.ownStatus.profileFooter)
                        .magHopSettingsNote()
                        .padding(.top, 4)
                }
                .startsBelowFold()
                section("Privacy") {
                    RowGroup {
                        ProfilePhotoAudienceRow(model: model)
                    }
                }
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
        .photosPicker(isPresented: $isPicking, selection: $pickedItem, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            pickedItem = nil
            prepare(item)
        }
        .sheet(isPresented: $isEditing, onDismiss: { focusesPhotoAction = true }) {
            editSheet
        }
        .alert("Remove profile photo?", isPresented: $confirmsRemoval) {
            Button("Cancel", role: .cancel) {
                focusesPhotoAction = true
            }
            Button("Remove Photo", role: .destructive) {
                model.removeOwnProfilePhoto()
                focusesPhotoAction = true
            }
        } message: {
            Text("Your initials will replace your photo. Contacts may still see a saved copy until their devices receive the update.")
        }
        .alert("Couldn’t use this photo", isPresented: $pickFailed) {
            Button("Choose Another Photo") {
                isPicking = true
            }
            Button("Cancel", role: .cancel) {
                focusesPhotoAction = true
            }
        } message: {
            Text("Your profile hasn’t changed.")
        }
        #if os(iOS)
        .fullScreenCover(item: $cropping) { session in
            cropView(session)
                .standsAboveMeasuredFold()
        }
        .personalStatusEditor(statusPage) {
            if showsPanel {
                PersonalStatusPanel(model: model, editing: statusEditing)
                    .padPanelSheet()
            } else {
                PersonalStatusEditor(model: model, editing: statusEditing)
            }
        }
        #else
        .sheet(item: $cropping) { session in
            cropView(session)
        }
        .sheet(item: statusPage) { _ in
            if settingsPane {
                // The Mac panel titled as on the board, not the iPhone editor.
                PersonalStatusPanel(model: model, editing: statusEditing)
            } else {
                PersonalStatusEditor(model: model, editing: statusEditing)
            }
        }
        .sheet(isPresented: $editsName) {
            MacPublicNameEditor(model: model) { editsName = false }
        }
        #endif
        .task {
            openScreenshot()
        }
        .task {
            // Built again with the editor open: an iPad window went from one layout to another.
            guard statusEditing.page != nil, !presentsStatus else { return }
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { presentsStatus = true }
        }
    }

    // MARK: - Photo

    /// The large avatar with its badge, and Add Photo or Edit Photo: one named control.
    private var photoHeader: some View {
        let hasPhoto = model.ownProfilePhoto != nil
        return Button {
            if hasPhoto {
                isEditing = true
            } else {
                isPicking = true
            }
        } label: {
            VStack(spacing: 10) {
                OwnProfileAvatar(model: model, size: 128)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: hasPhoto ? "square.and.pencil" : "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(MagHopCardStyle.badge, in: Circle())
                            .overlay(Circle().strokeBorder(MagHopSurface.background, lineWidth: 3))
                            .offset(x: 2, y: 2)
                    }
                    .opacity(isPreparing ? 0.6 : 1)
                Text(hasPhoto ? "Edit Photo" : "Add Photo")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.accent)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .accessibilityLabel(hasPhoto ? "Edit Photo" : "Add Photo")
        .accessibilityHint(hasPhoto ? "Choose a new photo, adjust the crop, or remove the photo" : "Opens your photo library")
        .accessibilityFocused($focusesPhotoAction)
    }

    /// The pane's identity row on iPad and Mac (`profile` board, `.pref-hero`): the 64 pt portrait
    /// beside the public name and one compact Add Photo… or Edit Photo… action. Edit Photo… is a
    /// menu with Choose New Photo…, Adjust Crop… and Remove Photo…, so no sheet opens.
    private var identityRow: some View {
        let hasPhoto = model.ownProfilePhoto != nil
        let name = model.settings.displayName
        return HStack(spacing: 16) {
            OwnProfileAvatar(model: model, size: 64)
                .opacity(isPreparing ? 0.6 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(name.isEmpty ? "Not set" : name)
                    .font(settingsPane ? .system(size: 18, weight: .bold) : .title3.bold())
                    .foregroundStyle(name.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if hasPhoto {
                        Menu {
                            Button("Choose New Photo…") { isPicking = true }
                            Button("Adjust Crop…") {
                                if let saved = model.ownProfilePhotoSource() {
                                    cropping = CropSession(source: saved.source, crop: saved.crop)
                                }
                            }
                            Divider()
                            Button("Remove Photo…", role: .destructive) { confirmsRemoval = true }
                        } label: {
                            MagHopCompactActionLabel(title: "Edit Photo…", isTouchTarget: !settingsPane)
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .accessibilityHint("Choose a new photo, adjust the crop, or remove the photo")
                    } else {
                        Button {
                            isPicking = true
                        } label: {
                            MagHopCompactActionLabel(title: "Add Photo…", isTouchTarget: !settingsPane)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens your photo library")
                    }
                }
                .disabled(isPreparing)
                .accessibilityFocused($focusesPhotoAction)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }

    /// The pane's groups on iPad and Mac (`profile` board): Public name and Personal status with
    /// their values, then Sharing with both audiences as menus, and Show my code.
    @ViewBuilder
    private var paneSections: some View {
        let name = model.settings.displayName
        let status = model.ownStatus
        VStack(alignment: .leading, spacing: 7) {
            RowGroup {
                Button {
                    #if os(macOS)
                    // The Mac editor titled as on the board, not the iOS Display name screen.
                    editsName = true
                    #else
                    open(.displayName)
                    #endif
                } label: {
                    CardRow(systemImage: nil, title: "Public name", showsChevron: true, value: name.isEmpty ? "Not set" : name)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit your public name")
                Divider().magHopGroupDividerInsets(leading: 16)
                Button {
                    openStatus(.text)
                } label: {
                    CardRow(
                        systemImage: nil, title: "Personal status", showsChevron: true,
                        value: status.hasText ? PersonalStatusText.isolate(status.text) : "Set a status"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit your personal status")
            }
            Text(status.profileFooter)
                .magHopSettingsNote()
                .padding(.top, 4)
        }
        section("Sharing") {
            RowGroup {
                Button {
                    // Only the editor's Save shares the text with others.
                    openStatus(.audience)
                } label: {
                    CardRow(
                        systemImage: nil, title: "Status privacy", showsChevron: true,
                        value: status.audience.title, valueImage: status.audience.symbol(.panel)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Who can see your personal status")
                Divider().magHopGroupDividerInsets(leading: 16)
                SettingsPickerRow(
                    title: "Profile photo",
                    selection: Binding(get: { model.profilePhotoAudience }, set: { model.setProfilePhotoAudience($0) }),
                    choices: ProfilePhotoAudience.allCases,
                    label: \.title,
                    hint: "Who can see your photo"
                )
            }
            Text(Self.photoPolicy(model.profilePhotoAudience))
                .magHopSettingsNote()
                .padding(.top, 4)
        }
        RowGroup {
            Button {
                open(.myCard)
            } label: {
                CardRow(systemImage: "qrcode", title: "Show my code", showsChevron: true, keepsSymbolInSettingsPane: true)
            }
            .buttonStyle(.plain)
        }
    }

    /// Who sees the photo, under Sharing in the pane (`photoPolicy` in design/macos/prefs.js).
    static func photoPolicy(_ audience: ProfilePhotoAudience) -> String {
        switch audience {
        case .contacts: return "Only saved contacts who use MagHop can see your photo."
        case .everyone: return "Anyone who uses MagHop and has your address can see your photo."
        case .nobody: return "Your photo stays on this device."
        }
    }

    /// The Edit Photo sheet: Choose New Photo, Adjust Crop, Remove Photo.
    private var editSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Edit Photo")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    isEditing = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .background(MagHopSurface.group, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.bottom, 12)
            sheetRow("Choose New Photo", systemImage: "photo") {
                isEditing = false
                isPicking = true
            }
            Divider()
            sheetRow("Adjust Crop", systemImage: "crop") {
                isEditing = false
                if let saved = model.ownProfilePhotoSource() {
                    cropping = CropSession(source: saved.source, crop: saved.crop)
                }
            }
            Divider()
            sheetRow("Remove Photo", systemImage: "trash", role: .destructive) {
                isEditing = false
                confirmsRemoval = true
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 22)
        .presentationDetents([.height(300), .medium])
        .presentationDragIndicator(.visible)
    }

    /// One row of the Edit Photo sheet.
    private func sheetRow(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 19))
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                Spacer()
            }
            .foregroundStyle(role == .destructive ? MagHopStyle.error : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Crop Photo for a session; Use Photo commits, Cancel keeps the current photo.
    private func cropView(_ session: CropSession) -> some View {
        ProfilePhotoCropView(source: session.source, crop: session.crop) {
            cropping = nil
            focusesPhotoAction = true
        } onUse: { crop in
            do {
                try model.setOwnProfilePhoto(source: session.source, crop: crop)
                cropping = nil
                focusesPhotoAction = true
            } catch {
                cropping = nil
                pickFailed = true
            }
        }
    }

    /// Opens the Personal status editor; Save and Cancel both close it.
    private func openStatus(_ page: PersonalStatusPage) {
        presentsStatus = true
        statusEditing.open(page, model: model, text: screenshotStatusText)
    }

    /// The page of the Personal status editor for its presentation.
    private var statusPage: Binding<PersonalStatusPage?> {
        Binding(get: { presentsStatus ? statusEditing.page : nil }, set: { statusEditing.page = $0 })
    }

    /// The draft text the editor opens on in a screenshot run; nil opens the saved status.
    private var screenshotStatusText: String? {
        switch screenshot {
        case .status?: return "On vacation until the 10th"
        case .statusClear?: return ""
        case .statusOver?: return "Taking the river trail. Back at the cabin by 7 🏔️"
        default: return nil
        }
    }

    /// A titled section.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: title)
            content()
        }
    }

    // MARK: - Picking

    /// Loads the picked photo, makes it upright without metadata away from the main thread, and
    /// opens Crop Photo; a failure keeps the profile and offers another photo.
    private func prepare(_ item: PhotosPickerItem) {
        isPreparing = true
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            let source: ProfilePhotoSource? = await Task.detached(priority: .userInitiated) {
                guard let data else { return nil }
                return try? ProfilePhotoImaging.prepareSource(data)
            }.value
            isPreparing = false
            if let source {
                cropping = CropSession(source: source, crop: .initial)
            } else {
                pickFailed = true
            }
        }
    }

    /// Opens the state asked for a screenshot.
    private func openScreenshot() {
        #if DEBUG
        if let status = screenshot?.savedStatus {
            model.saveOwnStatus(text: status.text, audience: status.audience)
        }
        #endif
        switch screenshot {
        case .crop?:
            #if DEBUG
            if let source = try? ProfilePhotoImaging.prepareSource(DemoProfilePhotos.ownerSource()) {
                cropping = CropSession(source: source, crop: ProfilePhotoCrop(zoom: 1.2, centerX: 0.5, centerY: 0.45))
            }
            #endif
        case .edit?:
            isEditing = true
        case .remove?:
            confirmsRemoval = true
        case .status?, .statusOver?, .statusClear?:
            openStatus(.text)
        case .statusPrivacy?:
            openStatus(.audience)
        case .statusEveryone?, .statusContacts?, .statusChats?, .statusNobody?, .statusEmpty?, nil:
            break
        }
    }
}

#if os(macOS)
/// Public name on the Mac (`profile` board, `name` panel of design/macos/prefs.js): the name in
/// one field, what it is for, and Cancel and Save. Save trims and announces the name, and is
/// enabled only for a usable one; Return saves, Esc cancels and keeps the saved name.
struct MacPublicNameEditor: View {
    let model: MessengerModel
    /// Closes the editor, after Save or Cancel.
    let close: () -> Void

    /// The name being edited, with the saved server settings.
    @ViewState private var form: SettingsForm
    /// Whether Save is running.
    @ViewState private var isSaving = false
    @FocusState private var focused: Bool

    /// Creates the editor on the saved name.
    init(model: MessengerModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        _form = ViewState(initialValue: SettingsForm(settings: model.settings))
    }

    /// The title, the field, the note and the actions.
    var body: some View {
        let error = form.trimmedDisplayName.isEmpty ? nil : form.displayNameError
        MacSettingsPanel(title: "Public name") {
            TextField("Public name", text: $form.displayName, prompt: Text("Your name"))
                .macSettingsPanelTextField(isInvalid: error != nil)
                .focused($focused)
                .onSubmit(save)
                .padding(.top, 14)
                .accessibilityHint(error ?? "")
            Text(error ?? "This is the name you announce on the network.")
                .font(.system(size: 13))
                .foregroundStyle(error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(MagHopStyle.error))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        } actions: {
            Button("Cancel", action: close)
                .buttonStyle(.macPanel(.plain))
                .keyboardShortcut(.cancelAction)
            Button("Save", action: save)
                .buttonStyle(.macPanel(.main))
                .keyboardShortcut(.defaultAction)
                .disabled(form.displayNameError != nil || isSaving)
        }
        .onAppear { focused = true }
    }

    /// Saves and announces a usable name, then closes; a failure keeps the editor open.
    private func save() {
        guard form.displayNameError == nil, !isSaving else { return }
        isSaving = true
        Task {
            let saved = await model.apply(form)
            isSaving = false
            if saved {
                close()
            }
        }
    }
}
#endif
