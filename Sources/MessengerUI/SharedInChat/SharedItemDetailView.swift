// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// One item of Shared in chat (`mvp-shared-chat-*`, `mvp-shared-files-*`): the fitted photo with
/// previous and next, the file details with the file preview rule, the voice note with its
/// player, or the link review with Copy link and Open link. Each ends with Show in chat, which
/// opens the original message by its id.
struct SharedItemDetailView: View {
    let model: MessengerModel
    let destination: Data
    /// Opens the conversation at a message, keeping this screen below.
    let showInChat: (UUID) -> Void

    @State private var collection: SharedCollection?
    @State private var current: SharedItemID
    @State private var viewing: (message: StoredMessage, attachment: StoredAttachment)?
    @State private var notice: String?
    @Environment(\.openURL) private var openURL

    /// Creates the details of `item`.
    init(model: MessengerModel, destination: Data, item: SharedItemID, showInChat: @escaping (UUID) -> Void) {
        self.model = model
        self.destination = destination
        self.showInChat = showInChat
        _current = State(initialValue: item)
    }

    /// The contact's name as the chat shows it.
    private var name: String {
        model.titleName(destination)
    }

    /// The item, or a placeholder while loading or once it is gone.
    var body: some View {
        Group {
            if let item = collection?.item(current) {
                content(item)
                    .navigationTitle(item.isVideo ? "File details" : Self.title(item.category))
                    .navigationSubtitle(SharedText.meta(item, name: name))
            } else if collection != nil {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle", title: "Item unavailable",
                    message: "This item is no longer in this chat."
                )
                .frame(maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .background(MagHopSurface.background.ignoresSafeArea())
        .sharedCollection($collection, model: model, destination: destination)
        // A file playing in Files keeps playing here; leaving the details stops it.
        .onAppear { SharedPlaybackScope.enter() }
        .onDisappear {
            // Not while the photo viewer covers the screen.
            if viewing == nil {
                VoiceNotePlayer.shared.stop()
            }
            SharedPlaybackScope.leave()
        }
        .overlay(alignment: .bottom) {
            if let notice {
                Label(notice, systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 120)
                    .transition(.opacity)
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            if let viewing {
                PhotoViewer(model: model, message: viewing.message, attachment: viewing.attachment)
            }
        }
        #else
        .sheet(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            if let viewing {
                PhotoViewer(model: model, message: viewing.message, attachment: viewing.attachment)
            }
        }
        #endif
    }

    /// The screen title of a category's item.
    static func title(_ category: SharedCategory) -> String {
        switch category {
        case .media: return "Photo"
        case .files: return "File details"
        case .voiceNotes: return "Voice note"
        case .links: return "Link details"
        }
    }

    /// The message of `item`, if it is still stored.
    private func message(of item: SharedItem) -> StoredMessage? {
        model.messages(with: destination).first { $0.id == item.id.messageID }
    }

    /// The stage of an item and its actions.
    @ViewBuilder
    private func content(_ item: SharedItem) -> some View {
        switch item.category {
        case .files:
            if let attachment = item.attachment, let message = message(of: item) {
                SharedFileDetails(model: model, message: message, attachment: attachment) {
                    VoiceNotePlayer.shared.stop()
                    showInChat(item.id.messageID)
                }
                .id(attachment.id)
            }
        case .media where item.isVideo:
            // A playable video opens the player instead; this is one that is missing here or that
            // this device cannot play.
            if let attachment = item.attachment, let message = message(of: item) {
                SharedVideoDetails(model: model, message: message, attachment: attachment) {
                    showInChat(item.id.messageID)
                }
            }
        case .media:
            photo(item)
        case .voiceNotes:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    RowGroup {
                        SharedVoicePlayer(model: model, destination: destination, item: item)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    if !item.caption.isEmpty {
                        Text(item.caption)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 17)
                .padding(.top, 24)
            }
            .safeAreaInset(edge: .bottom) { footer(item) }
        case .links:
            link(item)
        }
    }

    /// The fitted photo, its caption, and previous and next.
    private func photo(_ item: SharedItem) -> some View {
        let photos = collection?.items(in: .media).filter { !$0.isVideo } ?? []
        let position = photos.firstIndex { $0.id == item.id } ?? 0
        return VStack(spacing: 12) {
            Spacer(minLength: 0)
            Button {
                if let attachment = item.attachment, item.isAvailable, attachment.usability == .ready, let message = message(of: item) {
                    viewing = (message, attachment)
                }
            } label: {
                SharedFittedPhoto(model: model, destination: destination, item: item)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photo, \(SharedText.spokenMeta(item, name: name))")
            .accessibilityHint("Opens the photo")
            if !item.caption.isEmpty {
                Text(item.caption)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 17)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                HStack {
                    stepButton(systemImage: "chevron.left", label: "Previous photo", target: position > 0 ? photos[position - 1] : nil)
                    Spacer()
                    Text("\(position + 1) of \(photos.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    stepButton(
                        systemImage: "chevron.right", label: "Next photo",
                        target: position + 1 < photos.count ? photos[position + 1] : nil
                    )
                }
                .padding(.horizontal, 17)
                footer(item)
            }
        }
        .onKeyPress(.leftArrow) {
            guard position > 0 else { return .ignored }
            current = photos[position - 1].id
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard position + 1 < photos.count else { return .ignored }
            current = photos[position + 1].id
            return .handled
        }
    }

    /// A round previous or next control, disabled at the ends.
    private func stepButton(systemImage: String, label: String, target: SharedItem?) -> some View {
        Button {
            if let target { current = target.id }
        } label: {
            Image(systemName: systemImage)
                .font(.headline)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopSurface.group, in: Circle())
                .overlay { Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target == nil ? 0.36 : 1)
        .accessibilityLabel(label)
    }

    /// The review of a link before it leaves MagHop.
    private func link(_ item: SharedItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RowGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        SharedTile(systemImage: "link", size: 48)
                        Text(item.title)
                            .font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let url = item.url {
                            Text(verbatim: url.absoluteString)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !item.caption.isEmpty {
                    Text(item.caption)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Check the address before opening this link in your browser.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 17)
            .padding(.top, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                ViewThatFits {
                    HStack(spacing: 10) { linkActions(item) }
                    VStack(spacing: 10) { linkActions(item) }
                }
                .padding(.horizontal, 17)
                footer(item)
            }
        }
    }

    /// Copy link and Open link.
    @ViewBuilder
    private func linkActions(_ item: SharedItem) -> some View {
        outlinedButton("Copy link", systemImage: "doc.on.doc") {
            guard let url = item.url else { return }
            copy(url.absoluteString)
        }
        outlinedButton("Open link", systemImage: "arrow.up.right.square") {
            // Only validated web addresses leave MagHop, and only on this explicit tap.
            guard let url = item.url, MessageLinks.isAllowed(url),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
            openURL(url)
        }
    }

    /// A full-width outlined action of the link review.
    private func outlinedButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
                .background(MagHopSurface.group, in: Capsule())
                .overlay { Capsule().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MagHopThemedStyle.accent)
    }

    /// Show in chat, at the bottom of every item.
    private func footer(_ item: SharedItem) -> some View {
        MagHopPrimaryButton(title: "Show in chat", systemImage: "bubble.left") {
            VoiceNotePlayer.shared.stop()
            showInChat(item.id.messageID)
        }
        .accessibilityHint("Opens the original message in the chat")
        .padding(.horizontal, 17)
        .padding(.bottom, 8)
    }

    /// Copies `text` and confirms it once written.
    private func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        let copied = UIPasteboard.general.string == text
        #else
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(text, forType: .string)
        #endif
        show(copied ? "Link copied" : "Couldn’t copy link.")
    }

    /// Shows a short confirmation and announces it once.
    private func show(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
        withAnimation { notice = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            withAnimation { notice = nil }
        }
    }
}

/// A shared photo fitted whole inside the available space, decoded off the main thread.
struct SharedFittedPhoto: View {
    let model: MessengerModel
    let destination: Data
    let item: SharedItem
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    /// The whole photo at fit, or a quiet frame.
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(MagHopThemedStyle.infoFill)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay {
                        if !item.isAvailable || item.attachment?.usability != .ready {
                            Label("Photo unavailable", systemImage: "photo.badge.exclamationmark")
                                .foregroundStyle(.secondary)
                        }
                    }
            }
        }
        .padding(.horizontal, 17)
        .task(id: item.id) { await load() }
    }

    /// The photo's width over its height, 4:3 when unknown.
    private var aspectRatio: CGFloat {
        guard let geometry = item.attachment?.geometry, geometry.pixelHeight > 0 else { return 4 / 3 }
        return CGFloat(geometry.pixelWidth) / CGFloat(geometry.pixelHeight)
    }

    /// Decodes a screen-sized copy.
    private func load() async {
        image = nil
        guard item.isAvailable, let attachment = item.attachment, attachment.usability == .ready,
              let message = model.messages(with: destination).first(where: { $0.id == item.id.messageID }),
              let url = model.attachmentURL(attachment, of: message),
              let decoded = await PhotoDecoder.decode(url, maxPixelSize: 2048), !Task.isCancelled else { return }
        image = decoded.image
    }
}
