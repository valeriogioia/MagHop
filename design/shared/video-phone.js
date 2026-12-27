/* MagHop 0.3.0. Extend the existing composer, photo fit, receipts and media library.
   This is a local design preview. No capture, upload, real file write or autoplay. */
const viPhone=(()=>{
 const boards=[
 ['mvp-video-compose','Video · Attach',[
  ['viAttach','Attach','Use the same paperclip and four actions. Photo library and Camera now include video.','VoiceOver|Attach. Photo library, photos and videos. Camera, take a photo or record a video. Files. Voice note.','viLibrary,viCamera,maFiles,maMic'],
  ['viLibrary','Photo library','Choose one photo or video in the system picker. Cancel keeps the current draft. Files uses the same size checks and sends the selected video unchanged.','Selection|Use the system’s item labels. For this clip say “Video, 18 seconds”. Apply Remove metadata to the outgoing copy from Photo library or Camera.','viDraft,viReplace,viCamera,viFileDraft'],
  ['viCamera','Camera','Use the system camera’s Photo and Video modes. Show the captured video for review before adding it.','Permissions|Ask for camera access on use and microphone access when recording with sound. On denial preserve the draft and offer Photo library. VoiceOver reads “Use video, 18 seconds”.','maCamera,viLibrary,viPreparing'],
  ['viDraft','Preview','Start with Small. Show the final video size and length separately from the entire encoded message. Keep the original local source for edits. This example starts with Remove metadata off.','VoiceOver|“Preview video, Lake trail.mov, 18 seconds, 3.8 MB.” Shorten, Remove video and the three quality choices have individual targets. Read selected quality and the new total once.','viMixed,viTrim,viPreparing,viDirect,viPrivacyOff,viPrivateDraft'],
  ['viMixed','Video and file','One video, a caption and named files share a message. The total includes text, files, video and encoding overhead. Removing one item leaves the rest intact.','Selection|A second video, inline photo or voice note requires replacement. Never remove the original on cancellation. Read each file name and size with its own Remove action.','viReplace,viLimit,viDirect,viChat']]],
 ['mvp-video-prepare','Video · Prepare',[
  ['viTrim','Shorten','Open the system trimming view on a copy. Done prepares the selected range. Cancel preserves the previous edit. With Remove metadata off, the copy keeps the original details.','VoiceOver|Adjustable Start and End controls state their times. Read the resulting duration. Respect the system’s trim gestures, Reduce Motion and selection feedback.','viPreparing,viDraft,viPrivateTrim'],
  ['viPreparing','Preparing','Compress on this device. Keep the composer editable and disable Send until a complete output passes size checks. Cancel discards only temporary work.','VoiceOver|“Preparing video, 42 percent. Cancel.” Announce start, coarse progress and completion. Choose Finish preparing or Simulate failure below the screen to test the result.','viDraft,viCancelled,viFailed'],
  ['viCancelled','Cancelled','Keep the source video, quality, selected range, files and caption. Offer Prepare video or Remove video.','VoiceOver|“Preparation cancelled. Draft kept.” Return focus to Prepare video. Never send the original as a fallback.','viPreparing,viDraft'],
  ['viFailed','Preparation failed','Keep edits intact. Try again starts one fresh preparation. Offer Shorten or a different quality without changing the original.','VoiceOver|“Couldn’t prepare video. Your draft is safe. Try again.” Announce the failure once and keep focus near the recovery action.','viPreparing,viTrim,viDraft'],
  ['viReplace','Replace photo','Ask before exchanging an existing photo for the selected video. The caption and files stay in place.','VoiceOver|Read the confirmation as an alert. Cancel returns to the previous attachment. Apply the same rule to a second video.','viMixed,maPhoto']]],
 ['mvp-video-limits','Video · Limits',[
  ['viLimit','Over 25 MB','Even Small exceeds the limit in this example. Keep the draft, disable Send and offer Shorten or Remove. Never bypass the 25 MB limit with direct delivery.','VoiceOver|“Message too large. 26.6 MB total. Limit 25 MB. Shorten video or remove an attachment.” Check the complete encoded bytes after every edit.','viTrim,viDraft,viDirect'],
  ['viDirect','Send directly?','This message fits the app’s limit but exceeds the selected relay’s announced limit. Use the existing confirmation. Only direct delivery is possible for this size.','VoiceOver|Read the total, relay limit and compatibility warning together. “Send directly” starts the normal retry window. “Keep editing” preserves all items. Never imply that a path guarantees receipt.','viWaiting,viSend,viStored'],
  ['viLarge','Large text','Stack the existing segmented control, use a scrolling attachment tray and keep the text field reachable. Let labels, errors and captions wrap.','Access|Keep each control at least 44 by 44 pt. Use a dark backing for white player controls, fixed contrast for captions and text with every progress bar. With Reduce Motion, replace values without animated interpolation.','viDraft,viInline,viSubtitles']]],
 ['mvp-video-privacy','Photos and videos · Privacy',[
  ['viPrivacyOff','Off by default','Settings → Privacy → Photos and videos. One switch covers photos and videos added from Photo library and Camera.','Scope|The switch starts off. Apply changes to unsent copies before sending. Keep originals and previously sent attachments unchanged.','viPrivacyOn,viDraft,viTrim,maPhoto'],
  ['viPrivacyOn','Remove metadata','Turn on Remove metadata to remove the date, location and camera details from outgoing copies at every quality.','VoiceOver|Read the switch name, value and note together. Scrolling must keep the explanation and the Files exception accessible at larger text sizes.','viPrivateDraft,viPrivateTrim,viMetadataFailed,viFileDraft,viPrivacyOff'],
  ['viPrivateDraft','Original quality','This trimmed clip uses Original with Remove metadata on. Original preserves quality. It still removes the selected details.','Preparation|Apply the switch after trimming and compression. Verify the outgoing copy before enabling Send and calculate its final size.','viPrivateTrim,viMetadataFailed,viFileDraft,viPrivacyOn,viDraft'],
  ['viPrivateTrim','Shorten with privacy on','Only the copy changes. Show how the switch affects that copy under the trim controls, including at Original quality.','VoiceOver|Read the note after the time selectors. Cancel preserves the previous range and draft. Done prepares a new copy.','viPrivateDraft,viTrim,viMetadataFailed'],
  ['viMetadataFailed','Couldn’t remove details','Disable Send. Keep the caption and other files. Offer Remove video or select another clip through Attach. Never send the source as a fallback.','VoiceOver|Announce the filename and recovery once. Keep Remove video beside the error. Do not offer a shortcut through Original or a lower quality.','viPrivateDraft,viPrivacyOn,viFileDraft'],
  ['viFileDraft','Added from Files','A photo or video selected through Files on iPhone or iPad keeps its original bytes, even with Remove metadata on. Omit Shorten and quality choices.','Limits|Check the complete message size. For an oversized file, choose a smaller one. To change the video or remove its details, add it from Photo library instead.','viPrivacyOn,viPrivateDraft,viAttach']]],
 ['mvp-video-send','Video · Send',[
  ['viWaiting','Waiting for link','Keep the outgoing poster and original time while waiting for a link. If no path exists, use Waiting for path. Stop sending remains available.','VoiceOver|“Video, 18 seconds. Waiting for link. Stop sending.” Use the original 24-hour retry deadline. Never send an over-limit message through a relay.','viSend,viStopped'],
  ['viSend','Sending','Show confirmed unique bytes across segments. Make no time estimate and never count retransmitted parts twice.','VoiceOver|“Sending video, 1.4 of 3.8 MB.” Announce coarse milestones and changes in state once. Keep the same bubble, time and caption.','viPaused,viStored,viChat'],
  ['viPaused','Interrupted','Keep recoverable parts and continue within the current window when possible. Retry automatically while the app is open. Stop sending ends retries.','VoiceOver|“Transfer interrupted. Waiting for link. Stop sending.” Pause the transfer without reporting a terminal failure.','viSend,viStopped'],
  ['viStopped','Stopped','Show the usual neutral stopped receipt. Try again starts a fresh 24-hour window. At expiry use the actual terminal reason.','VoiceOver|“Not delivered. Sending stopped. Try again. Delete message.” Confirm any local deletion and explain what is removed.','viSend,retryExpired,failedConfirm'],
  ['viStored','Stored on relay','This relay advertises a 5 MB limit. Store only after checking the whole encoded size and receiving acceptance. Files remain ordinary video attachments for other clients.','VoiceOver|“Video, 18 seconds. Stored for delivery.” Do not say Delivered until a delivery proof or matching receipt arrives.','viInfo,viChat,offStored']]],
 ['mvp-video-receive','Video · Receive',[
  ['viReceive','Downloading','Notify with Attachment when previews allow. Keep text hidden through the first check. Use the generic attachment row. No preview, name, duration, caption, aspect ratio or Play until the complete message passes its checks.','VoiceOver|“Downloading attachment, 1.4 of 3.8 MB.” Speak milestones, pauses and completion once. A download never starts playback.','viInterrupted,viChecking'],
  ['viInterrupted','Download interrupted','Keep the same size-only row. Resume from verified parts when possible. Otherwise wait for a fresh transfer. No inline Try again.','VoiceOver|“Download interrupted, 1.4 of 3.8 MB.” No poster or player.','viReceive,viChecking'],
  ['viChecking','Checking attachment','All bytes have arrived. Keep the same neutral row until checks finish. Decode and generate a local poster only afterwards.','VoiceOver|“Checking attachment, 3.8 MB.” Do not publish a video preview in Chats, notifications or Shared in chat yet.','viChat,viUnsupported,viInvalid'],
  ['viInvalid','Check failed · proposed','Reserved for a future failed integrity check. Discard the unsafe copy. Never preview, play, export or index unchecked bytes. Keep a safe explanation and a retry if the source remains available.','VoiceOver|“Couldn’t verify attachment. Try again.” A failed integrity check is different from a verified file with an unsupported codec.','viReceive,viUnsupported'],
  ['viUnsupported','Unsupported video','For a complete verified file that this device cannot play, keep its original name and bytes. Offer Save to Files and Share.','VoiceOver|“Lake trail.mov, 3.8 MB. Can’t play this format. Save to Files. Share.” Omit unavailable playback actions.','viFiles,viShare,viInfo'],
  ['viMissing','Missing copy','Keep the message and caption. Explain that the local copy is missing. Remove stale playback and export actions. Never fetch the file automatically.','VoiceOver|“Video no longer on this device.” Only offer actions that can still succeed.','viRemoved,viInfo']]],
 ['mvp-video-chat','Video · Watch',[
  ['viChat','Ready in chat','Tap Play to watch inline with sound. The expand control opens the full player paused. Use the existing caption, quote, reaction and receipt positions.','VoiceOver|“Maya Chen. Play video with sound, 18 seconds.” Read the caption separately. When quoting a video use its caption, or “Video, 18 seconds” when there is none.','viInline,viPlayer,viPortrait,viShapes'],
  ['viPortrait','Portrait','Fit the full frame using the same measurements as photos. Never crop or stretch a video in a message.','Access|Keep the duration readable and Play clear of the caption. Expand keeps the full frame visible at the original aspect ratio.','viShapes,viPlayer'],
  ['viShapes','Square and wide','Use the complete frame. On very narrow or short clips move transport controls into their own band to preserve the minimum hit areas.','Access|The playback target keeps a spoken duration even when it moves off the image. Letterbox with a neutral dark surface.','viPortrait,viChat'],
  ['viInline','Inline controls','Only Play starts sound. Pause any playing voice note or other video. Pause when the player scrolls away or the app enters the background. Never resume automatically.','Preview|This board illustrates playback at seven seconds. The browser simulates a playhead using a still image. VoiceOver offers Pause, adjustable position, Mute and Full screen.','viPlayer,viSubtitles,viSave'],
  ['viPlayer','Full screen','Opening the player does not start playback. Carry position, volume and caption choices between views. Close restores the originating message or the media grid.','VoiceOver|“Video, 7 seconds of 18.” Expose Close, Play with sound, adjustable position, Mute, Captions, Save and Share. Do not speak each second.','viSubtitles,viSave,viShare'],
  ['viSubtitles','Captions','Offer only tracks carried by the verified video. Respect the system caption preference and keep captions clear of the transport controls.','VoiceOver|“Captions, English, selected.” Keep controls and captions visible on a high-contrast backing. No invented captions for files without a track.','viPlayer,viInline']]],
 ['mvp-video-library','Video · Find',[
  ['viMedia','Shared videos','In Shared in chat, choose Media and then Videos. Search this contact’s locally available videos by file name or caption. Keep the ready duration on each thumbnail.','VoiceOver|“Lake trail.mov. Video, 18 seconds. Open.” Open paused and restore the active filter on return.','viPlayer,shPhotos,viInfo'],
  ['viChats','Chats','Use the caption as a preview when present. Otherwise use Video with the checked duration. Do not expose a file name as the caption.','VoiceOver|“Maya Chen. Video, 18 seconds.” Use the usual time and unread count. Open the source conversation.','viChat,viAlert'],
  ['viAlert','Notification','Use the short caption or video preview only when the existing notification policy permits message content. Do not include an image.','Privacy|Name only uses the contact name and New message. Hidden uses MagHop and New message. Respect App Lock before opening.','viChats,viChat,npFull'],
  ['viInfo','Message info','Reuse Delivery and Attachments. Include the verified file’s name, duration, size, route and recorded acceptance or receipt.','VoiceOver|Read the file and its actions independently. The stored example names its actual relay. Keep a removed item unavailable after deletion.','viSave,viDelete,viStored']]],
 ['mvp-video-storage','Video · Keep or remove',[
  ['viSave','Save video','Keep received content inside the app by default. Saving or sharing creates an external copy that retains metadata, including date and location.','VoiceOver|“Save video. Save to Photos. Save to Files. Share.” Request Photos access only for an explicit save.','viFiles,viDenied,viShare'],
  ['viFiles','Save to Files','Use the system document exporter with the original name. Cancel leaves the local message unchanged.','VoiceOver|“Save Lake trail.mov to Files.” Keep the system’s folder navigation, name field and conflict handling.','viSave,viUnsupported'],
  ['viShare','Share video','Present the verified file in the system share sheet. Send only the selected video. Keep the file’s existing date, location and other metadata.','VoiceOver|“Share video. Lake trail.mov, 3.8 MB.” Use the system’s destination labels. Cancel returns to the same position.','viPlayer,viSave'],
  ['viDenied','Photos access off','Offer Save to Files and Open Settings after a denial. No repeated permission prompt. Keep the copy in the chat.','VoiceOver|“Photos access is off. Save to Files or open Settings.” Focus the recovery actions.','viFiles,viSave'],
  ['viDelete','Remove video','Confirm local removal. Preserve the message, its caption, other files and any copies already exported.','VoiceOver|“Remove video from this device?” Read the consequences and present Cancel and the destructive Remove action.','viRemoved,viInfo'],
  ['viRemoved','Removed','Remove the local bytes and cached poster. Keep the text and a quiet removed state. Do not offer playback or export on a removed copy.','VoiceOver|“Video removed from this device.” Return focus to the message.','viMissing,viChat']]]
 ];

 const ids=boards.flatMap(b=>b[2].map(row=>row[0])),has=id=>ids.includes(id);
 const source='shared/chat/cabin.jpg',name='Lake trail.mov',caption='The bridge is open again.';
 const qualities={Small:3800000,Medium:9600000,Original:28400000};
 const privacy=new Set(['viPrivacyOff','viPrivacyOn']);
 const privateDrafts=new Set(['viPrivateDraft','viPrivateTrim','viMetadataFailed','viFileDraft']);
 const isDraft=id=>privateDrafts.has(id)||boards.slice(0,3).some(b=>b[2].some(r=>r[0]===id));
 const isTrim=id=>id==='viTrim'||id==='viPrivateTrim';
 const fileName='Lake.mp4',fileBytes=16000000;
 const displayName=v=>v.fromFiles||v.failedSample?fileName:name;
 const hidden=['viReceive','viInterrupted','viChecking','viInvalid'];
 const outgoing=['viWaiting','viSend','viPaused','viStopped','viStored'];
 const dialogFrames=['viAttach','viLibrary','viCamera','viDirect','viReplace','viDelete','viSave','viShare','viFiles','viDenied'];
 const glyphs={
  video:'<rect x="3" y="5" width="13" height="14" rx="3"/><path d="m16 10 5-3v10l-5-3z"/>',
  expand:'<path d="M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6"/>',
  sound:'<path d="M3 9h4l5-4v14l-5-4H3zM16 8q4 4 0 8m2-11q7 7 0 14"/>',
  silent:'<path d="M3 9h4l5-4v14l-5-4H3zm13 1 5 5m0-5-5 5"/>',
  cut:'<circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="m8 8 12 12M8 16 20 4"/>',
  cc:'<rect x="2" y="5" width="20" height="14" rx="3"/><path d="M10 10a2.5 2.5 0 1 0 0 4m8-4a2.5 2.5 0 1 0 0 4"/>',
  save:'<path d="M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5"/>'
 };
 const ico=g=>glyphs[g]?'<svg class="glyph" viewBox="0 0 24 24" aria-hidden="true">'+glyphs[g]+'</svg>':icon(g);
 const btn=(id,label,body='',cls='ma-flat',extras='')=>'<button type="button" class="'+cls+'" data-vi="'+id+'" aria-label="'+h(label)+'" '+extras+'>'+(body||h(label))+'</button>';
 const nav=(id,label,glyph)=>btn(id,label,ico(glyph),'mv-circle');
 const action=(id,label,glyph,alt=label)=>btn(id,alt,ico(glyph)+h(label),'ma-flat ma-choice');
 const sheet=(title,body)=>maSheet(title,body).replace('data-ma="close"','data-vi="close"');
 const dialog=(title,body,options)=>maDialog(title,body,[['close','Cancel'],...options],'vi');
 const messageSize=v=>maTotal({...v,items:v.items.filter(k=>k!=='video')})+(v.items.includes('video')?v.bytes+32:0);
 const staged=v=>!['viPreparing','viFailed','viCancelled','viMetadataFailed'].includes(v.frame);
 const blocked=v=>!staged(v)||messageSize(v)>25000000;
 const dimensions={wide:[1080,720],portrait:[1080,1920],square:[1080,1080],trail:[2400,480]};
 const at=(v)=>v.end-v.start;
 let live,transition=false,timer,focusAfter,playerObserver;
 function base(frame,snapshot=false){
  const draft=isDraft(frame),limit=frame==='viLimit',trim=isTrim(frame)||frame==='viPrivateDraft';
  const original=frame==='viPrivateDraft'||frame==='viPrivateTrim',fromFiles=frame==='viFileDraft';
  const empty=['viAttach','viCamera','viLibrary'].includes(frame);
  return {frame,videoDraft:true,peer:rhMaya,text:frame==='viLarge'?'The lake.':draft?caption:'',sentText:caption,
   items:empty||!draft?[]:frame==='viMixed'?['video','route']:['video'],
   removeMetadata:privateDrafts.has(frame)||(!snapshot&&MediaPrivacy.enabled),fromFiles,failedSample:frame==='viMetadataFailed',
   quality:original?'Original':'Small',bytes:fromFiles?fileBytes:original?Math.round(qualities.Original*12/18):limit?26600000:qualities.Small,relayLimit:frame==='viStored'?5000000:256000,
   sourceLength:limit?126:18,start:trim?2:0,end:limit?126:trim?14:18,
   position:['viInline','viSubtitles','viPlayer','viSave','viShare','viFiles','viDenied'].includes(frame)?7:0,
   muted:false,playing:false,cc:frame==='viSubtitles',shape:frame==='viPortrait'?'portrait':'wide',
   origin:'video:'+rhMaya.addr,returnTo:'',dialog:'',files:[],status:frame==='viUnsupported'?frame:'viChat',notice:'',reaction:true};
 }
 function prepare(frame){
  clearInterval(timer);playerObserver?.disconnect();
  if(privacy.has(frame))MediaPrivacy.enabled=frame==='viPrivacyOn';
  if(!has(frame)||privacy.has(frame)){live=null;return}
  if(!transition||!live)live=base(frame);
  live.frame=frame;live.playing=false;
  mvState.recipient=live.peer;
 }
 function go(frame,patch={},focus=''){
  Object.assign(live, {dialog:'',notice:''},patch);
  transition=true;focusAfter=focus;
  try{visit(mid(frame),false)}finally{transition=false}
 }
 function fromLibrary(){
  live=base('viPlayer');
  const library={origin:shOrigin,query:$('#mock .sc-query input')?.value,top:$('#mock .sc-feed')?.scrollTop||0,
   screen:$('#mock [data-sc="kind:videos"]')?.getAttribute('aria-pressed')==='true'?'viMedia':'shPhotos'};
  go('viPlayer',{returnTo:'viMedia',position:0,library},'play');
 }
 function returnToLibrary({origin,query,screen,top}){
  shOrigin=origin;visit(mid(screen),false);
  if(query!==undefined){
   $('#mock .sh-host [data-sc="search"]')?.click();
   const field=$('#mock .sc-query input');
   if(field){field.value=query;field.dispatchEvent(new Event('input',{bubbles:true}))}
  }
  const feed=$('#mock .sc-feed');
  if(feed)feed.scrollTop=top;
  $('#mock .sc-feed [data-sc="item:movie-lake"]')?.focus({preventScroll:true});
 }
 function picker(camera,existing=false){
  const photo=existing?'data-ma="addPhoto"':'data-vi="photo"';
  const use=existing?'enterVideo':'choose';
  const candidate='<img alt="" src="'+source+'"><span class="vi-duration">'+ico('video')+'0:18</span>';
  const content=camera?
   '<div class="vi-captured">'+candidate+'</div><div class="vi-pick-actions">'+btn('retake','Retake')+btn(use,'Use video, 18 seconds','Use video')+'</div>':
   '<div class="vi-picker">'+btn(use,'Video, 18 seconds',candidate,'vi-choice')+
    '<button type="button" class="vi-choice" '+photo+' aria-label="Select photo of the cabin">'+maImageTag('')+'</button>'+
    '<button type="button" class="vi-choice" '+photo+' aria-label="Select portrait of Maya" data-vi-photo="portrait">'+maImageTag('',{photoKey:'portrait'})+'</button></div>';
  return (existing?maSheet:sheet)(camera?'Review video':'Photo library',content);
 }
 const figure=()=>'<span class="vi-thumb"><img alt="" src="'+source+'">'+ico('video')+'</span>';
 function progress(text,amount){
  return '<div class="ma-progress" role="group"><progress max="100" value="'+amount+'" aria-label="'+h(text)+'"></progress>'+h(text)+'</div>';
 }
 function budget(v){
  if(!v.items.length)return '';
  if(v.frame==='viMetadataFailed')return '';
  if(!staged(v)){
   if(v.frame==='viPreparing')return '<div class="vi-status">'+progress('Preparing video · 42%',42)+btn('cancel','Cancel preparation','Cancel')+'</div>';
   const error=v.frame==='viFailed';
   return '<div class="vi-status"><span class="'+(error?'bad':'')+'">'+(error?'Couldn’t prepare video. Your draft is safe.':'Preparation cancelled.')+'</span>'+btn('prepare',error?'Try again':'Prepare video')+'</div>';
  }
  const bytes=messageSize(v),large=bytes>1000000,over=bytes>25000000,relay=bytes>v.relayLimit;
  const title=over?'Message too large':relay?'Over the '+maSize(v.relayLimit)+' relay limit':'Large message';
  const reason=over?(v.fromFiles?'Choose a smaller file or remove an attachment to stay within 25 MB.':'Shorten the video or remove a file to stay within 25 MB.'):
   (large?'MagHop 0.1.0 accepts up to 1 MB. ':'')+(relay?(v.frame==='viLarge'?'Send directly.':'Send directly when a link is available.'):'');
  return '<div class="ma-total"><span>'+v.items.length+(v.items.length===1?' attachment':' attachments')+'</span><strong>'+maSize(bytes)+' total</strong></div>'+
   (over||relay||large?'<div class="ma-notice"><strong>'+ico('caution')+title+'</strong><p>'+reason+'</p></div>':'');
 }
 function fileItem(k,draft=false){
  const file=maItems[k];
  return '<div class="ma-item"><span class="ma-file">'+ico(file.glyph)+'</span>'+mvText(file.name,maSize(file.bytes))+
   (draft?btn('remove-'+k,'Remove '+file.name,ico('cardClose')):'')+'</div>';
 }
 function tray(v){
  if(v.frame==='viReplace'&&!v.dialog){
   const prior=v.previous||{...v,items:['photo']};
   return maTray(prior);
  }
  if(!v.items.length)return '';
  const quality='<div class="ma-quality"><div class="seg" role="group" aria-label="Video quality">'+Object.keys(qualities).map(q=>
   btn('quality-'+q,q,'',q===v.quality?'selected':'','aria-pressed="'+(q===v.quality)+'"')).join('')+'</div></div>';
  const sub=maTime(at(v))+(staged(v)?' · '+maSize(v.bytes):'');
  const failed=v.frame==='viMetadataFailed',title=displayName(v);
  const artwork=v.fromFiles?'<span class="ma-file">'+ico('alPage')+'</span>':figure();
  const clip=btn('preview','Preview video, '+title+', '+at(v)+' seconds'+(staged(v)?', '+maSize(v.bytes):''),artwork+mvText(title,sub),'ma-flat vi-card');
  const video=failed?'<div class="ma-item">'+clip+'</div><div class="vi-details-error"><p>'+h(MediaPrivacy.error(title))+'</p>'+btn('remove-video','Remove video')+'</div>':
   '<div class="ma-item">'+clip+btn('remove-video','Remove video',ico('cardClose'))+'</div>'+
   (v.fromFiles?'':quality)+'<div class="vi-tools">'+(v.fromFiles?'':btn('trim','Shorten video',ico('cut')+'Shorten'))+
   '<span>'+h(MediaPrivacy.draft(v.removeMetadata,v.fromFiles))+'</span></div>';
  return '<div class="ma-draft">'+mvCard(v.items.map(k=>k==='video'?video:fileItem(k,true)).join(''))+'<div data-budget>'+budget(v)+'</div></div>';
 }
 function update(field){
  live.text=field.value;
  const target=field.closest('.mv-compose').querySelector('[data-budget]');
  if(target)target.innerHTML=budget(live);
 }
 function trim(v){
  const pct=t=>100*t/v.sourceLength+'%';
  return '<div class="vi-editor"><header>'+btn('close','Cancel')+'<strong>Shorten video</strong>'+btn('done','Done')+'</header>'+
   '<div class="vi-canvas"><img alt="Video preview" src="'+source+'"></div>'+
   '<div class="vi-times"><span data-start>'+maTime(v.start)+'</span><strong data-length>'+maTime(at(v))+'</strong><span data-end>'+maTime(v.end)+'</span></div>'+
   '<div class="vi-film" style="--left:'+pct(v.start)+';--right:'+pct(v.end)+'">'+
   '<div class="vi-strip"><span></span></div>'+
   ['start','end'].map(k=>'<input type="range" min="0" max="'+v.sourceLength+'" value="'+v[k]+'" aria-label="'+(k==='start'?'Start':'End')+'" aria-valuetext="'+maTime(v[k])+'" data-vi-trim="'+k+'">').join('')+'</div>'+
   '<p class="vi-details-note">'+h(MediaPrivacy.trim(v.removeMetadata))+'</p></div>';
 }
 function videoControls(v,full=false){
  const p=v.playing?'Pause video':v.muted?'Play video muted':'Play video with sound';
  return '<div class="vi-transport">'+btn('play',p,ico(v.playing?'maPause':'maPlay'))+
   '<div class="vi-scrub"><input type="range" data-vi-seek min="0" max="'+at(v)+'" value="'+v.position+'" aria-label="Video position" aria-valuetext="'+v.position+' seconds of '+at(v)+'"><span data-vi-elapsed>'+maTime(v.position)+'</span><span>'+maTime(at(v))+'</span></div>'+
   btn('mute',v.muted?'Unmute':'Mute',ico(v.muted?'silent':'sound'))+
   (full?btn('captions','Captions, English',ico('cc'),'ma-flat','aria-pressed="'+v.cc+'"'):btn('expand','Full screen',ico('expand')))+'</div>';
 }
 const subtitle=v=>v.cc?'<span class="vi-subtitle">We made it to the lake.</span>':'';
 function poster(v,shape,inline=false){
  const [w,height]=dimensions[shape],fit=maPhotoFit({w,h:height});
  const style='style="--vi-width:'+fit.width+'px;--vi-height:'+fit.height+'px"';
  return '<div class="vi-render '+(inline?'vi-active ':'')+shape+'" '+style+'><div class="vi-frame"><img alt="" src="'+source+'">'+subtitle(v)+
   (inline?'':btn('start','Play video with sound, '+at(v)+' seconds',ico('maPlay'),'vi-play','data-shape="'+shape+'"')+'<div class="vi-overlay"><span class="vi-duration">'+maTime(at(v))+'</span>'+
    btn('expand','Open video full screen',ico('expand'),'vi-expand','data-shape="'+shape+'"')+'</div>')+'</div>'+(inline?videoControls(v):'')+'</div>';
 }
 function player(v){
  return '<section class="vi-stage" aria-label="Video"><header>'+btn('close','Close player',ico('cardClose'))+'<strong>Video</strong>'+
    (v.preview?'':btn('save','Save video',ico('save'))+btn('share','Share video',ico('cardShare')))+'</header>'+
    '<div class="vi-canvas"><div class="vi-full '+v.shape+'"><img src="'+source+'" alt="">'+subtitle(v)+'</div></div>'+videoControls(v,true)+'</section>';
 }

 function receipt(id,label,glyph,time='09:41'){
  return btn(id,'Message info, '+time+(label?', '+label:''),time+(label?' · '+ico(glyph)+h(label):' ')+ico('info'),'ma-receipt');
 }
 function ready(v,frame,shape,own=false){
  const pair=frame==='viChat',extra=frame==='viShapes',playing=frame==='viInline';
  const label=own?'Delivered':'',time=own?'09:41':'09:37';
  const quote=pair&&own?btn('original','Show original message. Maya Chen. Video, 18 seconds',replyExcerpt({author:mvLabel(v.peer),text:'Video · 0:18'}),'reply-quote'):'';
  const captionLine=!extra&&(!pair||own)&&v.sentText?'<div class="ma-caption">'+h(v.sentText)+'</div>':'';
  const stamp=receipt('info',label,'proved',time);
  const reaction=pair&&!own&&v.reaction?'<div class="rx-foot">'+btn('reaction','Remove heart reaction','<span aria-hidden="true">❤️</span>','rx-chip mine')+stamp+'</div>':stamp;
  return '<article class="ma-message ma-has-photo '+(own?'out':'in')+'" aria-label="'+h(own?'You':mvLabel(v.peer))+'"><div class="ma-bubble">'+quote+
   poster(v,shape,playing)+(own?v.files.map(k=>fileItem(k)).join(''):'')+captionLine+'</div>'+reaction+'</article>';
 }
 function sent(v,frame){
  const statuses={viWaiting:['Waiting for link','time'],viSend:['Sending','relayUp'],viPaused:['Waiting for link','time'],viStopped:['Not delivered: Sending stopped.','stopCycle'],viStored:['Stored for delivery','relayTray']};
  const [label,glyph]=statuses[frame],terminal=frame==='viStopped',stored=frame==='viStored';
  const bytes=v.sentBytes||3800000;
  const details=frame==='viSend'?progress('Sending '+maSize(Math.round(bytes*.37/100000)*100000)+' of '+maSize(bytes),37):
   frame==='viPaused'?'<div class="ma-progress">Transfer interrupted.</div>':'';
  const actions=(terminal?btn('retry','Try again'):'')+
   (terminal?btn('deleteMessage','Delete message',ico('idTrash'),'ma-flat ma-red'):stored?'':btn('stop','Stop sending'));
  return '<article class="ma-message ma-has-photo out" aria-label="You"><div class="ma-bubble">'+poster(v,v.shape)+
   v.files.map(k=>fileItem(k)).join('')+(v.sentText?'<div class="ma-caption">'+h(v.sentText)+'</div>':'')+'</div>'+
   (frame==='viSend'?btn('info','Message info. Sending video, 37 percent.',details,'ma-receipt vi-progress-link'):receipt('info',label,glyph)+details)+
   (actions?'<div class="ma-actions">'+actions+'</div>':'')+'</article>';
 }
 function receive(v,frame){
  const details={
   viReceive:['Attachment','Downloading 1.4 MB of 3.8 MB'],
   viInterrupted:['Download interrupted','1.4 MB of 3.8 MB'],
   viChecking:['Checking attachment…','3.8 MB'],
   viInvalid:['Couldn’t verify attachment','3.8 MB'],
   viUnsupported:[name,'3.8 MB · Can’t play this format'],
   viMissing:['Video no longer on this device',''],
   viRemoved:['Video removed from this device','']
  };
  const [label,sub]=details[frame],pending=hidden.includes(frame),partial=['viReceive','viInterrupted'].includes(frame);
  const help=frame==='viUnsupported'?btn('files','Save to Files')+btn('share','Share'):frame==='viInvalid'?btn('retryDownload','Try again'):'';
  return '<article class="ma-message in vi-file"><div class="ma-bubble"><div class="ma-item"><span class="ma-file">'+
   ico(pending?'maClip':frame==='viUnsupported'?'video':'alPage')+'</span>'+mvText(label,partial?'':sub)+'</div>'+
   (partial?progress(sub,37):'')+(!pending?'<div class="ma-caption">'+h(v.sentText)+'</div>':'')+'</div>'+
   (pending?'':receipt('info','','time'))+(help?'<div class="ma-actions">'+help+'</div>':'')+'</article>';
 }
 function chat(v,frame,snapshot){
  const draft=isDraft(frame),a=frame==='viLarge';
  const title='<div class="mv-nav">'+nav('back','Back to Chats','back')+rhHeader(v.peer,{...rhEvidence(v.peer),open:frame==='viSend'||frame==='viReceive'})+'</div>';
  let thread='<div class="mv-day">Today</div>';
  if(draft){
   if(!a)thread+=mvMessage('How was the walk to the lake?','09:34','','',mvLabel(v.peer))+
    mvMessage('We took the north trail.','09:35','Delivered')+mvMessage('Can you show me the crossing?','09:36','','',mvLabel(v.peer));
  }else if(outgoing.includes(frame)){
   thread+=mvMessage('Is the bridge still closed?','09:36','','',mvLabel(v.peer))+sent(v,frame);
  }else if(hidden.includes(frame)||['viUnsupported','viMissing','viRemoved'].includes(frame)){
   thread+=mvMessage('How’s the north trail?','09:34','Delivered')+
    mvMessage('We made it to the lake.','09:35','','',mvLabel(v.peer))+receive(v,frame);
  }else if(frame==='viShapes')thread+=ready(v,frame,'square')+ready(v,frame,'trail',true);
  else if(frame==='viChat')thread+=ready(v,frame,'wide')+ready(v,frame,'wide',true);
  else thread+=mvMessage('How’s the north trail?','09:34','Delivered')+ready(v,frame,v.shape);
  return title+'<div class="mv-body mv-thread ma-chat">'+thread+'</div>'+mvComposer(frame,v.peer,snapshot,v);
 }
 function info(v){
  const removed=['viRemoved','viMissing'].includes(v.status),stored=v.status==='viStored',sending=outgoing.includes(v.status);
  const status=stored?'Stored for delivery':({viWaiting:'Waiting for link',viPaused:'Waiting for link',viSend:'Sending',viStopped:'Sending stopped',delivered:'Delivered'}[v.status]||'Received');
  const route=stored?'Offline delivery':['viWaiting','viStopped'].includes(v.status)?'Pending':'Direct link';
  const attachments=removed?mvRow('Video removed from this device','','maClip'):
   mvRow(displayName(v),(v.status==='viUnsupported'?'':maTime(at(v))+' · ')+maSize(v.bytes),'maClip','',v.status==='viUnsupported'?'':figure())+v.files.map(k=>fileItem(k)).join('');
  return '<div class="mv-nav">'+nav('close','Back to message','back')+'</div><div class="mv-body ma-info">'+mvTitle('Message info')+
   (sending||status==='Delivered'?mvSection('Timing',mvCard(mvRow('Sent','Today at 09:41','time'))):arTiming(arTimes('09:37','09:37')))+
   mvSection('Delivery',mvCard(mvRow('Status',status,stored?'relayTray':'time')+mvRow('Route',route,'nodes')+(stored?mvRow('Stored on relay','09:41 · North Ridge · 5 MB limit','relayTray'):'')))+
   mvSection('Attachments',mvCard(attachments))+
   (removed||sending&&!stored?'':mvHint('Saved in MagHop on this device.')+
    btn(v.status==='viUnsupported'?'files':'save',v.status==='viUnsupported'?'Save to Files':'Save video','', 'mv-main')+
    btn('delete','Remove video…','','mv-quiet ma-red'))+'</div>';
 }
 function modal(v,scene){
  const file='<div class="ma-item">'+(v.status==='viUnsupported'?'<span class="ma-file">'+ico('video')+'</span>':figure())+mvText(displayName(v),maSize(v.bytes))+'</div>';
  const privacy='<p>The file keeps its metadata, including the date and location if recorded.</p>';
  switch(scene){
   case 'viAttach':return sheet('Attach',action('library','Photo library','maPhoto','Photo library, photos and videos')+
    action('camera','Camera','maCam','Camera, take a photo or record a video')+action('pickFiles','Files','bkFolder')+action('voice','Voice note','maMic'));
   case 'viLibrary':return picker(false);
   case 'viCamera':return picker(true);
   case 'viReplace':{
    const replace=v.replace||'photo';
    return dialog('Replace '+replace+'?', 'This video will replace the '+replace+'. Your text and files will stay.',[['replace','Replace']]);
   }
   case 'swap':return dialog('Replace video?','The selected '+v.replace+' will replace this video. Your text and files will stay.',[['confirmSwap','Replace']]);
   case 'pickFiles':return sheet('Files',action('route','North ridge.gpx · 38 KB','nodes')+action('notes','Trail notes.txt · 2.4 KB','alPage')+action('chooseFile',fileName+' · '+maSize(fileBytes),'video'));
   case 'viDirect':return sheet('Send directly?','<p>'+maSize(messageSize(v))+' is over the '+maSize(v.relayLimit)+' relay limit. This message will wait for a direct link.</p>'+
    (messageSize(v)>1000000?'<p>MagHop 0.1.0 accepts messages up to 1 MB. This message may not arrive.</p>':'')+
    btn('sendNow','Send directly','','mv-main')+btn('close','Keep editing','','mv-quiet'));
   case 'viSave':return sheet('Save video',file+privacy+action('photos','Save to Photos','maPhoto')+action('files','Save to Files','bkFolder')+action('share','Share','cardShare'));
   case 'viFiles':return sheet('Save to Files','<div class="vi-folder">'+ico('bkFolder')+' On this device</div><label class="mv-field"><span>File name</span><input value="'+h(displayName(v))+'" spellcheck="false"></label>'+
    btn('saved','Save','','mv-main')+btn('close','Cancel','','mv-quiet'));
   case 'viShare':return sheet('Share video',file+privacy+action('shared','AirDrop','cardAir')+action('files','Save to Files','bkFolder')+action('copy','Copy','copy'));
   case 'photos':return maDialog('“MagHop” Would Like to Add to Your Photos','Save a copy of this video to your library.',[['denied','Don’t Allow'],['saved','Allow']],'vi');
   case 'viDenied':return sheet('Photos access is off','<p>Allow MagHop to add videos to Photos in Settings, or save this video to Files.</p>'+
    btn('files','Save to Files','','mv-main')+btn('settings','Open Settings','','mv-quiet'));
   case 'viDelete':return dialog('Remove video from this device?','This frees up '+maSize(v.bytes)+'. The message, other attachments and exported copies will stay.',[['remove','Remove',true]]);
   case 'deleteMessage':return dialog('Delete this message?','This removes the message and its attachments from this device.',[['delete','Delete',true]]);
   case 'retake':return sheet('Camera','<div class="vi-captured"><img src="'+source+'" alt="Camera view"></div><div class="vi-pick-actions">'+btn('photo','Photo')+btn('camera','Record video')+'</div>');
   default:return '';
  }
 }
 function render(frame,snapshot=false){
  const v=snapshot?base(frame,true):live||base(frame);
  if(['viAlert','viChats'].includes(frame))return vtPreview({videoPreview:true,frame:frame==='viAlert'?'maTxAlert':'viChats',peer:v.peer},snapshot);
  if(snapshot&&frame==='viInline')v.playing=true;
  const scene=v.dialog||(dialogFrames.includes(frame)?frame:'');
  const shown=frame==='viDelete'?'viInfo':isDraft(frame)?frame:dialogFrames.includes(frame)?'viPlayer':frame;
  const full=isTrim(shown)||['viPlayer','viSubtitles'].includes(shown);
  const body=isTrim(shown)?trim(v):full?player(v):shown==='viInfo'?info(v):chat(v,shown,snapshot);
  return '<div class="phone mv ma-phone vi-phone'+(frame==='viLarge'?' ax':'')+(full?' vi-black':'')+'">'+
   '<div class="mv-status" aria-hidden="true"><span>9:41</span>'+mvSvgStatus+'</div>'+body+modal(v,scene)+
   (v.notice?'<div class="ma-snack">'+ico('tick')+h(v.notice)+'</div>':'')+'<span class="mv-a11y" role="status" data-mv-status></span></div>';
 }

 function repaint(patch,focus=''){
  Object.assign(live,patch);focusAfter=focus;
  draw();
 }
 function seek(n){
  live.position=Math.min(at(live),Math.max(0,n));
  const field=$('#mock [data-vi-seek]');
  if(!field)return;
  field.value=live.position;
  field.setAttribute('aria-valuetext',live.position+' seconds of '+at(live));
  $('#mock [data-vi-elapsed]').textContent=maTime(live.position);
 }
 function play(run){
  clearInterval(timer);
  const target=$('#mock [data-vi=play]');
  if(!live||!target)return;
  live.playing=run;
  target.setAttribute('aria-label',run?'Pause video':live.muted?'Play video muted':'Play video with sound');
  target.innerHTML=ico(run?'maPause':'maPlay');
  if(!run)return;
  maStopAudio();
  if(live.position>=at(live))seek(0);
  timer=setInterval(()=>{
   if(!target.isConnected){clearInterval(timer);return}
   seek(live.position+1);
   if(live.position===at(live))play(false);
  },1000);
 }
 function after(frame,demo){
  const root=$('#mock .vi-phone');
  if(!root)return;
  const dialog=root.querySelector('.ma-modal,.vi-modal'),thread=root.querySelector('.ma-chat');
  if(live.notice){
   const snack=root.querySelector('.ma-snack');
   setTimeout(()=>snack?.remove(),2200);
   live.notice='';
  }
  for(const node of root.children)node.inert=!!dialog&&node!==dialog&&!node.hasAttribute('data-mv-status');
  if(dialog){
   dialog.querySelector('button')?.focus({preventScroll:true});
   dialog.onkeydown=e=>{
    if(e.key==='Escape'){e.preventDefault();close();return}
    if(e.key!=='Tab')return;
    const nodes=[...dialog.querySelectorAll('button:not(:disabled),input')],i=nodes.indexOf(document.activeElement);
    e.preventDefault();nodes[(i+(e.shiftKey?-1:1)+nodes.length)%nodes.length]?.focus();
   };
   dialog.onclick=e=>{if(e.target===dialog&&dialog.querySelector('.ma-menu'))close()};
  }else if(focusAfter)root.querySelector('[data-vi="'+focusAfter+'"]')?.focus({preventScroll:true});
  focusAfter='';
  const player=root.querySelector('.vi-active');
  playerObserver?.disconnect();
  if(player&&thread){
   playerObserver=new IntersectionObserver(entries=>{if(live?.playing&&!entries[0].isIntersecting)play(false)},{root:thread});
   playerObserver.observe(player);
  }
  const opts={viPreparing:[['finish','Finish preparing'],['fail','Simulate failure']],viWaiting:[['linked','Open link']],viPaused:[['linked','Resume automatically']],viSend:[['pauseTransfer','Interrupt transfer'],['deliver','Confirm delivery']],
   viReceive:[['interrupt','Interrupt download'],['check','Finish download']],viChecking:[['pass','Pass checks'],['failCheck','Fail checks'],['unsupported','Unsupported format']]};
  if(live.removeMetadata)opts.viPreparing.push(['metadataFail','Simulate metadata error']);
  if(demo&&opts[frame])demo.insertAdjacentHTML('beforebegin','<div class="routes">'+opts[frame].map(([a,label])=>btn(a,label,'','utility')).join('')+'</div>');
 }
 function close(){
  const v=live;
  if(v.dialog){repaint({dialog:''},'attach');return}
  if(dialogFrames.includes(v.frame)&&!isDraft(v.frame)){go(v.frame==='viDelete'?'viInfo':'viPlayer');return}
  if(isTrim(v.frame)&&v.before)Object.assign(v,v.before);
  if(v.frame==='viReplace'){maView=v.previous||maExample('maPhoto');visit(mid(maView.frame),false);return}
  if(isDraft(v.frame)){
   go(v.returnTo||(v.frame==='viPrivateTrim'?'viPrivateDraft':'viDraft'),{returnTo:'',preview:false},'attach');return;
  }
  if(v.frame==='viInfo'){go(v.status==='delivered'?'viChat':v.status,{},'info');return}
  if(v.returnTo==='viMedia'&&v.library){returnToLibrary(v.library);return}
  go(v.returnTo||'viChat',{returnTo:'',preview:false},v.preview?'preview':'expand');
 }
 function startPrep(v=live){
  if(!v.items.includes('video'))v.items.unshift('video');
  go('viPreparing',{returnTo:'',position:0,bytes:Math.round(qualities[v.quality]*at(v)/18)},'cancel');
  mvSay('Preparing video.');
 }
 // Files keeps its bytes. Only the normal picker and camera prepare a new copy.
 function selectVideo(fromFiles){
  Object.assign(live,{fromFiles,failedSample:false,quality:'Small',start:0,end:18,sourceLength:18,position:0});
  if(!fromFiles){startPrep();return}
  if(!live.items.includes('video'))live.items.unshift('video');
  go('viFileDraft',{bytes:fileBytes,returnTo:''},'preview');
  mvSay(MediaPrivacy.draft(live.removeMetadata,true));
 }
 const addFile=()=>invoke('enterFile');
 function bridgeToAttachments(action){
  const v=live;
  const target=action==='voice'?'maMic':action==='photo'?'maPhoto':'maFiles';
  const next=maExample(target);
  Object.assign(next,{photoKey:v.photoKey,items:[...(action==='photo'?['photo']:[]),...v.items.filter(k=>k!=='video')],peer:v.peer,text:v.text,origin:v.origin});
  maView=next;visit(mid(target),false);
 }
 function openDialog(dialog){
  play(false);repaint({dialog});
 }
 function invoke(a,b){
  if(a==='enterVideo'||a==='enterFile'||(!live&&a==='retake')){
   const prior=maView;
   if(a==='retake'){prior.modal='';live=base('viAttach');Object.assign(live,{peer:prior.peer,text:prior.text});go('viAttach',{dialog:'retake'});return}
   live=base('viDraft');
   Object.assign(live,{peer:prior.peer,text:prior.text,origin:prior.origin||live.origin,
    items:prior.items.filter(k=>!['photo','voice'].includes(k)),previous:{...prior,modal:''}});
   const replace=prior.items.includes('photo')?'photo':prior.items.includes('voice')?'voice note':'';
   if(replace)go('viReplace',{replace,pendingFile:a==='enterFile'});else selectVideo(a==='enterFile');
   return;
  }
  if(['viAlert','viChats'].includes(live?.frame)&&a==='open'){go('viChat');return}
  const v=live;if(!v)return;
  if(a.startsWith('quality-')){
   const q=a.slice(8);if(q===v.quality&&staged(v))return;
   v.quality=q;startPrep();return;
  }
  if(a.startsWith('remove-')){
   v.items=v.items.filter(k=>k!==a.slice(7));
   go(v.items.includes('video')?v.frame:'viDraft',{notice:'Attachment removed'},'attach');return;
  }
  switch(a){
   case 'close':close();break;
   case 'back':visit(mid('chats'));break;
   case 'attach':openDialog('viAttach');break;
   case 'library':openDialog('viLibrary');break;
   case 'camera':openDialog('viCamera');break;
   case 'retake':openDialog('retake');break;
   case 'pickFiles':openDialog('pickFiles');break;
   case 'notes':case 'route':
    if(!v.items.includes(a))v.items.push(a);
    go(v.items.includes('video')?(staged(v)?'viMixed':v.frame):'viDraft');break;
   case 'photo':case 'voice':
    v.photoKey=b.dataset.viPhoto||'lake';
    if(v.items.includes('video')){v.replace=a==='photo'?'photo':'voice note';openDialog('swap')}
    else bridgeToAttachments(a);
    break;
   case 'confirmSwap':bridgeToAttachments(v.replace==='photo'?'photo':'voice');break;
   case 'choose':case 'chooseFile':
    v.pendingFile=a==='chooseFile';
    if(v.items.includes('video')){v.replace='video';openDialog('viReplace');break}
    selectVideo(v.pendingFile);break;
   case 'replace':selectVideo(!!v.pendingFile);break;
   case 'trim':go(v.removeMetadata?'viPrivateTrim':'viTrim',{returnTo:v.frame,before:{start:v.start,end:v.end}});break;
   case 'done':case 'prepare':startPrep();break;
   case 'cancel':go('viCancelled',{},'prepare');mvSay('Preparation cancelled. Draft kept.');break;
   case 'metadataFail':
    go('viMetadataFailed',{},'remove-video');mvSay(MediaPrivacy.error(displayName(v)));break;
   case 'fail':go('viFailed',{},'prepare');mvSay('Couldn’t prepare video. Your draft is safe.');break;
   case 'finish':
    go(blocked({...v,frame:'viDraft'})?'viLimit':v.items.length>1?'viMixed':v.removeMetadata?'viPrivateDraft':'viDraft',{},'preview');
    mvSay('Video ready. '+maSize(messageSize(v))+' total.');break;
   case 'preview':go('viPlayer',{preview:true,returnTo:v.frame,position:0},'play');break;
   case 'send':
    if(blocked(v))break;
    if(!v.items.length){
     const thread=$('#mock .ma-chat');thread?.insertAdjacentHTML('beforeend',mvMessage(v.text,'09:41','Queued'));
     v.text='';const field=$('#mock [data-mv-field=draft]');field.value='';mvUpdateDraft(field);
     if(thread)thread.scrollTop=thread.scrollHeight;break;
    }
    if(!v.items.includes('video')){bridgeToAttachments('file');maSend(maView);break}
    if(messageSize(v)>v.relayLimit){openDialog('viDirect');break}
    // Fall through when the complete message fits the selected relay.
   case 'sendNow':
    go('viWaiting',{sentBytes:messageSize(v),sentText:v.text,items:[],files:v.items.filter(k=>k!=='video'),text:''});break;
   case 'stop':go('viStopped');break;
   case 'retry':case 'linked':go('viSend');break;
   case 'pauseTransfer':go('viPaused');break;
   case 'deliver':go('viChat',{notice:'Delivered'});break;
   case 'interrupt':go('viInterrupted');break;
   case 'check':go('viChecking');break;
   case 'pass':go('viChat');break;
   case 'failCheck':go('viInvalid');break;
   case 'unsupported':go('viUnsupported',{status:'viUnsupported'});break;
   case 'retryDownload':go('viReceive');break;
   case 'start':
    go('viInline',{shape:b.dataset.shape,position:0,returnTo:v.frame},'play');play(true);break;
   case 'expand':
    go('viPlayer',{returnTo:v.frame,shape:b.dataset.shape||v.shape},'play');break;
   case 'play':play(!v.playing);break;
   case 'mute':case 'captions':{
    const running=v.playing;play(false);
    repaint(a==='mute'?{muted:!v.muted}:{cc:!v.cc},a);
    if(running)play(true);
    break;
   }
   case 'reaction':repaint({reaction:false},'info');break;
   case 'original':$('#mock .ma-message')?.querySelector('button')?.focus();break;
   case 'info':go('viInfo',{status:v.frame==='viChat'&&b.closest('.out')?'delivered':v.frame});break;
   case 'delete':if(v.dialog==='deleteMessage'){go('viDraft',{items:[],text:'',notice:'Message deleted'});break}openDialog('viDelete');break;
   case 'deleteMessage':openDialog('deleteMessage');break;
   case 'remove':go('viRemoved',{status:'viRemoved'});break;
   case 'save':openDialog('viSave');break;
   case 'photos':openDialog('photos');break;
   case 'denied':openDialog('viDenied');break;
   case 'files':openDialog('viFiles');break;
   case 'share':openDialog('viShare');break;
   case 'saved':case 'shared':case 'copy':case 'settings':{
    const notice={saved:'Video saved',shared:'Video shared',copy:'Video copied',settings:'Open Settings'}[a];
    if(dialogFrames.includes(v.frame))go('viPlayer',{notice});
    else repaint({dialog:'',notice},'save');
    mvSay(notice);break;
   }
  }
 }
 document.addEventListener('click',e=>{
  const photo=e.target.closest('#mock [data-ma=addPhoto]');
  if(photo&&maView)maView.photoKey=photo.dataset.viPhoto||'lake';
  const button=e.target.closest('#mock [data-vi],#details [data-vi]');
  if(button&&!button.disabled){e.preventDefault();invoke(button.dataset.vi,button)}
 });
 document.addEventListener('input',e=>{
  const t=e.target;if(!live||!t.closest('#mock .vi-phone'))return;
  if(t.matches('[data-vi-seek]'))seek(+t.value);
  const k=t.dataset.viTrim;
  if(!k)return;
  live[k]=k==='start'?Math.min(+t.value,live.end-1):Math.max(+t.value,live.start+1);
  t.value=live[k];t.setAttribute('aria-valuetext',maTime(live[k]));
  t.parentElement.style.setProperty(k==='start'?'--left':'--right',100*live[k]/live.sourceLength+'%');
  $('#mock [data-'+k+']').textContent=maTime(live[k]);
  $('#mock [data-length]').textContent=maTime(at(live));
 });
 document.addEventListener('visibilitychange',()=>{if(document.hidden&&live?.playing)play(false)});
 return {boards,ids,has,privacy,addFile,fileName,fileBytes,render,prepare,after,fromLibrary,picker,tray,update,blocked,get live(){return live}};
})();
