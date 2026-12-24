# Theming: Pop and Glass

MagHop has two visual themes. **Pop** is the default: bold titles, solid surfaces, cobalt and lime. **Glass** is the original look: system colors, Liquid Glass controls and blue actions. The color scheme (System, Light, Dark) is a separate choice. The design source is `design/README.md` → *Themes and color schemes*, the boards `design/mockups/mvp-*` (Pop) and `design/mockups/glass/mvp-*` (Glass), and the designer's kit `design/kit/MagHopDesignSystem.swift`.

## Preferences

| Key | Values | Default | Where |
| --- | --- | --- | --- |
| `maghop.theme` | `pop`, `glass` | `pop` | Settings → Appearance, iOS Settings → Apps → MagHop |
| `reticulum.appearance` | `system`, `light`, `dark` | `system` | the same two places |

- `AppearancePreferences` (MessengerCore) parses both keys. Each key falls back to its default on its own when it is missing or unknown. `summary` gives the Settings row value, for example `Pop · System`.
- `@MagHopAppearanceStorage` (MessengerUI) reads and writes both keys through `@AppStorage` and returns an `AppearancePreferences`.
- `.magHopAppearance()` is applied once, on `MessengerRootView`. It sets `\.magHopTheme`, the tint and `preferredColorScheme`. The App Lock shield applies it too because it is a separate window. A change only updates environment values and does not rebuild the view tree. Navigation, drafts, scroll position, focus and transfers stay intact.
- The iOS Settings entry is the kit's `design/kit/Settings.bundle`. `App/project.yml` adds it to the app target.

## API

```swift
@Environment(\.magHopTheme) private var theme      // .pop or .glass
@Environment(\.colorScheme) private var scheme      // the effective scheme

let palette = theme.palette(for: scheme)            // MagHopPalette
```

### `MagHopPalette`

These are the kit's roles. Keep their names and values in sync with `design/kit/MagHopDesignSystem.swift`:

| Role | Meaning |
| --- | --- |
| `canvas`, `ink` | screen background, primary text |
| `surface` | cards, groups, option tiles |
| `accent` | links, symbols, the selected outline (Pop Light: cobalt `#0A32E5`) |
| `action`, `actionText` | primary button fill and label (Pop Dark: lime on ink) |
| `incoming`, `edge` | incoming bubble fill and stroke (incoming text is `ink`) |
| `outgoing`, `outgoingText` | outgoing bubble fill and text |
| `switchOn` | the track of a switch that is on, under a white thumb: `#0A32E5` (Pop Light), `#075AE9` (Glass Light), `#2777E9` in both dark themes |

The app adds these roles from the HTML reference (`:root[data-design=pop]`) in `MagHopThemeRoles.swift`:

| Role | Pop Light | Pop Dark |
| --- | --- | --- |
| `muted` / `body` | `#525562` / `#292B34` | `#BEC1CE` / `#E6E7EF` |
| `hairline` | `#D9D9DF` | `#41434C` |
| `fill` (search, unselected chip, segment track) | `#ECECEF` | `#24252C` |
| `softAccent` (info fills, selected rows) | `#E9EDFF` | `#252F55` |
| `header` / `headerText` (conversation header) | cobalt / white | `#101114` / white |
| `lime` / `inkOnLime` | `#DDFF29` / `#101114` | the same |
| `filterSelected` / `filterSelectedText` | cobalt / white | the same |
| `unreadBadge` / `unreadBadgeText` | lime / ink | the same |
| `chatsTitle` | cobalt | `ink` |

On iPhone Duo (`isDuo` in the environment, design/duo/README.md) `ConversationColors` differs: Pop's bubbles of ours are cobalt with white text in both schemes and its header is `canvas` with `ink` text, and Glass takes `outgoing` and `action` from the palette instead of the system accent. `duoTextColors(isSelected:)` gives secondary text the `muted` color, and white on the selected chat. Every other device keeps its colors (`ConversationColorsTests`, `DuoLookTests`).

Glass has values for every role too. They are used only by previews and samples. Glass screens keep the system colors.

### Theme metrics (`MagHopTheme`)

| Property | Pop | Glass |
| --- | --- | --- |
| `listAvatarSize` | 52 | 44 |
| `titleWeight` (large titles) | `.heavy` | `.bold` |
| `chatsTitleWeight` | `.black` | `.bold` |
| `listTitleWeight` (row names) | `.heavy` | `.semibold` |
| `usesSystemMaterials` | false | true |

### Themed styles: the easy path

`MagHopThemedStyle` is a `ShapeStyle` that resolves from the environment. In Pop it takes the color from the palette. In Glass it returns the app's original color, except for `accent`, which is the palette's in both themes (`#075AE9`, in Dark `#80AEFF`; the system hue with Increase Contrast). You can use it wherever a `ShapeStyle` is accepted:

```swift
.background(MagHopSurface.background.ignoresSafeArea())   // canvas
.background(MagHopSurface.group, in: shape)                // surface
.foregroundStyle(MagHopThemedStyle.accent)                 // link / symbol color
.strokeBorder(MagHopThemedStyle.groupStroke)
.background(MagHopThemedStyle.infoFill, in: shape)
.tint(MagHopThemedStyle.accent)
```

Its roles are `canvas`, `group`, `field`, `groupStroke`, `accent`, `accentFill` (behind a white symbol, and the connection in progress: Glass keeps the system hue), `action`, `actionText` and `infoFill`. Its original colors are available as `MagHopSurface.systemBackground`, `MagHopSurface.systemGroup` and `MagHopThemedStyle.original(_:)`. In a ternary, wrap both branches in `AnyShapeStyle`.

`MagHopStyle.accent`, `.connected` and `.error` are the kit's fixed Glass colors. Use `MagHopThemedStyle.accent` for themed links. Never theme the semantic status colors.

Helpers:

- `.magHopLargeTitle()` sets the large title in the theme's weight.
- `.magHopCanvas()` puts the canvas behind the whole screen.

## Shared components that are already theme-aware

- `MagHopPrimaryButton`: solid capsule in Pop (disabled: `hairline` fill with `muted` text, as `.mv-main:disabled` in the reference), Liquid Glass in Glass.
- `MagHopSecondaryButton`, `CardRow`, `AddressCard`, `OwnAddressRow`, `HeroIcon` and `CalloutBox` (info): themed accent and info fill.
- `RowGroup`, `LabeledInputField`, `StepScreen` and `insetGroupedList()`: themed canvas, surfaces and hairline. The `StepScreen` title uses the theme weight. Its action bar is opaque with Reduce Transparency.
- `StatusLabel`, `ConnectionStatusLabel` and `MagHopTone.style`: progress takes the accent. Good, warning and bad stay the same in both themes, always with their text.
- `MagHopFilterChip`: Pop has a cobalt selected chip and a gray fill for the others. Glass has the blue outline.
- `MagHopUnreadBadge`: lime with ink in Pop, blue with white in Glass.
- Peer list avatars use `theme.listAvatarSize` in Chats, candidates, Connection and server details.
- `PeerAvatar` and `LinkedPeerAvatar` take `tones: .chats` (lavender, iris, lime) or `.candidates` (lavender, soft cobalt, sand) for Pop's list tones from `theme.avatarTones(_:dark:)`. Without it, and always in Glass, they keep the original four tones.
- Chats (`ChatsView`, `ChatRow`): the 43 pt black heading with the three strokes (`theme.chatsRays(dark:)`), lime plus, ink gear on the surface, gray search field, hairline separators and Pop avatar tones. New chat and Add contact use the theme title weight, the candidate tones and the soft cobalt hero tile.
- `MagHopSegmentedControl` and `MagHopAppearancePicker` / `AppearanceSettingsView` (Settings → Appearance).

- `MagHopSwitchStyle`: every switch, with the `switchOn` track. Add `.magHopSwitch()` to every `Toggle`, without a tint: a style set at the window root does not reach the sheets. The Mac's full-row switches use it in the small size.

## Rules

- Write one view tree for both themes. Switch colors and sizes with values, not with `if theme == .pop { A } else { B }` around large subtrees. A different tree loses scroll position and focus when the theme changes.
- A selected option keeps its label in the regular foreground, with a checkmark in `MagHopThemedStyle.accent`.
- Keep the semantic texts and icons for connection, signature, delivery and warnings in every theme.
- The external contact card PNG (`ContactCardShare`) stays white with initials in both themes. Only the in-app card follows the theme.
- The static launch screen cannot follow the theme. It shows three 16 pt dots, 29 pt apart, centered in the full window, the `circle.fill` symbol tinted `LaunchDotColor` on `LaunchBackground` (cobalt on `#FAF9F5`, periwinkle on `#101114`). The launch canvas (`LaunchCanvas`, `LaunchMarkScene`) starts with the same frame and, on a cold launch, animates the mark for at most 980 ms: Pop forms the lime bubble and draws the triangle, Glass fades the launch colors out and its glass artwork in. It is replaced as soon as the destination is ready, and it is skipped on resume and with Reduce Motion.
- Support Reduce Transparency (opaque fills) and Reduce Motion (no theme-switch animation).
- Previews in Settings use sample text only.

## What is left for screen-specific Pop work

- **Conversation**: `header`/`headerText` app bar, bubbles from `incoming`/`edge`/`outgoing`/`outgoingText` with 20/5 corner radii, composer and send button (`action`). `ChatView`, `AttachmentBubbles`, `VoiceNoteBubbleContent` and `AttachmentComposer` still use `MagHopStyle.accent` and `MagHopSurface.incomingBubble`.
- **Settings**: system navigation title (`.navigationTitle("Settings")`) in Pop's heavy weight, row styling.
- **Cards**: cobalt personal card in Light, cobalt name strip in Dark, lime avatar (`MyContactCardView`).
- **Onboarding, identity import and App Lock**: done. Lock screen, App Lock settings and Forgot PIN titles use the theme weight; PIN dots, result tiles, keypad outlines, import address cards and the start screen's Restore/Import rows take the themed accent and hairline. The launch screen shares Pop's canvas (see Rules).
