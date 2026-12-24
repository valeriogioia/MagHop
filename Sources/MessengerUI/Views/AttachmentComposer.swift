// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore
import PhotosUI
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The attach menu, the draft tray and its limit notice, and Send directly?
// (`mvp-attachments-*`, `mvp-attachment-limits-*` and `mvp-attachment-access-*` boards).

/// A source of the attach menu.
enum AttachSource: CaseIterable, Identifiable {
    case photoLibrary
    case camera
    case files
    case voiceNote

    var id: Self { self }

    /// The row title.
    var title: String {
        switch self {
        case .photoLibrary: "Photo library"
        case .camera: "Camera"
        case .files: "Files"
        case .voiceNote: "Voice note"
        }
    }

    /// The row symbol.
    var systemImage: String {
        switch self {
        case .photoLibrary: "photo.on.rectangle"
        case .camera: "camera"
        case .files: "folder"
        case .voiceNote: "mic"
        }
    }
}

/// The paperclip beside the composer, which opens the attach menu.
struct AttachButton: View {
    let action: () -> Void
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// The round button: an ink paperclip on the surface in Pop, the accent in Glass.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        Button(action: action) {
            Image(systemName: "paperclip")
                .font(.system(size: ComposerGeometry.attachSymbol, weight: .medium))
                .foregroundStyle(colors.controlGlyph)
                .frame(width: ComposerGeometry.attach, height: ComposerGeometry.attach)
                .background(MagHopSurface.field, in: Circle())
                .overlay { Circle().strokeBorder(ConversationStyle.hairline, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .accessibilityLabel("Attach file")
        .accessibilityHint("Choose a file to review before sending.")
        .help("Attach File… (⇧⌘A)")
        #else
        .accessibilityLabel("Attach")
        .accessibilityHint("Adds a photo, file or voice note")
        #endif
    }
}

/// The composer's measures: on the Mac the boards' 39 pt paperclip, 10 pt gap, 44 pt field,
/// 34 pt trailing action and 21 pt bottom inset (desktop.css .mac-compose); iOS keeps 44 pt
/// targets.
enum ComposerGeometry {
    #if os(macOS)
    /// The paperclip circle.
    static let attach: CGFloat = 39
    /// Its symbol.
    static let attachSymbol: CGFloat = 16
    /// The gap between the paperclip and the field.
    static let gap: CGFloat = 10
    /// The single-line field.
    static let field: CGFloat = 44
    /// Send (and the trailing action).
    static let action: CGFloat = 34
    /// The space below the field.
    static let bottomInset: CGFloat = 21
    /// The text's vertical padding inside a one-line field.
    static let fieldPadding: CGFloat = 11
    #else
    /// The paperclip circle.
    static let attach = MagHopStyle.minimumTarget
    /// Its symbol.
    static let attachSymbol: CGFloat = 19
    /// The gap between the paperclip and the field.
    static let gap: CGFloat = 8
    /// The single-line field.
    static let field: CGFloat = 50
    /// Send (and the trailing action).
    static let action = MagHopStyle.minimumTarget
    /// The space below the field.
    static let bottomInset: CGFloat = 8
    /// The text's vertical padding inside a one-line field.
    static let fieldPadding: CGFloat = 12
    #endif
}

/// The Attach sheet: Photo library, Camera, Files and Voice note.
struct AttachMenuSheet: View {
    /// The sources offered, in order.
    let sources: [AttachSource]
    let choose: (AttachSource) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Attach")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .background(MagHopSurface.group, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.bottom, 8)
            ForEach(Array(sources.enumerated()), id: \.element) { index, source in
                if index > 0 {
                    Divider().padding(.leading, 36)
                }
                Button {
                    choose(source)
                } label: {
                    Label {
                        Text(source.title)
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: source.systemImage)
                            .foregroundStyle(MagHopThemedStyle.accent)
                    }
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .presentationDetents([.height(CGFloat(110 + 56 * sources.count)), .medium])
        .presentationDragIndicator(.visible)
    }
}

/// The draft above the composer: the photo with its quality choice, the files, the voice note,
/// the count and the exact total, and the limit notice. It scrolls on its own at large text.
struct AttachmentTray: View {
    @Binding var draft: AttachmentDraft
    /// The size decision for the draft and the caption.
    let decision: AttachmentLimitDecision
    /// Changes the photo quality (re-encodes off the main thread).
    let setQuality: (PhotoQuality) -> Void
    /// Confirms Send directly?
    let sendDirectly: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    if let photo = draft.photo {
                        photoRow(photo)
                        qualityPicker(photo, stacked: isLarge)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                    }
                    ForEach(Array(draft.files.enumerated()), id: \.element.id) { index, file in
                        if index > 0 || draft.photo != nil {
                            Divider().padding(.leading, 70)
                        }
                        itemRow(
                            symbol: FileAttachmentRow.symbol(for: file.name), name: file.name, size: file.data.count,
                            removeLabel: "Remove \(file.name)"
                        ) {
                            draft.removeFile(id: file.id)
                        }
                    }
                    if let voice = draft.voice {
                        if draft.photo != nil || !draft.files.isEmpty {
                            Divider().padding(.leading, 70)
                        }
                        itemRow(
                            symbol: "waveform",
                            name: voice.duration.map { "Voice note, \(Self.clock($0))" } ?? "Voice note",
                            size: voice.data.count, removeLabel: "Remove voice note"
                        ) {
                            draft.removeVoice()
                        }
                    }
                }
                .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(draft.countText)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(AttachmentSizeText.amount(decision.total)) total")
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .padding(.horizontal, 4)
                .accessibilityElement(children: .combine)
                if decision.showsNotice {
                    LimitNotice(decision: decision, useSmall: { setQuality(.small) }, sendDirectly: sendDirectly)
                }
            }
            .conversationMargins(besideAttach: true)
            .padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: isLarge ? 300 : 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The photo: its thumbnail, name, encoded size and remove button.
    private func photoRow(_ photo: AttachmentDraft.Photo) -> some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail = Self.thumbnail(photo.encodings[.small]?.data ?? photo.source) {
                    thumbnail.resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(photo.displayName)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(photo.selected.map { AttachmentSizeText.item($0.data.count) } ?? "Preparing…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Photo \(photo.displayName), \(photo.selected.map { AttachmentSizeText.item($0.data.count) } ?? "preparing"), \(photo.quality.title)")
            Spacer(minLength: 0)
            removeButton("Remove photo") { draft.removePhoto() }
        }
        .padding(.leading, 12)
        .padding(.vertical, 10)
    }

    /// Small, Medium and Original, with each size once known; stacked at large text.
    private func qualityPicker(_ photo: AttachmentDraft.Photo, stacked: Bool) -> some View {
        let binding = Binding<PhotoQuality>(get: { photo.quality }, set: { setQuality($0) })
        return Group {
            if stacked {
                VStack(spacing: 4) {
                    ForEach(PhotoQuality.allCases, id: \.self) { quality in
                        Button {
                            setQuality(quality)
                        } label: {
                            HStack {
                                Text(qualityTitle(quality, photo: photo))
                                Spacer()
                                if quality == photo.quality {
                                    Image(systemName: "checkmark").foregroundStyle(MagHopThemedStyle.accent)
                                }
                            }
                            .frame(minHeight: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(quality == photo.quality ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
            } else {
                Picker("Photo quality", selection: binding) {
                    ForEach(PhotoQuality.allCases, id: \.self) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: MagHopStyle.minimumTarget)
            }
        }
        .accessibilityLabel("Photo quality")
    }

    /// "Medium, 418 KB" once encoded.
    private func qualityTitle(_ quality: PhotoQuality, photo: AttachmentDraft.Photo) -> String {
        guard let size = photo.encodings[quality]?.data.count else { return quality.title }
        return "\(quality.title), \(AttachmentSizeText.item(size))"
    }

    /// A file or voice note row.
    private func itemRow(symbol: String, name: String, size: Int, removeLabel: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 50, height: 50)
                .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(AttachmentSizeText.item(size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            removeButton(removeLabel, action: remove)
        }
        .padding(.leading, 12)
        .padding(.vertical, 10)
    }

    /// The × of a row, with a 44 pt target.
    private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 6)
        .accessibilityLabel(label)
    }

    /// A small thumbnail of image bytes.
    static func thumbnail(_ data: Data) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = UprightImage.make(from: source, maximumPixelSize: 160) else { return nil }
        return Image(decorative: image, scale: 1)
    }

    /// "0:06".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

/// The amber notice under the tray: over the relay limit, over 1 MB, or too large to send,
/// with Use Small (when Small fits) and Send directly (unless the relay takes the message).
struct LimitNotice: View {
    let decision: AttachmentLimitDecision
    let useSmall: () -> Void
    let sendDirectly: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(decision.noticeTitle, systemImage: "exclamationmark.triangle")
                .font(.body.weight(.semibold))
            Text(decision.noticeDetail)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if decision.needsDirectConfirmation {
                HStack {
                    if decision.smallFitsRelay {
                        Button("Use Small", action: useSmall)
                            .underline()
                    }
                    Spacer()
                    Button("Send directly", action: sendDirectly)
                        .underline()
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.plain)
                .frame(minHeight: MagHopStyle.minimumTarget)
            }
        }
        .foregroundStyle(MagHopTone.warningText)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopTone.warningFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Send directly?: the total, why, and the 24-hour wait, with Send directly and Keep editing.
struct SendDirectlySheet: View {
    let decision: AttachmentLimitDecision
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Send directly?")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .background(MagHopSurface.group, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            Text(decision.confirmationText())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            MagHopPrimaryButton(title: "Send directly") {
                dismiss()
                confirm()
            }
            Button("Keep editing") { dismiss() }
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                .buttonStyle(.plain)
        }
        .padding(20)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Camera and Photos access (`mvp-attachment-access-*`): asks on first use and reports a
/// denial so that the composer can offer Open Settings without losing the draft.
enum MediaAccess {
    /// Whether the camera can be used, asking the first time.
    static func camera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Opens this app's page in the Settings app.
    @MainActor
    static func openSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }
}

#if canImport(UIKit)
/// The system camera, returning a JPEG of the photo taken with the date and camera details it
/// reports (no place: the app has no location access).
struct CameraPicker: UIViewControllerRepresentable {
    let finish: (Data?) -> Void

    /// Creates the camera controller.
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    /// Nothing to update.
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    /// The delegate.
    func makeCoordinator() -> Coordinator {
        Coordinator(finish: finish)
    }

    /// Hands the photo back.
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (Data?) -> Void

        /// Creates the delegate.
        init(finish: @escaping (Data?) -> Void) {
            self.finish = finish
        }

        /// A photo was taken.
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            let properties = info[.mediaMetadata] as? [String: Any]
            let photo = image?.cgImage.flatMap {
                PhotoEncoder.cameraPhoto($0, orientation: Self.orientation(of: image), properties: properties ?? [:])
            }
            finish(photo ?? image?.jpegData(compressionQuality: 0.92))
        }

        /// The EXIF orientation of a camera image.
        private static func orientation(of image: UIImage?) -> Int {
            switch image?.imageOrientation {
            case .upMirrored: 2
            case .down: 3
            case .downMirrored: 4
            case .leftMirrored: 5
            case .right: 6
            case .rightMirrored: 7
            case .left: 8
            default: 1
            }
        }

        /// The camera was closed.
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            finish(nil)
        }
    }
}
#endif

/// A pending Send directly? confirmation.
struct DirectConfirmation: Identifiable {
    let id = UUID()
    /// The size decision it confirms.
    let decision: AttachmentLimitDecision
}

/// What the attach flow is showing: the menu, a picker, the camera, the recorder, or a
/// confirmation. The draft text and attachments stay untouched through every step.
struct AttachFlow {
    /// The Attach sheet.
    var showsMenu = false
    /// The system photo picker.
    var showsPhotoPicker = false
    /// The Files importer.
    var showsFileImporter = false
    /// The camera.
    var showsCamera = false
    /// The voice note recorder, in place of the composer bar.
    var isRecording = false
    /// Send directly?
    var directConfirmation: DirectConfirmation?
    /// The source waiting for Replace photo? or Replace voice note?
    var pendingReplacement: AttachSource?
    /// Access the user denied (camera), for Open Settings.
    var deniedAccess: AttachSource?
    /// A photo or file that could not be added.
    var problem: String?
    /// An image pasted into the composer, waiting to be read.
    var pasteRequest: PasteRequest?
    /// A pasted photo, normalized, kept while Replace photo? is asked.
    var pendingPastedPhoto: Data?
    #if os(macOS)
    /// Files dropped on the Mac conversation, waiting to join the draft for review.
    var droppedFiles: [URL]?
    #endif

    /// Asks for an image pasted into the composer to become the draft's photo.
    mutating func paste(_ data: Data) {
        pasteRequest = PasteRequest(data: data)
    }

    /// Puts a voice note from the recorder in the draft (a replacement was confirmed before
    /// recording started).
    mutating func add(voice: VoiceNoteDraft, to draft: inout AttachmentDraft) {
        draft.setVoice(voice)
        AccessibilityNotification.Announcement("Voice note added.").post()
    }
}

/// The bytes of an image pasted into the composer, as read from the pasteboard.
struct PasteRequest: Equatable {
    let id = UUID()
    let data: Data

    /// Requests are told apart by their id, so the bytes are never compared.
    static func == (lhs: PasteRequest, rhs: PasteRequest) -> Bool {
        lhs.id == rhs.id
    }
}

/// Presents the attach menu and what it opens, and adds what they return to the draft.
struct AttachFlowModifier: ViewModifier {
    @Binding var flow: AttachFlow
    @Binding var draft: AttachmentDraft
    /// The conversation.
    let peer: Data
    /// Whether the voice note module is installed.
    let hasVoiceRecorder: Bool
    /// Whether the conversation is read-only (blocked), so nothing is pasted into it.
    var isReadOnly = false
    /// The model that keeps every conversation's draft. On the Mac, files that finish loading
    /// after another chat was opened go to `peer`'s stored draft through it (audit 05).
    var model: MessengerModel?

    @State private var photoItem: PhotosPickerItem?
    /// The source to open once the menu sheet is gone.
    @State private var nextSource: AttachSource?
    #if os(macOS)
    /// Whether this conversation is still on screen, for files that finish loading late.
    @State private var presence = AttachPresence()
    #endif
    /// The iPad window layout; drops into the conversation are accepted on iPad only.
    @Environment(\.windowLayout) private var windowLayout

    func body(content: Content) -> some View {
        droppable(content)
            #if os(macOS)
            .onAppear { presence.isPresent = true }
            .onDisappear { presence.isPresent = false }
            #endif
            .sheet(isPresented: $flow.showsMenu, onDismiss: openNext) {
                AttachMenuSheet(sources: AttachSource.allCases.filter { $0 != .voiceNote || hasVoiceRecorder }) { source in
                    nextSource = source
                    flow.showsMenu = false
                }
            }
            .photosPicker(isPresented: $flow.showsPhotoPicker, selection: $photoItem, matching: .images, preferredItemEncoding: .compatible)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                photoItem = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await setPhoto(data, name: nil)
                    } else {
                        flow.problem = "This photo could not be read."
                    }
                }
            }
            .onChange(of: flow.pasteRequest) { _, request in
                guard let request else { return }
                flow.pasteRequest = nil
                Task { await paste(request.data) }
            }
            .fileImporter(isPresented: $flow.showsFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                addFiles(urls)
            }
            #if os(macOS)
            .onChange(of: flow.droppedFiles) { _, urls in
                // A drop joins the draft for review like a paste or Attach…; nothing is sent.
                guard let urls, !isReadOnly else { return }
                flow.droppedFiles = nil
                Task { await addChosenFiles(urls) }
            }
            #endif
            #if canImport(UIKit)
            .fullScreenCover(isPresented: $flow.showsCamera) {
                CameraPicker { data in
                    flow.showsCamera = false
                    if let data {
                        Task { await setPhoto(data, name: "Camera.jpg") }
                    }
                }
                .ignoresSafeArea()
            }
            #endif
            .alert(
                flow.pendingReplacement == .voiceNote ? "Replace voice note?" : "Replace photo?",
                isPresented: Binding(get: { flow.pendingReplacement != nil }, set: { if !$0 { flow.pendingReplacement = nil } }),
                presenting: flow.pendingReplacement
            ) { source in
                Button("Cancel", role: .cancel) { flow.pendingPastedPhoto = nil }
                Button("Replace") {
                    let pasted = flow.pendingPastedPhoto
                    flow.pendingPastedPhoto = nil
                    if source == .photoLibrary, let pasted {
                        Task { await setPhoto(pasted, name: nil) }
                    } else {
                        open(source, confirmed: true)
                    }
                }
            } message: { source in
                Text(source == .voiceNote
                     ? "A message carries one voice note. The new recording replaces the current one."
                     : "A message carries one photo. The new photo replaces the current one.")
            }
            .alert(
                "Camera access is off",
                isPresented: Binding(get: { flow.deniedAccess != nil }, set: { if !$0 { flow.deniedAccess = nil } })
            ) {
                Button("Open Settings") { MediaAccess.openSettings() }
                Button("Photo library") { flow.showsPhotoPicker = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow camera access in Settings to take a photo. Your draft stays here.")
            }
            .alert(
                "Couldn’t attach",
                isPresented: Binding(get: { flow.problem != nil }, set: { if !$0 { flow.problem = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(flow.problem ?? "")
            }
    }

    /// The conversation, taking dropped photos and files on iPad; iPhone stays as it was.
    @ViewBuilder
    private func droppable(_ content: Content) -> some View {
        if windowLayout != nil {
            content.dropDestination(for: DroppedAttachment.self) { items, _ in
                drop(items)
            }
        } else {
            content
        }
    }

    /// Puts dropped items in the draft for review, like a paste: the first image becomes the
    /// photo (Replace photo? when there is one), the rest become files. Nothing is sent.
    private func drop(_ items: [DroppedAttachment]) -> Bool {
        guard !isReadOnly, !items.isEmpty else { return false }
        let (photo, skipped) = DroppedAttachment.add(items, to: &draft)
        if let photo {
            flow.paste(photo)
        }
        if skipped > 0 {
            flow.problem = skipped == 1 ? "One file could not be added." : "\(skipped) files could not be added."
        }
        return true
    }

    /// Opens the source chosen in the menu once the sheet has gone.
    private func openNext() {
        guard let source = nextSource else { return }
        nextSource = nil
        open(source, confirmed: false)
    }

    /// Opens a source, confirming a photo or voice note replacement first.
    private func open(_ source: AttachSource, confirmed: Bool) {
        switch source {
        case .photoLibrary, .camera:
            if !confirmed, draft.photoReplacement != .none {
                flow.pendingPastedPhoto = nil
                flow.pendingReplacement = source
                return
            }
            if source == .photoLibrary {
                flow.showsPhotoPicker = true
            } else {
                Task {
                    if await MediaAccess.camera() {
                        flow.showsCamera = true
                    } else {
                        flow.deniedAccess = .camera
                    }
                }
            }
        case .files:
            guard draft.canAddFile else {
                flow.problem = "A message can carry up to \(AttachmentDraft.maximumFiles) files."
                return
            }
            flow.showsFileImporter = true
        case .voiceNote:
            if !confirmed, draft.voiceReplacement != .none {
                flow.pendingPastedPhoto = nil
                flow.pendingReplacement = .voiceNote
                return
            }
            flow.isRecording = true
        }
    }

    /// Normalizes a pasted image off the main thread, then adds it like a photo from the
    /// library, or keeps it while Replace photo? is asked. A read-only conversation takes
    /// nothing, a drawing becomes a file, and bytes that are not a readable image show Couldn't
    /// attach.
    fileprivate func paste(_ data: Data) async {
        guard PastedImage.route(for: draft, isReadOnly: isReadOnly) != .refused else { return }
        if PastedImage.isDrawing(data) {
            // A drawing is a document: it joins as the file it is.
            if !draft.addFile(name: DroppedAttachment.unnamed, data: data) {
                flow.problem = "One file could not be added."
            }
            return
        }
        guard let source = await DraftEncoding.pastedPhoto(data) else {
            flow.problem = "This image could not be read."
            return
        }
        // The draft may have changed while the image was read.
        switch PastedImage.route(for: draft, isReadOnly: isReadOnly) {
        case .add:
            await setPhoto(source, name: nil)
        case .confirmReplacement:
            flow.pendingPastedPhoto = source
            flow.pendingReplacement = .photoLibrary
        case .refused:
            break
        }
    }

    /// Settings → Privacy → Remove photo metadata.
    private var removesPhotoMetadata: Bool {
        model?.removesPhotoMetadata ?? false
    }

    /// Encodes a photo at Small off the main thread and puts it in the draft.
    private func setPhoto(_ data: Data, name: String?) async {
        guard var result = await DraftEncoding.withPhoto(draft, data, name: name, removingMetadata: removesPhotoMetadata) else {
            flow.problem = "This photo could not be read."
            return
        }
        // Keep files or a voice note added meanwhile.
        if result.files != draft.files || result.voice != draft.voice {
            var merged = draft
            if let photo = result.photo {
                try? merged.setPhoto(photo.source, name: name, removingMetadata: photo.removesMetadata)
            }
            result = merged
        }
        draft = result
        if let size = result.photo?.selected?.data.count {
            AccessibilityNotification.Announcement("Photo added, Small, \(AttachmentSizeText.item(size)).").post()
        }
    }

    /// Adds picked files with their names and unchanged bytes, up to the file limit.
    private func addFiles(_ urls: [URL]) {
        let skipped = DraftEncoding.addPickedFiles(urls, to: &draft)
        if skipped > 0 {
            flow.problem = skipped == 1 ? "One file could not be added." : "\(skipped) files could not be added."
        }
    }
}

#if os(macOS)
extension AttachFlowModifier {
    /// Adds files dropped on the conversation or chosen in the file panel (audit 05): read off
    /// the main thread while their access is held, the first readable image as the photo (with
    /// Replace photo? when there is one), every other item as a file. An unreadable image
    /// stays as a file, and an item that cannot be added is named without dropping the others.
    ///
    /// Everything lands in the draft of the chat the files were dropped on, `peer`, also when
    /// another chat was opened while they loaded: the result is merged into that chat's stored
    /// draft, never into whatever the composer shows now. Replace photo? is asked only while
    /// this chat is still on screen; otherwise the image joins as a file, so nothing is
    /// replaced without asking and nothing is lost.
    func addChosenFiles(_ urls: [URL]) async {
        let plan = DroppedFilesPlan(await DraftEncoding.readFiles(urls))
        var failed = plan.failed
        var files = plan.files
        var replacement: Data?
        var target = storedDraft
        if let image = plan.image, let bytes = image.data {
            if let source = await DraftEncoding.pastedPhoto(bytes) {
                target = storedDraft
                switch PastedImage.route(for: target, isReadOnly: isReadOnly) {
                case .add:
                    if let encoded = await DraftEncoding.withPhoto(target, source, name: nil, removingMetadata: removesPhotoMetadata) {
                        // Keep what changed in that draft while the photo was encoded.
                        let current = storedDraft
                        if current == target {
                            target = encoded
                        } else {
                            target = current
                            try? target.setPhoto(source, name: nil, removingMetadata: removesPhotoMetadata)
                        }
                    } else {
                        files.insert(image, at: 0)
                        target = storedDraft
                    }
                case .confirmReplacement:
                    if presence.isPresent {
                        replacement = source
                    } else {
                        files.insert(image, at: 0)
                    }
                case .refused:
                    return
                }
            } else {
                files.insert(image, at: 0)
                target = storedDraft
            }
        }
        failed += DroppedFilesPlan.add(files, to: &target)
        store(target)
        if let replacement {
            flow.pendingPastedPhoto = replacement
            flow.pendingReplacement = .photoLibrary
        }
        if let photo = target.photo?.selected?.data.count, plan.image != nil, replacement == nil, presence.isPresent {
            AccessibilityNotification.Announcement("Photo added, Small, \(AttachmentSizeText.item(photo)).").post()
        }
        let problem: String?
        switch failed.count {
        case 0: problem = nil
        case 1: problem = "“\(failed[0])” could not be added."
        default: problem = "\(failed.count) items could not be added: \(ListFormatter.localizedString(byJoining: failed))."
        }
        if let problem {
            // Shown by this chat's composer; spoken when another chat is on screen.
            if presence.isPresent {
                flow.problem = problem
            } else {
                AccessibilityNotification.Announcement(problem).post()
            }
        }
    }

    /// The stored draft of `peer`, the chat the files were dropped on; the composer's own
    /// draft when no model is given.
    private var storedDraft: AttachmentDraft {
        model?.attachmentDraft(for: peer) ?? draft
    }

    /// Writes `updated` as the draft of `peer`, and into the composer while it still shows it.
    private func store(_ updated: AttachmentDraft) {
        if presence.isPresent {
            draft = updated
        }
        model?.setAttachmentDraft(updated, for: peer)
    }
}

/// Whether the conversation that owns an attach flow is on screen, so a result that arrives
/// late can tell its own chat from the one that replaced it.
@MainActor
final class AttachPresence {
    /// Set while the conversation's view is on screen.
    var isPresent = false
}

/// How files read for a Mac drop or file choice split up: the first image that reads as a
/// photo, the files to add, and the names of the items that could not be read (folders,
/// unreadable files).
struct DroppedFilesPlan {
    /// The first readable image, to become the photo.
    var image: LoadedAttachmentFile?
    /// The other readable items, in order, to add as files.
    var files: [LoadedAttachmentFile] = []
    /// The names of the items without bytes.
    var failed: [String] = []

    /// Splits the read items.
    init(_ loaded: [LoadedAttachmentFile]) {
        for item in loaded {
            if item.data == nil {
                failed.append(item.name)
            } else if image == nil, item.isReadableImage {
                image = item
            } else {
                files.append(item)
            }
        }
    }

    /// Adds `files` to `draft` in order, pictures so that they follow Remove photo metadata, and
    /// returns the names of those it could not take (over the file limit, or without bytes).
    static func add(_ files: [LoadedAttachmentFile], to draft: inout AttachmentDraft) -> [String] {
        var failed: [String] = []
        for file in files {
            guard let data = file.data,
                  file.isPicture ? draft.addPicture(name: file.name, data: data) : draft.addFile(name: file.name, data: data) else {
                failed.append(file.name)
                continue
            }
        }
        return failed
    }
}

/// A file read for the draft on the Mac: its name, whether it is a picture and the first one
/// that reads as a photo, and its bytes, or nil for a folder or an unreadable file.
struct LoadedAttachmentFile: Sendable {
    let name: String
    let isPicture: Bool
    let isReadableImage: Bool
    let data: Data?
}

extension DraftEncoding {
    #if DEBUG
    /// Seconds every read of dropped or chosen files is held, for `--screen mac-late-drop`;
    /// nil reads at once.
    nonisolated(unsafe) static var simulatedReadDelay: TimeInterval?
    #endif

    /// Reads `urls` off the main thread, holding each one's security-scoped access while it is
    /// read. Folders and unreadable files come back without bytes.
    @concurrent
    static func readFiles(_ urls: [URL]) async -> [LoadedAttachmentFile] {
        #if DEBUG
        if let delay = simulatedReadDelay {
            try? await Task.sleep(for: .seconds(delay))
        }
        #endif
        var foundPhoto = false
        return urls.map { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let data = isFolder ? nil : try? Data(contentsOf: url, options: .mappedIfSafe)
            let isPicture = data.map {
                UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
                    && !PastedImage.isDrawing($0, fileExtension: url.pathExtension)
            } ?? false
            var isPhoto = false
            if !foundPhoto, let data, isPicture {
                isPhoto = PastedImage.photoSource(from: data) != nil
                foundPhoto = isPhoto
            }
            return LoadedAttachmentFile(name: url.lastPathComponent, isPicture: isPicture, isReadableImage: isPhoto, data: data)
        }
    }
}
#endif

/// A photo or file dropped into the conversation on iPad: an image's bytes, else a file's
/// bytes with its name. It only reaches the draft, to be reviewed before sending.
struct DroppedAttachment: Transferable {
    let data: Data
    let name: String?
    let isImage: Bool

    /// The name of an item that comes without one.
    static let unnamed = "Dropped file"

    /// Images first, so a dragged photo becomes the draft's photo; anything else is a file, also
    /// an SVG drawing, which is asked for before the images so that it keeps its name.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .svg) { received in
            DroppedAttachment(
                data: try Data(contentsOf: received.file, options: .mappedIfSafe),
                name: received.file.lastPathComponent,
                isImage: false
            )
        }
        DataRepresentation(importedContentType: .image) { data in
            DroppedAttachment(data: data, name: nil, isImage: true)
        }
        FileRepresentation(importedContentType: .item) { received in
            DroppedAttachment(
                data: try Data(contentsOf: received.file, options: .mappedIfSafe),
                name: received.file.lastPathComponent,
                isImage: false
            )
        }
    }

    /// Adds dropped items to `draft` in order: every image after the first as a picture that
    /// follows Remove photo metadata, anything else, also a drawing, as a file. Returns the first image, which
    /// becomes the photo, and how many items did not fit.
    static func add(_ items: [DroppedAttachment], to draft: inout AttachmentDraft) -> (photo: Data?, skipped: Int) {
        var photo: Data?
        var skipped = 0
        for item in items {
            let name = item.name ?? unnamed
            let isPicture = item.isImage && !PastedImage.isDrawing(item.data)
            if isPicture, photo == nil {
                photo = item.data
            } else if !(isPicture ? draft.addPicture(name: name, data: item.data) : draft.addFile(name: name, data: item.data)) {
                skipped += 1
            }
        }
        return (photo, skipped)
    }
}

/// Photo encoding off the main thread.
enum DraftEncoding {
    /// Adds files picked in Files to `draft`, with their names and unchanged bytes, pictures
    /// too. Returns how many could not be read or did not fit.
    static func addPickedFiles(_ urls: [URL], to draft: inout AttachmentDraft) -> Int {
        var skipped = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  draft.addFile(name: url.lastPathComponent, data: data) else {
                skipped += 1
                continue
            }
        }
        return skipped
    }

    /// The draft with a new photo encoded at Small, with or without its metadata; nil when the
    /// bytes are not an image.
    @concurrent
    static func withPhoto(_ draft: AttachmentDraft, _ data: Data, name: String?, removingMetadata: Bool) async -> AttachmentDraft? {
        var updated = draft
        do {
            try updated.setPhoto(data, name: name, removingMetadata: removingMetadata)
            return updated
        } catch {
            return nil
        }
    }

    /// The photo source for pasted image bytes (`PastedImage.photoSource`); nil when they are
    /// not a readable image.
    @concurrent
    static func pastedPhoto(_ data: Data) async -> Data? {
        PastedImage.photoSource(from: data)
    }

    /// The draft with its photo encoded at another quality; nil when encoding failed.
    @concurrent
    static func withQuality(_ draft: AttachmentDraft, _ quality: PhotoQuality) async -> AttachmentDraft? {
        var updated = draft
        do {
            try updated.setPhotoQuality(quality)
            return updated
        } catch {
            return nil
        }
    }
}
