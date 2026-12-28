// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// What the menu of a row in Contacts offers, with the same commands for VoiceOver.
enum SavedContactCommand: CaseIterable {
    /// Opens the chat.
    case message
    /// Copies the full address.
    case copyAddress
    /// Asks before the contact is removed.
    case remove

    /// The commands of a contact, in order. A blocked one offers no message.
    static func menu(isBlocked: Bool) -> [SavedContactCommand] {
        allCases.filter { !isBlocked || $0 != .message }
    }

    /// The words of the command.
    var title: String {
        switch self {
        case .message: "Message"
        case .copyAddress: SavedContactText.copyAddress
        case .remove: SavedContactText.remove
        }
    }

    /// The symbol of the command.
    var systemImage: String {
        switch self {
        case .message: "text.bubble"
        case .copyAddress: "doc.on.doc"
        case .remove: "person.badge.minus"
        }
    }

    /// Whether the command is red and stands apart at the end.
    var isDestructive: Bool { self == .remove }
}

/// The red row that ends the actions of a saved contact's details.
struct RemoveContactRow: View {
    /// The name of the contact, for VoiceOver.
    let name: String
    /// Opens the question.
    let ask: () -> Void

    @Environment(\.isContactPane) private var isPane

    /// The symbol and the words.
    var body: some View {
        Button(action: ask) {
            HStack(spacing: isPane ? 10 : 14) {
                Image(systemName: SavedContactCommand.remove.systemImage)
                    .font(isPane ? .body : .title3)
                    .frame(width: isPane ? 22 : 28)
                    .accessibilityHidden(true)
                Text(SavedContactText.remove)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(MagHopTone.badText)
            .padding(.horizontal, isPane ? 12 : 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + (isPane ? 2 : 12), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(name) from Contacts")
    }
}

/// A short confirmation in a capsule, such as "Eli Brooks removed from Contacts".
struct ContactNotice: Equatable, Identifiable {
    /// Tells two notices with the same words apart.
    let id = UUID()
    /// The words shown and spoken.
    let text: String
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

    /// The safe answer. Its role alone makes it the one of Escape; as the default action it would get
    /// a fill on which the theme's text cannot be read.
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
                        capsule(notice.text)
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

    /// The check mark and the words, in the ink of the theme.
    private func capsule(_ text: String) -> some View {
        let palette = theme.palette(for: scheme)
        return HStack(spacing: 8) {
            Image(systemName: "checkmark").fontWeight(.semibold)
            Text(text)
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
