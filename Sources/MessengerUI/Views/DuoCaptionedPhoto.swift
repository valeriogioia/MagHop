// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The measures of a photo beside its caption (design/duo, Seated · Typing): while the composer
/// stands above the fold, a small photo leaves room for the messages around it.
enum DuoCaptionedPhoto {
    /// The size of the photo, which fills it.
    static let size = CGSize(width: 84, height: 58)
    /// The space between the photo and the caption.
    static let spacing: CGFloat = 12
    /// The insets of both in the bubble.
    static let insets = EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 24)
}

extension EnvironmentValues {
    /// Whether messages with one photo and a caption show them side by side: in the thread of a
    /// seated iPhone Duo with the composer above the fold; false everywhere else.
    @Entry var showsPhotosBesideCaptions = false
    /// Whether the photo here is the small one beside its caption.
    @Entry var isPhotoBesideCaption = false
}
