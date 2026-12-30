// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// What the menu of a row in Contacts offers, with the same commands for VoiceOver.
enum SavedContactCommand: CaseIterable {
    /// Opens the chat.
    case message
    /// Opens Share contact.
    case share
    /// Copies the full address.
    case copyAddress
    /// Asks before the contact is removed.
    case remove

    /// The commands of a contact, in order. A blocked one offers no message and is not shared.
    static func menu(isBlocked: Bool) -> [SavedContactCommand] {
        allCases.filter { !isBlocked || ($0 != .message && $0 != .share) }
    }

    /// The words of the command.
    var title: String {
        switch self {
        case .message: "Message"
        case .share: ContactShareText.share
        case .copyAddress: SavedContactText.copyAddress
        case .remove: SavedContactText.remove
        }
    }

    /// The symbol of the command.
    var systemImage: String {
        switch self {
        case .message: "text.bubble"
        case .share: "arrowshape.turn.up.right"
        case .copyAddress: "doc.on.doc"
        case .remove: "person.badge.minus"
        }
    }

    /// Whether the command is red and stands apart at the end.
    var isDestructive: Bool { self == .remove }
}

/// Share contact and Remove from Contacts, which end a saved contact's details: in groups of their
/// own on iPhone and iPhone Duo, and as two rows of one group on iPad and Mac.
struct SavedContactActions: View {
    /// The name of the contact, for VoiceOver.
    let name: String
    /// The fill of the groups.
    let style: RowGroupStyle
    /// Opens Share contact; nil for a contact that cannot be shared, such as a blocked one.
    let share: (() -> Void)?
    /// Opens the question before the contact is removed.
    let remove: () -> Void

    @Environment(\.isContactPane) private var isPane
    @Environment(\.isMacInspector) private var isMacInspector

    /// The rows.
    var body: some View {
        if isPane || isMacInspector {
            RowGroup(style: style) {
                if let share {
                    SavedContactActionRow(command: .share, label: ContactShareText.share, action: share)
                    ContactRowDivider()
                }
                SavedContactActionRow(command: .remove, label: "Remove \(name) from Contacts", action: remove)
            }
        } else {
            VStack(spacing: 14) {
                if let share {
                    RowGroup(style: style) { SavedContactActionRow(command: .share, label: ContactShareText.share, action: share) }
                }
                RowGroup(style: style) { SavedContactActionRow(command: .remove, label: "Remove \(name) from Contacts", action: remove) }
            }
        }
    }
}

/// One command of `SavedContactActions`: the symbol and the words, with a chevron when it opens a
/// screen, in red when it removes.
struct SavedContactActionRow: View {
    let command: SavedContactCommand
    /// What VoiceOver says.
    let label: String
    let action: () -> Void

    @Environment(\.isContactPane) private var isPane

    /// The row as one button.
    var body: some View {
        Button(action: action) {
            HStack(spacing: isPane ? 10 : 14) {
                Image(systemName: command.systemImage)
                    .font(isPane ? .body : .title3)
                    .frame(width: isPane ? 22 : 28)
                    .accessibilityHidden(true)
                Text(command.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if command == .share {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(command.isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(MagHopThemedStyle.accent))
            .padding(.horizontal, isPane ? 12 : 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + (isPane ? 2 : 12), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A short confirmation in a capsule, such as "Eli Brooks removed from Contacts".
struct ContactNotice: Equatable, Identifiable {
    /// Tells two notices with the same words apart.
    let id = UUID()
    /// Whether it says that something was not possible: an info symbol in place of the check mark.
    var isProblem = false
    /// The words shown and spoken.
    let text: String
}

extension ContactNotice {
    /// A saved contact is gone before it opens.
    static var unavailable: ContactNotice { ContactNotice(isProblem: true, text: ContactShareText.unavailable) }
    /// A contact can no longer be shared.
    static var notShareable: ContactNotice { ContactNotice(isProblem: true, text: ContactShareText.refusal(.contactUnavailable)) }
}

extension View {
    /// Asks before a contact is removed, with Cancel first. A change that could not be saved keeps
    /// the contact and offers Try again.
    ///
    /// - Parameters:
    ///   - question: The question to ask; nil for none.
    ///   - remove: Removes the contact and shows what follows. False when it could not be saved.
    ///   - closed: Called on the Mac when the question has gone, to give the keyboard back.
    func contactRemoval(
        _ question: Binding<ContactRemovalQuestion?>, remove: @escaping (Data) -> Bool, closed: @escaping () -> Void = {}
    ) -> some View {
        modifier(ContactRemovalModifier(question: question, remove: remove, closed: closed))
    }

    /// Shows a confirmation over the end of the screen for 2.8 seconds. VoiceOver says it once.
    func contactNotice(_ notice: Binding<ContactNotice?>) -> some View {
        modifier(ContactNoticeModifier(notice: notice))
    }
}

/// The question of `contactRemoval(_:remove:closed:)`: a system alert, or a sheet on the Mac.
private struct ContactRemovalModifier: ViewModifier {
    @Binding var question: ContactRemovalQuestion?
    let remove: (Data) -> Bool
    let closed: () -> Void

    #if os(macOS)
    /// The screen with the sheet.
    func body(content: Content) -> some View {
        content.sheet(item: $question, onDismiss: closed) { question in
            MacRemoveContactSheet(question: question, remove: remove)
                .magHopAppearance()
        }
    }
    #else
    /// The contact that is still saved after a failure.
    @ViewState private var failed: ContactRemovalQuestion?

    /// The screen with the question and what a failure offers.
    func body(content: Content) -> some View {
        content
            .alert(question?.title ?? "", isPresented: isShown($question), presenting: question) { question in
                cancel
                Button("Remove", role: .destructive) { run(question) }
            } message: { question in
                Text(question.message)
            }
            .alert(SavedContactText.removeFailed, isPresented: isShown($failed), presenting: failed) { question in
                cancel
                Button("Try again") { run(question) }
            }
    }

    /// The safe answer. Not marked as the default action, which would get a fill on which the
    /// theme's text cannot be read.
    private var cancel: some View {
        Button("Cancel", role: .cancel) {}
    }

    /// Removes the contact, and says when it is still there.
    private func run(_ question: ContactRemovalQuestion) {
        guard !remove(question.destination) else { return }
        Task { @MainActor in
            // One alert has to leave before the next can come.
            try? await Task.sleep(for: .milliseconds(400))
            failed = question
        }
    }

    /// Whether there is a question to show.
    private func isShown(_ question: Binding<ContactRemovalQuestion?>) -> Binding<Bool> {
        Binding(get: { question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } })
    }
    #endif
}

/// The capsule of `contactNotice(_:)`.
private struct ContactNoticeModifier: ViewModifier {
    @Binding var notice: ContactNotice?

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(macOS)
    private static let font = Font.system(size: 14, weight: .medium)
    #else
    private static let font = Font.subheadline.weight(.semibold)
    #endif

    /// The screen under the capsule, which takes no touches.
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                ZStack {
                    if let notice {
                        capsule(notice)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: notice)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .task(id: notice?.id) {
                guard let notice else { return }
                // After the question has gone and VoiceOver has found its new place.
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                var words = AttributedString(notice.text)
                words.accessibilitySpeechAnnouncementPriority = .low
                AccessibilityNotification.Announcement(words).post()
                try? await Task.sleep(for: .milliseconds(2_100))
                guard !Task.isCancelled else { return }
                self.notice = nil
            }
    }

    /// The symbol and the words, in the ink of the theme.
    private func capsule(_ notice: ContactNotice) -> some View {
        let palette = theme.palette(for: scheme)
        return HStack(spacing: 8) {
            Image(systemName: notice.isProblem ? "info.circle" : "checkmark").fontWeight(.semibold)
            Text(notice.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Self.font)
        .foregroundStyle(palette.canvas)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(palette.ink, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 13, y: 8)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}
