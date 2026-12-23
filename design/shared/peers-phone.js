/* Active peers · 0.3.0. All selections and changes stay in this preview. */
const phonePeers=(()=>{
 const A=ActivePeers;
 const boards=[
  ['mvp-active-peers','Active peers',[
   ['apNew','New peer','Tap an active peer in Connection or on a server to review who they are. Message opens the chat. Add contact lets you choose a local name.','Identity|Use the full destination, including when two people share a name. An announce is neither a verified identity nor proof of a current link.','apReview,apSaved,apBlocked,apUnnamed,apAway'],
   ['apSaved','Saved contact','Show the saved name and a contact symbol. Keep Message first. Contact details opens this saved destination.','Matching|Match by the full address. If the announced name differs, retain the local name and show the announced name separately.','apServer,apNew,apAdded'],
   ['apBlocked','Blocked','Keep the address visible and explain the block. Only Unblock… is available here.','Safety|Recheck the block immediately before every action. Omit Message and Add contact from the sheet, shortcuts and VoiceOver actions while blocked.','apUnblock,apNew'],
   ['apUnnamed','Unnamed','Show a neutral avatar and Unnamed. The shortened address distinguishes rows. Display the complete address in the sheet.','Add contact|Start with an empty Contact name. Never store the fallback label as a personal name. Messaging does not require saving a contact.','apName,apReview,apServer']]],
  ['mvp-peer-rows','Active peer rows',[
   ['apServer','Server','Use a full-width button with an avatar, name, last heard time and chevron. A person with a checkmark means saved. A blocked row also says Blocked.','Safe area|Keep Remove server… in the scroll view. Reserve the actual footer height and bottom safe area for Disconnect. Keep the last row fully reachable even as text grows.','apPressed,apFocused,apConnection,apNew,apLargeList'],
   ['apPressed','Pressed','Use a soft fill while the finger is down. Let vertical scrolling cancel the press.','Shortcut|A hold or secondary click reveals the same choices. It cannot open a chat or save a contact by itself.','apNew,apFocused'],
   ['apFocused','Focused','Keep the peer in view and use a visible inset focus ring around the full row.','Keyboard|Tab between rows. Return, Space or Shift+F10 opens the sheet. Escape dismisses it and returns focus by address. VoiceOver reads the name, contact or block state, address suffix and last heard time.','apServer,apConnection'],
   ['apConnection','Connection','Use the same active peer row across all connected servers. Deduplicate by address and show the latest observation.','Live updates|Keep the selected destination through list moves and expiry. Search in New chat still opens a conversation directly.','apServer,apNew,online']]],
  ['mvp-peer-actions','Peer actions',[
   ['apReview','Review contact','Edit the local name and check the full destination before saving. Close returns to the choices.','Privacy|Saving is local. No request, message or notification goes to the peer. Keep the original announce separate.','apName,apAdded,apNew'],
   ['apName','Choose a name','Ask for a name when none was announced. Disable Save contact while the field is empty or contains only spaces.','Accessibility|Label the text field Contact name. Return submits a valid name. Keep the field and button reachable with the keyboard up.','apUnnamed,apAdded'],
   ['apAdded','Contact saved','Return to the same list and offset with the saved marker on that address. Message in the confirmation opens the chat.','Feedback|Announce Contact saved once. After the confirmation clears, the row still offers Message and Contact details. Do not force a new thread.','apSaved,apConnection'],
   ['apUnblock','Confirm unblock','Show the name and full address again. Cancel is the default action.','Result|Unblock changes only the block state. Return to this person’s choices without opening a chat or sending anything.','apBlocked,apNew'],
   ['apAway','Connection lost','Keep the original address when the peer ages out or the last connected server drops. Allow saving and opening the chat while offline.','Delivery|If all connections are down, keep a sent message Queued until an attempt starts. If only one server disconnects, any other working route stays available.','offQueued,apNew,apServer']]],
  ['mvp-peer-access','Active peers · largest text',[
   ['apLargeList','Largest rows','Use the largest accessibility category. Let the title, address, name and last heard time wrap. Scroll the content independently of Disconnect.','Focus|The sample scrolls to the first peer. Keep the scroll anchor on the same destination when peers move.','apLarge,apServer'],
   ['apLarge','Largest text','Expand the sheet and stack the identity above the address. Reflow the 32 hexadecimal characters into short lines.','Reading order|Name, saved or blocked status, last heard, address, warning and actions. Offer the same actions directly with VoiceOver.','apLargeActions,apName'],
   ['apLargeActions','Actions at AX5','The same expanded sheet, scrolled to its actions. Keep full labels and touch targets.','Layout|Scroll within the safe area. Keep Close pinned and never place a fixed action over a partially visible row.','apLarge,apLargeList,apNew']]]
 ];
 const frames=new Set(boards.flatMap(([, ,entries])=>entries.map(([key])=>key)));
 const fixtures={
  apNew:['new'],apSaved:['saved'],apBlocked:['blocked'],apUnnamed:['unnamed'],
  apUnblock:['blocked','confirm'],apAway:['new'],apName:['unnamed','review'],apReview:['new','review'],
  apLarge:['new'],apLargeActions:['new'],apAdded:['new','success']
 };
 const addresses=A.samples.map(p=>p.addr);
 const host=frame=>frames.has(frame)?frame==='apConnection'?'online':'svOK':null;
 const large=frame=>frame==='apLarge'||frame==='apLargeList'||frame==='apLargeActions';
 /** Project demo events onto the current list without changing shared server fixtures. */
 const routes=(rows,frame,snapshot)=>snapshot?rows:rows.map(row=>({
  ...row,phase:away&&source===frame?'Disconnected':row.phase,
  peers:expired?row.peers.filter(addr=>addr!==expired):row.peers
 }));
 const activeAddresses=(rows)=>[...new Set(rows.filter(row=>row.phase==='Connected').flatMap(row=>row.peers))];
 const tones={new:'blue',saved:'',blocked:'warm',unnamed:'blue'};
 const create=()=>A.create().map(p=>({...p,tone:tones[p.id]}));
 let peers=create(),picked=null,mode='',source='',offset=0,away=false,noticeTimer,heldTimer;
 let restore=null,expired='',press=null;
 const makeChoice=(frame,items)=>{
  const [id,step='choice']=fixtures[frame]||[];
  const p=items.find(peer=>peer.id===id);
  if(!p)return null;
  if(frame==='apAdded')p.saved=true;
  return {person:{...p,heard:frame==='apAway'?34:p.heard},step};
 };
 /** Preserve the address and scroll offset on a round trip through chat or details. */
 function prepare(frame,remember){
  clearTimeout(noticeTimer);clearTimeout(heldTimer);
  if(restore&&['thread','contact','saved'].includes(frame)){
   mode='';source=frame;return;
  }
  if(!remember&&restore?.frame===frame){
   mode='';picked=null;source=frame;return;
  }
  restore=null;mode='';picked=null;source=frame;offset=0;away=frame==='apAway';expired='';
  if(!frames.has(frame))return;
  serverSelection='ridge';serverView='mixed';
  if(fixtures[frame])peers=create();
  const example=makeChoice(frame,peers);
  if(example){picked=example.person;mode=example.step}
 }
 /** The network may reorder the rows. A choice is always resolved by its full destination. */
 function rows(addresses,frame,snapshot){
  const list=snapshot?create():peers;
  if(snapshot&&frame==='apAdded')list[0].saved=true;
  const items=addresses.map(addr=>list.find(p=>p.addr===addr)).filter(Boolean);
  return mvSection('Active peers · '+items.length,mvCard(items.map(p=>{
   const focus=p.id==='new'&&(frame==='apPressed'?'pressed':frame==='apFocused'?'focused':'');
   const name=A.label(p),state=p.blocked?'Blocked':p.saved?'In contacts':'';
   const sameName=items.some(other=>other.addr!==p.addr&&other.name===p.name);
   const detail=[!p.name||sameName?A.short(p):'',p.blocked?'Blocked':'',mvTime(p)].filter(Boolean).join(' · ');
   const label=[name,state,A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
   const badge=p.blocked?blIcon('block'):p.saved?'<svg class="glyph" viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="7" r="3.6"/><path d="M2 20v-1a7 7 0 0 1 11.6-5.3M14 17l2.4 2.4 5.2-6"/></svg>':'';
   return '<button type="button" class="mv-row ap-row '+focus+'" data-ap="choose" data-addr="'+p.addr+'" data-peer="'+p.id+'" aria-label="'+h(label)+'" aria-description="Show actions" aria-haspopup="dialog" aria-keyshortcuts="Shift+F10">'+
    mvAvatar(p)+mvText(name,detail)+(badge?'<span class="ap-marker">'+badge+'</span>':'')+'<span class="mv-tail" aria-hidden="true">'+icon('next')+'</span></button>';
  }).join('')||mvRow('No active peers','Listening for announces.','nodes')));
 }
 const act=key=>'data-ap="'+key+'"';
 const address=p=>'<div class="ap-address" dir="ltr"><span>LXMF address</span><strong class="mv-code">'+p.addr.match(/.{8}/g).join('<wbr>')+'</strong></div>';
 /** Reuse one bottom sheet for review and choices. Both actions belong to a single destination. */
 function layer(p,step,lost){
  if(!p||!step)return '';
  if(step==='success')return '<div class="ap-success"><strong>Contact saved</strong>'+mvButton('Message',act('message'),true)+'</div>';
  if(step==='confirm')return '<div class="ap-cover ap-confirm"><section class="id-alert" role="alertdialog" aria-modal="true" aria-label="Unblock '+h(A.label(p))+'?"><h3>Unblock '+h(A.label(p))+'?</h3>'+
   address(p)+'<p>You’ll be able to exchange messages and calls again.</p><div class="id-alert-actions">'+mvButton('Cancel',act('cancel'),true)+mvButton('Unblock',act('confirm'),true)+'</div></section></div>';
  const review=step==='review';
  const header='<div class="ap-top"><div class="id-grip" aria-hidden="true"></div>'+
   mvNavButton(review?'back':'cardClose',review?'Back to peer actions':'Close',act(review?'cancel':'close'))+'</div>';
  const title=review?'Review contact':A.label(p);
  const identity=review?'<h3>'+title+'</h3>':'<div class="ap-identity">'+mvAvatar(p)+'<h3><bdi>'+h(title)+'</bdi></h3>'+
   (p.blocked?'<span class="ap-block">'+blIcon('block')+'Blocked</span>':p.saved?'<span class="ap-local">In contacts</span>':'')+
   '<p>'+h(A.last(p))+'</p></div>';
  const form='<label class="mv-field"><span>Contact name</span><input type="text" data-ap-name value="'+h(p.name)+'" placeholder="Enter a name" dir="auto" autocomplete="off"></label>';
  const why=review?A.privacy:A.notice;
  const actions=review?mvButton('Save contact',act('save'),false,!p.name.trim()):
   p.blocked?mvButton('Unblock…',act('unblock'),true):
   mvButton('Message',act('message'))+mvButton(p.saved?'Contact details':'Add contact',act(p.saved?'details':'add'),true);
  return '<div class="ap-cover"><section class="ap-sheet" role="dialog" aria-modal="true" aria-label="'+h(title)+'">'+header+
   '<div class="ap-scroll">'+identity+(p.announcedName&&p.announcedName!==p.name?mvHint('Announced name: '+p.announcedName):'')+
   address(p)+(review?form:'')+(why?mvHint(why):'')+
   (lost&&!review&&!p.blocked?mvCallout('time','Messages will wait for a connection.'):'')+
   '<div class="ap-actions">'+actions+'</div></div></section></div>';
 }
 /** A duplicated board uses immutable fixtures, even after editing the live example. */
 function overlay(frame,snapshot){
  if(snapshot){
   const example=makeChoice(frame,create());
   return example?layer(example.person,example.step,frame==='apAway'):'';
  }
  return source===frame?layer(picked,mode,away):'';
 }

 /** Keep the AX5 and scroll examples reproducible in exported sheets. */
 function position(root){
  for(const body of root.querySelectorAll('.ap-server[data-ap-stage]')){
   const frame=body.dataset.apStage;
   if(frame==='apLargeList'){
    const section=body.querySelector('.ap-row')?.closest('section');
    if(section){
     const bounds=body.getBoundingClientRect();
     if(bounds.height)body.scrollTop+=(section.getBoundingClientRect().top-bounds.top)*body.offsetHeight/bounds.height-12;
    }
   }
   if(frame==='apLargeActions'){
    const scroller=body.parentElement.querySelector('.ap-scroll');
    if(scroller)scroller.scrollTop=scroller.scrollHeight;
   }
  }
 }
 const area=()=>document.querySelector('#mock .mv-body');
 const selected=()=>picked&&peers.find(person=>person.addr===picked.addr);
 const control=action=>document.querySelector('#mock [data-ap="'+action+'"]');
 const rowFor=addr=>document.querySelector('#mock .ap-row[data-addr="'+addr+'"]');
 /** A stale address must never move keyboard focus to a different person. */
 function focusSource(addr,body){
  if(!body)return;
  const heading=[...body.querySelectorAll('.mv-section h3')].find(el=>el.textContent.startsWith('Active peers'));
  const target=rowFor(addr)||heading||body.querySelector('.mv-title')||body;
  if(!target.matches('button'))target.tabIndex=-1;
  target.focus({preventScroll:true});
 }
 /** One modal focus scope, even when the selection has left the recent list. */
 function mount(frame,demo){
  const body=area();
  if(!body)return;
  const cover=document.querySelector('#mock .ap-cover');
  if(cover){
   for(const node of body.parentElement.children)if(node!==cover&&!node.hasAttribute('data-mv-status'))node.inert=true;
   const field=cover.querySelector('[data-ap-name]');
   (field||cover.querySelector('button'))?.focus({preventScroll:true});
   if(field)field.select();
   if(mode==='choice'&&demo&&!away)demo.insertAdjacentHTML('beforebegin','<button class="utility" data-ap="expire">Simulate peer expiry</button> <button class="utility" data-ap="disconnect">Simulate connection loss</button>');
  }
  if(restore?.frame===frame&&!cover){
   body.scrollTop=restore.offset;
   focusSource(restore.addr,body);
   restore=null;
  }
 }
 /** Reapply scroll before returning focus to a row or the nearest surviving section. */
 function repaint(next,announcement=''){
  mode=next;
  draw();
  const body=area();
  if(body)body.scrollTop=offset;
  if((!mode||mode==='success')&&picked){
   focusSource(picked.addr,body);
  }
  if(announcement)mvSay(announcement);
 }
 /** Opening a row captures a full destination, never a row number or display name. */
 function choose(button){
  clearTimeout(noticeTimer);
  const peer=peers.find(p=>p.addr===button.dataset.addr);
  if(!peer)return;
  offset=area()?.scrollTop||0;
  source=active.slice(4);
  picked={...peer};
  repaint('choice');
 }
 /** Route to the existing conversation and contact screens without creating an unsolicited message. */
 function leave(action){
  const current=selected();
  if(!current||current.blocked)return;
  clearTimeout(noticeTimer);
  restore={frame:source,offset,addr:picked.addr};
  mode='';
  if(action==='details'){
   mvState.candidate=mvState.recipient={...picked};
   visit(mid('saved'));
  }else mvOpen({...picked});
 }
 function dispatch(action,button){
  if(action==='choose')return choose(button);
  if(action==='fromChat'){
   source=active.slice(4);offset=area().scrollTop;
   picked={...mvState.recipient};
   repaint('review');return;
  }
  if(!picked||!selected())return;
  switch(action){
   case 'close':return repaint('');
   case 'cancel':return repaint(source==='thread'?'':'choice');
   case 'unblock':return repaint('confirm');
   case 'confirm':
    selected().blocked=picked.blocked=false;return repaint('choice','Unblocked.');
   case 'message':case 'details':return leave(action);
   case 'add':
    if(!selected().blocked&&!selected().saved)repaint('review');
    return;
   case 'save':{
    const name=document.querySelector('#mock [data-ap-name]')?.value.trim();
    if(!name||selected().blocked)return;
    const saved={...picked,announcedName:picked.name,name,saved:true};
    Object.assign(selected(),saved);picked=saved;
    mvState.contacts.set(saved.addr,{...saved});
    if(source==='thread'){mvState.recipient=saved;return repaint('','Contact saved.')}
    repaint('success','Contact saved.');
    noticeTimer=setTimeout(()=>{
     const result=document.querySelector('#mock .ap-success');
     if(result&&!result.contains(document.activeElement)){result.remove();mode=''}
    },5000);
    return;
   }
   case 'expire':
    picked.heard=31;expired=picked.addr;
    repaint('choice',A.last(picked));return;
   case 'disconnect':
    away=true;repaint('choice','Messages will wait for a connection.');return;
  }
 }
 /** A newly discovered person can also be saved from the first conversation. */
 function banner(peer){
  if(!addresses.includes(peer.addr)||peers.find(p=>p.addr===peer.addr)?.saved||mvState.contacts.has(peer.addr))return '';
  return '<div class="ap-banner">'+(away?mvHint('Messages will wait for a connection.'):'')+mvButton('Add contact',act('fromChat'),true)+'</div>';
 }
 /** A hold reveals the same choices as a tap. Moving the list cancels the hold. */
 function cancelHold(){clearTimeout(heldTimer);press=null}
 document.addEventListener('pointerdown',e=>{
  cancelHold();
  const btn=e.target.closest('#mock .ap-row');
  if(!btn||e.button!==0)return;
  press={id:e.pointerId,x:e.clientX,y:e.clientY};
  heldTimer=setTimeout(()=>{press=null;if(btn.isConnected)choose(btn)},440);
 });
 document.addEventListener('pointermove',e=>{
  if(press?.id===e.pointerId&&Math.hypot(e.clientX-press.x,e.clientY-press.y)>8)cancelHold();
 });
 for(const type of ['scroll','pointercancel','pointerup'])document.addEventListener(type,cancelHold,true);
 document.addEventListener('contextmenu',e=>{
  const btn=e.target.closest('#mock .ap-row');
  if(!btn)return;
  clearTimeout(heldTimer);e.preventDefault();choose(btn);
 });
 document.addEventListener('keydown',e=>{
  const btn=e.target.closest('#mock .ap-row');
  if(btn&&(e.key==='ContextMenu'||e.key==='F10'&&e.shiftKey)){
   e.preventDefault();choose(btn);return;
  }
  const cover=document.querySelector('#mock .ap-cover');
  if(!cover||!cover.contains(e.target))return;
  if(e.key==='Escape'){e.preventDefault();dispatch(mode==='choice'?'close':'cancel')}
  if(e.key==='Enter'&&e.target.matches('[data-ap-name]')&&!e.isComposing){e.preventDefault();control('save')?.click()}
  if(e.key==='Tab'){
   const fields=[...cover.querySelectorAll('button:enabled,input')];
   e.preventDefault();fields[(fields.indexOf(e.target)+(e.shiftKey?-1:1)+fields.length)%fields.length]?.focus();
  }
 });
 document.addEventListener('input',e=>{
  if(e.target.matches('#mock [data-ap-name]'))control('save').disabled=!e.target.value.trim();
 });
 document.addEventListener('click',e=>{
  if(e.target.matches('#mock .ap-cover'))return dispatch(mode==='choice'?'close':'cancel');
  const btn=e.target.closest('#mock [data-ap],#details [data-ap]');
  if(btn&&!btn.disabled)dispatch(btn.dataset.ap,btn);
 });
 return {boards,frames,addresses,routes,activeAddresses,host,large,rows,prepare,overlay,position,mount,banner,
  offline:(frame,snapshot)=>snapshot?frame==='apAway':away&&source===frame,
  reconnected:()=>{away=false},
  visible:(ids,snapshot)=>snapshot||!expired?ids:ids.filter(addr=>addr!==expired)};
})();
