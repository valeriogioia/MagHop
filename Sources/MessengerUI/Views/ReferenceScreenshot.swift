// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore

/// The reply and reaction states that `--screen` opens with the mock engine, for screenshots
/// (RM-081 and RM-076). Each one adds Maya Chen's conversation (`DemoReferences`) to the demo
/// network and opens it.
enum ReferenceScreenshot: String, CaseIterable {
    /// The reply strip above the composer, replying to Maya's first message with a draft
    /// (`mvp-replies`, second screen).
    case replyStrip = "reply-strip"
    /// Reply bubbles with their quotes, each way (`mvp-replies`, last screen).
    case replyQuote = "reply-quote"
    /// The message menu of Maya's pier message with the quick reaction bar, our 👍 selected
    /// (`mvp-reactions`, last screen).
    case reactionBar = "reaction-bar"
    /// The conversation with its chips: Maya's ❤️, ❤️ and 👍 side by side, 👍 with 2
    /// (`mvp-reactions`, third screen).
    case reactionChips = "reaction-chips"
    /// The Reactions sheet of the pier message (`mvp-reactions`, fourth screen).
    case reactionsSheet = "reactions-sheet"
    /// Couldn’t send 🙏 with Try again under Maya's first message (`mvp-reaction-states`,
    /// second screen).
    case reactionFailed = "reaction-failed"
    /// The conversation with a photo from Maya at the end, which we reacted to with ❤️, after the
    /// replies and reactions (App Store screenshots, RM-069).
    case referencePhoto = "reference-photo"

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = ReferenceScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    #if DEBUG
    /// Adds Maya's conversation to a mock store, once.
    func seed(_ store: MessengerStore, own: Data, now: Date) {
        DemoReferences.seed(store, own: own, now: now, failedReaction: self == .reactionFailed)
        if self == .referencePhoto {
            DemoReferences.seedPhotoReaction(store, own: own, now: now)
        }
    }

    /// The text of the message whose menu or Reactions sheet opens at launch, if any.
    var opensOn: String? {
        switch self {
        case .reactionBar, .reactionsSheet: return DemoReferences.Text.pier
        default: return nil
        }
    }

    /// Applies the launch state to the model before the conversation opens: the draft and the
    /// reply target of the reply strip, or Maya's photo.
    @MainActor
    func prepare(_ model: MessengerModel) {
        let maya = DemoReferences.maya
        switch self {
        case .replyStrip:
            if let original = model.messages(with: maya).first(where: { $0.text == DemoReferences.Text.coffee }) {
                model.setReplyTarget(original.id, in: maya)
            }
            model.setDraft(DemoReferences.Text.draft, for: maya)
        case .referencePhoto:
            model.handle(.received(DemoReferences.photoMessage(now: Date())))
            // Read already, so the chat opens without an unread divider above the photo.
            model.openConversation(with: maya)
            model.closeConversation(with: maya)
        case .replyQuote, .reactionBar, .reactionChips, .reactionsSheet, .reactionFailed:
            break
        }
    }
    #else
    /// The text of the message whose menu or Reactions sheet opens at launch: none in release
    /// builds, which carry no demo conversation.
    var opensOn: String? { nil }
    #endif
}
