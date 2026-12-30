/* Tablet-specific states share the same product flows as the iOS library. */
(() => {
 const source=window.PadScenes;
 const {chat,contact,compact,...messages}=source.Messages;
 const layouts={
  chat:['Conversation','Use the plus menu to start a chat. Tap the name to inspect a contact, or swipe right on a message to quote it.'],
  'jump-latest':['Jump to latest message','Scroll through earlier messages, then tap the down chevron above Send to reach the end. Interrupt the glide with a drag.'],
  'jump-keyboard':['Jump while typing','Tap the down chevron to return to the latest message without dismissing the keyboard or losing the draft.'],
  'jump-compact':['Jump in a compact chat','In a single column, the down chevron stays over Send and jumps to the end of the conversation. Resize to try it in split view.'],
  portrait:['Portrait','Two panes leave room for the conversation. Tap the title to open contact details over the thread.'],
  compact:['Compact chat','Return to Chats with the back button. Open the thread again and keep your draft, reply and reading position.'],
  list:['Compact list','In a narrow window the list and selected conversation share a single navigation stack.'],
  contact:['Contact details','Read the full personal status under the name. The lock identifies a private note. The green dot requires a live link.'],
  'contact-public':['Public status','The globe identifies a public note. Show network activity independently and keep the announcement time out of the bio.'],
  'shared-photos':['Shared media','Open Shared in chat from contact details. Filter photos and videos by month, view the full frame and return to the original message.'],
  'shared-files':['Shared files','Play supported audio beneath its file row. Select a filename for details, TXT or PDF preview, and Show in chat.'],
  'shared-voice':['Shared voice notes','Listen inline, seek or change speed. Open the timestamp for details and the source message.'],
  'shared-links':['Shared links','Inspect the full address before choosing Copy link or Open link. No remote previews load.'],
  sheet:['Contact sheet','In portrait, present details above the conversation. Close the sheet to continue typing in the same thread.'],
  keyboard:['Onscreen keyboard','Keep the editor immediately above the keyboard. Return inserts a line break. Use the send button or press ⌘ Return.'],
  type:['Larger text','Move to a single pane at accessibility sizes. Let the address, message, receipt and player controls wrap.'],
  refresh:['Pull to refresh','Drag Chats down from the top and release to check for offline messages. The refresh button is an equivalent action.'],
  swipe:['Swipe to reply','Swipe right 54 pt to arm Reply. Release to quote or drag back below 54 pt to cancel.'],
  addMenu:['Quick actions','Tap + to start a conversation, add a contact or show your code.'],
  scan:['Scan a code','Simulate scanning a sample QR code. Check the resulting public address before you save it. No camera access is requested.']
 };
 Object.assign(messages,{
  menu:['Message actions','Hold a bubble, secondary-click it or use Shift-F10. Offer reactions and message-specific actions.'],
  add:['Add contact','Scan a code, paste an LXMF address or search known peers by name. Review the destination before saving.'],
  audio:['Audio and files','Select a filename for File details. Keep Play separate. The file menu offers Save to Files and Share… with no transcription.']
 });
 source.Settings.appLock[1]='Set the local PIN before offering Face ID or Touch ID on eligible hardware. Only sample actions are available.';
 source.Settings.profile[1]='Open Settings from the gear or press ⌘,. Review the public name and photo before sharing.';
 source.Settings.deviceBackups=['Device backups','The device backup preference is independent of the encrypted identity export. Review what each backup includes.'];
 source.Settings.excludeChats=['Exclude chats','Confirm before disabling future inclusion. Cancel preserves the previous choice.'];
 window.PadScenes={Messages:{...layouts,...messages},'First run':source['First run'],Network:source.Network,Settings:source.Settings};
 window.PadFormats={'instant-large':'portrait','instant-update':'compact','jump-compact':'compact',portrait:'portrait',sheet:'portrait',compact:'compact',list:'compact',scan:'portrait',type:'portrait'};
})();
