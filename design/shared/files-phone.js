/* 0.3.0 • Document actions. Only local design fixtures are rendered.
   Open simulates a Quick Look result. It never hands bytes to another app. */
const phoneFiles=(()=>{
 const items={
  plan:{name:'Lake weekend.docx',type:'Word document',glyph:'alPage',bytes:84000},
  map:{name:'Trail map.pdf',type:'PDF document',glyph:'alPage',bytes:142000,preview:'pdf'},
  meeting:{name:'Meeting point.txt',type:'Plain text',glyph:'alPage',bytes:2400,preview:'txt'},
  recording:{name:'Directions.wav',type:'Audio file',glyph:'maAudioFile',bytes:87000,clip:'txIn',seconds:23},
  script:{name:'Build route.sh',type:'Shell script',glyph:'alPage',bytes:3100,risk:'Scripts can run commands on your device.'},
  profile:{name:'Lodge.mobileconfig',type:'Configuration profile',glyph:'alPage',bytes:6500,risk:'Profiles can change your device settings.'},
  longPlan:{name:'North shore weekend itinerary and arrival times.docx',type:'Word document',glyph:'alPage',bytes:48000}
 };
 const boards=[
  ['mvp-file-open','Open a file',[
   ['maFileDetails','File details','Tap a file in chat or its filename beneath the audio player. Open the large File details sheet with Back at the top left. Only checked TXT, PDF and playable audio can preview inline.','Actions|Keep Open above Save to Files and Share… in the bottom safe area. VoiceOver reads name, type, size and sender before the actions. A file never opens automatically.','maFileOpening,maFileText,maFilePDF,maFileAudio,maFileSender'],
   ['maFileOpening','Opening','Keep the same sheet and filename. Replace Open with Opening… while preparing Quick Look. Prevent repeat requests. Back cancels the pending presentation.','VoiceOver|Announce “Opening Lake weekend.docx” once. Avoid a timed delay in production. Use the controls beside the phone to simulate a system response.','maFileQuick,maFileFailed'],
   ['maFileQuick','Quick Look','Use the system viewer for a supported document. Done returns to the same file and restores focus to Open.','System interface|The sample page illustrates the handoff. Leave navigation and accessibility to Quick Look. Never execute a file or install a profile.','maFileDetails,maFileFailed'],
   ['maFileFailed','Cannot open','If the system cannot display this type, offer Share… to choose another app and keep Save to Files available. Preserve the message and local file.','VoiceOver|Announce “Couldn’t open this file. Share it to try another app.” once and focus “Share…”. Keep the error visible until dismissal.','maFilePicked,maFileMissing'],
   ['maFileMissing','File missing','Keep Back, the name, stored size, sender and date. The type cannot be checked if the copy is missing or its size is wrong. Show “File no longer on this device” and “Ask the sender to share it again.” Remove preview, Open, Save and Share.','VoiceOver|Read the filename, then “File no longer on this device. Ask the sender to share it again.” No silent download. Keep the original message reachable.','maFileDetails,shMissing']]],
  ['mvp-file-previews','File details previews',[
   ['maFileText','Plain text','Keep the line breaks of a checked TXT attachment. Allow selection without treating the content as markup.','Navigation|Back closes the sheet. Open requests Quick Look. Save to Files and Share… use the original file.','maFilePDF,maFileAudio,shText'],
   ['maFilePDF','PDF document','Fit the local PDF to the width of the sheet. Keep the sender and size above the preview and the actions below it.','Fallback|If rendering fails, keep the metadata and the action to try Quick Look. A missing file gets no actions.','maFileAudio,maFileText,maFileMissing,shPDF'],
   ['maFileAudio','Audio file','Start paused. Reuse playback, position and speed controls from the bubble. Back stops playback and keeps the position.','VoiceOver|Label the separate 44 pt filename button with the name and size. Hint “Opens the file details”. Keep the Play button separate.','maAudioFiles,maFileText,maFilePDF,shAudio']]],
  ['mvp-file-safety','Before opening',[
   ['maFileSender','Unknown sender','Ask on the first explicit Open for a sender outside Contacts, even for an ordinary document. Identify the sender, type and full filename.','Default|Focus Cancel first. Cancel and dismissal keep the file closed. Save and Share are separate intentional exports and do not grant Open consent.','maFileRisk,maFileBoth,maFileDetails'],
   ['maFileRisk','Scripts & apps','Ask for a script, app, installer or configuration profile even from a contact. Name the specific risk. Use “Apps can run code on your device.” or “Installers can add software to your device.” for those types.','Consent|Remember explicit Open for this exact local attachment copy only. A replacement, a second message, changed bytes or a new download requires a fresh decision. Never trust a filename or sender globally.','maFileBoth,maFileFailed'],
   ['maFileBoth','Both risks','For an unknown sender and active content, combine both explanations in one confirmation. Use the left-aligned system alert. Keep the entire name, including the extension, in regular weight.','VoiceOver|Read question, filename, type, sender and warnings in order. Offer Cancel first, then Open. A confirmation permits a system preview attempt only.','maFileRisk,maFileSender'],
   ['maLargeFile','Large text','Wrap the full filename including the extension. Keep the details scrollable. Stack secondary actions when they need extra space.','Dynamic Type|Use native text styles and at least 44 pt targets. The full warning must remain readable at accessibility sizes.','maFileDetails,maFileList']]],
  ['mvp-file-menu','Files in a message',[
   ['maFileSingle','One file','Hold a single-file message for Save to Files and “Share…”. Preserve its original bytes. A tap still opens File details.','Shortcuts|Both actions target only the attached file. Neither action asks for Open consent. Hide these shortcuts for missing or incomplete files.','maFileMany,maFileDetails'],
   ['maFileMany','Several files','Use one Files… action for two or more documents. Keep message actions separate. Do not repeat Save and Share for every file.','VoiceOver|Offer Files… as a custom action on the message. Direct taps on individual filenames still open that file’s details.','maFileList,maFileSingle'],
   ['maFileList','Choose a file','Show filenames and sizes in message order. Tap a row to see its details. Ignore standalone photos, videos and voice notes in this list.','Navigation|Return to the list on Back. Dismiss the list to return to the message without losing the chat position.','maFilePicked,maFileListMissing,maFileMany'],
   ['maFilePicked','Selected file','Offer the same three actions for this PDF. Show a checked local preview with no automatic navigation. TXT and playable audio follow the same pattern.','Scope|Only the selected document reaches the system share sheet or save picker. The GPX sample in this message demonstrates the unsupported Quick Look fallback.','maFileView,maFileDetails,maFileFailed']]],
  ['mvp-file-list','A missing file in Files',[
   ['maFileListMissing','One missing copy','Keep the original file order. Replace only the missing row’s subtitle with “File no longer on this device”. The remaining files still work.','VoiceOver|Read name, available type, size and availability. Use the hint “Opens the file details” on each row. Close returns to the message.','maFileListGone,maFileListReady,maFileList'],
   ['maFileListGone','Missing details','Tap the unavailable row to see the name, recorded size, sender and time. Omit type, preview and file actions.','Navigation|Back returns to the same row. Never start a download or move to the next attachment automatically.','maFileListMissing,maFileListReady,shMissing'],
   ['maFileListReady','Available file','Choose another document from the same message. Its verified type, preview and actions belong to that file alone.','Navigation|Back returns to the chosen row. Close dismisses Files and restores the original conversation.','maFileListMissing,maFileListGone,maFilePDF']]]
 ];
 const ids=boards.flatMap(b=>b[2].map(screen=>screen[0]));
 const keys=m=>m.items.filter(k=>k!=='voice'&&k!=='photo');
 const eligible=m=>!m.removed&&!['download','lost','tooBig'].includes(m.state);
 const source=(v,m)=>maIncoming(m.state)?mvLabel(v.peer):'You';
 /** The checked type is available only for a complete local copy. */
 const typeOf=key=>maItems[key].type||({notes:'Plain text',route:'GPX track',relayFile:'Video file'})[key]||(maItems[key].clip?'Audio file':'File');
 /** Use the same three documents for both Files lists. */
 function prepare(v,add){
  const f=v.frame,multi=f.startsWith('maFileList')||f==='maFileMany'||f==='maFilePicked';
  const key={maFileRisk:'script',maFileBoth:'profile',maFilePicked:'map',maFileText:'meeting',maFilePDF:'map',maFileAudio:'recording',maFileListReady:'map',maFileFailed:'route',maLargeFile:'longPlan'}[f]||'plan';
  add('received',multi?['plan','map','route']:[key]);
  const m=v.rows[0];
  m.nonContact=f==='maFileSender'||f==='maFileBoth';
  if(m.nonContact)v.peer={name:'Alex Rivera',addr:'40adf9bf39edcb9ad7503a3f409917ea'};
  if(f==='maFileMissing'||f.startsWith('maFileList')&&f!=='maFileList')m.missing='plan';
  v.item=key;
  v.page=['maFileSingle','maFileMany','maFileList','maFileListMissing'].includes(f)?'chat':'file';
  v.modal=({maFileSingle:'actions',maFileMany:'actions',maFileList:'fdList',maFileListMissing:'fdList',maFileRisk:'fdWarning',maFileSender:'fdWarning',maFileBoth:'fdWarning'})[f]||'';
  v.fileState=({maFileFailed:'failed',maFileOpening:'opening',maFileQuick:'viewer'})[f]||'';
  v.fromFileList=['maFilePicked','maFileListReady','maFileListGone'].includes(f);
  return v;
 }
 function shortcuts(m){
  if(!eligible(m))return '';
  const files=keys(m);
  if(files.length>1)return maAction('fdList','Files…','bkFolder');
  return files.length&&files[0]!==m.missing?maAction('saveFile','Save to Files','bkFolder')+maAction('share','Share…','cardShare'):'';
 }
 function overlay(v,m){
  if(v.modal==='fdList')return maSheet('Files',mvCard(keys(m).map(key=>{
   const f=maItems[key],missing=key===m.missing,unavailable='File no longer on this device';
   const label=[f.name,missing?'':typeOf(key),maSize(f.bytes),missing?unavailable:''].filter(Boolean).join(', ');
   return mvRow(f.name,missing?unavailable:maSize(f.bytes),f.glyph,'data-ma="fdChoose" data-item="'+key+'" aria-label="'+h(label)+'" aria-description="Opens the file details"');
  }).join('')));
  const f=maItems[v.item];
  const risk=[m.nonContact?'This sender isn’t in your contacts.':'',f.risk,'Only open it if you trust the sender and expected this file.'].filter(Boolean).join(' ');
  return '<div class="ma-modal id-delete-veil fd-warning"><section class="id-alert" role="alertdialog" aria-modal="true" aria-labelledby="fd-question" aria-describedby="fd-source fd-risk">'+
   '<h3 id="fd-question">Open this file?</h3><p id="fd-source"><bdi>'+h(f.name)+'</bdi><br>'+h(typeOf(v.item))+' from <bdi>'+h(source(v,m))+'</bdi></p><p id="fd-risk">'+h(risk)+'</p>'+
   '<div class="id-alert-actions"><button type="button" data-ma="fdCancel">Cancel</button><button type="button" data-ma="fdConfirm">Open</button></div></section></div>';
 }
 function sample(f){
  if(f.clip)return '<audio controls preload="none" aria-label="'+h(f.name)+'" src="'+vtSources[f.clip]+'"></audio>';
  if(f.preview==='txt')return '<div class="fd-page fd-txt">Follow the north shore to the wooden bridge.\n\nCross the bridge and take the left fork through the trees. The cabin is just past the bend.\n\nMeet at the lakeside door at 10:30.</div>';
  if(f.preview==='pdf')return '<div class="fd-page fd-map"><small>WALKING MAP &nbsp; / &nbsp; 01</small><h3>North shore</h3><svg viewBox="0 0 300 138" aria-label="Path along the lake from the bridge to the cabin" role="img"><rect width="300" height="138" fill="#dfecd6"/><path d="M0 95Q83 106 120 86T200 80T300 30V138H0" fill="#9ad1ee"/><path d="M24 80Q98 90 114 66T200 58T270 26" stroke="#264ae3" fill="none" stroke-width="4" stroke-dasharray="6 3"/><g fill="#183272"><circle cx="24" cy="80" r="6"/><circle cx="270" cy="26" r="6"/><text x="15" y="62">Bridge</text><text x="208" y="28">Cabin</text></g></svg></div>';
  return '<div class="fd-page fd-itinerary"><small>TRAIL NOTES &nbsp; / &nbsp; DAY 01</small><h3>Lake weekend</h3><p>Meet by the wooden bridge on the north shore. Bring water and a warm layer.</p><hr><p><strong>09:30</strong> &nbsp; Meet at the trailhead</p><p><strong>10:30</strong> &nbsp; Arrive at the cabin</p><p><strong>12:00</strong> &nbsp; Lunch by the lake</p></div>';
 }
 /** Keep chat audio and the detail player on one playback timeline. */
 function inline(v,m,f){
  if(f.clip&&!m.playFailed)return '<div class="fd-player">'+maVoice(afMedia(m),-v.focus-1,v)+'</div>';
  return f.preview?sample(f):'';
 }
 /** Show a large sheet for a direct tap and for a selection from Files. */
 function details(v){
  const m=maCurrent(v),f=maItems[v.item],name=h(f.name);
  const failed=v.fileState==='failed',opening=v.fileState==='opening',missing=m.missing===v.item||m.removed;
  if(v.fileState==='viewer')return '<div class="mv-nav"><strong class="ma-file-name">'+name+'</strong>'+maCtrl('fdDone','Done','Done')+'</div><div class="mv-body fd-viewer">'+sample(f)+'</div>';
  const metadata=(missing?'':typeOf(v.item)+' · ')+maSize(f.bytes);
  const label=missing?'File no longer on this device':failed?'Couldn’t open this file':'';
  const notice=missing?'Ask the sender to share it again.':failed?'Share it to try another app.':'';
  const nav='<div class="mv-nav fd-nav">'+maNav('back','Back','closePage')+'<strong>File details</strong></div>';
  const trusted=!m.nonContact||m.confirmed?.has(v.item);
  const preview=!label&&trusted&&!f.risk?inline(v,m,f):'';
  const body='<div class="mv-body fd-body"><div class="fd-summary"><span class="ma-file">'+icon(f.glyph)+'</span><h2><bdi>'+name+'</bdi></h2>'+mvHint(metadata)+'</div>'+
   mvCard(mvRow('From',source(v,m),'chatLine')+mvRow(maIncoming(m.state)?'Received':'Sent','Today at '+m.time,'time'))+
   (label?'<div class="fd-notice">'+icon('info')+mvText(label,notice)+'</div>':preview||mvHint('No inline preview. Choose Open to try Quick Look.'))+'</div>';
  const buttons='<div class="mv-foot fd-actions">'+mvButton(failed?'Share…':opening?'Opening…':'Open','data-ma="'+(failed?'share':'fdOpen')+'"',false,opening)+
   '<div'+(opening?' inert style="visibility:hidden"':'')+'>'+maAction('saveFile','Save to Files','bkFolder')+(failed?'':maAction('share','Share…','cardShare'))+'</div>'+'</div>';
  return '<section class="fd-sheet" role="dialog" aria-modal="true" aria-label="File details"><div class="id-grip" aria-hidden="true"></div>'+
   nav+body+(missing?'':buttons)+'</section>';
 }

 function act(v,m,action,key){
  const opener='[data-ma=fdOpen]';
  if(action==='fdList'){v.modal='fdList';maPaint();return}
  if(action==='fdChoose'){
   v.modal='';v.page='file';v.fromFileList=true;v.item=key;v.fileState='';v.previous='chat';v.previewDraft=false;
   maPaint('File details. '+maItems[key].name,'[data-ma=closePage]');return;
  }
  if(action==='fdCancel'||action==='fdDone'){
   v.modal='';v.fileState='';maPaint('',opener);return;
  }
  if(!eligible(m)||v.item===m.missing)return;
  const f=maItems[v.item];
  if(action==='fdOpen'&&(m.nonContact||f.risk)&&!m.confirmed?.has(v.item)){
   v.modal='fdWarning';maPaint();return;
  }
  if(action==='fdOpen'||action==='fdConfirm'){
   if(action==='fdConfirm')(m.confirmed??=new Set()).add(v.item);
   v.modal='';v.fileState='opening';
   maPaint('Opening '+f.name+'.');
   // Advance only this simulated request. Dismissing or changing screens cancels it.
   const token=v.fileRequest={};
   setTimeout(()=>{
    if(v===maView&&maCurrent(v)===m&&v.fileRequest===token&&v.fileState==='opening'&&v.page==='file'&&$('#mock .fd-actions'))
     act(v,m,f.risk||v.item==='route'||m.playFailed||!f.preview&&!f.clip&&f.type!=='Word document'?'fdFailure':'fdSuccess');
   },850);
   return;
  }
  const ok=action==='fdSuccess';
  v.fileState=ok?'viewer':'failed';
  maPaint(ok?'Quick Look. '+f.name:'Couldn’t open this file. Share it to try another app.',ok?'[data-ma=fdDone]':'[data-ma=share]');
 }
 return {boards,ids,items,keys,prepare,details,shortcuts,overlay,act};
})();
