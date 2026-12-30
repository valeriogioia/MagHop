/* MH-001 · local examples only. This file never requests permission or registers a device. */
const phoneInstant=(()=>{
 const N=InstantNotifications,c=N.copy;
 const boards=[
  ['mvp-instant-notifications','Instant notifications',[
   ['niNotice','First notification notice','After setup, explain the address and device link before sharing anything. Instant notifications starts on. The switch changes only the draft.','Continue|Both choices lead to the system question when permission is undecided. Prevent swipe dismissal. Closing the app before Continue sends nothing. Show this notice again at the next opening.','niInfo,nPrompt,niUpdate,nOn'],
   ['niInfo',c.link,'Explain how the sender’s app marks updates that should stay silent. The server learns which updates to skip without learning the sender or the kind of update.','Return|Offer the same details before Continue and in Settings. Opening this page or the privacy policy leaves the choice unchanged. Restore the reading position and focus on return.','niNotice,nOn,niOther'],
   ['niUpdate','After an update','At first opening after the update, show the same notice once. This person has granted permission. No address is linked until Continue.','Existing decision|Continue returns to Chats without another system question if permission was granted or denied. Register only with permission and the switch on.','niNotice,niInfo,nDenied,chats'],
   ['niLarge','Largest text','Wrap the switch label above its control. Scroll to read the note, open details and review notification previews.','VoiceOver|Read Instant notifications, its state and its current note together. Keep the link separate. Preserve focus and the selected value when the text size changes.','nOn,niInfo,npLarge']]],
  ['mvp-instant-states','Instant notification states',[
   ['niOff','Instant notifications off','The device stops using instant notifications. Remove the link from the server. Ordinary delivery and the preview choice stay available.','Independence|Turning instant notifications off never changes system permission. Messages can still arrive later.','nOn,niOffline,nDenied'],
   ['niRetry','Waiting to activate','The choice is on, but the device could not register yet. Keep the notice in place without an alert.','Recovery|Retry when the connection is available. If the person switches off in the meantime, cancel pending activation.','niOffline,nOn'],
   ['niOffline','Removal pending','Turn off at once. Keep the note until the server confirms the link is gone.','Offline|Retry removal when online. Keep the pending request for the correct address and device across launches.','niOff,niRetry,idConfirmDelete,ikConfirm,lkErase'],
   ['niOther','Other servers only','Keep other servers working. Some alerts may arrive late. Offer to review the MagHop server without adding it automatically.','Connection|Keep this switch on. Adding a server and choosing an offline inbox are independent.','niServer,nOn,svList'],
   ['niServer','Review MagHop server','Review Prometheus One before adding it. Back leaves the server list untouched.','Save|Add this address once, preserving existing servers, their order and the offline inbox choice.','niOther,nOn,svList']]],
  ['mvp-instant-alerts','Private fallback alerts',[
   ['niLate','Message not ready','If the download times out or the device has yet to unlock after a restart, show only MagHop and New message.','Privacy|Keep all sender, attachment and message details out of the system alert, actions and accessibility label. Check the identity and App Lock before opening. Avoid a duplicate alert when the message arrives.','niQuiet,npFull,npName,npHidden'],
   ['niQuiet','Quiet fallback','Suppress alerts from muted and blocked senders when possible. Until suppression is available, show the same generic alert silently.','No identifying clues|Omit sound, sender, photo, text, quick replies and the reason. A blocked message stays blocked. Never open its chat or reveal its sender.','niLate,npHidden,nOn']]]
 ];
 const presets={niNotice:'notice',niInfo:'on',niUpdate:'update',niLarge:'on',niOff:'off',niRetry:'pending',niOffline:'removing',niOther:'other',niServer:'other',nAsk:'ask',nOn:'on',nPrompt:'ask',nDenied:'denied'};
 const frames=new Set([...Object.keys(presets),'niLate','niQuiet']);
 const notices=new Set(['niNotice','niUpdate']);
 let state=N.create('on'),origin='nOn',resume=null,returnFromPrompt='',firstSetup=false;
 const permission=()=>state.permission==='ask'?'nAsk':state.permission==='granted'?'nOn':'nDenied';
 const linked=()=>N.linked(state);
 const promptBackground=snapshot=>!snapshot&&returnFromPrompt==='settings'?screen('nAsk',false):mvScreen(mid('empty'),true);
 const noticeDue=()=>firstSetup&&!state.reviewed;
 let pendingSetup = null;
 /** Carry the system decision and device preference through the name and server steps. */
 function changeIdentity(replacing=false){
  pendingSetup=N.changeIdentity(state,replacing);
 }
 /** A fresh installation starts with a new draft and no permission decision. */
 function reset(server){
  state=pendingSetup||N.create('notice');pendingSetup=null;
  state.other=Boolean(server&&server.endpoint!==onboardingServer.endpoint);
  firstSetup=!state.reviewed;permissionDemo=permission();returnFromPrompt='';
 }
 /** Independent gallery fixtures reset on selection, never on a round trip within the flow. */
 function prepare(frame,from,remember){
  if(!(frame in presets))return;
  pendingSetup=null;
  if(frame==='niInfo'&&resume)return;
  if(npMoving||(!remember&&['nSystem','nPrompt','niInfo','niServer'].includes(from)))return;
  if(frame==='nPrompt'&&from==='nAsk'&&returnFromPrompt==='settings')return;
  if(frame==='nPrompt'&&!notices.has(from))returnFromPrompt='';
  if(frame==='niInfo')origin='nOn';
  if(frame==='nPrompt'&&notices.has(from))return;
  if(frame==='niNotice'&&from==='online'&&noticeDue())return;
  if(frame===permission()&&from==='settings'&&state.reviewed)return;
  if(frame==='niServer'&&from==='niOther')return;
  state=N.create(presets[frame]);
  if(frame!=='niInfo')resume=null;
  permissionDemo=permission();
 }
 /** The accessible description is the same text that appears by the switch. */
 function toggle(v,frame){
  const disabled=N.disabled(v),help='ni-help-'+frame;
  return '<button type="button" class="mv-row ni-switch" role="switch" aria-label="'+h(c.title)+'" aria-checked="'+v.enabled+'" aria-describedby="'+help+'" '+mvAct('niToggle')+(disabled?' aria-disabled="true"':'')+'>'+mvText(c.title)+'<span aria-hidden="true" class="review-switch"></span></button>';
 }
 const help=(frame,text)=>'<p id="ni-help-'+frame+'" class="ni-note">'+h(text)+'</p>';
 const details=()=>'<button type="button" class="ni-link" data-mv="niExplain">'+h(c.link)+icon('next')+'</button>';
 /** Leave the underlying chat list inert. No close affordance or alternate permission outcome. */
 function notice(frame,v){
  const behind=mvScreen(mid(frame==='niNotice'?'empty':'chats'),true);
  return behind.slice(0,-6)+'<div class="ni-veil"><section class="ni-sheet" role="dialog" aria-modal="true" aria-label="'+h(c.noticeTitle)+'">'+
   '<div class="ni-read">'+mvHero('notifyBell')+mvTitle(c.noticeTitle)+help(frame,c.notice)+
   mvCard(toggle(v,frame))+details()+'</div><div class="mv-foot">'+mvButton(c.next,mvAct('niContinue'))+'</div></section></div></div>';
 }
 /** Use the standard phone navigation bar and separate scrollable content from the footer. */
 function page(body,foot='',back='niBack',large=false){
  return '<div class="phone mv ni-phone'+(large?' ax':'')+'"><div class="mv-status" aria-hidden="true"><span>9:41</span>'+mvSvgStatus+'</div>'+
   '<div class="mv-nav">'+mvNavButton('back','Back',mvAct(back))+'</div><div class="mv-body">'+body+'</div>'+
   (foot?'<div class="mv-foot">'+foot+'</div>':'')+'<span class="mv-a11y" data-mv-status role="status"></span></div>';
 }
 /** Keep all four disclosures together. The policy link opens separately and leaves the draft intact. */
 function disclosure(large){
  return page(mvTitle(c.link)+'<div class="ni-info">'+c.sections.map(({title,paragraphs})=>
   '<section><h3>'+h(title)+'</h3>'+paragraphs.map(text=>'<p>'+h(text)+'</p>').join('')+'</section>').join('')+
   '<a href="'+h(c.url)+'" target="_blank" rel="noopener noreferrer" class="ni-link">'+h(c.policy)+icon('next')+'</a></div>','','niReturn',large);
 }
 /** Use the same generic lock-screen example for both cases and all preview choices. */
 function screen(frame,snapshot){
  const v=snapshot?N.create(presets[frame]):state;
  if(notices.has(frame))return notice(frame,v);
  if(frame==='niInfo')return disclosure(!snapshot&&origin==='niLarge');
  if(frame==='niLate'||frame==='niQuiet')return '<div class="phone mv"><div class="lk-wall">'+icon('lock')+'<span>Wednesday, December 16</span><time>9:41</time>'+npBanner('npHidden',!snapshot).replace('data-mv="npNotice"','data-mv="niAlert"')+'</div></div>';
  if(frame==='niServer')return page(mvHero('globe')+mvTitle(c.add,c.other)+mvCard(mvRow(onboardingServer.label,onboardingServer.endpoint,'globe'))+mvHint('Your other servers will stay connected.'),mvButton('Add server',mvAct('niSave')),'niCancel');
  const enabled=v.permission==='granted',denied=v.permission==='denied',large=frame==='niLarge';
  const note=N.note(v);
  const status=enabled?'On':denied?'Off in Settings':'Not requested';
  const permissionRow='<div class="mv-row ni-permission">'+mvText('Message notifications')+'<span>'+status+'</span></div>';
  const card=mvCard(permissionRow+toggle(v,frame)+
   '<div class="ni-copy">'+help(frame,note)+details()+'</div>');
  const add=v.other&&v.enabled&&!denied?mvCard(mvRow(c.add,'','globe',mvAct('niAdd'))):'';
  const body=(large?'':mvHero('notifyBell'))+mvTitle('Notifications')+
   card+add+mvCard(npRow(snapshot))+mvHint('Changing previews won’t turn notifications on or off.');
  const foot=mvButton(enabled?'Manage in Settings':denied?'Open Settings':'Enable notifications',enabled||denied?mvGo('nSystem'):mvAct('niEnable'));
  return page(body,foot,'niBack',large);
 }
 /** Return to the same part of the scroll view without losing keyboard focus. */
 function restore(target,top=0){
  const area=$('#mock .ni-read')||$('#mock .ni-phone .mv-body');
  if(area)area.scrollTop=top;
  $('#mock [data-mv='+target+']')?.focus({preventScroll:true});
 }
 function mount(frame,demo){
  if(!frames.has(frame))return;
  const dialog=$('#mock .ni-sheet');
  if(dialog){
   for(const node of $('#mock .phone').children)if(!node.classList.contains('ni-veil'))node.inert=true;
   const title=dialog.querySelector('.mv-title');title.tabIndex=-1;title.focus({preventScroll:true});
   dialog.onkeydown=e=>{
    if(e.key!=='Tab')return;
    const items=[...dialog.querySelectorAll('button')];
    if(e.shiftKey&&[items[0],title].includes(document.activeElement)){e.preventDefault();items.at(-1).focus()}
    else if(!e.shiftKey&&document.activeElement===items.at(-1)){e.preventDefault();items[0].focus()}
   };
  }
  if(frame==='niInfo'||frame==='niServer'){
   const title=$('#mock .mv-title');title.tabIndex=-1;title.focus({preventScroll:true});
  }
  if(frame==='niUpdate'){
   demo.insertAdjacentHTML('beforebegin','<button class="utility" type="button" data-mv="niPrior">'+(state.permission==='denied'?'Simulate existing permission':'Simulate an earlier denial')+'</button>');
  }
  if(frame==='niOffline'||frame==='niRetry'){
   demo.insertAdjacentHTML('beforebegin','<button class="utility" type="button" data-mv="niOnline">Simulate connection restored</button>');
  }
 }
 /** Continue consumes the local draft. The mock system dialog never talks to iOS. */
 function action(act,frame){
  switch(act){
   case 'niPrior':
    N.authorize(state,state.permission==='denied');permissionDemo=permission();draw();break;
   case 'niAlert':
    if(lkState.pin){lkState.returnTo='chats';lkState.scan='unlock';lkGo(lkState.face?'lkScan':'lkUnlock')}
    else visit(mid('chats'),false);
    break;
   case 'niBack':
    if(historyIds.at(-1)===mid('settings'))historyIds.pop();
    visit(mid('settings'),false);
    break;
   case 'niExplain':
    origin=frame;resume={top:($('#mock .ni-read')||$('#mock .ni-phone .mv-body')).scrollTop};
    visit(mid('niInfo'),false);break;
   case 'niReturn':{
    const top=resume?.top||0;
    visit(mid(origin),false);resume=null;restore('niExplain',top);break;
   }
   case 'niEnable':
    returnFromPrompt='settings';
    visit(mid('nPrompt'),false);break;
   case 'niToggle':{
    if(N.disabled(state))break;
    const area=$('#mock .ni-read')||$('#mock .ni-phone .mv-body'),top=area.scrollTop;
    N.toggle(state);draw();restore('niToggle',top);break;
   }
   case 'niContinue':{
    const result=N.proceed(state);
    firstSetup=false;
    const source=frame==='niUpdate'?'chats':'empty';
    if(result==='prompt'){
     returnFromPrompt=source;
     visit(mid('nPrompt'),false);
    }else visit(mid(source),false);
    break;
   }
   case 'niAdd':visit(mid('niServer'),false);break;
   case 'niCancel':visit(mid('niOther'),false);restore('niAdd');break;
   case 'niSave':{
    const [host,port]=onboardingServer.endpoint.split(':');
    if(!serverDemo.some(row=>row.host===host&&row.port===port))serverDemo.push({id:'added-'+crypto.randomUUID(),name:onboardingServer.label,host,port,phase:'Connecting',peers:[],heard:'None yet'});
    state.other=false;visit(mid('nOn'),false);restore('niToggle');mvSay('Server added.');break;
   }
   case 'niOnline':
    state.offline=false;
    visit(mid(state.enabled?'nOn':'niOff'),false);restore('niToggle');break;
  }
 }
 /** The system decision never overwrites the instant notification choice. */
 function authorize(allowed){
  state.reviewed=true;N.authorize(state,allowed);permissionDemo=permission();
  const next=returnFromPrompt;
  returnFromPrompt='';
  visit(mid(!next||next==='settings'?permissionDemo:next),false);
 }
 return {boards,frames,prepare,screen,action,mount,reset,changeIdentity,linked,authorize,noticeDue,promptBackground};
})();
