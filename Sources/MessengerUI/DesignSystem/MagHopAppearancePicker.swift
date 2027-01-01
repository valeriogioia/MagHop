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
    /// Whether the sample thread follows the controls.
    var showsSample = true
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
            if !large, showsSample {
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
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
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
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The title and the two groups: the Mac Settings pane's own picker inside that window.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                Text("Appearance")
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if settingsPane {
                    MacAppearancePicker()
                } else {
                    MagHopAppearancePicker()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(20, top: 8)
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

/// Settings → Appearance in the Mac Settings window (`appearance` board, review 12): two
/// miniature Mac windows with sidebar, toolbar and chat, so the themes differ at a glance; a
/// compact system segmented control for the color scheme; and one contained sample thread in
/// the active theme. Theme and scheme stay independent and apply at once. VoiceOver reads each
/// theme once with its selected state; the miniatures and the sample are hidden.
struct MacAppearancePicker: View {
    @MagHopAppearanceStorage private var preferences
    @Environment(\.magHopTheme) private var activeTheme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The two groups and the sample.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "Theme")
            layout {
                ForEach(MagHopTheme.allCases, id: \.self) { candidate in
                    choice(candidate)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
            SectionTitle(text: "Color Scheme")
                .padding(.top, 19)
                .padding(.bottom, 8)
            Picker("Color Scheme", selection: Binding(
                get: { preferences.colorScheme },
                set: { preferences.colorScheme = $0 }
            )) {
                ForEach(AppearancePreferences.ColorSchemeChoice.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            Text("System follows your device’s appearance.")
                .magHopSettingsNote()
                .padding(.top, 7)
            sample
                .padding(.top, 17)
        }
    }

    /// One theme: its miniature window, then the name and the selection mark.
    private func choice(_ candidate: MagHopTheme) -> some View {
        let selected = MagHopTheme(preferences.theme) == candidate
        let accent = activeTheme.palette(for: scheme).accent
        return Button {
            preferences.theme = candidate.preference
        } label: {
            VStack(spacing: 11) {
                MacThemeMiniature(theme: candidate, dark: scheme == .dark)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(selected ? accent : Color.clear, lineWidth: 2.5)
                            .padding(-4.5)
                    }
                HStack(spacing: 6) {
                    Text(candidate.title)
                        .font(.system(size: 13, weight: .semibold))
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(selected ? accent : Color.secondary.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(4.5)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(candidate.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// One sample thread in the active theme, on a soft contained surface (`.pref-live`).
    private var sample: some View {
        let colors = activeTheme.palette(for: scheme)
        let incoming = UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 4, bottomTrailingRadius: 16, topTrailingRadius: 16,
            style: .continuous
        )
        let outgoing = UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16,
            style: .continuous
        )
        return VStack(spacing: 9) {
            Text("How far are you from the lake?")
                .padding(.horizontal, 13).padding(.vertical, 8)
                .foregroundStyle(colors.ink)
                .background(colors.incoming, in: incoming)
                .overlay(incoming.strokeBorder(colors.edge))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("About ten minutes.")
                .padding(.horizontal, 13).padding(.vertical, 8)
                .foregroundStyle(colors.outgoingText)
                .background(colors.outgoing, in: outgoing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 19)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A miniature Mac window in one theme and scheme (design/macos/prefs.css `.pref-art`): the
/// window controls and three chat rows in the sidebar, the toolbar, two incoming bubbles and
/// one outgoing bubble, and the composer. Decorative: it shows no text.
struct MacThemeMiniature: View {
    let theme: MagHopTheme
    let dark: Bool

    /// The window drawn at a 1.96 aspect ratio.
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let listWidth = width * 0.32
            let threadWidth = width - listWidth
            let rowHeight = height * 0.21
            ZStack(alignment: .topLeading) {
                canvas
                // The sidebar: window controls and three chat rows, the first selected.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: listWidth * 0.04) {
                        ForEach([UInt32(0xF86662), 0xFFC43D, 0x32C76C], id: \.self) { color in
                            Circle().fill(MagHopPalette.color(color)).frame(width: height * 0.045)
                        }
                    }
                    .padding(.leading, listWidth * 0.06)
                    .frame(height: rowHeight)
                    ForEach(Array([UInt32(0xFFBB8E), 0xA7DFCA, 0xBDACF5].enumerated()), id: \.offset) { index, color in
                        HStack(spacing: listWidth * 0.08) {
                            Circle().fill(MagHopPalette.color(color)).frame(width: rowHeight * 0.6)
                            VStack(alignment: .leading, spacing: rowHeight * 0.1) {
                                Capsule().fill(Self.edge).frame(height: rowHeight * 0.15)
                                Capsule().fill(Self.fade).frame(height: rowHeight * 0.15)
                            }
                            .frame(width: listWidth * 0.45)
                        }
                        .padding(.horizontal, listWidth * 0.05)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                        .background(index == 0 ? MagHopStyle.accent.opacity(0.15) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                .padding(.horizontal, listWidth * 0.06)
                .frame(width: listWidth, height: height, alignment: .top)
                .background(colors.side)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Self.edge).frame(width: 1)
                }
                // The thread: toolbar, bubbles and composer.
                ZStack(alignment: .topLeading) {
                    HStack {
                        Circle().fill(MagHopPalette.color(0xFFBB8E)).frame(width: threadWidth * 0.09)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, threadWidth * 0.07)
                    .frame(width: threadWidth, height: rowHeight)
                    .background(colors.bar)
                    bubble(colors.incoming, x: 0.07, y: 0.30, width: 0.42, threadWidth: threadWidth, height: height)
                    bubble(colors.sent, x: 1 - 0.07 - 0.53, y: 0.47, width: 0.53, threadWidth: threadWidth, height: height)
                    bubble(colors.incoming, x: 0.07, y: 0.64, width: 0.31, threadWidth: threadWidth, height: height)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(colors.side)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Self.edge, lineWidth: 0.6)
                        }
                        .frame(width: threadWidth * 0.86, height: height * 0.10)
                        .offset(x: threadWidth * 0.07, y: height * 0.85)
                }
                .frame(width: threadWidth, height: height, alignment: .topLeading)
                .offset(x: listWidth)
            }
        }
        .aspectRatio(1.96, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Self.edge, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    /// The hairline edge (13% ink) and the faint fill (6% ink) of the reference.
    private static let edge = Color.primary.opacity(0.13)
    private static let fade = Color.primary.opacity(0.06)

    /// One message bubble at a fraction of the thread's width and the window's height.
    private func bubble(_ fill: Color, x: CGFloat, y: CGFloat, width: CGFloat, threadWidth: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(fill)
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Self.edge, lineWidth: 0.75)
            }
            .frame(width: threadWidth * width, height: height * 0.13)
            .offset(x: threadWidth * x, y: height * y)
    }

    /// The window's canvas: Pop's flat color, Glass's cool gradient.
    @ViewBuilder
    private var canvas: some View {
        let color = MagHopPalette.color
        switch (theme, dark) {
        case (.pop, false):
            color(0xFAF9F4)
        case (.pop, true):
            color(0x18191F)
        case (.glass, false):
            LinearGradient(colors: [color(0xE1EFFF), color(0xF4F7FC)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case (.glass, true):
            LinearGradient(colors: [color(0x17263B), color(0x101620)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// The miniature's colors in this theme and scheme (`--mini-*`).
    private var colors: (side: Color, bar: Color, sent: Color, incoming: Color) {
        let color = MagHopPalette.color
        switch (theme, dark) {
        case (.pop, false):
            return (.white, color(0x0A32E5), color(0xDDFF29), .white)
        case (.pop, true):
            return (color(0x24252C), color(0x0A32E5), color(0x0A32E5), color(0x2B2C33))
        case (.glass, false):
            return (Color.white.opacity(0.59), Color.white.opacity(0.6), color(0x145BBC), .white)
        case (.glass, true):
            return (color(0x26374B).opacity(0.59), color(0x203248).opacity(0.73), color(0x204D8E), color(0x293746))
        }
    }
}
