// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import SwiftUI
#if canImport(UIKit)
import LinkPresentation
import UIKit
#endif

/// The review before Share log… or Copy all (`mvp-activity-export` boards): the event count,
/// the time range, what the log contains, Anonymize (on at every review) and a preview of a
/// line as it will leave the device. Continue to share hands one `MagHop-activity.txt` file
/// to the share sheet; Copy all puts the same text on the clipboard. The Mac ends with Cancel
/// and Save… or Copy all side by side (`share` in design/macos/network.js).
struct ActivityExportReview: View {
    let request: ActivityReviewRequest

    /// Replaces names and hashes; on at every review.
    @ViewState private var anonymize = true
    /// The file in the share sheet, removed when sharing ends.
    @ViewState private var sharedFile: SharedActivityFile?
    /// The temporary file written for sharing, until it is removed.
    @ViewState private var temporaryFile: URL?
    /// Whether Copy all wrote the clipboard.
    @ViewState private var copied = false
    /// Why the file could not be written.
    @ViewState private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    /// The review with its action at the bottom.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    Text(title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    #if os(iOS)
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(MagHopThemedStyle.accent)
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                            .background(MagHopSurface.group, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel")
                    #endif
                }

                fileCard

                note

                Toggle(isOn: $anonymize) {
                    Text("Anonymize")
                        .font(.headline)
                }
                .magHopSwitch()
                .frame(minHeight: MagHopStyle.minimumTarget)

                Text(anonymize
                     ? "Names and hashes are replaced. Server addresses and times stay visible."
                     : "Original names, hashes, server addresses and times will be included.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let preview = ActivityLogExport.preview(of: request.events, anonymize: anonymize) {
                    VStack(alignment: .leading, spacing: 7) {
                        SectionTitle(text: "Preview")
                        RowGroup {
                            Text(preview)
                                .font(.callout.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                                .environment(\.layoutDirection, .leftToRight)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                        }
                    }
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(MagHopTone.badText)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 16)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if copied {
                    Label("Copied to clipboard", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagHopStyle.connected)
                }
                #if os(macOS)
                ScreenActions(
                    primary: ScreenAction(title: request.mode == .share ? Self.shareTitle : "Copy all", isDefault: true, action: finish),
                    secondary: ScreenAction(title: "Cancel") { dismiss() },
                    secondaryIsCancel: true
                )
                .environment(\.magHopPanelActions, true)
                .frame(maxWidth: .infinity, alignment: .trailing)
                #else
                MagHopPrimaryButton(title: request.mode == .share ? Self.shareTitle : "Copy all") {
                    finish()
                }
                #endif
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(MagHopSurface.background.opacity(0.94))
        }
        #if os(macOS)
        .modifier(MacSettingsSwitches(isOn: true))
        #endif
        .presentationDragIndicator(.visible)
        .onDisappear(perform: removeTemporaryFile)
        #if os(iOS)
        .sheet(item: $sharedFile, onDismiss: removeTemporaryFile) { file in
            ActivityShareSheet(file: file.url) { completed in
                removeTemporaryFile()
                sharedFile = nil
                if completed {
                    dismiss()
                }
            }
            .presentationDetents([.medium, .large])
            .ignoresSafeArea()
        }
        #endif
    }

    #if os(macOS)
    /// The primary action of a file export: the Mac saves the reviewed file.
    private static let shareTitle: LocalizedStringKey = "Save…"
    #else
    private static let shareTitle: LocalizedStringKey = "Continue to share"
    #endif

    /// "Share log" or "Copy all".
    private var title: String {
        request.mode == .share ? "Share log" : "Copy all"
    }

    /// "20 events · MagHop-activity.txt" and the time range.
    private var fileCard: some View {
        let count = request.events.count
        let events = count == 1 ? "1 event" : "\(count) events"
        let kind = request.mode == .share ? ActivityLogExport.fileName : "Plain text"
        return HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 24))
                .foregroundStyle(MagHopThemedStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(events) · \(kind)")
                    .font(.body.weight(.semibold))
                if let range {
                    Text(range)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// "13 Dec, 23:56 – 14 Dec, 09:40".
    private var range: String? {
        let dates = request.events.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMMjjmm")
        return "\(formatter.string(from: first)) – \(formatter.string(from: last))"
    }

    /// What the log contains, and whether filters hide some of it.
    private var note: some View {
        let note = "The log includes server addresses, contact and relay names, and network addresses. It contains no message text or keys."
        return Group {
            if request.includesHiddenEvents {
                Text("\(Text("Includes events hidden by your filters.").fontWeight(.semibold)) \(note)")
            } else {
                Text(note)
            }
        }
        .font(.body)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Continue to share or Copy all, with the text of the reviewed snapshot.
    private func finish() {
        let text = ActivityLogExport.text(of: request.events, anonymize: anonymize, environment: Self.environment())
        switch request.mode {
        case .share:
            do {
                removeTemporaryFile()
                let file = try ActivityLogExport.writeTemporaryFile(text)
                temporaryFile = file
                errorMessage = nil
                #if os(macOS)
                // The Mac saves the reviewed file where the user chooses (audit 07); Cancel
                // keeps the review open and the log unchanged.
                Task { @MainActor in
                    let result = await MacFileSaver.save(contentsOf: file, suggestedName: file.lastPathComponent)
                    removeTemporaryFile()
                    switch result {
                    case .saved: dismiss()
                    case .failed: errorMessage = "The file could not be saved."
                    case .cancelled: break
                    }
                }
                #else
                sharedFile = SharedActivityFile(url: file)
                #endif
            } catch {
                errorMessage = "The file could not be prepared."
            }
        case .copy:
            guard Clipboard.copy(text) else {
                errorMessage = "The log could not be copied."
                AccessibilityNotification.Announcement("The log could not be copied.").post()
                return
            }
            copied = true
            AccessibilityNotification.Announcement("Activity log copied to clipboard.").post()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                dismiss()
            }
        }
    }

    /// Removes the shared file, on completion, cancellation, or when the review closes.
    private func removeTemporaryFile() {
        guard let file = temporaryFile else { return }
        ActivityLogExport.removeTemporaryFile(file)
        temporaryFile = nil
    }

    /// The app version and build, the system version and the time zone of the export.
    static func environment() -> ActivityExportEnvironment {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "—"
        let build = info["CFBundleVersion"] as? String ?? "—"
        #if canImport(UIKit)
        let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        #else
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        #endif
        return ActivityExportEnvironment(appVersion: version, build: build, system: system)
    }
}

/// The temporary file handed to the share sheet.
struct SharedActivityFile: Identifiable {
    let id = UUID()
    let url: URL
}

#if os(iOS)
/// The system share sheet for one file; reports whether sharing completed, on completion and
/// on cancellation alike, so the caller can remove a temporary file.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let file: URL
    /// What the preview calls the file, if not by its name.
    var title: String?
    let finished: (Bool) -> Void

    /// Creates the share sheet.
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item: Any = title.map { TitledShareItem(file: file, title: $0) } ?? file
        let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            finished(completed)
        }
        return controller
    }

    /// Nothing changes after creation.
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A file for the share sheet whose preview shows a title of ours instead of the file name.
private final class TitledShareItem: NSObject, UIActivityItemSource {
    private let file: URL
    private let title: String

    /// Creates the item for `file`, called `title` in the preview.
    init(file: URL, title: String) {
        self.file = file
        self.title = title
    }

    /// The file, from which the sheet chooses the apps to offer.
    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        file
    }

    /// The file, whatever app was chosen.
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        file
    }

    /// The preview: the title alone.
    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        return metadata
    }
}
#endif
