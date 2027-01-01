// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Privacy → Profile Photo, also opened from My profile (`mvp-profile-privacy-*`):
/// "Who can see my photo?" with My Contacts, Everyone and Nobody. The choice applies at once
/// for this identity and is independent of delivery receipts.
struct ProfilePhotoPrivacyView: View {
    @Bindable var model: MessengerModel

    /// The title, the three choices, and the notes under them.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Profile Photo")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Who can see my photo?")
                    RowGroup {
                        ForEach(Array(ProfilePhotoAudience.allCases.enumerated()), id: \.element) { index, audience in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            choice(audience)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Photos are exchanged privately. They stay out of public announcements and shared cards.")
                        if model.profilePhotoAudience == .nobody {
                            Text("People may still see a saved photo until their device receives the update.")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// One choice: its name, its explanation, and a trailing checkmark when selected. The whole
    /// row is one target of at least 44 points that reads its name, explanation and state.
    private func choice(_ audience: ProfilePhotoAudience) -> some View {
        let selected = model.profilePhotoAudience == audience
        return Button {
            model.setProfilePhotoAudience(audience)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(audience.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(audience.explanation)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .opacity(selected ? 1 : 0)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(audience.title)
        .accessibilityHint(audience.explanation)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The "Profile Photo" row with the current audience, in Privacy and My profile; it opens
/// Who can see my photo.
struct ProfilePhotoAudienceRow: View {
    let model: MessengerModel

    /// The symbol, the title, the value, and the chevron.
    var body: some View {
        NavigationLink(value: MainRoute.profilePhotoPrivacy) {
            CardRow(systemImage: "photo", title: "Profile Photo", showsChevron: true, value: model.profilePhotoAudience.title)
                .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile Photo")
        .accessibilityValue(model.profilePhotoAudience.title)
        .accessibilityAddTraits(.isButton)
    }
}
