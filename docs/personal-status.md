# Personal status: model API for the UI phase (RM-063)

The core is in place (RNSKit and MessengerCore). No screen binds to it yet. This note maps the
design boards (`mvp-personal-status`, `mvp-status-limits`, `mvp-status-contacts`, and
"Personal status" in `design/README.md`) to the `MessengerModel` API. The protocol notes are in
`README.md` under "Personal status".

## Owner: Settings → Edit profile → Personal status

| Board element | API |
| --- | --- |
| Row under Display name, the saved note and audience | `model.ownStatus` (`OwnPersonalStatus`: `text`, `audience`, `updatedAt`, `hasText`) |
| Open the editor | `var draft = model.makeStatusDraft()` (`PersonalStatusDraft`) |
| Free text | `draft.text`, kept exactly as typed or pasted (line breaks included) |
| Suggestions Available, Busy, Away, Back later | `MessengerModel.statusSuggestions`; `draft.applySuggestion(_:)` replaces the text |
| Clear | `draft.clear()` (saving empty or whitespace-only text sends a removal) |
| Counter from 40 bytes | `draft.measure.showsCounter`, `draft.measure.byteCount`, `draft.measure.limit` (50) |
| Over the limit: keep the draft, disable Save, "Remove N characters" | `draft.canSave`, `draft.measure.charactersToRemove` (whole extended grapheme clusters, emoji included) |
| Save (text and audience together) | `model.saveStatusDraft(draft)`, false when over the limit; `draft.hasChanges` for the Save state |
| Cancel | Drop the draft. Nothing changes in the model. |
| Status privacy: Everyone, My Contacts, Everyone I chat with, Nobody | `draft.audience`, `StatusAudience.choices` with `title` and `explanation` (the board's strings). A choice only changes the draft; no other control changes the saved audience |
| Who can read the draft, beside the text | `draft.audience.summary`, or `wideSummary` in the panel of the Mac and iPad and on iPhone Duo |
| "Your old status may stay visible…" | `draft.delayNote`: only while Save would change, clear or restrict a public status. VoiceOver reads it with the field (`draft.fieldDescription`) and with Save (`draft.saveDescription`) |
| Footer of My profile | `model.ownStatus.profileFooter` |
| Clear from elsewhere | `model.clearOwnStatus()` |

Measuring outside a draft: `model.statusDraftMeasure(_:)` or `StatusDraftMeasure(_:)`. Leave
marked text alone while the input method composes, and measure only the committed text.

The status audience is independent of `profilePhotoAudience`. A private status has no automatic
expiry.

## Everyone

With `StatusAudience.everyone` our announces on the servers carry the text, for anybody on the network,
and the people in the owner's contacts or chats get it in a message too. Only a new identity starts with
it, after the setup said so (`StartingStatus.setupNote`). Everybody else keeps the audience they had, and
My Contacts when they never chose one. `StatusAudience.offersEveryone` takes the choice out of `choices`
and the setup, and new identities start with My Contacts then.

`statuses.json` keeps Everyone as `"audience":"contacts"` with `"isForEveryone":true`. An earlier version
reads My Contacts, announces nothing and drops the mark with its next save. An audience this version does
not know is read as Nobody. After a downgrade no clear goes out, and the announced text ends by itself a
day after the last announce with it.

A person we blocked gets no message and shows no status here. What our announces say reaches them as it
reaches everybody.

## A new identity

**Choose your name** says what becomes public: `StartingStatus.setupNote` with the text of the status, or
`nameNote` for a restored or imported identity. The identity does not exist before Continue, so nothing can
be announced earlier. If the app ends before the setup does, the page comes back and names the status again
(`OwnPersonalStatus.setupNote`). The guided setup of iPhone says the same in the words of its board
(`StartingStatus.guidedNote`) above **Create my identity**, and goes on at the server after a relaunch.

An identity created in the setup, also after Delete identity, starts with the status of `StartingStatus`
(`text` and `audience`). It is an ordinary saved status from the first launch on: `model.ownStatus` holds
it, the editor opens with it, Clear removes it for good. Imported and restored identities, identities
from before this version and the mock engine start with an empty status and the audience of
`OwnPersonalStatus`.

`IdentityStore.createNew(startingStatus:)` writes the new address in the hidden file `.new-identity` of the
data directory before it saves the key. `StartingStatus.apply(to:destination:)` runs when the store opens:
it sets the status only when the file names this identity and no status was ever saved, then deletes the
file. An app that ends at any point in between goes on from there.

## Peers: New chat, Find by name, Active peers, contact details

| Board element | API |
| --- | --- |
| One line under the name, when available | `model.personalStatus(for: destination)?.text` |
| Public notes marked **Public**, also when the same text came in a message; compact address and time last heard on their own line | `status.isPublic`; `ContactFormatting.candidateLine(_:lastHeard:now:)` |
| Active peers: the text alone under the name, without its source; the time last heard beside the name | Each row reads `personalStatus(for:at:)` itself, so a note never changes the rows of `ActivePeerSearchModel.results(now:)`, their order or their count. VoiceOver: `status.rowAccessibilityLabel` |
| Active peers, the open sheet or popover, and the card beside the list of iPhone Duo: the full note, then its source beside the time last heard | `ActivePeerActionsModel.personalStatus(at:)`, `status.secondaryLine(activity:)` |
| Full note centered under the contact name, then the source and network activity | `status.sourceSymbol` (`lock` or `globe`), `ContactStatusLine(status:activity:now:).text`, for example "Shared privately · Active" |
| No status time in the interface or VoiceOver | `status.updatedAt` and `status.age(at:)` stay internal: they only drive the 24-hour public expiry |
| Hide at 24 hours, or on revocation, with no placeholder | `personalStatus(for:at:)` returns nil. Pass the time from a `TimelineView` so the row goes at 24 h. `model.publicStatuses` and `model.privateStatuses` are observable, and a revocation removes the entry. |

Render the text as inert plain text in an isolated direction (for example
`Text(verbatim:)`, with no link detection). Let it wrap and truncate only the note, keep the
address suffix on its own line, and search by name and address only. The text is already
validated, bounded to 50 bytes, and stripped of control and bidirectional characters.

VoiceOver reads the name, then the status, its source, then reachability
(`ContactStatusLine.spokenHeader(name:)`). Leave Chats, its grouped summary, ordering, unread counts, notifications and
receipts as they are: a status update creates none of them.

## Demo data

`MockMessengerEngine` in the demo behavior gives Alice a private status and Bob's Pi a public
one, so the screens can be previewed. On the active peer boards Nina Vale has a public one, Maya Chen
a private one, and Léa Tran of the search boards one that is longer than a row.
