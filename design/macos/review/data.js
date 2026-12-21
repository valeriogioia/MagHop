const reviewData = {
  "screens": [
    [
      "chat",
      "Conversation",
      "Live · all four",
      "Restore the sidebar and inspector surfaces. Leave the thread canvas alone. Match the outgoing bubble to the Appearance preview. Check the idle microphone, emoji action and a filled draft."
    ],
    [
      "shared-files",
      "Shared files",
      "Live · all four",
      "Keep Files and its count legible on selection. Prefer one active player under the file row. Esc should return focus to Shared in chat. The installed collection was empty. Fixtures exercise files."
    ],
    [
      "shared-voice",
      "Shared voice notes",
      "Live · partial",
      "Check the selected label and icon in Pop Dark, one active player and no duplicate footer. Keep playback rate beside the waveform."
    ],
    [
      "shared-photos",
      "Shared photos",
      "Live · partial",
      "Use three landscape cells at the board width. The fixture shows four square cells. Preserve the full frame in the viewer."
    ],
    [
      "shared-links",
      "Shared links",
      "Live · partial",
      "Keep the selected category legible independently of the link tint. Show the complete destination before opening. Esc should dismiss exactly one level."
    ],
    [
      "contact",
      "Contact details",
      "Live · all four",
      "Keep the inspector at 282 pt with one 15 pt inset. Keep Shared in chat on one line at the default size. Use a neutral Saved contact label. The fixture has no personal note."
    ],
    [
      "contact-public",
      "Public status",
      "Board & source",
      "Keep the public flag and the note below the name. Verify the later header change with a long note, expiry and an active direct link."
    ],
    [
      "search",
      "Find in conversation",
      "Live · Pop Light",
      "⌘F must move keyboard focus to Find. Esc should return it to Message. Keep matches distinct from the selected conversation and from custom accent colors."
    ],
    [
      "compact",
      "Narrow window",
      "Board & source",
      "At narrow widths, replace the sidebar with a disclosure. Preserve selection, draft, reading position and the opaque fallback when reducing transparency."
    ],
    [
      "empty",
      "First conversation",
      "Board & source",
      "Center the Mac mark and primary action. Retain the sidebar surface, avoid a second mask around the icon and keep the keyboard path to New chat."
    ],
    [
      "unread",
      "First unread",
      "Board & source",
      "Place the divider at the first unread. Keep its label distinct from the date and selected row. Late deliveries append by arrival batch."
    ],
    [
      "offline",
      "Offline inbox",
      "Board & source",
      "⌘R needs visible progress below the filters. Leave the reading position intact and separate a relay failure from the main connection."
    ],
    [
      "reply",
      "Reply",
      "Board & source",
      "Keep the quoted strip in the reading column. Cancel restores the original draft and focus. Maintain a distinct quote edge in dark bubbles."
    ],
    [
      "menu",
      "Message actions",
      "Live · Pop Dark",
      "Use an anchored menu close to the source bubble. The installed overlay dims the conversation. Preserve focus and the visual link to the row."
    ],
    [
      "info",
      "Message info",
      "Live · Pop Dark",
      "Prefer a compact inspector or a 440 pt panel. The sample shows the content of a photo message. Test the actual route, delivery time and verification rows independently."
    ],
    [
      "delivery",
      "Delivery states",
      "Board & source",
      "Check Waiting, Stored and Delivered with symbol and text. Keep Try again and Delete near the failed row. Red is reserved for terminal failure."
    ],
    [
      "invalid",
      "Message signatures",
      "Board & source",
      "Pair severity with an icon and label. Keep invalid text concealed. Distinguish pending verification from a check that can never be completed. The fourth state was added after the audit."
    ],
    [
      "attachment",
      "Attachment review",
      "Picker only",
      "Use one file picker directly from the paperclip or ⇧⌘A. Skip the Camera and Photo Library menu. Recording uses the separate microphone. Cancel preserves the draft. Compare total size and offline-limit guidance."
    ],
    [
      "photo",
      "Photo viewer",
      "Board & source",
      "Check the frame, keyboard exit and Save… destination panel. The live inline image had empty space below it. The external viewer was not exercised."
    ],
    [
      "record",
      "Recording",
      "Entry missing",
      "The installed composer never offered recording. Check permission denial, microphone availability, timer, Cancel and review before Send in all schemes."
    ],
    [
      "audio",
      "Voice playback",
      "Board & source",
      "A single rate control and elapsed time belong beside the track. Verify the played fraction against both bubble fills and a keyboard-operated Save… action."
    ],
    [
      "transcript",
      "Transcript",
      "Board & source",
      "Confirm legible body text and the disclosure in each bubble. Expand without losing the reading anchor. Keep local-only text out of chat search."
    ],
    [
      "new",
      "New chat",
      "Live · Pop Light",
      "Use one title. Focus search, preserve the two footer actions and allow Esc. The fixture isolates panel content and omits the native toolbar."
    ],
    [
      "add",
      "Add contact",
      "Live · all four",
      "One panel should accept a name, LXMF address or QR image. The installed action list adds another step. Verify a pasted address without saving."
    ],
    [
      "safety",
      "Block & report",
      "Related fixture",
      "The sample is the reason step. Check destructive emphasis and cancellation, and require explicit review before any submission."
    ],
    [
      "onboarding",
      "Public name",
      "Board & source",
      "Use the centered first-run panel, one primary action and secondary recovery routes. No saved user state should be necessary to read the screen."
    ],
    [
      "setup",
      "Server setup",
      "SwiftUI fixture",
      "Keep address and name blank, port 4242 editable and Connect inactive until valid. Match field widths and center the action."
    ],
    [
      "lan",
      "Local network",
      "SwiftUI fixture",
      "Show the chosen label above host and port. Keep the system permission request separate. No live prompt was triggered."
    ],
    [
      "restore",
      "Restore backup",
      "SwiftUI fixture",
      "Use a bounded panel and Choose file. Test cancellation and file errors before replacing an identity. Compare the content inset and action width."
    ],
    [
      "import",
      "Import identity",
      "SwiftUI fixture",
      "Keep the unencrypted-key warning readable on amber. Use a bounded panel, preserve the source choices and verify a destination before saving."
    ],
    [
      "connection",
      "Connection",
      "SwiftUI fixture",
      "The fixture is disconnected. Compare grouping and actions, not server data. Open Chats should close the Mac window or sheet and restore focus."
    ],
    [
      "retry",
      "Paused server",
      "Board & source",
      "Reserve amber for temporary backoff. Keep healthy servers usable and expose the next attempt and Retry now without a red title."
    ],
    [
      "relay",
      "Offline delivery",
      "SwiftUI fixture",
      "Separate unavailable, unreachable and waiting. Use the Mac window width and a persistent selection indicator. Keep direct chats available."
    ],
    [
      "activity",
      "Activity log",
      "SwiftUI fixture",
      "Use the wide log layout. Verify time, severity, filter selection and a stable scroll anchor. The fixture isolates the list content."
    ],
    [
      "diagnostics",
      "Export log",
      "SwiftUI fixture",
      "Show what will be shared before invoking the Mac share service. Check the anonymization choice, cancellation and keyboard focus."
    ],
    [
      "profile",
      "My profile",
      "Live · partial",
      "Align the pane title, avatar, grouped rows and footer to the Settings grid. Buttons should keep one stable baseline."
    ],
    [
      "appearance",
      "Appearance",
      "Live · all four",
      "The preview and actual conversation must share colors. Check Pop Dark text on lime and the Glass Dark outgoing bubble and Send button."
    ],
    [
      "voice",
      "Voice settings",
      "Live · all four",
      "Check permission text, action alignment and navigation to System Settings. Keep the footer visible or scrollable on a short window."
    ],
    [
      "notifications",
      "Notifications",
      "Live · all four",
      "Checked before permission. Match title, rows and preview spacing. Denied access requires a working System Settings destination."
    ],
    [
      "privacy",
      "Privacy",
      "Live · all four",
      "Align groups and keep the explanatory text visible. Desktop backups need Mac wording and independent consent. Updated boards include the new row."
    ],
    [
      "appLock",
      "App Lock",
      "SwiftUI fixture",
      "Use the supported Mac biometric label and PIN alternative. Inspect the setup button and the explanatory text in both themes."
    ],
    [
      "locked",
      "Locked window",
      "SwiftUI fixture",
      "Use the centered Mac lock panel and approved mark. Keep all other windows covered. Check focus, failed attempts and cancellation on a disposable account."
    ],
    [
      "blocked",
      "Blocked contacts",
      "SwiftUI fixture",
      "The sample list is empty. Keep the empty message quiet, with a single working entry point. Test a populated list separately."
    ],
    [
      "identity",
      "Identity",
      "SwiftUI fixture",
      "The sample isolates the settings section. Wrap the complete address, keep Copy next to it and isolate destructive actions from backup."
    ],
    [
      "card",
      "My contact card",
      "SwiftUI fixture",
      "Keep the QR on white. Verify a real share service and an initials-only export with sample data. The QR in this gallery is synthetic."
    ],
    [
      "backup",
      "Back up identity",
      "SwiftUI fixture",
      "Separate encrypted identity export from Mac filesystem backups. Preserve the exclusion list, name and action hierarchy in the narrow pane."
    ],
    [
      "deleteIdentity",
      "Delete identity",
      "Board & source",
      "Keep Back up first next to the explicit data-loss warning. Check cancel and default keyboard focus on a disposable identity only."
    ]
  ],
  "fills": {
    "glass-dark/activity": [
      [
        "#1B2534",
        "#10151E",
        "#10151F",
        "#10141C",
        "#111721"
      ],
      [
        "#1E1E1E",
        "#161616",
        "#343434",
        "#313131",
        "#3A2E15"
      ]
    ],
    "glass-dark/add": [
      [
        "#1A2332",
        "#1B2433",
        "#272F3E",
        "#1C2534",
        "#1B2332"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/appLock": [
      [
        "#10151E",
        "#161E2A",
        "#1B2534",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#313131"
      ]
    ],
    "glass-dark/appearance": [
      [
        "#161E2A",
        "#10151E",
        "#1D222B",
        "#10161F",
        "#18191F"
      ]
    ],
    "glass-dark/attachment": [
      [
        "#1B2534",
        "#171E2A",
        "#11151E",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/audio": [
      [
        "#11151E",
        "#1B2534",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/backup": [
      [
        "#10151E",
        "#161E2A",
        "#1B2534",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#22345A"
      ]
    ],
    "glass-dark/blocked": [
      [
        "#10151E",
        "#161E2A",
        "#10161F",
        "#1B2534",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#1A2B39",
        "#313131"
      ]
    ],
    "glass-dark/card": [
      [
        "#10151E",
        "#161E2A",
        "#FFFFFF",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#FFFFFF",
        "#111111",
        "#1F1F1F",
        "#F1F1F1"
      ]
    ],
    "glass-dark/chat": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131926"
      ],
      [
        "#1E1E1E",
        "#000000",
        "#80AFFF",
        "#FFFFFF",
        "#8C8084"
      ]
    ],
    "glass-dark/compact": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#131822",
        "#204D8E"
      ]
    ],
    "glass-dark/connection": [
      [
        "#1B2534",
        "#10151E",
        "#10151F",
        "#10151D",
        "#111721"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#1F1F1F"
      ]
    ],
    "glass-dark/contact-public": [
      [
        "#1B2331",
        "#11151E",
        "#141927",
        "#151927",
        "#171E2A"
      ]
    ],
    "glass-dark/contact": [
      [
        "#1B2534",
        "#1B2331",
        "#141927",
        "#11151E",
        "#161A26"
      ],
      [
        "#1E1E1E",
        "#203A2D",
        "#313131",
        "#1B2A44"
      ]
    ],
    "glass-dark/deleteIdentity": [
      [
        "#0C121B",
        "#1B2534",
        "#111724",
        "#0C111B",
        "#141C2B"
      ]
    ],
    "glass-dark/delivery": [
      [
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131822",
        "#131926"
      ]
    ],
    "glass-dark/diagnostics": [
      [
        "#10151E",
        "#1B2534",
        "#10151F",
        "#1B202A",
        "#10161F"
      ],
      [
        "#1E1E1E",
        "#1B2A44",
        "#313131"
      ]
    ],
    "glass-dark/empty": [
      [
        "#11151E",
        "#151A25",
        "#131926",
        "#141926",
        "#131822"
      ]
    ],
    "glass-dark/identity": [
      [
        "#1B2534",
        "#10151E",
        "#161E2A",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#313131"
      ]
    ],
    "glass-dark/import": [
      [
        "#151A26",
        "#1B2534",
        "#141A26",
        "#131926",
        "#32353A"
      ],
      [
        "#1E1E1E",
        "#3A2E15",
        "#1B2A44",
        "#313131"
      ]
    ],
    "glass-dark/info": [
      [
        "#1A2332",
        "#262F3E",
        "#1A2331",
        "#262F3D",
        "#164FB2"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/invalid": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131822"
      ]
    ],
    "glass-dark/lan": [
      [
        "#131926",
        "#141A26",
        "#1B2534",
        "#151A26",
        "#141926"
      ],
      [
        "#1E1E1E",
        "#1B2A44",
        "#313131"
      ]
    ],
    "glass-dark/locked": [
      [
        "#10141C",
        "#164FB2"
      ],
      [
        "#1E1E1E",
        "#313131"
      ]
    ],
    "glass-dark/menu": [
      [
        "#11151E",
        "#1B2534",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/new": [
      [
        "#1A2332",
        "#1B2534",
        "#1A2331",
        "#1B2433",
        "#1B2434"
      ],
      [
        "#1E1E1E",
        "#161616",
        "#313131",
        "#203A2D",
        "#373737"
      ]
    ],
    "glass-dark/notifications": [
      [
        "#1B2534",
        "#161E2A",
        "#10151E",
        "#10161F",
        "#101620"
      ]
    ],
    "glass-dark/offline": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/onboarding": [
      [
        "#131926",
        "#141A26",
        "#151A26",
        "#131927",
        "#164FB2"
      ]
    ],
    "glass-dark/photo": [
      [
        "#141417",
        "#141A27",
        "#141B28",
        "#161D2B",
        "#141A28"
      ]
    ],
    "glass-dark/privacy": [
      [
        "#1B2534",
        "#10151E",
        "#161E2A",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/profile": [
      [
        "#1B2534",
        "#10151E",
        "#161E2A",
        "#10161F",
        "#0F151D"
      ],
      [
        "#1E1E1E",
        "#22345A",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/record": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/relay": [
      [
        "#1B2534",
        "#10151E",
        "#253348",
        "#10151F",
        "#10161F"
      ],
      [
        "#1E1E1E",
        "#313131"
      ]
    ],
    "glass-dark/reply": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/restore": [
      [
        "#131926",
        "#141A26",
        "#1B2534",
        "#151A26",
        "#141926"
      ],
      [
        "#1E1E1E",
        "#1B2A44",
        "#313131"
      ]
    ],
    "glass-dark/retry": [
      [
        "#10151E",
        "#1B2534",
        "#32353A",
        "#10151F",
        "#10151D"
      ]
    ],
    "glass-dark/safety": [
      [
        "#1A2332",
        "#1A2331",
        "#1B2433",
        "#1C2535",
        "#1B2434"
      ],
      [
        "#1E1E1E",
        "#161616",
        "#313131",
        "#343434",
        "#333333"
      ]
    ],
    "glass-dark/search": [
      [
        "#1B2534",
        "#11151E",
        "#171E2A",
        "#151A25",
        "#131926"
      ]
    ],
    "glass-dark/setup": [
      [
        "#131926",
        "#1B2534",
        "#151A26",
        "#141A26",
        "#141A25"
      ],
      [
        "#1E1E1E",
        "#161616",
        "#333333",
        "#343434"
      ]
    ],
    "glass-dark/shared-files": [
      [
        "#1B2534",
        "#10151D",
        "#171F30",
        "#182030",
        "#141827"
      ],
      [
        "#1E1E1E",
        "#0091FF",
        "#14476D",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/shared-links": [
      [
        "#1B2534",
        "#10151D",
        "#171F30",
        "#182030",
        "#141827"
      ],
      [
        "#1E1E1E",
        "#0091FF",
        "#1B2A44",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/shared-photos": [
      [
        "#10151D",
        "#1B2534",
        "#171F30",
        "#182030",
        "#141827"
      ],
      [
        "#1E1E1E",
        "#8C8084",
        "#0091FF"
      ]
    ],
    "glass-dark/shared-voice": [
      [
        "#1B2534",
        "#10151D",
        "#516B91",
        "#171F30",
        "#182030"
      ],
      [
        "#1E1E1E",
        "#0091FF",
        "#313131",
        "#343434"
      ]
    ],
    "glass-dark/transcript": [
      [
        "#1B2534",
        "#171E2A",
        "#151A25",
        "#131926",
        "#11151E"
      ]
    ],
    "glass-dark/unread": [
      [
        "#11151E",
        "#171E2A",
        "#151A25",
        "#1B2534",
        "#131926"
      ]
    ],
    "glass-dark/voice": [
      [
        "#10151E",
        "#1B2534",
        "#161E2A",
        "#10161F",
        "#101620"
      ],
      [
        "#1E1E1E",
        "#313131",
        "#343434"
      ]
    ],
    "glass-light/activity": [
      [
        "#FFFFFF",
        "#F7F8FC",
        "#F8F8FC",
        "#FCFCFF",
        "#F7F8FD"
      ],
      [
        "#FFFFFF",
        "#E6E6E6",
        "#ECECEC",
        "#FDF1DA",
        "#E8F0FD"
      ]
    ],
    "glass-light/add": [
      [
        "#F3F4F6",
        "#F4F4F6",
        "#F3F4F5",
        "#F3F3F5",
        "#E6E6E9"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/appLock": [
      [
        "#F5F6FC",
        "#F6F7FB",
        "#FFFFFF",
        "#F5F6FB",
        "#FBFCFE"
      ],
      [
        "#FFFFFF",
        "#ECECEC"
      ]
    ],
    "glass-light/appearance": [
      [
        "#F5F6FC",
        "#F6F7FB",
        "#FFFFFF",
        "#E8E9EF",
        "#E8E8EF"
      ]
    ],
    "glass-light/attachment": [
      [
        "#FFFFFF",
        "#F1F1F2",
        "#FCFCFF",
        "#145BBC",
        "#FCFDFF"
      ]
    ],
    "glass-light/audio": [
      [
        "#FFFFFF",
        "#F9FAFF",
        "#FCFCFF",
        "#F6F8FF",
        "#F4F7FF"
      ]
    ],
    "glass-light/backup": [
      [
        "#F5F6FC",
        "#FFFFFF",
        "#F6F7FB",
        "#F5F6FB",
        "#FBFCFE"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E3ECFC"
      ]
    ],
    "glass-light/blocked": [
      [
        "#F5F6FC",
        "#F6F7FB",
        "#FFFFFF",
        "#F5F6FB",
        "#F6F7FC"
      ],
      [
        "#FFFFFF",
        "#E1EBFC",
        "#ECECEC"
      ]
    ],
    "glass-light/card": [
      [
        "#F5F6FC",
        "#F6F7FB",
        "#FFFFFF",
        "#F6F7FC",
        "#F5F6FB"
      ],
      [
        "#FFFFFF",
        "#111111",
        "#F1F1F1",
        "#1F1F1F",
        "#E2E2E2"
      ]
    ],
    "glass-light/chat": [
      [
        "#FFFFFF",
        "#F9FAFF",
        "#145BBC",
        "#FCFCFF",
        "#FCFDFF"
      ],
      [
        "#FFFFFF",
        "#000000",
        "#075AE9",
        "#8C8084",
        "#E6E6E6"
      ]
    ],
    "glass-light/compact": [
      [
        "#FFFFFF",
        "#FCFDFF",
        "#FAFAFF",
        "#EFF3FE",
        "#145BBC"
      ]
    ],
    "glass-light/connection": [
      [
        "#FFFFFF",
        "#F7F8FC",
        "#F8F8FC",
        "#F7F8FD",
        "#F7F7FD"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#FEFEFE"
      ]
    ],
    "glass-light/contact-public": [
      [
        "#F8F9FF",
        "#FFFFFF",
        "#F5F7FF",
        "#F6F8FF",
        "#F7F9FF"
      ]
    ],
    "glass-light/contact": [
      [
        "#FFFFFF",
        "#145BBC",
        "#FCFDFF",
        "#F8F9FF",
        "#F4F6FF"
      ],
      [
        "#FFFFFF",
        "#E0F0E7",
        "#ECECEC",
        "#E8F0FD",
        "#FEFEFE"
      ]
    ],
    "glass-light/deleteIdentity": [
      [
        "#ACADB5",
        "#FFFFFF",
        "#AFB0B5",
        "#ABACB4",
        "#ACADB4"
      ]
    ],
    "glass-light/delivery": [
      [
        "#145BBC",
        "#F9FAFF",
        "#F6F8FF",
        "#FFFFFF",
        "#F7F9FF"
      ]
    ],
    "glass-light/diagnostics": [
      [
        "#F7F8FC",
        "#FFFFFF",
        "#F7F8FD",
        "#F8F8FC",
        "#EBECF2"
      ],
      [
        "#FFFFFF",
        "#E8F0FD",
        "#ECECEC"
      ]
    ],
    "glass-light/empty": [
      [
        "#FAFBFF",
        "#F9FAFF",
        "#F6F8FF",
        "#F7F9FF",
        "#F5F7FF"
      ]
    ],
    "glass-light/identity": [
      [
        "#FFFFFF",
        "#F6F7FB",
        "#F5F6FC",
        "#F5F6FB",
        "#FBFCFE"
      ],
      [
        "#FFFFFF",
        "#ECECEC"
      ]
    ],
    "glass-light/import": [
      [
        "#FFFFFF",
        "#F3EEE6",
        "#F4F6FF",
        "#EFF3FF",
        "#F0F4FF"
      ],
      [
        "#FFFFFF",
        "#FDF1DA",
        "#E8F0FD",
        "#ECECEC"
      ]
    ],
    "glass-light/info": [
      [
        "#F4F4F6",
        "#F3F4F6",
        "#E6E6E9",
        "#E6E7E9",
        "#164FB2"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/invalid": [
      [
        "#FFFFFF",
        "#F6F8FF",
        "#F5F7FF",
        "#FCFCFF",
        "#F4F7FF"
      ]
    ],
    "glass-light/lan": [
      [
        "#FFFFFF",
        "#F0F4FF",
        "#EFF3FF",
        "#EEF2FF",
        "#EFF2FF"
      ],
      [
        "#FFFFFF",
        "#E8F0FD",
        "#ECECEC"
      ]
    ],
    "glass-light/locked": [
      [
        "#FCFCFF",
        "#164FB2"
      ],
      [
        "#FFFFFF",
        "#ECECEC"
      ]
    ],
    "glass-light/menu": [
      [
        "#FFFFFF",
        "#F9FAFF",
        "#145BBC",
        "#FCFCFF",
        "#FCFDFF"
      ]
    ],
    "glass-light/new": [
      [
        "#F3F4F6",
        "#F4F4F6",
        "#FFFFFF",
        "#FCFCFF",
        "#F4F5F6"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E0F0E7",
        "#E6E6E6",
        "#D9D9D9"
      ]
    ],
    "glass-light/notifications": [
      [
        "#FFFFFF",
        "#F6F7FB",
        "#F5F6FC",
        "#FBFCFE",
        "#FBFBFD"
      ]
    ],
    "glass-light/offline": [
      [
        "#FFFFFF",
        "#F9FAFF",
        "#145BBC",
        "#FCFCFF",
        "#FCFDFF"
      ]
    ],
    "glass-light/onboarding": [
      [
        "#F1F5FF",
        "#EEF2FF",
        "#164FB2",
        "#EFF3FF",
        "#F4F6FF"
      ]
    ],
    "glass-light/photo": [
      [
        "#141417",
        "#B3B8C5",
        "#B6BAC5",
        "#B2B8C5",
        "#B1B7C5"
      ]
    ],
    "glass-light/privacy": [
      [
        "#FFFFFF",
        "#F5F6FC",
        "#F6F7FB",
        "#FBFCFE",
        "#FBFBFD"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/profile": [
      [
        "#FFFFFF",
        "#F6F7FB",
        "#F5F6FC",
        "#F5F6FB",
        "#FBFCFE"
      ],
      [
        "#FFFFFF",
        "#E3ECFC",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/record": [
      [
        "#FFFFFF",
        "#145BBC",
        "#F9FAFF",
        "#FCFCFF",
        "#FCFDFF"
      ]
    ],
    "glass-light/relay": [
      [
        "#FFFFFF",
        "#F7F8FC",
        "#E6EFFD",
        "#F8F8FC",
        "#F7F8FD"
      ],
      [
        "#FFFFFF",
        "#ECECEC"
      ]
    ],
    "glass-light/reply": [
      [
        "#FFFFFF",
        "#E8F0FD",
        "#145BBC",
        "#FCFCFF",
        "#FCFDFF"
      ]
    ],
    "glass-light/restore": [
      [
        "#FFFFFF",
        "#F0F4FF",
        "#EFF3FF",
        "#EEF2FF",
        "#EFF2FF"
      ],
      [
        "#FFFFFF",
        "#E8F0FD",
        "#ECECEC"
      ]
    ],
    "glass-light/retry": [
      [
        "#FFFFFF",
        "#F3EEE6",
        "#F7F8FC",
        "#F8F8FC",
        "#F7F8FD"
      ]
    ],
    "glass-light/safety": [
      [
        "#F4F4F6",
        "#F3F4F6",
        "#F3F4F5",
        "#E6E6E9",
        "#F4F5F6"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E6E6E6",
        "#D9D9D9"
      ]
    ],
    "glass-light/search": [
      [
        "#FFFFFF",
        "#F9FAFF",
        "#FCFCFF",
        "#FCFDFF",
        "#F4F7FF"
      ]
    ],
    "glass-light/setup": [
      [
        "#FFFFFF",
        "#F1F5FF",
        "#EFF3FF",
        "#F0F4FF",
        "#EEF2FF"
      ],
      [
        "#FFFFFF",
        "#E8E8E8",
        "#D9D9D9"
      ]
    ],
    "glass-light/shared-files": [
      [
        "#FFFFFF",
        "#F3F6FC",
        "#C3C7D2",
        "#155AC1",
        "#C6C8D2"
      ],
      [
        "#FFFFFF",
        "#075AE9",
        "#A8C5F8",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/shared-links": [
      [
        "#FFFFFF",
        "#F3F6FC",
        "#C3C7D2",
        "#155AC1",
        "#C6C8D2"
      ],
      [
        "#FFFFFF",
        "#075AE9",
        "#E8F0FD",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/shared-photos": [
      [
        "#F3F6FC",
        "#FFFFFF",
        "#C3C7D2",
        "#155AC1",
        "#C6C8D2"
      ],
      [
        "#FFFFFF",
        "#8C8084",
        "#075AE9"
      ]
    ],
    "glass-light/shared-voice": [
      [
        "#FFFFFF",
        "#F3F6FC",
        "#8DB3F5",
        "#C3C7D2",
        "#E5EFFF"
      ],
      [
        "#FFFFFF",
        "#075AE9",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "glass-light/transcript": [
      [
        "#FFFFFF",
        "#FCFCFF",
        "#145BBC",
        "#FCFDFF",
        "#F4F7FF"
      ]
    ],
    "glass-light/unread": [
      [
        "#F9FAFF",
        "#FFFFFF",
        "#F6F8FF",
        "#FCFCFF",
        "#F7F9FF"
      ]
    ],
    "glass-light/voice": [
      [
        "#FFFFFF",
        "#F5F6FC",
        "#F6F7FB",
        "#F5F6FB",
        "#F6F7FC"
      ],
      [
        "#FFFFFF",
        "#ECECEC",
        "#E6E6E6"
      ]
    ],
    "pop-dark/activity": [
      [
        "#1D1E23",
        "#101114",
        "#41434C",
        "#DDFF29",
        "#3B3C41"
      ],
      [
        "#1D1E23",
        "#101114",
        "#161617",
        "#333439",
        "#41434C"
      ]
    ],
    "pop-dark/add": [
      [
        "#101114",
        "#1E1F22",
        "#A8BAFF",
        "#DDFF29",
        "#383941"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C",
        "#333439"
      ]
    ],
    "pop-dark/appLock": [
      [
        "#101114",
        "#1E1F21",
        "#1D1E23",
        "#0A32E5",
        "#FAFAFA"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#0A32E5",
        "#41434C"
      ]
    ],
    "pop-dark/appearance": [
      [
        "#101114",
        "#1E1F21",
        "#0A32E5",
        "#18191F",
        "#24252C"
      ]
    ],
    "pop-dark/attachment": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#2A2B2F",
        "#0A32E5"
      ]
    ],
    "pop-dark/audio": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/backup": [
      [
        "#101114",
        "#1E1F21",
        "#1D1E23",
        "#0A32E5",
        "#FAFAFA"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#41434C",
        "#252F55"
      ]
    ],
    "pop-dark/blocked": [
      [
        "#101114",
        "#1E1F21",
        "#1D1E23",
        "#0A32E5",
        "#FAFAFA"
      ],
      [
        "#101114",
        "#1D1E23",
        "#252F55",
        "#41434C"
      ]
    ],
    "pop-dark/card": [
      [
        "#101114",
        "#1E1F21",
        "#FFFFFF",
        "#101622",
        "#0A32E5"
      ],
      [
        "#17181D",
        "#101114",
        "#0A32E5",
        "#DDFF29",
        "#FFFFFF"
      ]
    ],
    "pop-dark/chat": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ],
      [
        "#101114",
        "#2B2C33",
        "#1D1E23",
        "#0A32E5",
        "#8C8084"
      ]
    ],
    "pop-dark/compact": [
      [
        "#101114",
        "#2B2C33",
        "#1D1E23",
        "#0A32E5",
        "#3F4859"
      ]
    ],
    "pop-dark/connection": [
      [
        "#101114",
        "#1D1E23",
        "#313234",
        "#2B2E39",
        "#41434C"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#41434C",
        "#111215"
      ]
    ],
    "pop-dark/contact-public": [
      [
        "#101114",
        "#1D1E23",
        "#2A2B2F",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/contact": [
      [
        "#1D1E23",
        "#101114",
        "#2A2B2F",
        "#2B2C33",
        "#0A32E5"
      ],
      [
        "#101114",
        "#1D1E23",
        "#203A2D",
        "#41434C",
        "#252F55"
      ]
    ],
    "pop-dark/deleteIdentity": [
      [
        "#0D0F16",
        "#1D1E23",
        "#16181E",
        "#161720",
        "#14161E"
      ]
    ],
    "pop-dark/delivery": [
      [
        "#101114",
        "#1D1E23",
        "#0A32E5",
        "#2A2B30",
        "#DCE4FF"
      ]
    ],
    "pop-dark/diagnostics": [
      [
        "#101114",
        "#1D1E23",
        "#1C1D20",
        "#DDFF29",
        "#2B2E39"
      ],
      [
        "#101114",
        "#1D1E23",
        "#252F55",
        "#DDFF29",
        "#41434C"
      ]
    ],
    "pop-dark/empty": [
      [
        "#101114",
        "#1D1E23",
        "#2A2B30",
        "#DDFF29",
        "#FAFAFA"
      ]
    ],
    "pop-dark/identity": [
      [
        "#101114",
        "#1E1F21",
        "#1D1E23",
        "#0A32E5",
        "#393A3E"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C"
      ]
    ],
    "pop-dark/import": [
      [
        "#101114",
        "#1D1E23",
        "#342F2A",
        "#3F4859",
        "#414959"
      ],
      [
        "#101114",
        "#1D1E23",
        "#3A2E15",
        "#252F55",
        "#41434C"
      ]
    ],
    "pop-dark/info": [
      [
        "#101114",
        "#1E1F21",
        "#DDFF29",
        "#383941",
        "#35363E"
      ],
      [
        "#1D1E23",
        "#101114",
        "#41434C",
        "#333439"
      ]
    ],
    "pop-dark/invalid": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/lan": [
      [
        "#101114",
        "#1D1E23",
        "#3F4859",
        "#414959",
        "#404959"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#252F55"
      ]
    ],
    "pop-dark/locked": [
      [
        "#101114",
        "#DDFF29"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#41434C"
      ]
    ],
    "pop-dark/menu": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/new": [
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#35363E",
        "#A8BAFF"
      ],
      [
        "#101114",
        "#1D1E23",
        "#161617",
        "#41434C",
        "#252F55"
      ]
    ],
    "pop-dark/notifications": [
      [
        "#101114",
        "#1D1E23",
        "#1E1F21",
        "#0F1013",
        "#0A32E5"
      ]
    ],
    "pop-dark/offline": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/onboarding": [
      [
        "#101114",
        "#DDFF29",
        "#1D1E23",
        "#3F4859",
        "#414959"
      ]
    ],
    "pop-dark/photo": [
      [
        "#141417",
        "#11131B",
        "#0F1219",
        "#1A1D26",
        "#10121A"
      ]
    ],
    "pop-dark/privacy": [
      [
        "#101114",
        "#1D1E23",
        "#1E1F21",
        "#0A32E5",
        "#393A3E"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C",
        "#333439"
      ]
    ],
    "pop-dark/profile": [
      [
        "#101114",
        "#1D1E23",
        "#1E1F21",
        "#2A2B2F",
        "#0A32E5"
      ],
      [
        "#101114",
        "#1D1E23",
        "#252F55",
        "#41434C",
        "#333439"
      ]
    ],
    "pop-dark/record": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/relay": [
      [
        "#101114",
        "#1D1E23",
        "#2B2E39",
        "#DDFF29",
        "#313234"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C"
      ]
    ],
    "pop-dark/reply": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#252F55",
        "#0A32E5"
      ]
    ],
    "pop-dark/restore": [
      [
        "#101114",
        "#1D1E23",
        "#3F4859",
        "#414959",
        "#404959"
      ],
      [
        "#101114",
        "#1D1E23",
        "#DDFF29",
        "#252F55",
        "#41434C"
      ]
    ],
    "pop-dark/retry": [
      [
        "#101114",
        "#1D1E23",
        "#342F2A",
        "#DDFF29",
        "#2B2E39"
      ]
    ],
    "pop-dark/safety": [
      [
        "#101114",
        "#1E1F22",
        "#1E1F21",
        "#DDFF29",
        "#383941"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C",
        "#161617",
        "#333439"
      ]
    ],
    "pop-dark/search": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/setup": [
      [
        "#101114",
        "#1D1E23",
        "#3F4859",
        "#414959",
        "#404959"
      ],
      [
        "#101114",
        "#161617",
        "#1D1E23",
        "#41434C",
        "#323337"
      ]
    ],
    "pop-dark/shared-files": [
      [
        "#1F2025",
        "#101114",
        "#1A1C25",
        "#24262E",
        "#0A32E5"
      ],
      [
        "#1D1E23",
        "#101114",
        "#DDFF29",
        "#4E5570",
        "#41434C"
      ]
    ],
    "pop-dark/shared-links": [
      [
        "#1F2025",
        "#101114",
        "#1A1C25",
        "#24262E",
        "#0A32E5"
      ],
      [
        "#1D1E23",
        "#101114",
        "#DDFF29",
        "#252F55",
        "#41434C"
      ]
    ],
    "pop-dark/shared-photos": [
      [
        "#101114",
        "#1F2025",
        "#1A1C25",
        "#24262E",
        "#0A32E5"
      ],
      [
        "#101114",
        "#1D1E23",
        "#8C8084",
        "#DDFF29"
      ]
    ],
    "pop-dark/shared-voice": [
      [
        "#1F2025",
        "#101114",
        "#1A1C25",
        "#24262E",
        "#606889"
      ],
      [
        "#1D1E23",
        "#101114",
        "#DDFF29",
        "#41434C"
      ]
    ],
    "pop-dark/transcript": [
      [
        "#101114",
        "#1D1E23",
        "#2B2C33",
        "#0A32E5",
        "#2A2B30"
      ]
    ],
    "pop-dark/unread": [
      [
        "#101114",
        "#1D1E23",
        "#0A32E5",
        "#2B2C33",
        "#2A2B30"
      ]
    ],
    "pop-dark/voice": [
      [
        "#101114",
        "#1E1F21",
        "#1D1E23",
        "#0A32E5",
        "#FAFAFA"
      ],
      [
        "#101114",
        "#1D1E23",
        "#41434C",
        "#333439"
      ]
    ],
    "pop-light/activity": [
      [
        "#FFFFFF",
        "#FAF9F5",
        "#D9D9DF",
        "#0A32E5",
        "#DDDDDE"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#E6E6E6",
        "#D9D9DF",
        "#FDF1DA"
      ]
    ],
    "pop-light/add": [
      [
        "#FAF9F5",
        "#ECEBE8",
        "#0A32E5",
        "#FFFFFF",
        "#DFDFE2"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#E6E6E6"
      ]
    ],
    "pop-light/appLock": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#101114"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#D9D9DF"
      ]
    ],
    "pop-light/appearance": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#FAF9F4"
      ]
    ],
    "pop-light/attachment": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#F1F1F1",
        "#DDFF29"
      ]
    ],
    "pop-light/audio": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#F1F1F1",
        "#DDFF29"
      ]
    ],
    "pop-light/backup": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#101114"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#FAF9F4",
        "#D9D9DF"
      ]
    ],
    "pop-light/blocked": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#101114"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#E9EDFF",
        "#D9D9DF"
      ]
    ],
    "pop-light/card": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#101622",
        "#0A32E5"
      ],
      [
        "#0A32E5",
        "#FAF9F5",
        "#FFFFFF",
        "#111111",
        "#F1F1F1"
      ]
    ],
    "pop-light/chat": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#FAF9F4",
        "#8C8084"
      ]
    ],
    "pop-light/compact": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#C8DBFE"
      ]
    ],
    "pop-light/connection": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D8D5",
        "#E7EBFC",
        "#0A32E5"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#FAF9F4",
        "#0A32E5",
        "#D9D9DF"
      ]
    ],
    "pop-light/contact-public": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#F1F1F1",
        "#0A32E5",
        "#D4F1DE"
      ]
    ],
    "pop-light/contact": [
      [
        "#FFFFFF",
        "#FAF9F5",
        "#F1F1F1",
        "#0A32E5",
        "#DDFF29"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#E0F0E7",
        "#D9D9DF",
        "#E9EDFF"
      ]
    ],
    "pop-light/deleteIdentity": [
      [
        "#ACACAE",
        "#FFFFFF",
        "#A2A2A5",
        "#AFB0B5",
        "#ABABAE"
      ]
    ],
    "pop-light/delivery": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/diagnostics": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#EEEDEA",
        "#0A32E5",
        "#E7EBFC"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#E9EDFF",
        "#0A32E5",
        "#FAF9F4"
      ]
    ],
    "pop-light/empty": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#F1F1F1",
        "#0A32E5"
      ]
    ],
    "pop-light/identity": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#E0E0E1"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF"
      ]
    ],
    "pop-light/import": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#F3EEE6",
        "#CBDDFE",
        "#CDDEFE"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#FDF1DA",
        "#E9EDFF",
        "#D9D9DF"
      ]
    ],
    "pop-light/info": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#0A32E5",
        "#DEDEE1",
        "#E2E2E5"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#D9D9DF",
        "#E6E6E6"
      ]
    ],
    "pop-light/invalid": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#F1F1F1",
        "#DDFF29"
      ]
    ],
    "pop-light/lan": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#CBDDFE",
        "#CDDEFE"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#FAF9F4",
        "#E9EDFF"
      ]
    ],
    "pop-light/locked": [
      [
        "#FAF9F5",
        "#0A32E5"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#DDFF29",
        "#D9D9DF",
        "#0A32E5"
      ]
    ],
    "pop-light/menu": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/new": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#E2E1E4",
        "#E2E2E5"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#E9EDFF",
        "#D9D9D9"
      ]
    ],
    "pop-light/notifications": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#ECEBE7",
        "#0A32E5",
        "#F9F8F4"
      ]
    ],
    "pop-light/offline": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/onboarding": [
      [
        "#FAF9F5",
        "#0A32E5",
        "#FFFFFF",
        "#CBDDFE",
        "#CDDEFE"
      ]
    ],
    "pop-light/photo": [
      [
        "#141417",
        "#BBBDBF",
        "#BFC1C6",
        "#BABCBE",
        "#B8BABC"
      ]
    ],
    "pop-light/privacy": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#ECEBE7",
        "#0A32E5",
        "#E0E0E1"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#E6E6E6"
      ]
    ],
    "pop-light/profile": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#ECEBE7",
        "#F1F1F1",
        "#0A32E5"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#E9EDFF",
        "#D9D9DF",
        "#0A32E5"
      ]
    ],
    "pop-light/record": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/relay": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#E7EBFC",
        "#0A32E5",
        "#D9D8D5"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF"
      ]
    ],
    "pop-light/reply": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#E9EDFF",
        "#DDFF29"
      ]
    ],
    "pop-light/restore": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#CBDDFE",
        "#CDDEFE",
        "#C6DAFD"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#FAF9F4",
        "#E9EDFF"
      ]
    ],
    "pop-light/retry": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#F3EEE6",
        "#0A32E5",
        "#E7EBFC"
      ]
    ],
    "pop-light/safety": [
      [
        "#FAF9F5",
        "#ECEBE8",
        "#ECEBE7",
        "#0A32E5",
        "#FFFFFF"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#E6E6E6",
        "#D9D9D9"
      ]
    ],
    "pop-light/search": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/setup": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#CBDDFE",
        "#CDDEFE"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#FAF9F4",
        "#D9D9D9"
      ]
    ],
    "pop-light/shared-files": [
      [
        "#FFFFFF",
        "#FAF9F5",
        "#CCCDD2",
        "#C1C2C7",
        "#CBCCD1"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#0A32E5",
        "#AAB7F6",
        "#D9D9DF"
      ]
    ],
    "pop-light/shared-links": [
      [
        "#FFFFFF",
        "#FAF9F5",
        "#CCCDD2",
        "#C1C2C7",
        "#CBCCD1"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#0A32E5",
        "#E9EDFF",
        "#D9D9DF"
      ]
    ],
    "pop-light/shared-photos": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#CCCDD2",
        "#C1C2C7",
        "#CBCCD1"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#8C8084",
        "#0A32E5"
      ]
    ],
    "pop-light/shared-voice": [
      [
        "#FFFFFF",
        "#FAF9F5",
        "#CCCDD2",
        "#C1C2C7",
        "#8FA1F3"
      ],
      [
        "#FFFFFF",
        "#FAF9F5",
        "#0A32E5",
        "#D9D9DF"
      ]
    ],
    "pop-light/transcript": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#DDFF29",
        "#F1F1F1"
      ]
    ],
    "pop-light/unread": [
      [
        "#FAF9F5",
        "#FFFFFF",
        "#0A32E5",
        "#F1F1F1",
        "#DDFF29"
      ]
    ],
    "pop-light/voice": [
      [
        "#FAF9F5",
        "#ECEBE7",
        "#FFFFFF",
        "#0A32E5",
        "#101114"
      ],
      [
        "#FAF9F5",
        "#FFFFFF",
        "#D9D9DF",
        "#E6E6E6"
      ]
    ]
  }
};
