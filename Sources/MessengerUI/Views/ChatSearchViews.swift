// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Search in chat (RM-088, `mvp-voice-transcript-search`): the field with Cancel and the
/// results of this conversation's messages and saved voice transcripts, hidden ones included.
/// Local to this identity and chat; Chats search never sees transcripts.
struct ChatSearchPanel: View {
    @Bindable var model: MessengerModel
    let destination: Data
    /// The words typed, kept while a result is open.
    @Binding var query: String
    /// Changes when the field must take the keyboard again (Command-F while search is open).
    var focusRequest = 0
    /// Opens a result.
    let select: (ChatSearchMatch) -> Void
    /// Cancel: closes search.
    let cancel: () -> Void
    /// Escape on a hardware keyboard: closes search and gives the keyboard back to the
    /// composer. Set on iPad only; nil leaves Escape to the system.
    var escape: (() -> Void)?
    @FocusState private var fieldFocused: Bool
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// The field, then the hint, the results or No results.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        let controller = model.voiceTranscription
        let messages = model.messages(with: destination)
        let matches = ChatSearch.matches(query, in: messages) { message in
            _ = controller.revision
            return controller.store.transcript(of: message)
        }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Search in chat", text: $query)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .background(MagHopSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(colors.hairline))
                    .accessibilityLabel("Search in chat")
                    // Escape closes Find and gives the keyboard back to Message (audit 09); on
                    // iPad `escape` does both.
                    .onKeyPress(.escape) {
                        (escape ?? cancel)()
                        return .handled
                    }
                Button("Cancel", action: cancel)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: MagHopStyle.minimumTarget)
            }
            .conversationMargins()
            .padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Search messages and voice transcripts in this chat.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            #if os(macOS)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .conversationMargins()
                            #else
                            .padding(.horizontal, 20)
                            #endif
                            .padding(.top, 12)
                    } else if matches.isEmpty {
                        EmptyStateView(systemImage: "magnifyingglass", title: "No results", message: "Try another word from the conversation.")
                            .padding(.top, 40)
                            .frame(maxWidth: .infinity)
                    } else {
                        RowGroup {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                                if index > 0 { Divider().padding(.leading, 16) }
                                Button {
                                    select(match)
                                } label: {
                                    ChatSearchRow(match: match, author: match.isOutgoing ? "You" : model.titleName(destination))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .conversationMargins()
                        .padding(.top, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .onAppear { fieldFocused = true }
        .onChange(of: focusRequest) {
            fieldFocused = true
        }
        .onKeyPress(.escape) {
            guard let escape else { return .ignored }
            escape()
            return .handled
        }
    }
}

/// One result: "Luca · 09:37 · Transcript" and the excerpt with the words highlighted.
private struct ChatSearchRow: View {
    let match: ChatSearchMatch
    let author: String

    /// The title, the excerpt and the chevron.
    var body: some View {
        let source = match.source == .transcript ? " · Transcript" : ""
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(author) · \(Formatting.messageTime(match.date, now: Date()))\(source)")
                    .font(.subheadline.weight(.semibold))
                Text(highlighted)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the message")
    }

    /// The excerpt with the match on a highlight.
    private var highlighted: AttributedString {
        SearchHighlight.attributed(match.excerpt, highlight: match.highlight)
    }
}

/// The highlight of the matched words in a search excerpt, shared by Search in chat and Chats
/// search in message text.
enum SearchHighlight {
    /// `excerpt` with the words at `highlight` on the yellow search highlight, in black, and
    /// emphasised when `emphasises` is set.
    static func attributed(_ excerpt: String, highlight: Range<String.Index>?, emphasises: Bool = false) -> AttributedString {
        var text = AttributedString(excerpt)
        guard let highlight else { return text }
        let lower = excerpt.distance(from: excerpt.startIndex, to: highlight.lowerBound)
        let length = excerpt.distance(from: highlight.lowerBound, to: highlight.upperBound)
        let start = text.index(text.startIndex, offsetByCharacters: lower)
        let end = text.index(start, offsetByCharacters: length)
        text[start ..< end].backgroundColor = Color(red: 1, green: 0.87, blue: 0.4)
        text[start ..< end].foregroundColor = Color.black
        if emphasises {
            text[start ..< end].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    /// `content` with every match of `query` in bold black on the yellow search highlight,
    /// links and other attributes kept.
    static func marking(_ query: String, in content: AttributedString) -> AttributedString {
        let plain = String(content.characters)
        var text = content
        for range in ChatSearch.ranges(of: query, in: plain) {
            let lower = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let start = text.index(text.startIndex, offsetByCharacters: lower)
            let end = text.index(start, offsetByCharacters: length)
            text[start ..< end].backgroundColor = Color(red: 1, green: 0.87, blue: 0.4)
            text[start ..< end].foregroundColor = Color.black
            text[start ..< end].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

/// The bar above an opened result: Search results returns to the list, Done ends search and
/// restores the note's saved visibility.
struct ChatSearchResultBar: View {
    let back: () -> Void
    let done: () -> Void
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// The two actions.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        HStack {
            Button("Search results", action: back)
            Spacer()
            Button("Done", action: done)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(colors.accent)
        .buttonStyle(.plain)
        .frame(minHeight: MagHopStyle.minimumTarget)
        #if os(macOS)
        .conversationMargins()
        #else
        .padding(.horizontal, 18)
        #endif
        .background(MagHopSurface.background)
        .overlay(alignment: .bottom) { Divider() }
    }
}
