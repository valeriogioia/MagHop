/* Tablet-specific states share the same product flows as the iOS library. */
(() => {
 const source=window.PadScenes;
 const {chat,contact,compact,...messages}=source.Messages;
 const layouts={
  chat:['Conversation','Use the plus menu to start a chat. Tap the name to inspect a contact, or swipe right on a message to quote it.'],
  portrait:['Portrait','Two panes leave room for the conversation. Tap the title to open contact details over the thread.'],
  compact:['Compact chat','Return to Chats with the back button. Open the thread again and keep your draft, reply and reading position.'],
  list:['Compact list','In a narrow window the list and selected conversation share a single navigation stack.'],
  contact:['Contact details','Read the full personal status under the name. The lock identifies a private note. The green dot requires a live link.'],
  'contact-public':['Public status','The globe identifies a public note. Show network activity independently and keep the announcement time out of the bio.'],
  'shared-photos':['Shared photos','Open Shared in chat from contact details. See photos by month, view the full frame and return to the original message.'],
  'shared-files':['Shared files','Preview TXT, PDF and playable audio files. Other formats show file details and a link to the message.'],
  'shared-voice':['Shared voice notes','Listen inline, seek or change speed. Open the timestamp for details and the source message.'],
  'shared-links':['Shared links','Inspect the full address before choosing Copy link or Open link. No remote previews load.'],
  sheet:['Contact sheet','In portrait, present details above the conversation. Close the sheet to continue typing in the same thread.'],
  keyboard:['Onscreen keyboard','Keep the editor immediately above the keyboard. Return inserts a line break. Use the send button or press ⌘ Return.'],
  type:['Larger text','Move to a single pane at accessibility sizes. Let the address, message, receipt and player controls wrap.'],
  refresh:['Pull to refresh','Drag Chats down from the top and release to check for offline messages. The refresh button is an equivalent action.'],
  swipe:['Swipe to reply','Drag toward the trailing edge until the reply arrow is ready. Release to quote, or drag back to cancel.'],
  addMenu:['Quick actions','Tap + to start a conversation, add a contact or show your code.'],
  scan:['Scan a code','Simulate scanning a sample QR code. Check the resulting public address before you save it. No camera access is requested.']
 };
 Object.assign(messages,{
  menu:['Message actions','Hold a bubble, secondary-click it or use Shift-F10. Offer reactions and message-specific actions.'],
  add:['Add contact','Scan a code, paste an LXMF address or search known peers by name. Review the destination before saving.'],
  audio:['Audio and files','Keep original names and sizes. Play only verified audio. The file menu offers Save to Files and Share… with no transcription.'],
  offline:['Checking for messages','Pull down on Chats or press ⌘R. Leave the reader anchored when a batch arrives. The sidebar status opens Connection.']
 });
 source['First run'].lan[1]='Explain local access before iPadOS asks for permission. Show the selected server so the user can check it.';
 source.Settings.appLock[1]='Set the local PIN before offering Face ID or Touch ID on eligible hardware. Only sample actions are available.';
 source.Settings.profile[1]='Open Settings from the gear or press ⌘,. Review the public name and photo before sharing.';
 source.Settings.deviceBackups=['Device backups','The device backup preference is independent of the encrypted identity export. Review what each backup includes.'];
 source.Settings.excludeChats=['Exclude chats','Confirm before disabling future inclusion. Cancel preserves the previous choice.'];
 window.PadScenes={Messages:{...layouts,...messages},'First run':source['First run'],Network:source.Network,Settings:source.Settings};
 window.PadFormats={portrait:'portrait',sheet:'portrait',compact:'compact',list:'compact',scan:'portrait',type:'portrait'};
})();
