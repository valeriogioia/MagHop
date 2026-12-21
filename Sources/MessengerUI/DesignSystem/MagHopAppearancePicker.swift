// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Appearance (`mvp-appearance` board), ported from the kit's
/// `MagHopAppearancePicker`: Theme (Pop, then Glass), then Color Scheme (System, Light, Dark).
///
/// Both controls apply on tap, without Save. The previews use sample text only, never a real
/// conversation, and show both themes in the active color scheme. VoiceOver reads the two
/// headings and each option once with its selected state; the sample bubbles and the check
/// glyph are hidden. At accessibility sizes the options become full-width rows and the extra
/// sample thread is omitted. Targets stay at least 44 pt. Nothing animates, so Reduce Motion
/// needs no special case.
struct MagHopAppearancePicker: View {
    @MagHopAppearanceStorage private var preferences
    @Environment(\.magHopTheme) private var activeTheme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The two groups and, at standard sizes, the sample thread.
    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 12) {
            heading("Theme")
            layout {
                ForEach(MagHopTheme.allCases, id: \.self) { candidate in
                    option(candidate)
                }
            }
            heading("Color Scheme")
                .padding(.top, 8)
            MagHopSegmentedControl(
                label: "Color Scheme",
                options: AppearancePreferences.ColorSchemeChoice.allCases,
                title: \.title,
                selection: Binding(
                    get: { preferences.colorScheme },
                    set: { preferences.colorScheme = $0 }
                )
            )
            Text("System follows your device’s appearance.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !large {
                Divider()
                    .padding(.vertical, 8)
                sample(MagHopTheme(preferences.theme), compact: false)
            }
        }
    }

    /// A group heading.
    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.subheadline.bold())
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// Use a single accessibility element for each choice and exclude decorative text.
    private func option(_ candidate: MagHopTheme) -> some View {
        let selected = MagHopTheme(preferences.theme) == candidate
        let colors = activeTheme.palette(for: scheme)
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 0))
        return Button {
            preferences.theme = candidate.preference
        } label: {
            layout {
                sample(candidate)
                    .font(.system(size: 14))
                    .padding(10)
                    .frame(maxWidth: large ? 110 : .infinity)
                    .background(sampleCanvas(candidate), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack {
                    Text(candidate.title)
                        .font(large ? .title2.bold() : .headline)
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? colors.accent : .secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            .padding(6)
            .frame(minHeight: MagHopStyle.minimumTarget)
            .foregroundStyle(colors.ink)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? colors.accent : Color.secondary.opacity(0.45), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(candidate.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// The background of a theme's preview: Pop's flat canvas, Glass's cool gradient.
    private func sampleCanvas(_ candidate: MagHopTheme) -> AnyShapeStyle {
        guard candidate == .glass else {
            return AnyShapeStyle(candidate.palette(for: scheme).canvas)
        }
        let stops: [Color] = scheme == .dark
            ? [MagHopPalette.color(0x233753), MagHopPalette.color(0x10151D)]
            : [MagHopPalette.color(0xF6F9FF), MagHopPalette.color(0xDFEAFA)]
        return AnyShapeStyle(LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// Show the same conversation in both previews without using private data.
    private func sample(_ candidate: MagHopTheme, compact: Bool = true) -> some View {
        let colors = candidate.palette(for: scheme)
        let incoming = UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 4, bottomTrailingRadius: 16, topTrailingRadius: 16,
            style: .continuous
        )
        let outgoing = UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16,
            style: .continuous
        )
        return VStack(spacing: 8) {
            Text(compact ? "Hello." : "How far are you from the lake?")
                .padding(.horizontal, compact ? 10 : 13).padding(.vertical, compact ? 6 : 9)
                .foregroundStyle(colors.ink)
                .background(colors.incoming, in: incoming)
                .overlay(incoming.strokeBorder(colors.edge))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(compact ? "Hey!" : "About ten minutes.")
                .fontWeight(compact ? .semibold : .regular)
                .padding(.horizontal, compact ? 10 : 13).padding(.vertical, compact ? 6 : 9)
                .foregroundStyle(colors.outgoingText)
                .background(colors.outgoing, in: outgoing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityHidden(true)
    }
}

/// A segmented control drawn in the theme's colors: Pop fills the selected segment with
/// cobalt, Glass with a white (Dark: raised) pill in the accent. At accessibility sizes the
/// segments stack as full-width rows. Each segment is one VoiceOver button with its selected
/// state; every segment is at least 44 pt tall. With `sizesToLabels` each segment's width
/// follows its label, on one line, and the segments stack when the labels don't fit side by side
/// (the Shared in chat selector, `sc-tabs`).
struct MagHopSegmentedControl<Option: Hashable>: View {
    /// What the control chooses, read by VoiceOver.
    let label: LocalizedStringKey
    /// The options, in order.
    let options: [Option]
    /// The name of an option.
    let title: KeyPath<Option, String>
    @Binding var selection: Option
    /// Whether segments share the width in proportion to their labels instead of equally.
    var sizesToLabels = false

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The track with one button per option.
    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(spacing: 2))
            : sizesToLabels ? AnyLayout(ProportionalHStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        let radius: CGFloat = large ? 24 : 26
        Group {
            if sizesToLabels && !large {
                // Labels stay on one line; when they don't fit side by side, the choices stack.
                ViewThatFits(in: .horizontal) {
                    ProportionalHStackLayout(spacing: 2) {
                        ForEach(options, id: \.self) { option in
                            segment(option, large: false)
                        }
                    }
                    VStackLayout(spacing: 2) {
                        ForEach(options, id: \.self) { option in
                            segment(option, large: false, stacked: true)
                        }
                    }
                }
            } else {
                layout {
                    ForEach(options, id: \.self) { option in
                        segment(option, large: large)
                    }
                }
            }
        }
        .padding(3)
        .background(trackFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }

    /// One option; `stacked` is a full-width row of the stacked fallback of `sizesToLabels`.
    private func segment(_ option: Option, large: Bool, stacked: Bool = false) -> some View {
        let selected = option == selection
        let palette = theme.palette(for: scheme)
        let pop = theme == .pop
        return Button {
            selection = option
        } label: {
            Text(option[keyPath: title])
                .font(large ? .title2 : .body)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? (pop ? palette.filterSelectedText : palette.accent) : palette.ink)
                .multilineTextAlignment(.center)
                .lineLimit(sizesToLabels && !large && !stacked ? 1 : nil)
                .fixedSize(horizontal: sizesToLabels && !large && !stacked, vertical: false)
                .padding(.horizontal, sizesToLabels && !large ? 8 : 0)
                .frame(minWidth: sizesToLabels ? MagHopStyle.minimumTarget : nil, maxWidth: .infinity,
                       minHeight: large || stacked ? 52 : MagHopStyle.minimumTarget)
                .background {
                    if selected {
                        Capsule()
                            .fill(pop ? palette.filterSelected : palette.surface)
                            .overlay {
                                Capsule().strokeBorder(pop ? Color.clear : palette.accent, lineWidth: 1)
                            }
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// The track behind the segments.
    private var trackFill: Color {
        theme == .pop ? theme.palette(for: scheme).fill : Color.secondary.opacity(0.14)
    }
}

/// Settings → Appearance: the large title and the picker on the theme's canvas.
struct AppearanceSettingsView: View {
    /// The title and the two groups.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                Text("Appearance")
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                MagHopAppearancePicker()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .magHopCanvas()
        .magHopNavigationTitle()
    }
}

/// A row that gives each child its ideal width, then shares the space left over (or the
/// shortfall) in proportion to those widths, so longer labels get wider segments.
struct ProportionalHStackLayout: Layout {
    /// The gap between children.
    var spacing: CGFloat = 0

    /// The proposed width (or the ideal widths) and the tallest child.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let idealWidth = ideals.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, subviews.count - 1))
        let height = ideals.map(\.height).max() ?? 0
        // Never narrower than the labels, so `ViewThatFits` can tell when they don't fit.
        return CGSize(width: max(idealWidth, proposal.width ?? idealWidth), height: height)
    }

    /// Places the children left to right at their proportional widths.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
        let total = ideals.reduce(0, +)
        let available = max(0, bounds.width - spacing * CGFloat(max(0, subviews.count - 1)))
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            let width = total > 0 ? available * ideals[index] / total : available / CGFloat(max(1, subviews.count))
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
