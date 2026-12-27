window.PadScenes={
 'Messages':{
 chat:['Conversation','Select a chat or drag the divider. Return sends, Shift-Return adds a line. Click the contact name to open details.'],
 contact:['Contact details','A live link alone gets a dot. Route availability and last heard are separate. At narrow widths details overlay the conversation.'],
 search:['Search messages','Search names, LXMF addresses and safe message text. Choose an excerpt to jump. Drafts and transcripts stay out of search.'],
 unread:['Unread messages','Open at the first unread. Insert later deliveries at the end. Sort only a single received batch by send time.'],
 new:['New chat','Search names or addresses. Under the personal status, show a short address and the time since the last announce or message, such as 45 min ago.'],
 add:['Add contact','Paste the complete LXMF destination, look up a known name or open a QR image. Review the destination before saving.'],
 empty:['First conversation','Open Contacts even before a first chat. Start a conversation or show your own code.'],
 menu:['Message actions','Secondary click or press Shift-F10 on a message. The available controls depend on direction and delivery.'],
 reply:['Reply and react','A quote points back to the original. Esc cancels the draft reference and keeps typed text.'],
 photo:['Photo viewer','Open the full image without a synthetic filename. Esc returns to the same point in the thread.'],
 attachment:['Review attachments','Drop or paste a file to stage it. Check the compressed total against the announced relay limit. This preview uses sample files.'],
 record:['Voice recording','Record, stop, review and add to the draft. The reference uses an existing local clip without requesting a microphone.'],
 transcript:['Voice transcript','Play a local recording at three rates. Scrub or reveal the example transcript. No transcription of files.'],
 audio:['Audio and files','Select a filename for File details. Keep Play separate. The file menu offers Save to Files and Share… with no transcription.'],
 checking:['Checking for messages','Pull down on Chats, use Refresh or press ⌘R. Checking appears on the connection line. Tap that line to open Connection.'],
 offline:['Receiving messages','Show the count on the same line and a ring in the refresh control. Keep the current chat, search and reading position intact.'],
 invalid:['Incoming signatures','Select the time for Message info. Show pending and unavailable checks in neutral text. Keep an invalid signature hidden until Show message.'],
 'relay-sending':['Sending to relay…','The 16 MB file fits this relay’s 20 MB limit. Keep the original time and neutral paper plane until the relay accepts the message. Select the receipt for details.'],
 delivery:['Delivery states','Select a receipt for its timing and route. Retry pending items for 24 hours. An accepted deposit is distinct from delivery.'],
 info:['Message info','Show route and timestamps only where the engine knows them. A receipt confirms delivery to a device.'],
 safety:['Block and report','Review the information in a report before submission. The demo sends nothing.'],
 compact:['Narrow window','The sidebar yields to the thread. Use the sidebar button to change chats without discarding the draft.']
 },
 'First run':{
 onboarding:['Choose your name','Start, restore or import a local identity. Continue to choose the first server. A second installation does not synchronize message history.'],
 'server-choice':['Choose a server','On first setup, Connect uses Prometheus One (1.maghop.app:4242). Custom server changes the action to Continue. Back keeps the selection. Existing installations and Add server keep their own settings.'],
 setup:['Connect to a server','Start with a blank address and port 4242. The optional name is a local label. Back keeps the draft. For local addresses, show a same-network hint inline. Connect starts the connection immediately.'],
 restore:['Restore from backup','Use an encrypted MagHop backup. All example files and passwords are simulated.'],
 import:['Import identity','Review the raw key warning and resulting address. Never accept real keys in this prototype.']
 },
 'Network':{
 connection:['Connection','Open from the transport status under Chats. Inspect servers, announce manually and check offline delivery.'],
 'server-order':['Reorder servers','Press and hold a server for 350 ms, drag, then release to save. A quick click opens details. Option + ↑ or ↓ and Move up or Move down provide alternatives. Enabled servers still connect in parallel.'],
 retry:['Server backoff','Show a server refusing repeated connections without marking the whole app offline while another server is working.'],
 relay:['Offline delivery','Automatic starts with Prefer MagHop inboxes on. Open Details for the full MagHop inbox address. If unavailable, use another compatible relay. Turning off the preference keeps Automatic active.'],
 'relay-fallback':['Using another relay','Automatic keeps Prefer MagHop inboxes on. Show the active relay and explain that MagHop will switch back when it can.'],
 'relay-off':['Offline delivery off','Off stops relay checks, including checks on a previous relay. Stored messages remain on their relay. Direct delivery still works.'],
 'relay-manual':['Choose a relay','Manual uses a single relay. Choose a known relay or enter a propagation address, then review and confirm. Back keeps the current mode.'],
 activity:['Activity log','Press New events to reveal matching arrivals and return to the top. Scrolling up keeps the list still. Empty results show the first match immediately.'],
 diagnostics:['Share log','Review privacy first. Export a local example using sample identifiers.']
 },
 'Settings':{
 profile:['Profile','Open Settings with ⌘,. Review the public name and photo before sharing.'],
 appearance:['Appearance','Pop is the default. Glass uses the alternative material treatment. Appearance is independent of the color scheme.'],
 voice:['Voice notes','Playback preferences and local transcription are separate from regular audio files.'],
 notifications:['Notifications','Choose name and message, name only, or a generic notification.'],
 privacy:['Privacy','Manage local privacy preferences, photo and video metadata, delivery receipts, profile photo access and blocked contacts.'],
 appLock:['App Lock','Set a local PIN before offering Touch ID on eligible hardware. Only sample actions are available here.'],
 locked:['Locked window','Conceal all chat content. Try the sample PIN. Locking this demo is illustrative only.'],
 blocked:['Blocked contacts','Review the blocked list. Unblocking requires confirmation.'],
 identity:['Identity','The identity belongs to this installation. Show the code, back up, or review the consequences of replacing it.'],
 card:['Contact card','Only the public address is encoded. Use initials in the external preview.'],
 backup:['Back up identity','Review the contents of the encrypted identity export. The file is independent of local chat history.'],
 deleteIdentity:['Delete identity','Offer a backup first and explain the consequences before removing an identity.']
 }
};
