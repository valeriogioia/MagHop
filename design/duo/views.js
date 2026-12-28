// The prototype, gallery and 3× exports use the same screens.
const duoPeerSearch = [
  ['empty', 'Find a peer', 'Search by saved name, announced name or LXMF address. Only people heard in the last 30 minutes appear.'],
  ['matches', 'Two matches', 'Both names match. Check the short addresses before choosing a person.'],
  ['one', 'One match', 'On Prometheus One, the announced name Juniper finds the contact saved as Maya Chen.'],
  ['none', 'No match', 'Search in New chat keeps your words and also looks through people heard earlier.'],
  ['zero', 'No active peers', 'The server is connected. The field appears with the first recent peer.'],
  ['offline', 'Disconnected', 'With no connection, show the connection state instead of an empty search.']
];
const duoViews = [
  ['chats', 'Cover', 'Chats', 'Choose a chat or pull down to check for messages.'],
  ['chat', 'Cover', 'Chat', 'Write a reply, then open the device to keep writing.'],
  ['relay-download', 'Cover', 'Receiving', 'The ring tracks the current download. The count advances when a whole message arrives.', 'chats'],
  ['open', 'Open', 'Split view', 'Keep the list in view as you read and reply on the flat display.'],
  ['book', 'Book', 'Split view', 'Select a chat on the left. The conversation stays on the right of the fold.'],
  ['upright', 'Upright', 'Chats', 'Use the full width of the flat display to browse chats.'],
  ['upright-chat', 'Upright', 'Chat', 'Return to the list with Back. Open More for chat actions.'],
  ['seated-chats', 'Seated', 'Chats', 'Choose a conversation from one list across both halves.'],
  ['seated-settings', 'Seated', 'Settings', 'Keep the profile and navigation above the fold. Choose a theme and appearance below it.', 'seated-chats'],
  ['seated-chat', 'Seated', 'Chat', 'Tap the composer below the latest reply to bring up the keyboard.'],
  ['seated', 'Seated', 'Typing', 'Write above the fold. Hide the keyboard to move the composer back down.'],
  ['seated-menu', 'Seated', 'Menu', 'Hold any message to bring its preview and actions above the fold. Tap outside to dismiss.', 'seated-chat'],
  ['jump-latest', 'Cover', 'Jump to latest', 'Scroll to the newest message with the down chevron. Keep the system toolbar clear.', 'chat'],
  ['jump-open', 'Open', 'Jump to latest', 'Only the conversation scrolls. Leave the chat list and the draft in place.', 'open'],
  ['jump-book', 'Book', 'Jump to latest', 'Keep the shortcut inside the conversation pane, clear of the fold and system controls.', 'book'],
  ['jump-upright', 'Upright', 'Jump to latest', 'The down chevron follows the Send button as the conversation fills the display.', 'upright-chat'],
  ['jump-seated', 'Seated', 'Jump · Reading', 'Return both halves of the conversation to the end with one tap below the fold.', 'seated-chat'],
  ['jump-typing', 'Seated', 'Jump · Typing', 'Jump without dismissing the keyboard or losing the insertion point.', 'seated'],
  ['relay-sending', 'Cover', 'Relay', 'Sending to relay… The paperplane stays beside the original time until the relay accepts the file.', 'chat'],
  ['video-cover', 'Cover', 'Video', 'Play the checked video in the conversation or expand it.', 'chat'],
  ['video-open', 'Open', 'Video', 'Keep Chats visible while you watch a sent video.', 'open'],
  ['video-seated', 'Seated', 'Video', 'Watch above the fold and use the controls below it.', 'seated-chat'],
  ['video-draft', 'Open', 'Draft', 'Send straight away. Show only the duration until the final size is known.', 'open'],
  ['video-open-preparing', 'Open', 'Preparing', 'Keep the original time. A later text can leave immediately. Hold the poster for Stop sending.', 'open'],
  ['video-open-direct', 'Open', 'Direct?', 'The video exceeds this relay’s limit. Ask on the message before switching to direct delivery.', 'open'],
  ['video-open-limit', 'Open', 'Too large', 'Edit draft restores the caption and video together. Choose Small or shorten the video.', 'open'],
  ['video-open-draft-failed', 'Open', 'Draft error', 'Keep the video and caption. Try again without losing edits.', 'open'],
  ['video-cover-failed', 'Cover', 'Video error', 'Try again restarts preparation on the same message. Keep the caption.', 'chat'],
  ['video-cover-metadata', 'Cover', 'Metadata', 'If details cannot be removed, keep the video on this device. Edit the draft to remove or replace it.', 'chat'],
  ['contacts-cover', 'Cover', 'Contacts', 'Browse all saved contacts, including people you have never messaged. Names without a leading letter appear under # at the end.', 'chats'],
  ['contacts-cover-search', 'Cover', 'Search contacts', 'Compare both short addresses before choosing a person named Alex Park.', 'chats'],
  ['contacts-cover-empty', 'Cover', 'No contacts yet', 'Add a contact even when Chats is empty. Nearby peers stay in New chat.', 'chats'],
  ['contacts-cover-none', 'Cover', 'No matching contacts', 'Clear the search to return to the complete directory.', 'chats'],
  ['contacts-open', 'Open', 'Contact details', 'The list stays on the left. Message opens the selected conversation only when you tap it.', 'open'],
  ['contacts-open-blocked', 'Open', 'Blocked contact', 'Saved blocked contacts keep their names and addresses. Unblock requires confirmation.', 'open'],
  ['contacts-seated', 'Seated', 'Contacts', 'Use the list below the fold. Review the saved person above it, even offline.', 'seated-chats'],
  ['contacts-seated-search', 'Seated', 'Search contacts', 'Keep matches above the fold and the keyboard below it.', 'seated-chats'],
  ['contacts-cover-menu', 'Cover', 'Contact menu', 'Touch and hold a saved contact for quick actions. Tap the row to open the full details.', 'chats'],
  ['contacts-cover-share', 'Cover', 'Share contact', 'Review the public name and LXMF address. Choose a saved contact, then send inside MagHop.', 'chats'],
  ['contacts-open-share', 'Open', 'Share contact', 'Keep the public card on the left. Search saved contacts and choose one recipient on the right.', 'open'],
  ['contacts-seated-share', 'Seated', 'Share contact', 'Check the card and destination above the fold. Choose a recipient below it.', 'seated-chats'],
  ['contacts-open-sent', 'Open', 'Sent contact', 'Open the original contact from the outgoing card. Only the public name and address travel.', 'open'],
  ['contacts-cover-received', 'Cover', 'Received contact', 'Add contact opens a review. A message never saves someone automatically.', 'chat'],
  ['contacts-seated-review', 'Seated', 'Review contact', 'Check the address above the fold. The optional name below stays on this device.', 'seated-chats'],
  ['contacts-seated-remove', 'Seated', 'Remove contact', 'Confirm above the fold. Removing a saved contact keeps the conversation and any block.', 'seated-chats'],
  ['contacts-cover-removed', 'Cover', 'Contact removed', 'Return to the same directory and announce the change once. Existing chats stay in place.', 'chats'],
  ['peer-server', 'Cover', 'Active peers', 'Choose any peer on Prometheus One. Back leads to Connection, where the same rows have the same actions.', 'chats'],
  ['peer-pressed', 'Cover', 'Pressed row', 'Press highlights the whole row. Lift to see the person. A drag cancels the press.', 'chats'],
  ['peer-new', 'Cover', 'New peer', 'Check the address before sending a message or reviewing a new contact.', 'chats'],
  ['peer-saved', 'Cover', 'Saved contact', 'Message Maya or open the saved contact. A person with a check means saved on this device.', 'chats'],
  ['peer-blocked', 'Cover', 'Blocked peer', 'Unblock requires confirmation. No chat opens automatically.', 'chats'],
  ['peer-unnamed', 'Cover', 'Unnamed peer', 'The short address identifies the row. Add contact asks for a local name.', 'chats'],
  ['peer-review', 'Cover', 'Review contact', 'Choose a name. Save and stay on the same list, or continue to the chat from the confirmation.', 'chats'],
  ['peer-offline', 'Cover', 'Lost connection', 'The list has changed. The full address remains pinned. A new message waits for a connection.', 'chats'],
  ['peer-open', 'Open', 'Peer actions', 'Connection and the chosen person share the open screen. Fold the device without changing the address.', 'open'],
  ['peer-focus', 'Open', 'Focused row', 'Use the arrow keys to move between rows. Return, Space or Shift+F10 opens the actions.', 'open'],
  ['peer-seated', 'Seated', 'Peer actions', 'Keep the selected identity and its actions above the fold. The source list stays below.', 'seated-chats'],
  ['video-download', 'Cover', 'Download', 'Only the attachment size is known while it downloads.', 'chat'],
  ...['Cover','Open','Seated'].flatMap(pose=>duoPeerSearch.map(([state,title,note])=>[
    'peer-search-'+pose.toLowerCase()+'-'+state,pose,title,note,
    pose==='Cover'?'chats':pose==='Open'?'open':'seated-chats'
  ]))
].map(([id, pose, title, note, layout = id]) => {
  const split = pose === 'Open' || pose === 'Book';
  const [width, height] = split ? [951, 669] : pose === 'Cover' ? [466, 678] : [669, 951];
  return {id, layout, directory:id.startsWith('contacts-'), peer:id.startsWith('peer-'), video:id.startsWith("video-"), pose, title, note, split, list: layout === 'chats' || title === 'Chats' || layout==='seated-chats', width, height};
});

// A transfer fraction and a finished-message count are independent.
const duoRing = percentage => `<svg class="duo-progress" aria-hidden="true" width="17" height="17" viewBox="0 0 17 17" fill="none" stroke="currentColor" stroke-width="2"><circle cx="8.5" cy="8.5" r="7.5" opacity=".2"/><circle cx="8.5" cy="8.5" r="7.5" pathLength="100" stroke-dasharray="${percentage} 100" transform="rotate(-90 8.5 8.5)" stroke-linecap="round"/></svg>`;
