import SwiftUI
import UIKit

/// MagHop’s iOS design reference. Layout values are in points.
enum MagHopStyle {
    static let screenInset: CGFloat = 25
    static let actionGap: CGFloat = 10
    static let groupGap: CGFloat = 18
    static let groupRadius: CGFloat = 19
    static let fieldHeight: CGFloat = 48
    static let actionHeight: CGFloat = 49
    static let minimumTarget: CGFloat = 44
    static let signalCycle: TimeInterval = 4.8
    static let confirmationDuration: TimeInterval = 0.32

    // In Dark Mode and Increase Contrast, use the system's adaptive hues.
    static let accent = adaptiveColor(0x075AE9, system: .systemBlue)
    static let connected = adaptiveColor(0x12A76C, system: .systemGreen)
    static let error = adaptiveColor(0xA12729, system: .systemRed)

    private static func adaptiveColor(_ rgb: UInt32, system: UIColor) -> Color {
        let light = UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                            green: CGFloat((rgb >> 8) & 255) / 255,
                            blue: CGFloat(rgb & 255) / 255,
                            alpha: 1)
        return Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark || traits.accessibilityContrast == .high {
                return system.resolvedColor(with: traits)
            }
            return light
        })
    }
}

/// Persist these identifiers on the device independently of the color scheme.
enum MagHopTheme: String, CaseIterable {
    case pop, glass
    static let key = "maghop.theme"
    var title: LocalizedStringKey { self == .pop ? "Pop" : "Glass" }

    /// Build a palette from the effective scheme, including changes while following System.
    func palette(for scheme: ColorScheme) -> MagHopPalette {
        let dark = scheme == .dark
        switch self {
        case .pop:
            return MagHopPalette(
                canvas: dark ? 0x101114 : 0xFAF9F5, ink: dark ? 0xFAFAFA : 0x101114,
                surface: dark ? 0x1D1E23 : 0xFFFFFF, accent: dark ? 0xA8BAFF : 0x0A32E5,
                action: dark ? 0xDDFF29 : 0x0A32E5, actionText: dark ? 0x101114 : 0xFFFFFF,
                incoming: dark ? 0x2B2C33 : 0xFFFFFF, edge: dark ? 0x33343B : 0x17171B,
                outgoing: dark ? 0x0A32E5 : 0xDDFF29, outgoingText: dark ? 0xFFFFFF : 0x101114
            )
        case .glass:
            return MagHopPalette(
                canvas: dark ? 0x10141C : 0xFCFCFF, ink: dark ? 0xEDF2FB : 0x121820,
                surface: dark ? 0x1B2534 : 0xFFFFFF, accent: dark ? 0x80AEFF : 0x075AE9,
                action: 0x164FB2, actionText: 0xFFFFFF,
                incoming: dark ? 0x1B2534 : 0xFFFFFF, edge: dark ? 0x36465A : 0xD5DFE9,
                outgoing: dark ? 0x204D8E : 0x145BBC, outgoingText: 0xFFFFFF
            )
        }
    }
}

/// Semantic roles shared by the theme samples and app surfaces.
struct MagHopPalette {
    let canvas, ink, surface, accent, action, actionText: Color
    let incoming, edge, outgoing, outgoingText: Color

    /// Convert the sRGB values from the design system once per palette.
    init(canvas: UInt32, ink: UInt32, surface: UInt32, accent: UInt32,
         action: UInt32, actionText: UInt32, incoming: UInt32, edge: UInt32,
         outgoing: UInt32, outgoingText: UInt32) {
        /// Decode one opaque RGB triplet.
        func color(_ rgb: UInt32) -> Color {
            Color(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        self.canvas = color(canvas)
        self.ink = color(ink)
        self.surface = color(surface)
        self.accent = color(accent)
        self.action = color(action)
        self.actionText = color(actionText)
        self.incoming = color(incoming)
        self.edge = color(edge)
        self.outgoing = color(outgoing)
        self.outgoingText = color(outgoingText)
    }
}

private struct MagHopThemeKey: EnvironmentKey {
    static let defaultValue = MagHopTheme.pop
}

extension EnvironmentValues {
    var magHopTheme: MagHopTheme {
        get { self[MagHopThemeKey.self] }
        set { self[MagHopThemeKey.self] = newValue }
    }
}

/// Place this button in a safe-area inset and let its label wrap at large text sizes.
struct MagHopPrimaryButton: View {
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    let title: LocalizedStringKey
    let systemImage: String?
    let action: () -> Void

    /// A leading symbol is decorative. The button's visible title remains its spoken label.
    init(title: LocalizedStringKey, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.headline)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
        }
        .buttonBorderShape(.capsule)
    }

    var body: some View {
        let colors = theme.palette(for: scheme)
        if theme == .pop {
            button.buttonStyle(.plain)
                .foregroundStyle(enabled ? colors.actionText : colors.ink.opacity(0.65))
                .background(enabled ? colors.action : colors.surface, in: Capsule())
        } else {
            button.buttonStyle(.glassProminent).tint(MagHopStyle.accent)
        }
    }
}

/// Use sizesToLabels for Photos, Files, Voice notes and Links in Shared in chat.
struct MagHopSegmentedControl<Option: Hashable>: View {
    let label: LocalizedStringKey
    let options: [Option]
    let title: KeyPath<Option, String>
    @Binding var selection: Option
    var sizesToLabels = false

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = theme.palette(for: scheme)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 2) { segments(stacked: true) }
            } else {
                ViewThatFits(in: .horizontal) {
                    SegmentRow(proportional: sizesToLabels) { segments(stacked: false) }
                    VStack(spacing: 2) { segments(stacked: true) }
                }
            }
        }
        .padding(3)
        .background(palette.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }

    /// The selected Pop segment stays cobalt in both schemes, independent of the primary action.
    private func segments(stacked: Bool) -> some View {
        let palette = theme.palette(for: scheme)
        let pop = theme == .pop
        let fill = pop ? theme.palette(for: .light).accent : palette.surface
        return ForEach(options, id: \.self) { option in
            let selected = option == selection
            Button {
                selection = option
            } label: {
                Text(option[keyPath: title])
                    .font(stacked ? .body : .subheadline)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? (pop ? Color.white : palette.accent) : palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: !stacked, vertical: true)
                    .padding(.horizontal, 6)
                    .frame(minWidth: MagHopStyle.minimumTarget, maxWidth: .infinity,
                           minHeight: stacked ? 52 : MagHopStyle.minimumTarget)
                    .background(selected ? fill : Color.clear, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    /// Reserve each label's ideal width, then distribute spare width without clipping.
    private struct SegmentRow: Layout {
        let proportional: Bool
        private let gap: CGFloat = 2

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            let ideal = proportional ? sizes.reduce(0) { $0 + $1.width }
                                     : (sizes.map(\.width).max() ?? 0) * CGFloat(sizes.count)
            let width = ideal + CGFloat(max(0, sizes.count - 1)) * gap
            return CGSize(width: max(width, proposal.width ?? width), height: sizes.map(\.height).max() ?? 0)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let weights = subviews.map { proportional ? $0.sizeThatFits(.unspecified).width : 1 }
            let total = weights.reduce(0, +)
            guard total > 0 else { return }
            let usable = max(0, bounds.width - gap * CGFloat(weights.count - 1))
            var x = bounds.minX
            for (child, weight) in zip(subviews, weights) {
                let width = usable * weight / total
                child.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                            proposal: ProposedViewSize(width: width, height: bounds.height))
                x += width + gap
            }
        }
    }
}

/// A connection label is meaningful even when the status color is unavailable.
struct MagHopConnectionStatus: View {
    let isConnected: Bool
    var body: some View {
        HStack(spacing: MagHopStyle.actionGap) {
            Circle()
                .fill(isConnected ? MagHopStyle.connected : .secondary)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(isConnected ? "Connected" : "Disconnected")
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

enum MagHopAppearance: String, CaseIterable {
    case system, light, dark
    // Keep the existing key so upgrades retain the choice from iOS Settings.
    static let key = "reticulum.appearance"

    var title: LocalizedStringKey {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

/// Embed in Settings → Appearance. Both controls take effect immediately.
struct MagHopAppearancePicker: View {
    @AppStorage(MagHopTheme.key) private var theme = MagHopTheme.pop
    @AppStorage(MagHopAppearance.key) private var selection = MagHopAppearance.system
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Use a single accessibility element for each choice and exclude decorative text.
    private func option(_ candidate: MagHopTheme) -> some View {
        let selected = theme == candidate
        let colors = theme.palette(for: scheme)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
        return Button {
            theme = candidate
        } label: {
            layout {
                sample(candidate)
                    .font(.system(size: 14))
                    .padding(10)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? 100 : .infinity)
                    .background(candidate.palette(for: scheme).canvas, in: RoundedRectangle(cornerRadius: 14))
                HStack {
                    Text(candidate.title).font(.headline)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? colors.accent : .secondary)
                }
                .padding(6)
            }
            .padding(6)
            .foregroundStyle(colors.ink)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20)
                .stroke(selected ? colors.accent : .secondary.opacity(0.45), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(candidate.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Show the same conversation in both previews without using private data.
    private func sample(_ candidate: MagHopTheme, compact: Bool = true) -> some View {
        let colors = candidate.palette(for: scheme)
        let shape = RoundedRectangle(cornerRadius: 15)
        return VStack(spacing: 8) {
            Text(compact ? "Hello." : "How far are you from the lake?")
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(colors.ink)
                .background(colors.incoming, in: shape)
                .overlay(shape.stroke(colors.edge))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(compact ? "Hey!" : "About ten minutes.")
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(colors.outgoingText)
                .background(colors.outgoing, in: shape)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityHidden(true)
    }

    private var colorOptions: some View {
        Picker("Color Scheme", selection: $selection) {
            ForEach(MagHopAppearance.allCases, id: \.self) { option in
                Text(option.title).tag(option)
            }
        }
        .labelsHidden()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        VStack(alignment: .leading, spacing: 12) {
            Text("Theme").font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
            layout {
                ForEach(MagHopTheme.allCases, id: \.self) { candidate in
                    option(candidate)
                }
            }
            Text("Color Scheme").font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
            if typeSize.isAccessibilitySize {
                colorOptions.pickerStyle(.inline)
            } else {
                colorOptions.pickerStyle(.segmented)
            }
            Text("System follows your device’s appearance.")
                .font(.footnote).foregroundStyle(.secondary)
            if !typeSize.isAccessibilitySize {
                Divider()
                sample(theme, compact: false)
            }
        }
    }
}

private struct MagHopAppearanceModifier: ViewModifier {
    @AppStorage(MagHopTheme.key) private var theme = MagHopTheme.pop
    @AppStorage(MagHopAppearance.key) private var selection = MagHopAppearance.system
    @Environment(\.colorScheme) private var scheme

    /// Keep the view hierarchy intact so switching themes preserves navigation and drafts.
    func body(content: Content) -> some View {
        content
            .environment(\.magHopTheme, theme)
            .tint(theme.palette(for: selection.scheme ?? scheme).accent)
            .preferredColorScheme(selection.scheme)
    }
}

extension View {
    /// Apply to the root view of the app's WindowGroup.
    func magHopAppearance() -> some View {
        modifier(MagHopAppearanceModifier())
    }
}
