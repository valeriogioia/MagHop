// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The picture at the top of a step of the guided setup. Decorative.
enum GuidedSetupArt: CaseIterable {
    /// The app's mark in the active theme, on Welcome.
    case mark
    case identity
    case connect
    case ready

    /// The image in the app's asset catalog, copied from `design/onboarding/Onboarding.xcassets`; nil for
    /// the mark, which the app draws.
    var imageName: String? {
        switch self {
        case .mark: nil
        case .identity: "OnboardingIdentity"
        case .connect: "OnboardingConnect"
        case .ready: "OnboardingReady"
        }
    }

    /// The size of the images, in points.
    static let size = CGSize(width: 220, height: 150)
}

/// The measures of a step, in points, from the boards (390 × 844).
enum GuidedSetupMetrics {
    /// The least height at which a picture is still shown.
    static let leastArtHeight: CGFloat = 72
    /// The room between the top of the page and the picture, and the least of it.
    static let artTop: CGFloat = 44
    static let leastArtTop: CGFloat = 8
    /// The room between the picture and the title.
    static let artGap: CGFloat = 21
    /// The room above the title where there is no picture.
    static let plainTop: CGFloat = 12

    /// The side inset of a page of the given width: 25 pt, less on a narrow screen.
    static func inset(width: CGFloat) -> CGFloat {
        width < 360 ? 20 : 25
    }

    /// The room for the picture and above it, once the words have theirs. The picture shrinks first, and
    /// goes where less than `leastArtHeight` is left: with the keyboard, on a small screen or with large
    /// text.
    ///
    /// - Parameters:
    ///   - room: The height of the page above the actions.
    ///   - text: The height of everything under the picture.
    ///   - wantedTop: The room above the picture when there is enough.
    /// - Returns: The room above and the height of the picture; nil without one.
    static func art(room: CGFloat, text: CGFloat, wantedTop: CGFloat = artTop) -> (top: CGFloat, height: CGFloat)? {
        let free = room - text - artGap
        let height = min(GuidedSetupArt.size.height, free - leastArtTop)
        guard height >= leastArtHeight else { return nil }
        return (min(wantedTop, max(leastArtTop, free - height)), height)
    }
}

/// A step of the guided setup (design/onboarding): a picture, a centered title and sentence, the content
/// with its leading edge, and the actions at the bottom. Everything above the actions scrolls.
struct GuidedSetupPage<Content: View>: View {
    /// An action at the bottom.
    struct Action {
        let title: LocalizedStringKey
        var isEnabled = true
        let run: () -> Void
    }

    let art: GuidedSetupArt
    let title: Text
    /// The size of the title: 36 pt on Welcome, 34 pt on the steps.
    var titleSize: CGFloat = 34
    /// The sentence, with the line break of its board, which only a page of that size keeps.
    let lead: String
    /// The room above the picture, less under a navigation bar.
    var artTop = GuidedSetupMetrics.artTop
    let primary: Action
    var secondary: Action?
    /// Where VoiceOver returns when the sheet of the quiet action closes.
    var secondaryFocus: AccessibilityFocusState<Bool>.Binding?
    @ViewBuilder let content: () -> Content

    /// The height of everything under the picture, and of the page above the actions.
    @ViewState private var textHeight: CGFloat = 0
    @ViewState private var room: CGFloat = .infinity
    @ViewState private var width: CGFloat = 390
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The scrolling page with the actions under it.
    var body: some View {
        let art = GuidedSetupMetrics.art(room: room, text: textHeight, wantedTop: artTop)
        let inset = GuidedSetupMetrics.inset(width: width)
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    if let art {
                        artwork(height: art.height)
                            .padding(.top, art.top)
                            .padding(.bottom, GuidedSetupMetrics.artGap)
                            .transition(.opacity)
                    }
                    words
                        .padding(.top, art == nil ? GuidedSetupMetrics.plainTop : 0)
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: art?.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                room = size.height
                width = size.width
            }
            actions
                .padding(.horizontal, inset)
                .padding(.top, 10)
                .padding(.bottom, secondary == nil || typeSize.isAccessibilitySize ? 14 : 4)
                .frame(maxWidth: 560)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .magHopCanvas()
    }

    /// The mark of the theme or the image, which a build without the app's catalog leaves out.
    @ViewBuilder
    private func artwork(height: CGFloat) -> some View {
        Group {
            if let name = art.imageName {
                #if canImport(UIKit)
                if UIImage(named: name) != nil {
                    Image(decorative: name).resizable().scaledToFit()
                } else {
                    Color.clear
                }
                #else
                Color.clear
                #endif
            } else {
                // The square of the mark is a little higher than the room of the picture.
                let side = height * (theme == .pop ? 155 : 170) / GuidedSetupArt.size.height
                MagHopMark().frame(width: side, height: side)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// The title, the sentence and the content, and at accessibility sizes the quiet action too, so that
    /// the actions in place leave the page its room.
    private var words: some View {
        VStack(spacing: 0) {
            title
                .font(.system(size: titleSize * scale, weight: theme.titleWeight))
                .tracking(-0.03 * titleSize)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(width < 360 || typeSize > .large ? plainLead : lead)
                .font(.system(size: 18 * scale))
                .lineSpacing(2)
                .foregroundStyle(palette.body)
                .frame(maxWidth: typeSize.isAccessibilitySize ? nil : 332)
                .padding(.top, 13)
                .accessibilityLabel(plainLead)
            content()
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 36)
            if typeSize.isAccessibilitySize { quietAction.padding(.top, 20) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 20)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
    }

    /// The sentence in one line.
    private var plainLead: String { lead.replacingOccurrences(of: "\n", with: " ") }

    /// The actions in place.
    private var actions: some View {
        VStack(spacing: 5) {
            MagHopPrimaryButton(title: primary.title, action: primary.run)
                .disabled(!primary.isEnabled)
            if !typeSize.isAccessibilitySize { quietAction }
        }
    }

    /// The quiet action, if any.
    @ViewBuilder
    private var quietAction: some View {
        if let secondary {
            let button = MagHopSecondaryButton(title: secondary.title, action: secondary.run)
                .disabled(!secondary.isEnabled)
                .opacity(secondary.isEnabled ? 1 : 0.5)
            if let secondaryFocus {
                button.accessibilityFocused(secondaryFocus)
            } else {
                button
            }
        }
    }

    /// The colors of the theme.
    private var palette: MagHopPalette { theme.palette(for: scheme) }
}

/// A symbol beside a heading and a sentence, read as one by VoiceOver: the two promises of Welcome, and
/// smaller the notes under the name and the server. The symbol stands above at accessibility sizes.
struct GuidedSetupPoint: View {
    /// The two places it has on the boards.
    enum Kind {
        case promise
        case note
    }

    let systemImage: String
    let title: String
    let text: String
    var kind = Kind.promise

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The symbol and the words.
    var body: some View {
        let palette = theme.palette(for: scheme)
        let isNote = kind == .note
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: isNote ? 10 : 15))
        layout {
            Image(systemName: systemImage)
                .font(.system(size: (isNote ? 16 : 25) * scale))
                .foregroundStyle(isNote ? AnyShapeStyle(palette.muted) : AnyShapeStyle(MagHopThemedStyle.accent))
                .frame(minWidth: isNote ? 20 : 34)
                .padding(.top, isNote ? 1 : 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: (isNote ? 15 : 17) * scale, weight: .semibold))
                    .foregroundStyle(isNote ? palette.body : palette.ink)
                Text(text)
                    .font(.system(size: (isNote ? 15 : 16) * scale))
                    .foregroundStyle(palette.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, isNote ? 8 : 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The card of the name field and of the server: 21 pt corners in Pop, 19 pt in Glass.
struct GuidedSetupCard: ViewModifier {
    /// The color of the outline; nil for the usual hairline.
    var outline: Color?
    var lineWidth: CGFloat = 1
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The content on the card.
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme == .pop ? 21 : MagHopStyle.groupRadius, style: .continuous)
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MagHopSurface.group, in: shape)
            .overlay { shape.strokeBorder(outline ?? theme.palette(for: scheme).hairline, lineWidth: lineWidth) }
            .contentShape(shape)
    }
}

/// A group of choices that each open something, in the rows of the design system.
struct GuidedSetupOptions: View {
    /// A choice.
    struct Option: Identifiable {
        let id: String
        let systemImage: String
        let title: String
        let detail: String
        let open: () -> Void
    }

    let options: [Option]
    /// Where VoiceOver returns when the sheet of a choice closes, by its `id`.
    var focus: AccessibilityFocusState<String?>.Binding?

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The rows.
    var body: some View {
        RowGroup {
            ForEach(options) { option in
                if option.id != options.first?.id { Divider().padding(.leading, 56) }
                if let focus {
                    row(option).accessibilityFocused(focus, equals: option.id)
                } else {
                    row(option)
                }
            }
        }
    }

    /// A choice; the whole row is its target. Its detail is a little darker than in a list, as on the
    /// boards: it says what the choice is for.
    private func row(_ option: Option) -> some View {
        Button(action: option.open) {
            CardRow(
                systemImage: option.systemImage, title: option.title, subtitle: option.detail, showsChevron: true,
                subtitleTint: theme.palette(for: scheme).muted
            )
            .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A sheet of the guided setup (design/onboarding/sheets.js): Close, the title, a sentence, the choices,
/// and a note under them. Its presentation has `guidedSetupSheetSize`.
struct GuidedSetupSheet: View {
    let title: String
    let intro: String
    let options: [GuidedSetupOptions.Option]
    var note: String?
    /// The measured height of the content.
    @Binding var height: CGFloat

    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    /// The sheet.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                closeButton
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, -6)
                Text(title)
                    .font(.system(size: titleSize, weight: theme.titleWeight))
                    .tracking(-0.7)
                    .foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(intro)
                    .font(.callout)
                    .foregroundStyle(palette.muted)
                    .padding(.top, 9)
                    .padding(.bottom, 20)
                GuidedSetupOptions(options: options)
                if let note {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(palette.muted)
                        .padding(.horizontal, 4)
                        .padding(.top, 14)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 14, leading: 22, bottom: 12, trailing: 22))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .magHopCanvas()
        .accessibilityAction(.escape) { dismiss() }
    }

    /// Close, in the corner.
    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.body)
                .frame(width: 34, height: 34)
                .background(palette.fill, in: Circle())
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    /// The colors of the theme.
    private var palette: MagHopPalette { theme.palette(for: scheme) }
}

extension View {
    /// The size of a sheet of the guided setup: as high as its content, or the whole height at
    /// accessibility sizes and for a screen opened inside it.
    func guidedSetupSheetSize(_ height: CGFloat, isExpanded: Bool = false) -> some View {
        modifier(GuidedSetupSheetSize(height: height, isExpanded: isExpanded))
    }
}

/// Sizes a sheet of the guided setup.
private struct GuidedSetupSheetSize: ViewModifier {
    let height: CGFloat
    let isExpanded: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The sheet with its one detent.
    func body(content: Content) -> some View {
        content
            .presentationDetents(isExpanded || typeSize.isAccessibilitySize ? [.large] : [.height(height)])
            .presentationDragIndicator(.hidden)
    }
}
