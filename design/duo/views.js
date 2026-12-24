// The prototype, gallery and 3× exports use the same nine screens.
const duoViews = [
  ['chats', 'Cover', 'Chats', 'Choose a chat or pull down to check for messages.'],
  ['chat', 'Cover', 'Chat', 'Write a reply, then open the device to keep writing.'],
  ['open', 'Open', 'Split view', 'Keep the list in view as you read and reply on the flat display.'],
  ['book', 'Book', 'Split view', 'Select a chat on the left. The conversation stays on the right of the fold.'],
  ['upright', 'Upright', 'Chats', 'Use the full width of the flat display to browse chats.'],
  ['upright-chat', 'Upright', 'Chat', 'Return to the list with Back. Open More for chat actions.'],
  ['seated-chats', 'Seated', 'Chats', 'Choose a conversation from one list across both halves.'],
  ['seated-chat', 'Seated', 'Chat', 'Tap the composer below the latest reply to bring up the keyboard.'],
  ['seated', 'Seated', 'Typing', 'Write above the fold. Hide the keyboard to move the composer back down.']
].map(([id, pose, title, note]) => {
  const split = pose === 'Open' || pose === 'Book';
  const [width, height] = split ? [951, 669] : pose === 'Cover' ? [466, 678] : [669, 951];
  return {id, pose, title, note, split, list: title === 'Chats', width, height};
});
