// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import MessengerCore
import PhotosUI
import RNSKit
import SwiftUI
import UniformTypeIdentifiers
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
    @Environment(\.conversationColors) private var colors

    /// The round button: an ink paperclip on the surface in Pop, the accent in Glass.
    var body: some View {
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
    /// The common width of the symbols, so that all labels start at the same place. It grows with
    /// the text, as the symbols do.
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26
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
                            .frame(width: symbolWidth)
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

/// The draft above the composer: the photo or the video with its quality choice, the files, the
/// voice note, the count and the exact total, and the limit notice. It scrolls on its own at large
/// text.
struct AttachmentTray: View {
    @Binding var draft: AttachmentDraft
    /// The video of the draft, which the model keeps, and what the tray asks for it.
    var video: (draft: VideoDraft, actions: VideoDraftActions)?
    /// The model and the conversation, for the progress of the video.
    let model: MessengerModel
    let destination: Data
    /// The size decision for the draft and the caption.
    let decision: AttachmentLimitDecision
    /// Changes the photo quality (re-encodes off the main thread).
    let setQuality: (PhotoQuality) -> Void
    /// Confirms Send directly?
    let sendDirectly: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.isDuo) private var isDuo

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let isWide = VideoNoticeRow.isWide(windowLayout) && !isLarge
        let whole = draft.with(video: video?.draft)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    if let photo = draft.photo {
                        photoRow(photo)
                        QualityChoice(
                            label: "Photo quality", selected: photo.quality,
                            stackedTitle: { qualityTitle($0, photo: photo) }, select: setQuality
                        )
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                    if let video {
                        VideoDraftRow(draft: video.draft, actions: video.actions)
                        if video.draft.cannotRemoveMetadata, !isWide {
                            VideoMetadataError(draft: video.draft, remove: video.actions.remove)
                        }
                    }
                    ForEach(Array(draft.files.enumerated()), id: \.element.id) { index, file in
                        if index > 0 || draft.photo != nil || video != nil {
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
                        if draft.photo != nil || video != nil || !draft.files.isEmpty {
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
                    if let video, isDuo, isWide, VideoDraftRow.isEditable(video.draft) {
                        QualityChoice(
                            label: "Video quality", selected: video.draft.quality, stackedTitle: \.title, select: video.actions.setQuality
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                    }
                    if let video, video.draft.cannotRemoveMetadata, isWide {
                        VideoMetadataError(draft: video.draft, remove: nil)
                    }
                }
                .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
                }
                if let video, video.draft.cannotRemoveMetadata {
                    // The card says it: nothing can be sent before this video is gone.
                    EmptyView()
                } else if let video, video.draft.prepared == nil {
                    // No total before the video is ready.
                    VideoPreparationLine(model: model, destination: destination, draft: video.draft, actions: video.actions)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(whole.countText)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(AttachmentSizeText.amount(decision.total)) total")
                            .fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine)
                    if decision.showsNotice {
                        LimitNotice(
                            decision: decision,
                            useSmall: { video.map { $0.actions.setQuality(.small) } ?? setQuality(.small) },
                            sendDirectly: sendDirectly
                        )
                    }
                }
                if let video, isWide, !video.draft.cannotRemoveMetadata {
                    Text(VideoText.metadataNote(video.draft))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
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
            TrayRemoveButton(label: "Remove photo") { draft.removePhoto() }
        }
        .padding(.leading, 12)
        .padding(.vertical, 10)
    }

    /// "Medium, 418 KB" once encoded.
    private func qualityTitle(_ quality: PhotoQuality, photo: AttachmentDraft.Photo) -> String {
        guard let size = photo.encodings[quality]?.data.count else { return quality.title }
        return "\(quality.title), \(AttachmentSizeText.item(size))"
    }

    /// A file or voice note row.
    private func itemRow(symbol: String, name: String, size: Int, removeLabel: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            TrayFileTile(symbol: symbol)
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
            TrayRemoveButton(label: removeLabel, action: remove)
        }
        .padding(.leading, 12)
        .padding(.vertical, 10)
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
        #if os(iOS)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
        #else
        // The Mac app never opens the camera and declares no use of it.
        return false
        #endif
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
/// The system camera for photos and videos, with its own review: Retake, Use Photo and Use Video.
/// A photo comes back as a JPEG with the date and camera details the system reports (no place: the
/// app has no location access).
struct CameraPicker: UIViewControllerRepresentable {
    /// What the camera gave.
    enum Capture {
        /// A JPEG of the photo taken.
        case photo(Data)
        /// A private copy of the video recorded.
        case video(PickedVideo)
        /// The video could not be copied.
        case failed
    }

    /// Receives the capture; nil when the camera was closed.
    let finish: (Capture?) -> Void

    /// Creates the camera controller.
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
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
        let finish: (Capture?) -> Void

        /// Creates the delegate.
        init(finish: @escaping (Capture?) -> Void) {
            self.finish = finish
        }

        /// A photo or a video was taken.
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let movie = info[.mediaURL] as? URL {
                let copy = try? PickedVideo(copying: movie, name: "Camera.\(movie.pathExtension.lowercased())")
                try? FileManager.default.removeItem(at: movie)
                finish(copy.map(Capture.video) ?? .failed)
                return
            }
            let image = info[.originalImage] as? UIImage
            let properties = info[.mediaMetadata] as? [String: Any]
            let photo = image?.cgImage.flatMap {
                PhotoEncoder.cameraPhoto($0, orientation: Self.orientation(of: image), properties: properties ?? [:])
            }
            finish((photo ?? image?.jpegData(compressionQuality: 0.92)).map(Capture.photo))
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

/// A picture dropped beside another one, with its file name when it has one.
struct NamedPicture {
    let name: String?
    let data: Data
}

/// An item that waits for the person's answer to Replace photo?, Replace voice note? or Replace
/// video?
struct ReplacementRequest {
    /// What would come in.
    enum Item {
        /// A photo, read already, with the pictures dropped beside it, which join as files.
        case photo(Data, name: String?, others: [NamedPicture])
        /// A video, read once it is accepted.
        case video(ChosenVideo)
        /// A voice note still to be recorded.
        case voiceNote
    }

    /// The item that comes in.
    let item: Item
    /// What it replaces, asked for one after the other. Nothing changes before the last answer.
    var remaining: [AttachmentDraft.Replacement]

    /// What the open question is about.
    var current: AttachmentDraft.Replacement {
        remaining.first ?? .none
    }

    /// The explanation of the open question.
    var message: String {
        switch (item, current) {
        case (.video, _): return VideoText.replaceMessage(byVideo: current)
        case (.photo, .video): return VideoText.replaceMessage(videoBy: .photo)
        case (.voiceNote, .video): return VideoText.replaceMessage(videoBy: .voiceNote)
        case (.photo, _): return "A message carries one photo. The new photo replaces the current one."
        case (.voiceNote, _): return "A message carries one voice note. The new recording replaces the current one."
        }
    }
}

/// A video that was chosen, before its file was read.
struct ChosenVideo {
    /// The name to show until the file is there.
    let name: String
    /// Hands over the file.
    let load: @Sendable () async throws -> PickedVideo
    /// Removes a copy that exists already, when the video is not taken after all.
    let discard: @Sendable () -> Void
    /// Whether it was chosen in Files on iPhone or iPad, and is sent byte for byte. On the Mac every
    /// video follows Remove metadata.
    var isFromFiles = false

    /// A copy that was made already.
    init(_ picked: PickedVideo) {
        name = picked.name
        load = { picked }
        discard = { picked.discard() }
    }

    /// A file chosen in Files, copied off the main thread once it is taken.
    init(file: URL) {
        name = file.lastPathComponent
        load = {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            return try PickedVideo(copying: file)
        }
        discard = {}
        #if !os(macOS)
        isFromFiles = true
        #endif
    }

    /// A video of the photo library, downloaded first when it is only in iCloud.
    init(_ item: PhotosPickerItem) {
        name = "Video"
        load = {
            guard let picked = try await item.loadTransferable(type: PickedVideo.self) else { throw CocoaError(.fileReadUnknown) }
            return picked
        }
        discard = {}
    }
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
    /// The item waiting for Replace photo?, Replace voice note? or Replace video?
    var replacement: ReplacementRequest?
    /// Access the user denied (camera), for Open Settings.
    var deniedAccess: AttachSource?
    /// A photo or file that could not be added.
    var problem: String?
    /// An image pasted into the composer, waiting to be read.
    var pasteRequest: PasteRequest?
    /// A video pasted into the composer or dropped, waiting to join the draft.
    var pickedVideo: PickedVideo?
    /// Whether Shorten video is open.
    var isTrimming = false
    /// Whether the preview of the draft's video is open.
    var showsVideoPreview = false
    #if os(macOS)
    /// Files dropped on the Mac conversation, waiting to join the draft for review.
    var droppedFiles: [URL]?
    #endif

    /// Asks for an image pasted into the composer to become the draft's photo. `others` were dropped
    /// with it and join as files once it is taken.
    mutating func paste(_ data: Data, others: [NamedPicture] = []) {
        pasteRequest = PasteRequest(data: data, others: others)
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
    /// Pictures dropped with it.
    var others: [NamedPicture] = []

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
    /// The model that keeps every conversation's draft. What finishes loading after another chat
    /// was opened goes to `peer`'s stored draft through it (audit 05).
    let model: MessengerModel

    @State private var photoItem: PhotosPickerItem?
    /// The source to open once the menu sheet is gone.
    @State private var nextSource: AttachSource?
    /// Whether one replacement was accepted and the next is about to be asked for.
    @State private var isAskingNext = false
    /// The draft's video open in the player.
    @State private var preview: VideoPlayback?
    /// Whether this conversation is still on screen, for what finishes loading late.
    @State private var presence = AttachPresence()
    /// The iPad window layout; drops into the conversation are accepted on iPad only.
    @Environment(\.windowLayout) private var windowLayout

    func body(content: Content) -> some View {
        droppable(content)
            .onAppear { presence.isPresent = true }
            .onDisappear {
                presence.isPresent = false
                // A question nobody can answer any more counts as Cancel.
                if let open = flow.replacement { refuse(open) }
            }
            .sheet(isPresented: $flow.showsMenu, onDismiss: openNext) {
                AttachMenuSheet(sources: AttachSource.allCases.filter { $0 != .voiceNote || hasVoiceRecorder }) { source in
                    nextSource = source
                    flow.showsMenu = false
                }
            }
            .videoPlayer($preview, model: model)
            .modifier(VideoTrimPresenter(isPresented: $flow.isTrimming, model: model, peer: peer))
            #if DEBUG
            .task {
                // `--screen video-attach`: the menu is open. `--screen video-mixed`: a file is there too.
                if VideoScreenshot.requested == .attach { flow.showsMenu = true }
                if draft.files.isEmpty, [.mixed, .files, .metadataError].contains(VideoScreenshot.requested) {
                    _ = draft.addFile(name: "North ridge.gpx", data: Data(count: 38_000))
                }
                // `--screen video-trim`: Shorten opens once the clip was copied.
                guard [.trim, .trimPrivate].contains(VideoScreenshot.requested) else { return }
                while !Task.isCancelled, model.videoDraft(for: peer)?.source == nil { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                VideoScreenshot.requested = nil
                flow.isTrimming = true
            }
            #endif
            .onChange(of: flow.showsVideoPreview) { _, isShown in
                guard isShown else { return }
                flow.showsVideoPreview = false
                preview = video.flatMap { VideoPlayback($0) }
            }
            // The current encoding: another one would convert a video, and change it, before it is here.
            .photosPicker(
                isPresented: $flow.showsPhotoPicker, selection: $photoItem, matching: .any(of: [.images, .videos]),
                preferredItemEncoding: .current
            )
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                photoItem = nil
                // A Live Photo offers both: it is taken as a photo.
                let types = item.supportedContentTypes
                if !types.contains(where: { $0.conforms(to: .image) }), types.contains(where: { $0.conforms(to: .movie) }) {
                    offer(ChosenVideo(item))
                    return
                }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await offerPhoto(DraftEncoding.compatiblePhoto(data), name: nil)
                    } else {
                        report(Self.unreadablePhoto)
                    }
                }
            }
            .onChange(of: flow.pasteRequest) { _, request in
                guard let request else { return }
                flow.pasteRequest = nil
                Task { await paste(request.data, others: request.others) }
            }
            .onChange(of: flow.pickedVideo) { _, picked in
                guard let picked else { return }
                flow.pickedVideo = nil
                offer(ChosenVideo(picked))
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
                CameraPicker { capture in
                    flow.showsCamera = false
                    switch capture {
                    case .photo(let data): Task { await offerPhoto(data, name: "Camera.jpg") }
                    case .video(let picked): offer(ChosenVideo(picked))
                    case .failed: flow.problem = VideoText.unreadable
                    case nil: break
                    }
                }
                .ignoresSafeArea()
            }
            #endif
            .alert(
                VideoText.replaceTitle(flow.replacement?.current ?? .photo),
                isPresented: Binding(get: { flow.replacement != nil && !isAskingNext }, set: { if !$0, !isAskingNext { flow.replacement = nil } }),
                presenting: flow.replacement
            ) { request in
                Button("Cancel", role: .cancel) { refuse(request) }
                Button("Replace") { accept(request) }
            } message: { request in
                Text(request.message)
            }
            .alert(
                "Camera access is off",
                isPresented: Binding(get: { flow.deniedAccess != nil }, set: { if !$0 { flow.deniedAccess = nil } })
            ) {
                Button("Open Settings") { MediaAccess.openSettings() }
                Button("Photo library") { flow.showsPhotoPicker = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow camera access in Settings to take a photo or a video. Your draft stays here.")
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
                _ = drop(items)
            }
        } else {
            content
        }
    }

    /// Puts dropped items in the draft for review, like a paste: the first video or image becomes
    /// the video or the photo (asking before it replaces one), the rest become files. Nothing is
    /// sent. Photos and a video dropped together change nothing: the draft stays as it was.
    private func drop(_ items: [DroppedAttachment]) -> Bool {
        guard !isReadOnly, !items.isEmpty else { return false }
        let videos = items.compactMap(\.video)
        guard !DroppedAttachment.mixesPhotosAndVideo(items) else {
            for video in videos { video.discard() }
            flow.problem = Self.photosApart
            return true
        }
        for extra in videos.dropFirst() { extra.discard() }
        var others = items.filter { $0.video == nil }
        let pictures = others.filter { $0.isImage && !PastedImage.isDrawing($0.data) }
        if videos.count > 1 { flow.problem = Self.oneVideo }
        // Pictures that would replace a video wait for the answer together: Cancel keeps the draft.
        let waits = video != nil && videos.isEmpty && !pictures.isEmpty
        if waits { others.removeAll { item in item.isImage && !PastedImage.isDrawing(item.data) } }
        let skipped = changeFiles(besideNewVideo: !videos.isEmpty) { target in
            let added = DroppedAttachment.add(others, to: &target)
            if let photo = added.photo { flow.paste(photo) }
            return added.skipped
        }
        if waits { flow.paste(pictures[0].data, others: pictures.dropFirst().map { NamedPicture(name: $0.name, data: $0.data) }) }
        if let first = videos.first { offer(ChosenVideo(first)) }
        if skipped > 0 { flow.problem = Self.notAdded(skipped) }
        return true
    }

    /// Changes the draft's files with its video counted among them, also one that is about to join.
    private func changeFiles<Result>(besideNewVideo isJoining: Bool, _ change: (inout AttachmentDraft) -> Result) -> Result {
        var target = draft.with(video: video ?? (isJoining ? VideoDraft(name: "") : nil))
        let result = change(&target)
        // Into the model at once: what follows the change reads the stored draft.
        store(target)
        return result
    }

    // MARK: Late results

    /// The stored draft of `peer`, the chat something was added to, which may be off screen by now.
    private var storedDraft: AttachmentDraft {
        model.attachmentDraft(for: peer)
    }

    /// Writes `updated` as the draft of `peer`, and into the composer while it still shows it.
    private func store(_ updated: AttachmentDraft) {
        model.setAttachmentDraft(updated, for: peer)
        showStoredDraft()
    }

    /// Takes what the model changed in the draft of `peer` into the composer, while it shows it.
    private func showStoredDraft() {
        if presence.isPresent { draft = storedDraft.with(video: nil) }
    }

    /// Names a problem: in an alert of this chat, spoken when another chat is on screen.
    private func report(_ problem: String) {
        if presence.isPresent {
            flow.problem = problem
        } else {
            AccessibilityNotification.Announcement(problem).post()
        }
    }

    // MARK: Replacing

    /// Shown for a second video of one choice or drop.
    fileprivate static let oneVideo = "Only one video per message."
    /// Shown for a photo beside a video in one drop.
    fileprivate static let photosApart = "Send photos separately from a video."
    /// Shown for a photo that cannot be read.
    fileprivate static let unreadablePhoto = "This photo could not be read."
    /// Shown when the draft holds as many files as a message carries, counting the video.
    fileprivate static let tooManyFiles = "A message can carry up to \(AttachmentDraft.maximumFiles) files."

    /// The video of the draft, which the model keeps.
    private var video: VideoDraft? {
        model.videoDraft(for: peer)
    }

    /// Takes a chosen video, after asking about each item it replaces.
    private func offer(_ chosen: ChosenVideo) {
        guard !isReadOnly else {
            chosen.discard()
            return
        }
        guard draft.with(video: nil).canAddFile else {
            chosen.discard()
            flow.problem = Self.tooManyFiles
            return
        }
        ask(.video(chosen), replacing: draft.with(video: video).videoReplacements)
    }

    /// Takes a photo, after asking when it replaces a photo or a video. When another chat was opened
    /// meanwhile, nobody can be asked: it joins as a file, so that nothing is replaced or lost.
    private func offerPhoto(_ data: Data, name: String?, others: [NamedPicture] = []) async {
        guard !isReadOnly else { return }
        switch storedDraft.photoReplacement {
        case .none:
            await setPhoto(data, name: name, others: others)
        case let current where presence.isPresent:
            ask(.photo(data, name: name, others: others), replacing: [current])
        default:
            addPictures([NamedPicture(name: name, data: data)] + others)
        }
    }

    /// Adds pictures as files that follow Remove metadata.
    private func addPictures(_ pictures: [NamedPicture]) {
        let skipped = pictures.filter { !model.addDraftPicture($0.data, name: $0.name, to: peer) }.count
        showStoredDraft()
        if skipped > 0 { report(Self.notAdded(skipped)) }
    }

    /// "One file could not be added."
    private static func notAdded(_ count: Int) -> String {
        count == 1 ? "One file could not be added." : "\(count) files could not be added."
    }

    /// Asks the questions of an item in turn; without any, takes it.
    private func ask(_ item: ReplacementRequest.Item, replacing current: [AttachmentDraft.Replacement]) {
        if let earlier = flow.replacement { refuse(earlier) }
        let request = ReplacementRequest(item: item, remaining: current)
        if current.isEmpty {
            take(request.item)
        } else {
            flow.replacement = request
        }
    }

    /// Cancel: the draft stays as it was, and the item is dropped.
    private func refuse(_ request: ReplacementRequest) {
        if case .video(let chosen) = request.item { chosen.discard() }
        flow.replacement = nil
    }

    /// Replace: the next question, or the item once nothing is left to ask.
    private func accept(_ request: ReplacementRequest) {
        var next = request
        next.remaining.removeFirst()
        guard !next.remaining.isEmpty else {
            flow.replacement = nil
            take(request.item)
            return
        }
        // The next alert opens once this one has closed.
        isAskingNext = true
        flow.replacement = next
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            isAskingNext = false
        }
    }

    /// Puts an accepted item in the draft, or starts its recording.
    private func take(_ item: ReplacementRequest.Item) {
        switch item {
        case .photo(let data, let name, let others): Task { await setPhoto(data, name: name, others: others) }
        case .video(let chosen): Task { await setVideo(chosen) }
        case .voiceNote: flow.isRecording = true
        }
    }

    /// Makes a chosen video the draft's. The model takes out the photo and the voice note it replaces
    /// once it could be read; a file that is no video joins as a file. All of it goes to the draft
    /// of `peer`, also when another chat was opened while the file loaded.
    private func setVideo(_ chosen: ChosenVideo) async {
        switch await model.addVideo(name: chosen.name, isFromFiles: chosen.isFromFiles, to: peer, load: chosen.load) {
        case .added:
            showStoredDraft()
        case .notVideo(let picked):
            defer { picked.discard() }
            var target = storedDraft
            if let data = try? Data(contentsOf: picked.url, options: .mappedIfSafe), target.addFile(name: picked.name, data: data) {
                store(target)
            } else {
                report("“\(picked.name)” could not be added.")
            }
        case .failed:
            report(VideoText.unreadable)
        case .superseded:
            break
        }
    }

    /// Opens the source chosen in the menu once the sheet has gone.
    private func openNext() {
        guard let source = nextSource else { return }
        nextSource = nil
        open(source)
    }

    /// Opens a source. What a photo or a video replaces is asked once it is chosen, as only then
    /// it is known which of the two it is; for a voice note before the recording.
    private func open(_ source: AttachSource) {
        switch source {
        case .photoLibrary:
            flow.showsPhotoPicker = true
        case .camera:
            Task {
                if await MediaAccess.camera() {
                    flow.showsCamera = true
                } else {
                    flow.deniedAccess = .camera
                }
            }
        case .files:
            guard draft.with(video: video).canAddFile else {
                flow.problem = Self.tooManyFiles
                return
            }
            flow.showsFileImporter = true
        case .voiceNote:
            let current = draft.with(video: video).voiceReplacement
            ask(.voiceNote, replacing: current == .none ? [] : [current])
        }
    }

    /// Normalizes a pasted image off the main thread, then adds it like a photo from the
    /// library, asking before it replaces a photo or a video. A read-only conversation takes
    /// nothing, a drawing becomes a file, and bytes that are not a readable image show Couldn't
    /// attach.
    fileprivate func paste(_ data: Data, others: [NamedPicture] = []) async {
        guard !isReadOnly else { return }
        if PastedImage.isDrawing(data) {
            // A drawing is a document: it joins as the file it is.
            let isAdded = changeFiles(besideNewVideo: false) { $0.addFile(name: AttachmentDraft.unnamedFile, data: data) }
            if !isAdded { flow.problem = Self.notAdded(1) }
            return
        }
        guard let source = await DraftEncoding.pastedPhoto(data) else {
            report("This image could not be read.")
            return
        }
        await offerPhoto(source, name: nil, others: others)
    }

    #if os(macOS)
    /// Settings → Privacy → Remove metadata.
    private var removesMediaMetadata: Bool {
        model.removesMediaMetadata
    }
    #endif

    /// Makes a photo the draft's, encoded at Small, in place of its photo or video, and adds the
    /// pictures dropped with it as files.
    private func setPhoto(_ data: Data, name: String?, others: [NamedPicture] = []) async {
        switch await model.setDraftPhoto(data, name: name, to: peer) {
        case .photo(let size):
            showStoredDraft()
            if presence.isPresent {
                AccessibilityNotification.Announcement("Photo added, Small, \(AttachmentSizeText.item(size)).").post()
            }
        case .file:
            showStoredDraft()
        case .unreadable:
            report(Self.unreadablePhoto)
        case .full:
            report(Self.notAdded(1))
        }
        if !others.isEmpty { addPictures(others) }
    }

    /// Adds picked files with their names and unchanged bytes, up to the file limit. The first
    /// video becomes the draft's video.
    private func addFiles(_ urls: [URL]) {
        let videos = urls.filter { model.isVideoCandidate(name: $0.lastPathComponent) }
        if videos.count > 1 { flow.problem = Self.oneVideo }
        let skipped = changeFiles(besideNewVideo: !videos.isEmpty) {
            DraftEncoding.addPickedFiles(urls.filter { !videos.contains($0) }, to: &$0)
        }
        if skipped > 0 { flow.problem = Self.notAdded(skipped) }
        if let first = videos.first { offer(ChosenVideo(file: first)) }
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
    ///
    /// The first video becomes the draft's video, asking before it replaces something; a second
    /// one and the photos beside it are named and left out.
    func addChosenFiles(_ chosen: [URL]) async {
        let candidates = chosen.filter { model.isVideoCandidate(name: $0.lastPathComponent) }
        var urls = chosen.filter { !candidates.contains($0) }
        if let first = candidates.first {
            let kept = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) != true }
            if candidates.count > 1 {
                flow.problem = Self.oneVideo
            } else if kept.count < urls.count {
                flow.problem = Self.photosApart
            }
            urls = kept
            if let picked = await DraftEncoding.pickVideo(first) {
                if storedDraft.videoReplacements.isEmpty, storedDraft.canAddFile {
                    await setVideo(ChosenVideo(picked))
                } else if presence.isPresent {
                    offer(ChosenVideo(picked))
                } else {
                    // Another chat is on screen: nothing is replaced without asking.
                    picked.discard()
                    urls.append(first)
                }
            } else {
                report("“\(first.lastPathComponent)” could not be added.")
            }
            guard !urls.isEmpty else { return }
        }
        let plan = DroppedFilesPlan(await DraftEncoding.readFiles(urls))
        var failed = plan.failed
        var files = plan.files
        var replacement: Data?
        var beside: [NamedPicture] = []
        var target = storedDraft
        if let image = plan.image, let bytes = image.data {
            if let source = await DraftEncoding.pastedPhoto(bytes) {
                target = storedDraft
                switch PastedImage.route(for: target, isReadOnly: isReadOnly) {
                case .add:
                    if let encoded = await DraftEncoding.withPhoto(target, source, name: nil, removingMetadata: removesMediaMetadata) {
                        // Keep what changed in that draft while the photo was encoded.
                        let current = storedDraft
                        if current == target {
                            target = encoded
                        } else {
                            target = current
                            if current.photoReplacement == .none {
                                try? target.setPhoto(source, name: nil, removingMetadata: removesMediaMetadata)
                            } else {
                                // Nobody was asked about what came meanwhile.
                                files.insert(image, at: 0)
                            }
                        }
                    } else {
                        files.insert(image, at: 0)
                        target = storedDraft
                    }
                case .confirmReplacement:
                    if presence.isPresent {
                        replacement = source
                        if target.video != nil {
                            // They wait for the answer with the photo: Cancel keeps the draft.
                            beside = files.filter(\.isPicture).compactMap { file in file.data.map { NamedPicture(name: file.name, data: $0) } }
                            files.removeAll(where: \.isPicture)
                        }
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
            await offerPhoto(replacement, name: nil, others: beside)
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
        if let problem { report(problem) }
    }
}
#endif

/// Whether the conversation that owns an attach flow is on screen, so a result that arrives
/// late can tell its own chat from the one that replaced it.
@MainActor
final class AttachPresence {
    /// Set while the conversation's view is on screen.
    var isPresent = false
}

#if os(macOS)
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

    /// Adds `files` to `draft` in order, pictures so that they follow Remove metadata, and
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

/// A photo, video or file dropped into the conversation on iPad: an image's bytes, a copy of a
/// video, else a file's bytes with its name. It only reaches the draft, to be reviewed before
/// sending.
struct DroppedAttachment: Transferable {
    let data: Data
    let name: String?
    let isImage: Bool
    /// The copy of a video, whose bytes are not read here.
    var video: PickedVideo?

    /// Images first, so a dragged photo becomes the draft's photo; anything else is a file, also
    /// an SVG drawing, which is asked for before the images so that it keeps its name.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            DroppedAttachment(data: Data(), name: nil, isImage: false, video: try PickedVideo(copying: received.file))
        }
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

    /// Whether photos and a video came together, which one message cannot carry. A drawing is a
    /// file, not a photo.
    static func mixesPhotosAndVideo(_ items: [DroppedAttachment]) -> Bool {
        items.contains { $0.video != nil }
            && items.contains { $0.video == nil && $0.isImage && !PastedImage.isDrawing($0.data) }
    }

    /// Adds dropped items to `draft` in order: every image after the first as a picture that
    /// follows Remove metadata, anything else, also a drawing, as a file. Returns the first image, which
    /// becomes the photo, and how many items did not fit.
    static func add(_ items: [DroppedAttachment], to draft: inout AttachmentDraft) -> (photo: Data?, skipped: Int) {
        var photo: Data?
        var skipped = 0
        for item in items {
            let name = item.name ?? AttachmentDraft.unnamedFile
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

    /// A private copy of a chosen file, made off the main thread while its access is held; nil for a
    /// folder or a file that cannot be read.
    @concurrent
    static func pickVideo(_ url: URL) async -> PickedVideo? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true else { return nil }
        return try? PickedVideo(copying: url)
    }

    /// A photo of the library in a format every device shows, converted off the main thread.
    @concurrent
    static func compatiblePhoto(_ data: Data) async -> Data {
        PhotoEncoder.compatiblePhoto(data)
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
