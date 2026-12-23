// The prototype, gallery and 3× exports use the same screens.
const duoViews = [
  ['chats', 'Cover', 'Chats', 'Choose a chat or pull down to check for messages.'],
  ['chat', 'Cover', 'Chat', 'Write a reply, then open the device to keep writing.'],
  ['relay-download', 'Cover', 'Receiving', 'The ring tracks the current download. The count advances when a whole message arrives.', 'chats'],
  ['open', 'Open', 'Split view', 'Keep the list in view as you read and reply on the flat display.'],
  ['book', 'Book', 'Split view', 'Select a chat on the left. The conversation stays on the right of the fold.'],
  ['upright', 'Upright', 'Chats', 'Use the full width of the flat display to browse chats.'],
  ['upright-chat', 'Upright', 'Chat', 'Return to the list with Back. Open More for chat actions.'],
  ['seated-chats', 'Seated', 'Chats', 'Choose a conversation from one list across both halves.'],
  ['seated-chat', 'Seated', 'Chat', 'Tap the composer below the latest reply to bring up the keyboard.'],
  ['seated', 'Seated', 'Typing', 'Write above the fold. Hide the keyboard to move the composer back down.'],
  ['seated-menu', 'Seated', 'Menu', 'Hold any message to bring its preview and actions above the fold. Tap outside to dismiss.', 'seated-chat'],
  ['relay-sending', 'Cover', 'Relay', 'Sending to relay… The paperplane stays beside the original time until the relay accepts the file.', 'chat'],
  ['video-cover', 'Cover', 'Video', 'Play the checked video in the conversation or expand it.', 'chat'],
  ['video-open', 'Open', 'Video', 'Keep Chats visible while you watch a sent video.', 'open'],
  ['video-seated', 'Seated', 'Video', 'Watch above the fold and use the controls below it.', 'seated-chat'],
  ['video-draft', 'Open', 'Draft', 'Change quality, shorten the video or remove a file before sending.', 'open'],
  ['video-download', 'Cover', 'Download', 'Only the attachment size is known while it downloads.', 'chat']
].map(([id, pose, title, note, layout = id]) => {
  const split = pose === 'Open' || pose === 'Book';
  const [width, height] = split ? [951, 669] : pose === 'Cover' ? [466, 678] : [669, 951];
  return {id, layout, video:id.startsWith("video-"), pose, title, note, split, list: layout === 'chats' || title === 'Chats', width, height};
});

// A transfer fraction and a finished-message count are independent.
const duoRing = percentage => `<svg class="duo-progress" aria-hidden="true" width="17" height="17" viewBox="0 0 17 17" fill="none" stroke="currentColor" stroke-width="2"><circle cx="8.5" cy="8.5" r="7.5" opacity=".2"/><circle cx="8.5" cy="8.5" r="7.5" pathLength="100" stroke-dasharray="${percentage} 100" transform="rotate(-90 8.5 8.5)" stroke-linecap="round"/></svg>`;
