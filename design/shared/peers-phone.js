/* Active peers and local search. All selections and changes stay in this preview. */
const phonePeers=(()=>{
 const A=ActivePeers;
 const boards=[
  ['mvp-active-peers','Active peers',[
   ['apNew','New peer','Tap an active peer in Connection or on a server to review who they are. Message opens the chat. Add contact lets you choose a local name.','Identity|Use the full destination, including when two people share a name. An announce is neither a verified identity nor proof of a current link.','apReview,apSaved,apBlocked,apUnnamed,apAway'],
   ['apSaved','Saved contact','Show the saved name and a contact symbol. Keep Message first. Contact details opens this saved destination.','Matching|Match by the full address. If the announced name differs, retain the local name and show the announced name separately.','apServer,apNew,apAdded'],
   ['apBlocked','Blocked','Keep the address visible and explain the block. Only Unblock… is available here.','Safety|Recheck the block immediately before every action. Omit Message and Add contact from the sheet, shortcuts and VoiceOver actions while blocked.','apUnblock,apNew'],
   ['apUnnamed','Unnamed','Show a neutral avatar and Unnamed. The shortened address distinguishes rows. Display the complete address in the sheet.','Add contact|Start with an empty Contact name. Never store the fallback label as a personal name. Messaging does not require saving a contact.','apName,apReview,apServer']]],
  ['mvp-peer-rows','Active peer rows',[
   ['apServer','Server','Show a personal status under the name when available. Put last heard at the trailing edge of the name. Keep the original row when no note is available.','Safe area|Keep Remove server… in the scroll view. Reserve the actual footer height and bottom safe area for Disconnect. Keep the last row fully reachable even as text grows.','apPressed,apFocused,apConnection,apNew,apLargeList'],
   ['apPressed','Pressed','Use a soft fill while the finger is down. Let vertical scrolling cancel the press.','Shortcut|A hold or secondary click reveals the same choices. It cannot open a chat or save a contact by itself.','apNew,apFocused'],
   ['apFocused','Focused','Keep the peer in view and use a visible inset focus ring around the full row.','Keyboard|Tab between rows. Return, Space or Shift+F10 opens the sheet. Escape restores focus by address. VoiceOver reads the name, full note if present, contact or block state, last heard and address suffix.','apServer,apConnection'],
   ['apConnection','Connection','Use the same active peer row across all connected routes. Show just the status text under the name. Tap for the full text and its source.','Live updates|Resolve by full address. Hide absent, blocked, expired and withdrawn notes without a gap. The time describes network activity only. Keep the same position when the note changes.','apServer,apNew,apSaved,apSearchMatches,online']]],
  ['mvp-peer-actions','Peer actions',[
   ['apReview','Review contact','Edit the local name and check the full destination before saving. Close returns to the choices.','Privacy|Saving is local. No request, message or notification goes to the peer. Keep the original announce separate.','apName,apAdded,apNew'],
   ['apName','Choose a name','Ask for a name when none was announced. Disable Save contact while the field is empty or contains only spaces.','Accessibility|Label the text field Contact name. Return submits a valid name. Keep the field and button reachable with the keyboard up.','apUnnamed,apAdded'],
   ['apAdded','Contact saved','Return to the same list and offset with the saved marker on that address. Message in the confirmation opens the chat.','Feedback|Announce Contact saved once. After the confirmation clears, the row still offers Message and Contact details. Do not force a new thread.','apSaved,apConnection'],
   ['apUnblock','Confirm unblock','Show the name and full address again. Cancel is the default action.','Result|Unblock changes only the block state. Return to this person’s choices without opening a chat or sending anything.','apBlocked,apNew'],
   ['apAway','Connection lost','Keep the original address when the peer ages out or the last connected server drops. Allow saving and opening the chat while offline.','Delivery|If all connections are down, keep a sent message Queued until an attempt starts. If only one server disconnects, any other working route stays available.','offQueued,apNew,apServer']]],
  ['mvp-peer-access','Active peers · largest text',[
   ['apLargeList','Largest rows','Use the largest accessibility category. Wrap the name, status and address. Move last heard onto a separate line. Scroll the content independently of Disconnect.','Focus|The sample scrolls to the first peer. Keep the scroll anchor on the same destination when peers move.','apLarge,apServer'],
   ['apLarge','Largest text','Expand the sheet and stack the identity above the address. Reflow the 32 hexadecimal characters into short lines.','Reading order|Name, saved or blocked status, last heard, address, warning and actions. Offer the same actions directly with VoiceOver.','apLargeActions,apName'],
   ['apLargeActions','Actions at AX5','The same expanded sheet, scrolled to its actions. Keep full labels and touch targets.','Layout|Scroll within the safe area. Keep Close pinned and never place a fixed action over a partially visible row.','apLarge,apLargeList,apNew']]]
 ];
 const searches={
  apSearchEmpty:'empty',apSearchMatches:'matches',apSearchOne:'one',apSearchServer:'matches',
  apSearchNone:'none',apSearchAddress:'address',apSearchZero:'zero',apSearchOffline:'offline',
  apSearchLarge:'matches',apSearchLargeList:'matches'
 };
 boards.push(
  ['mvp-peer-search','Search active peers',[
   ['apSearchEmpty','Search field','Filter people heard across all connected servers in the last 30 minutes. Use the same Name or address field as New chat. Nothing is sent to the network.','Placement|Show this field above Active peers from the first result. Each address counts once. Keep the connection summary, server order, per-server counts and relay unchanged.','apSearchMatches,apSearchServer,apSearchZero,apSearchOffline'],
   ['apSearchMatches','Several matches','Two people share the name Nina Vale. Only the first has a status. Keep both short addresses visible. Match names and addresses only.','Results|Filter before drawing rows. Update only matching results in place. Keep the first visible address anchored during arrivals and restore the same query, scroll position and selection after dismissal. Done hides the keyboard and keeps the filter.','apSearchOne,apSearchNone,apSearchAddress,apSearchLarge'],
   ['apSearchOne','Announced name','Juniper is the name Maya Chen announces. Match either name, lead with the saved name and explain the match underneath.','Identity|Match names without case or accent sensitivity. Check for duplicate names across the whole active scope, even when only one person matches by address. Keep the short address for unnamed people too.','apSearchServer,apSearchMatches,apSaved'],
   ['apSearchServer','One server','On a server, filter only the people it heard. Use the same actions, field and time window. Done reveals the server controls again.','Keyboard|Keep the system keyboard below the results. Down enters the list, Up from its first row returns to the field. Return on a row opens its actions. Escape dismisses those actions first, then clears text, then leaves search.','apServer,apSearchMatches,apSearchNone']]],
  ['mvp-peer-search-states','Peer search states',[
   ['apSearchNone','No matching peers','Keep the query and the active count visible. Search in New chat carries the exact words into the wider local history, including people heard earlier.','Scope|Never search beyond this list automatically. Back restores the filter. Offer a single clear action on the field.','apSearchAddress,apSearchZero,apSearchOffline,new'],
   ['apSearchAddress','Complete address','When a complete LXMF address has no local match here, show the full destination for review in New chat. Opening a chat remains a separate choice.','Safety|Keep the original input. Normalize and validate again on the address screen, including own-address and block checks. No send, save or network lookup on paste.','apSearchNone,address,apBlocked'],
   ['apSearchZero','No active peers','A working connection can be quiet. When there are no recent peers, omit an idle search field and show the empty list.','During editing|If the last peer expires, keep the keyboard and the query. Explain that there are no active peers until another announcement arrives.','apSearchOffline,apSearchEmpty,new'],
   ['apSearchOffline','Offline','Keep the connection state and Connect action available. Show why there is no active list. Never render an offline list as a failed search.','Recovery|If connectivity changes during editing, retain the query and field position. Resume filtering on reconnection. New chat can still search locally.','apSearchEmpty,apSearchZero,new']]],
  ['mvp-peer-search-access','Peer search · largest text',[
   ['apSearchLarge','Keyboard at AX5','Keep the input and clear action reachable. Put the count and time window below the title. Let rows scroll above the keyboard. Done dismisses it without discarding the filter.','VoiceOver|Label the field Search active peers. After 400 ms without typing, announce the result count once. Never speak every new arrival or every keystroke.','apSearchLargeList,apSearchMatches'],
   ['apSearchLargeList','Results at AX5','After Done the search stays inline. Names, address suffixes and last heard times wrap without shrinking the type or hiding the next action.','Focus|Keep the same peer anchored through text-size changes. Restore focus by full destination when the action sheet closes.','apSearchLarge,apLarge,apLargeList']]]
 );
 const frames=new Set(boards.flatMap(([, ,entries])=>entries.map(([key])=>key)));
 const fixtures={
  apNew:['new'],apSaved:['saved'],apBlocked:['blocked'],apUnnamed:['unnamed'],
  apUnblock:['blocked','confirm'],apAway:['new'],apName:['unnamed','review'],apReview:['new','review'],
  apLarge:['new'],apLargeActions:['new'],apAdded:['new','success']
 };
 const addresses=A.samples.map(p=>p.addr);
 const host=frame=>searches[frame]?isServer(frame)?'svOK':frame==='apSearchZero'?'zero':'online':frames.has(frame)?frame==='apConnection'?'online':'svOK':null;
 const large=frame=>frame.startsWith('apSearchLarge')||frame==='apLarge'||frame==='apLargeList'||frame==='apLargeActions';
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
  if(restore&&historyQuery!=null&&(frame==='new'||frame==='address')){
   mode='';source=frame;return;
  }
  if(restore&&['thread','contact','saved'].includes(frame)){
   mode='';source=frame;return;
  }
  if(!remember&&restore?.frame===frame){
   mode='';picked=null;source=frame;return;
  }
  historyQuery=null;updates=null;
  search=searchExample(frame);
  restore=null;mode='';picked=null;source=frame;offset=0;away=frame==='apAway'||frame==='apSearchOffline';expired='';
  if(scoped(frame))peers=expanded();
  else if(peers.length>addresses.length)peers=create();
  if(!frames.has(frame))return;
  serverSelection='ridge';serverView='mixed';
  if(fixtures[frame])peers=create();
  const example=makeChoice(frame,peers);
  if(example){picked=example.person;mode=example.step}
 }
 /** The network may reorder the rows. A choice is always resolved by its full destination. */
 const S=PeerSearch;
 const searchExample=frame=>{
  const state=searches[frame];
  return {query:state?S.query(state):'',editing:!!state&&!['empty','zero','offline'].includes(state)&&frame!=='apSearchLargeList',top:0};
 };
 let search=searchExample(''),historyQuery=null,updates=null;
 const scoped=frame=>!!searches[frame]&&!['zero','offline'].includes(searches[frame]);
 const isServer=frame=>frame==='apSearchServer'||frame.startsWith('apSearchLarge');
 const expanded=()=>S.create().map(p=>({...p,tone:tones[p.id]||p.tone}));
 const resultArea=()=>area()?.querySelector('.ap-results');
 const searchField=()=>area()?.querySelector('[data-ap-search]');
 const searchOffset=()=>search.editing?resultArea()?.scrollTop||0:area()?.scrollTop||0;
 function scrollResults(y){
  const node=search.editing?resultArea():area();
  if(node)node.scrollTop=y;
 }
 /** A recent peer search never changes the server counts, ordering or route. */
 function rows(addresses,frame,snapshot){
  const state=snapshot?searchExample(frame):search;
  const list=snapshot?scoped(frame)?expanded():create():peers;
  if(snapshot&&frame==='apAdded')list[0].saved=true;
  const ids=!snapshot&&updates?updates:scoped(frame)?list.map(p=>p.addr):addresses;
  const items=ids.map(addr=>list.find(p=>p.addr===addr)).filter(p=>p&&(snapshot||p.addr!==expired));
  const available=!snapshot&&away&&source===frame?[]:items;
  const showField=S.scope(available).length||state.editing||state.query;
  const input='<div class="inbox-search ap-input">'+icon('lookup')+
   '<input type="search" data-ap-search placeholder="Name or address" value="'+h(state.query)+'" aria-label="Search active peers" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" dir="auto" enterkeyhint="done">'+
   '<button type="button" class="cs-clear" data-ap="clear" aria-label="Clear search"><svg viewBox="0 0 20 20" aria-hidden="true"><path fill="currentColor" fill-rule="evenodd" d="M10 0a10 10 0 1 1 0 20 10 10 0 1 1 0-20M6 4.9 4.9 6l4 4-4 4L6 15.1l4-4 4 4 1.1-1.1-4-4 4-4L14 4.9l-4 4z"/></svg></button></div>';
  return '<div class="ap-browser'+(state.editing?' ap-editing':'')+'" data-ap-ids="'+available.map(p=>p.addr).join(',')+'">'+
   (showField?input:'')+'<section class="mv-section ap-results">'+results(available,state.query,frame,!snapshot&&away,snapshot)+'</section></div>';
 }
 function cold(title,text){
  return '<section class="mv-section ap-results"><h3><span>Active peers · 0</span><span>Last 30 min</span></h3>'+
   mvCard(mvRow(title,text,'nodes'))+'</section>';
 }
 /** Keep the live block list and withdrawn notes out of immutable board examples. */
 function personal(p,snapshot){
  return !snapshot&&(brBlocked(p.addr)||psHidden.has(p.addr))?null:A.personal(p);
 }
 function results(items,query,frame,lost,snapshot=false){
  const all=S.scope(items),matches=S.match(all,query);
  const [label,count]=S.heading(matches.length,all.length,all.length?query:'').split(' · ');
  const title='<h3><span>'+h(label)+'</span><span class="ap-total"><span> · </span>'+h(count)+'</span><span>Last 30 min</span></h3>';
  if(!all.length)return title+mvCard(mvRow(lost?'Disconnected':'No active peers',lost?'Peers appear when you reconnect.':'Listening for announces.','nodes'));
  if(!matches.length){
   const full=S.complete(query);
   const detail=full?'<p class="mv-code">'+full.match(/.{8}/g).join('<wbr>')+'</p>':'<p>Try a different name or address.</p>';
   return title+mvCard('<div class="ap-no-match"><strong>No matching peers</strong>'+detail+
    mvButton(full?'Review in New chat':'Search in New chat',act('wider'),true)+'</div>');
  }
  return title+mvCard(matches.map(p=>{
   const focus=p.id==='new'&&(frame==='apPressed'?'pressed':frame==='apFocused'?'focused':'');
   const name=A.label(p),state=p.blocked?'Blocked':p.saved?'In contacts':'';
   const alias=S.matchedAlias(p,query)?'Announced as '+p.announcedName:'';
   const note=personal(p,snapshot),trailing=note&&!large(frame),heard=p.heard===0?'Just now':mvTime(p);
   const title='<strong><bdi>'+h(name)+'</bdi></strong>';
   const heading=trailing?'<span class="ap-heading">'+title+'<small>'+h(heard)+'</small></span>':title;
   const line=note?'<small class="ap-note"><bdi dir="auto">'+h(note.text)+'</bdi></small>':'';
   const detail=[S.ambiguous(all,p)?A.short(p):'',p.blocked?'Blocked':'',trailing?'':heard].filter(Boolean);
   const meta=(large(frame)?detail:detail.length?[detail.join(' · ')]:[]).map(text=>'<small>'+h(text)+'</small>').join('');
   const label=[name,note?.spoken,alias,state,A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
   const badge=p.blocked?blIcon('block'):p.saved?'<svg class="glyph" viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="7" r="3.6"/><path d="M2 20v-1a7 7 0 0 1 11.6-5.3M14 17l2.4 2.4 5.2-6"/></svg>':'';
   return '<button type="button" class="mv-row ap-row '+focus+'" data-ap="choose" data-addr="'+p.addr+'" data-peer="'+p.id+'" aria-label="'+h(label)+'" aria-description="Show actions" aria-haspopup="dialog" aria-keyshortcuts="Shift+F10">'+
    mvAvatar(p)+'<span class="mv-txt">'+heading+line+(alias?'<small>'+h(alias)+'</small>':'')+meta+'</span>'+
    (badge?'<span class="ap-marker">'+badge+'</span>':'')+'<span class="mv-tail" aria-hidden="true">'+icon('next')+'</span></button>';
  }).join(''));
 }
 /** Keep one search control in the same position throughout live changes and input. */
 function editSearch(field){
  if(search.editing)return;
  search.top=area().scrollTop;
  search.editing=true;
  field.closest('.ap-browser').classList.add('ap-editing');
  area().scrollTop=0;
 }
 function endSearch(){
  if(!search.editing)return;
  const field=searchField();
  if(!field)return;
  const anchor=resultArea().scrollTop;
  search.editing=false;
  field.blur();
  field.closest('.ap-browser').classList.remove('ap-editing');
  if(away){draw();return}
  const body=area(),rect=body.getBoundingClientRect();
  const top=(field.getBoundingClientRect().top-rect.top)*body.offsetHeight/rect.height;
  body.scrollTop=anchor?top+anchor-8:search.top;
  if(field.getBoundingClientRect().bottom>rect.bottom)body.scrollTop=top-8;
 }
 function refreshSearch(field,announce=true){
  const browser=field.closest('.ap-browser'),list=resultArea(),ids=new Set(browser.dataset.apIds.split(','));
  const all=peers.filter(p=>ids.has(p.addr)&&p.addr!==expired);
  const old=announce||!list.scrollTop?null:[...list.querySelectorAll('.ap-row')].find(row=>row.getBoundingClientRect().bottom>list.getBoundingClientRect().top);
  const y=old?.getBoundingClientRect().top;
  const focused=document.activeElement.closest('#mock .ap-results .ap-row')?.dataset.addr;
  search.query=field.value;
  list.innerHTML=results(all,search.query,source,away);
  if(!old)list.scrollTop=0;
  else{
   const next=rowFor(old.dataset.addr);
   if(next)list.scrollTop+=(next.getBoundingClientRect().top-y)*list.offsetHeight/list.getBoundingClientRect().height;
  }
  if(focused)(rowFor(focused)||field).focus({preventScroll:true});
  if(!announce)return;
  S.announce(document.querySelector('#mock [data-mv-status]'),list.querySelectorAll('.ap-row').length,S.scope(all).length);
 }
 /** Keep the selection by address even if the peer has left the recent list. */
 function updateOpenPeer(person){
  if(!picked||!mode)return;
  const cover=document.querySelector('#mock .ap-cover');
  const blocked=!!(person?.blocked??picked.blocked)||brBlocked(picked.addr);
  const changed=blocked!==!!picked.blocked;
  picked={...picked,blocked,heard:person?.heard??picked.heard};
  if(selected())selected().blocked=blocked;
  if(mode==='success'&&blocked){clearTimeout(noticeTimer);return repaint('')}
  if(!cover)return;
  if(changed)mode='choice';
  if(mode!=='choice')return;
  // Leave the search field, keyboard and scroll anchor intact when actions change.
  const markup=layer(picked,mode,away);
  const replacement=document.createElement('template');
  replacement.innerHTML=markup;
  const sheet=replacement.content.firstElementChild;
  if(cover.isEqualNode(sheet))return;
  const focused=cover.contains(document.activeElement)?document.activeElement:null;
  const top=cover.querySelector('.ap-scroll')?.scrollTop||0;
  cover.replaceWith(sheet);
  sheet.querySelector('.ap-scroll').scrollTop=top;
  if(focused)(sheet.querySelector('[data-ap="'+focused.dataset.ap+'"]')||sheet.querySelector('[data-ap="close"]')).focus({preventScroll:true});
 }
 /** A simulated announcement on the reference page does not refocus or speak. */
 function update(rows,offline=false){
  const field=searchField();
  if(!Array.isArray(rows)||!source||(!field&&!document.querySelector('#mock .ap-cover')))return;
  away=offline;
  const recent=away?[]:S.scope(rows),keys=new Set(recent.map(p=>p.addr));
  peers=[...recent.map(p=>({...p})),...peers.filter(p=>!keys.has(p.addr))];
  // A later observation without a status update cannot restore a withdrawn note.
  for(const p of rows)if(p.blocked||p.statusRevoked)psHidden.add(p.addr);
  updates=[...keys];
  if(picked)updateOpenPeer(keys.has(picked.addr)?selected():rows.find(p=>p.addr===picked.addr));
  if(!field?.isConnected)return;
  field.closest('.ap-browser').dataset.apIds=updates.join(',');
  refreshSearch(field,false);
 }
 document.addEventListener('peer-search-update',e=>update(e.detail?.rows,e.detail?.offline));
 function hearPeer(){
  const ids=searchField()?.closest('.ap-browser').dataset.apIds.split(',');
  if(ids)update([{...S.earlier(),heard:0},...peers.filter(p=>ids.includes(p.addr))]);
 }
 function wider(){
  const value=searchField()?.value;
  if(!value)return;
  restore={frame:source,offset:searchOffset(),addr:''};
  historyQuery=value;
  visit(mid(S.complete(value)?'address':'new'));
 }
 /** Merge the current scope with local history, not expired rows kept for an open sheet. */
 function history(){
  if(historyQuery==null)return [];
  const all=new Map([S.earlier(),...S.create()].map(p=>[p.addr,p]));
  for(const p of peers){
   if(updates&&!updates.includes(p.addr))continue;
   all.set(p.addr,p.addr===expired?{...p,heard:31}:p);
  }
  return [...all.values()];
 }
 /** A static keyboard represents the system input view in the exported boards. */
 function searchChrome(title){
  const row=letters=>'<div>'+letters.split('').map(c=>'<span>'+c+'</span>').join('')+'</div>';
  const last='<div><span class="ap-mod">⇧</span>'+[...'zxcvbnm'].map(c=>'<span>'+c+'</span>').join('')+'<span class="ap-mod">⌫</span></div>';
  return {nav:'<b class="ap-search-title">'+h(title)+'</b>'+mvButton('Done',act('done'),true),
   keyboard:'<div class="ap-keyboard" aria-hidden="true">'+row('qwertyuiop')+row('asdfghjkl')+last+
    '<div><span class="ap-mod">123</span><span class="ap-space">space</span><span class="ap-return">done</span></div>'+
    '<div class="ap-utility"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><path d="M2 12h20M12 2c-7 6-7 14 0 20 7-6 7-14 0-20Z"/></svg><svg viewBox="0 0 24 24"><rect x="9" y="2" width="6" height="13" rx="3"/><path d="M6 11a6 6 0 0 0 12 0m-6 6v5m-4 0h8"/></svg></div></div>'};
 }
 const act=key=>'data-ap="'+key+'"';
 const address=p=>'<div class="ap-address" dir="ltr"><span>LXMF address</span><strong class="mv-code">'+p.addr.match(/.{8}/g).join('<wbr>')+'</strong></div>';
 /** Reuse one bottom sheet for review and choices. Both actions belong to a single destination. */
 function layer(p,step,lost,snapshot=false){
  if(!p||!step)return '';
  if(step==='success')return '<div class="ap-success"><strong>Contact saved</strong>'+mvButton('Message',act('message'),true)+'</div>';
  if(step==='confirm')return '<div class="ap-cover ap-confirm"><section class="id-alert" role="alertdialog" aria-modal="true" aria-label="Unblock '+h(A.label(p))+'?"><h3>Unblock '+h(A.label(p))+'?</h3>'+
   address(p)+'<p>You’ll be able to exchange messages and calls again.</p><div class="id-alert-actions">'+mvButton('Cancel',act('cancel'),true)+mvButton('Unblock',act('confirm'),true)+'</div></section></div>';
  const review=step==='review';
  const header='<div class="ap-top"><div class="id-grip" aria-hidden="true"></div>'+
   mvNavButton(review?'back':'cardClose',review?'Back to peer actions':'Close',act(review?'cancel':'close'))+'</div>';
  const title=review?'Review contact':A.label(p);
  const note=personal(p,snapshot);
  const source=note?'<span class="ap-source">'+(note.source==='public'?'Public':'Shared privately')+' · </span>':'';
  const identity=review?'<h3>'+title+'</h3>':'<div class="ap-identity">'+mvAvatar(p)+'<h3><bdi>'+h(title)+'</bdi></h3>'+
   (note?psText(note.text):'')+
   (p.blocked?'<span class="ap-block">'+blIcon('block')+'Blocked</span>':p.saved?'<span class="ap-local">In contacts</span>':'')+
   '<p>'+source+h(A.last(p))+'</p></div>';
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
   return example?layer(example.person,example.step,frame==='apAway',true):'';
  }
  return source===frame?layer(picked,mode,away):'';
 }

 /** Keep the AX5 and scroll examples reproducible in exported sheets. */
 function position(root){
  for(const body of root.querySelectorAll('.ap-server[data-ap-stage]')){
   const frame=body.dataset.apStage;
   if(frame==='apSearchLargeList'&&!body.querySelector('.ap-editing')){
    const field=body.querySelector('.ap-input');
    const rect=body.getBoundingClientRect();
    if(field&&rect.height)body.scrollTop+=(field.getBoundingClientRect().top-rect.top)*body.offsetHeight/rect.height-9;
   }
   if(frame==='apLargeList'){
    const section=body.querySelector('.ap-browser');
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
  if(!cover&&scoped(frame)&&searchField()&&demo&&!peers.some(p=>p.addr===S.earlier().addr))
   demo.insertAdjacentHTML('beforebegin','<button class="utility" data-ap="hear">Simulate Robin’s announce</button>');
  if(restore?.frame===frame&&!cover){
   scrollResults(restore.offset);
   if(restore.addr)focusSource(restore.addr,body);
   else searchField()?.focus({preventScroll:true});
   restore=null;
  }
 }
 /** Reapply scroll before returning focus to a row or the nearest surviving section. */
 function repaint(next,announcement=''){
  mode=next;
  draw();
  const body=area();
  if(body)scrollResults(offset);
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
  offset=searchOffset();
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
  if(action==='hear'){button.remove();return hearPeer()}
  if(action==='wider')return wider();
  if(action==='done')return endSearch();
  if(action==='clear'){
   const field=searchField();
   field.value='';field.focus({preventScroll:true});refreshSearch(field);return;
  }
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
    psHidden.add(picked.addr);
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
  if(!peers.some(p=>p.addr===peer.addr)||peers.find(p=>p.addr===peer.addr)?.saved||mvState.contacts.has(peer.addr))return '';
  return '<div class="ap-banner">'+(away?mvHint('Messages will wait for a connection.'):'')+mvButton('Add contact',act('fromChat'),true)+'</div>';
 }
 /** A hold reveals the same choices as a tap. Moving the list cancels the hold. */
 function cancelHold(){clearTimeout(heldTimer);press=null}
 document.addEventListener('focusin',e=>{
  if(e.target.matches('#mock [data-ap-search]'))editSearch(e.target);
 });
 document.addEventListener('input',e=>{
  if(e.target.matches('#mock [data-ap-search]'))refreshSearch(e.target);
 });
 document.addEventListener('keydown',e=>{
  if(!e.target.closest('#mock .ap-browser')||e.isComposing)return;
  const field=searchField();
  if(!field)return;
  const choices=[...resultArea().querySelectorAll('button:enabled')],idx=choices.indexOf(e.target);
  if(e.key==='Escape'){
   if(!search.query&&!search.editing)return;
   e.preventDefault();
   if(search.query)dispatch('clear');else endSearch();
  }else if(e.key==='Enter'&&e.target===field){
   e.preventDefault();endSearch();
  }else if(e.key==='ArrowDown'||e.key==='ArrowUp'){
   if(idx<0&&e.target!==field)return;
   e.preventDefault();
   const target=e.key==='ArrowDown'?choices[idx+1]:choices[idx-1]||field;
   if(target){
    target.focus({preventScroll:true});
    const list=resultArea(),box=target.getBoundingClientRect(),rect=list.getBoundingClientRect();
    if(target!==field&&search.editing){
     const delta=Math.min(0,box.top-rect.top)||Math.max(0,box.bottom-rect.bottom);
     list.scrollTop+=delta*list.offsetHeight/rect.height;
    }else if(!search.editing)target.scrollIntoView({block:'nearest'});
   }
  }
 });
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
 return {boards,frames,addresses,searchChrome,cold,
  historyQuery:()=>historyQuery,
  history,
  hasFilter:()=>!!(search.editing||search.query),
  routes,activeAddresses,host,large,rows,prepare,overlay,position,mount,banner,
  offline:(frame,snapshot)=>snapshot?frame==='apAway'||frame==='apSearchOffline':away&&source===frame,
  reconnected:()=>{away=false},
  visible:(ids,snapshot)=>snapshot||!expired?ids:ids.filter(addr=>addr!==expired)};
})();
