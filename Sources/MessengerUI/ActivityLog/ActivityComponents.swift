// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The symbols and colors of activity events: a category symbol for information, an amber
/// triangle for warnings and a muted red octagon for errors.
enum ActivityStyle {
    /// The symbol of a category, also used in the category menu.
    static func symbol(for category: ActivityCategory?) -> String {
        switch category {
        case nil: "waveform.path.ecg"
        case .connection: "wifi"
        case .announces: "dot.radiowaves.left.and.right"
        case .paths: "point.3.connected.trianglepath.dotted"
        case .messages: "text.bubble"
        case .inbox: "tray"
        case .links: "link"
        case .background: "moon"
        case .errors: "exclamationmark.octagon"
        }
    }

    /// The symbol of an event: its category's, or the severity's for problems.
    static func symbol(for event: ActivityEvent) -> String {
        switch event.severity {
        case .info: symbol(for: event.category)
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.octagon"
        }
    }

    /// The color of the severity label and symbol.
    static func color(for severity: ActivitySeverity) -> Color {
        switch severity {
        case .info: MagHopStyle.accent
        case .warning: MagHopTone.warningText
        case .error: MagHopTone.badText
        }
    }

    /// The color of the symbol, with the theme's accent for information (the original blue in
    /// Glass). Warnings and errors keep their semantic colors in every theme.
    static func symbolStyle(for severity: ActivitySeverity) -> AnyShapeStyle {
        severity == .info ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(color(for: severity))
    }

    /// The background of the symbol, with the theme's soft accent for information.
    static func fillStyle(for severity: ActivitySeverity) -> AnyShapeStyle {
        severity == .info ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(fill(for: severity))
    }

    /// The background of the symbol.
    static func fill(for severity: ActivitySeverity) -> Color {
        switch severity {
        case .info: MagHopTone.infoFill
        case .warning: MagHopTone.warningFill
        case .error: MagHopTone.badFill
        }
    }

    /// "Connection · Warning", "Error" for an error of the Errors category, and the category
    /// alone for information unless `showsInfo`.
    static func meta(of event: ActivityEvent, showsInfo: Bool = false) -> Text {
        let showsCategory = !(event.category == .errors && event.severity == .error)
        let showsSeverity = event.severity != .info || showsInfo
        var text = Text(showsCategory ? event.category.title : "").foregroundStyle(.secondary)
        if showsSeverity {
            let separator = showsCategory ? " · " : ""
            text = Text("\(text)\(Text(separator).foregroundStyle(.secondary))\(Text(event.severity.title).fontWeight(.semibold).foregroundStyle(event.severity == .info ? Color.primary : color(for: event.severity)))")
        }
        return text
    }

    /// The summary with address fragments in monospaced text.
    static func summary(_ text: String, font: Font) -> AttributedString {
        var result = AttributedString()
        for segment in ActivityPresentation.segments(of: text) {
            var part = AttributedString(segment.text)
            part.font = segment.isCode ? font.monospaced() : font
            result += part
        }
        return result
    }
}

/// The round symbol at the start of an event.
struct ActivityMark: View {
    let event: ActivityEvent
    var size: CGFloat = 34

    /// The tinted circle with the symbol.
    var body: some View {
        Image(systemName: ActivityStyle.symbol(for: event))
            .font(.system(size: size * 0.46, weight: .regular))
            .foregroundStyle(ActivityStyle.symbolStyle(for: event.severity))
            .frame(width: size, height: size)
            .background(ActivityStyle.fillStyle(for: event.severity), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A capsule filter control: Category, Contacts only, Problems only.
struct ActivityFilterChip: View {
    let title: String
    let isOn: Bool
    var showsCheckmark = true
    var trailingSymbol: String?

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The capsule with its label.
    var body: some View {
        HStack(spacing: 5) {
            if isOn && showsCheckmark {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
            if let trailingSymbol {
                Image(systemName: trailingSymbol)
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(settingsPane ? .system(size: 12, weight: .medium) : .subheadline.weight(.medium))
        .foregroundStyle(isOn ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(Color.primary))
        .padding(.horizontal, settingsPane ? 10 : 12)
        .padding(.vertical, settingsPane ? 5 : 7)
        .background(isOn ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(MagHopSurface.group), in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                isOn ? AnyShapeStyle(MagHopThemedStyle.accent.opacity(0.7)) : AnyShapeStyle(MagHopActivityChipStroke()),
                lineWidth: 1
            )
        }
        .frame(minHeight: settingsPane ? 27 : MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
    }
}

/// One event of the log: symbol, category and severity, time to the second, summary, and
/// the hint with Learn more. The row is one VoiceOver button with Copy and Open related item;
/// Learn more is reachable on its own.
struct ActivityEventRow: View {
    let event: ActivityEvent
    let context: ActivityContext
    let open: () -> Void
    let learnMore: () -> Void
    let copy: () -> Void
    /// Opens the related server, contact or relay; nil when none resolves.
    let openRelated: (() -> Void)?
    /// The VoiceOver focus of the list, so a focused row holds the reading position.
    let focus: AccessibilityFocusState<UInt64?>.Binding

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The font of the category, the time and the hint.
    private var smallFont: Font { settingsPane ? .system(size: 12) : .subheadline }

    /// The row and its hint.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    ActivityMark(event: event, size: settingsPane ? 28 : 34)
                    VStack(alignment: .leading, spacing: 3) {
                        metaLine
                        Text(ActivityStyle.summary(ActivityPresentation.summary(of: event, context: context), font: settingsPane ? .system(size: 13) : .body))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, settingsPane ? 9 : 11)
                .padding(.bottom, event.hint == nil ? (settingsPane ? 9 : 11) : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ActivityPresentation.accessibilityLabel(of: event, context: context))
            .accessibilityAddTraits(.isButton)
            .accessibilityFocused(focus, equals: event.id)
            .accessibilityAction(named: "Copy", copy)
            .accessibilityActions {
                if let openRelated {
                    Button("Open related item", action: openRelated)
                }
            }
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc", action: copy)
                if let openRelated {
                    Button("Open related item", systemImage: "arrow.up.right", action: openRelated)
                }
            }

            if let hint = event.hint {
                Button(action: learnMore) {
                    Text("\(ActivityPresentation.hintLine(hint)) \(Text("Learn more").foregroundStyle(MagHopThemedStyle.accent).fontWeight(.semibold))")
                        .font(smallFont)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: settingsPane ? 27 : MagHopStyle.minimumTarget, alignment: .leading)
                        .padding(.leading, settingsPane ? 54 : 60)
                        .padding(.trailing, 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ActivityPresentation.hintLine(hint)) Learn more about \(ActivityPresentation.spokenSummary(of: event, context: context))")
            }
        }
    }

    /// Category, severity and time on one line; stacked at accessibility sizes.
    @ViewBuilder
    private var metaLine: some View {
        let time = Text(ActivityPresentation.time(of: event.date))
            .font(smallFont)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                ActivityStyle.meta(of: event).font(smallFont)
                time
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                ActivityStyle.meta(of: event).font(smallFont)
                Spacer(minLength: 8)
                time
            }
        }
    }
}

/// The outline of an unselected filter chip: the theme's hairline in Pop, the original faint
/// gray in Glass.
struct MagHopActivityChipStroke: ShapeStyle {
    /// The color in the environment's theme and color scheme.
    func resolve(in environment: EnvironmentValues) -> Color {
        let theme = environment.magHopTheme
        guard theme == .pop else { return Color.secondary.opacity(0.22) }
        return theme.palette(for: environment.colorScheme).hairline
    }
}
