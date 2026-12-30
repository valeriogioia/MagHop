/* Saved contacts · native navigation within the Chats stack. */
const phoneContacts=(()=>{
 const C=SavedContacts;
 const boards=[
  ['mvp-contacts','Contacts',[
   ['contacts','Contacts','Tap Contacts in the Chats filter row to browse everyone saved for this identity, including people with no chat or recent announcement. It also works offline.','Directory|Use the local address book only. Group by saved name in the user’s locale. Put names without a leading letter under # at the end. A row opens contact details. The plus adds a contact.','chats,contactsMenu,contactsSearch,contactsDetail,contactsBlocked,contactsEmpty,add'],
   ['contactsSearch','Search contacts','Search the saved name or any part of the full LXMF address. Keep the short address on both Alex Park rows, even if an address narrows the results to one.','Search|Filter on device. Clear returns to the complete list. Going back from a contact restores the query and scroll position.','contacts,contactsNone,contactsLarge'],
   ['contactsDetail','Saved contact','Verify the full address before choosing Message. Use the existing contact profile and its shared items. Browsing a contact never creates a chat.','Identity|Open or resume the conversation for that exact destination. Neither a matching name nor a recent announce establishes identity.','contacts,contactsActions,thread,shPhotos'],
   ['contactsBlocked','Blocked contact','Keep a saved blocked contact in the directory. Use initials, the blocked label and the address. Omit the photo, personal status, activity, call and message actions.','Safety|Show the full address and ask for confirmation before unblocking. Cancel leaves the restriction in place.','contacts,contactsRestricted,bcList,bcUnblock']]],
  ['mvp-contact-share','Share a contact',[
   ['contactsMenu','Contact menu','Touch and hold a saved contact in Contacts or search results. Message opens the chat. Share contact opens a private MagHop picker. Copy address copies the full LXMF destination.','Accessibility|Offer the same actions through VoiceOver. Support a secondary click and Shift + F10. Separate Remove from Contacts in red and always confirm.','contacts,contactsActions,contactsShare,contactsRemove'],
   ['contactsActions','Contact actions','Place Share contact below Offline delivery near the end of a saved profile, followed by a separate Remove from Contacts button. Keep Message and Call in the footer.','Entry points|Use the same profile from a chat and Contacts. Do not offer these actions on unsaved peers. Blocked contacts can be removed without unblocking them.','contactsDetail,contactsShare,contactsRemove,contactsRestricted'],
   ['contactsShare','Share contact','Preview the exact public name and LXMF address. Search saved MagHop contacts by name or address and choose one. The example shows Maya selected. Only Send starts delivery.','Privacy|Start with no selection. Exclude yourself, the shared contact and blocked addresses. Omit a missing public name. Never substitute the sender’s private nickname. No profile photo, status, history, block or trust information travels with the card.','contactsMenu,contactsActions,contactsSent'],
   ['contactsSent','Sent contact','Alex sent Eli’s contact to Maya. In Chats show You: Contact · Eli Brooks. View contact opens Eli’s saved profile. Sending a card never starts a conversation with Eli.','Delivery|Use the normal message queue and receipts for the chat with Maya. Derive initials locally and keep the original public card intact if an alias changes.','contactsShare,contactsReceived,contactsActions']]],
  ['mvp-contact-receive','Receive a contact',[
   ['contactsReceived','Received contact','Maya receives a contact from Alex Morgan. In Chats show Contact · Eli Brooks. Only verified cards for someone else have a button. Add contact opens a review step. Receiving the card does not save it or contact Eli.','Match by address|A matching saved address shows View contact. Keep the saved name and any existing restrictions. A matching name alone is insufficient. Keep the name, address, text and actions hidden until the message is verified. For a late arrival, open Message info from its timing line.','contactsReview,contactsSaved,contactsSent'],
   ['contactsReview','Review shared contact','Identify who shared the address. Show all 32 hexadecimal digits with Copy address. A local name is optional. Clearing it leaves the saved name empty. Only Save contact adds it to the address book.','Trust|The sender cannot verify the identity of a third party. Ask the recipient to check the address independently. Recheck for a duplicate or restriction before saving.','contactsReceived,contactsSaved'],
   ['contactsSaved','Contact saved','Return to the same conversation after saving. Offer View contact in place of Add contact for every card with the saved address.','Feedback|Announce the successful save once. Keep the original card content. A local nickname belongs to the recipient’s address book alone.','contactsReceived,contactsDetail,contactsRemove']]],
  ['mvp-contact-remove','Remove a contact',[
   ['contactsRemove','Remove from Contacts','Confirm the specific contact. Cancel is the safe default. Remove changes the current identity’s local address book only.','Scope|Preserve chats, messages, attachments and existing restrictions. Recompute contacts-only sharing immediately. Removal cannot recall a card already sent.','contactsActions,contactsRemoved,contactsRestricted'],
   ['contactsRemoved','Contact removed','Return to Contacts with the search and scroll position preserved. Update the count and announce the result once.','After removal|Remove the saved name and the picker entry. Keep chat history. An existing card can be reviewed and saved again. If saving the change fails, keep the contact and show an error.','contacts,contactsReceived,contactsEmpty'],
   ['contactsRestricted','Remove a blocked contact','A saved blocked contact can still be removed. The confirmation explicitly says the address stays blocked.','Safety|Hide Message, Call and Share contact while blocked. Never combine removal with Unblock. Manage that restriction separately in Blocked contacts.','contactsBlocked,contactsRemoved,bcList']]],
  ['mvp-contacts-states','Contact list states',[
   ['contactsEmpty','No contacts','Offer Add contact when the current identity has no saved contacts. This is separate from having no chats.','Add|Open the usual QR, name or address picker. A successful save updates the local directory. No system contacts permission is required.','empty,add,contacts'],
   ['contactsNone','No matching contacts','Keep the query visible and make Clear search available. Search never expands to nearby peers, other identities or the network.','Recovery|Remove the filter to browse everyone saved. The plus still opens Add contact.','contactsSearch,contacts,add'],
   ['contactsLarge','Large text','Keep names and short addresses readable at AX5. Place metadata on a separate line and let the results scroll.','VoiceOver|Label the field Search contacts. Speak the result count once after typing pauses. Each row is one button. Include the restriction and address ending for blocked or ambiguous names.','contactsSearch,contactsBlocked,contacts']]]
 ];
 const frames=new Set(boards.flatMap(b=>b[2].map(row=>row[0])));
 const detail=frame=>['contactsDetail','contactsBlocked','contactsActions','contactsRemove','contactsRestricted'].includes(frame);
 const blockedDetail=frame=>frame==='contactsBlocked'||frame==='contactsRestricted';
 const chat=frame=>['contactsSent','contactsReceived','contactsSaved'].includes(frame);
 const examples=new Set(boards.filter(b=>b[0].startsWith('mvp-contact-')).flatMap(b=>b[2].map(row=>row[0])));
 const removed=new Set();
 let lastCard=null,savedCard=null,removedLabel='Eli Brooks',feedback='',picked='',recipientQuery='',shared=null,alias='',returnTo=null,toastTimer,press;
 const act=key=>'data-contacts="'+key+'"';
 const root=()=>document.querySelector('#mock .directory');
 const field=()=>root()?.querySelector('[data-contacts-search]');
 const body=()=>root()?.querySelector('.mv-body');
 const sampleQuery=frame=>frame==='contactsSearch'||frame==='contactsLarge'?'Alex':frame==='contactsNone'?'Robin':'';
 const entry=()=>'<button type="button" class="contacts-entry" '+act('open')+'>'+C.icon()+'Contacts</button>';
 let query='',address='',offset=0,source='',origin='',originTop=0,adding=false,restore=false,announce;
 /** The original iPhone fixtures use their own LXMF destinations. Keep them stable across screens. */
 function records(frame,snapshot=false){
  const base=(frame==='contactsEmpty'?[]:C.create()).map((p,i)=>{
   const known=p.id==='maya'?rhMaya:p.id==='luca'?ppLuca:null;
   const addr=known?.addr||p.addr,blocked=snapshot?p.blocked:brBlocked(addr);
   return {...p,addr,signature:known?.signature,hops:known?.hops,blocked,tone:['blue','sand','','blue'][i%4],
    profilePhoto:!blocked&&p.id==='maya'?ppImage('maya'):null,
    status:blocked||(!snapshot&&psHidden.has(addr))?'':p.status};
  });
  if(!snapshot)for(const p of mvState.contacts.values()){
   const old=base.find(m=>m.addr===p.addr);
   base.push({...old,...p,saved:true,blocked:brBlocked(p.addr)});
  }
  if(!snapshot&&savedCard)base.push({...savedCard,blocked:brBlocked(savedCard.addr)});
  return C.filter(snapshot?base:base.filter(p=>!removed.has(p.addr)||mvState.contacts.has(p.addr)));
 }
 /** Resolve saved aliases across the directory, Add contact and subsequent messages. */
 const known=()=>source?records(source):[];
 const lookup=addr=>mvState.contacts.get(addr)||known().find(p=>p.addr===addr);
 /** Restore by full address so duplicate names remain independent through navigation. */
 function prepare(frame,remember){
  if(!frames.has(frame)){
   if(blSingle){source=origin='';adding=false;removed.clear();savedCard=null;lastCard=null}
   return;
  }
  if(restore){restore=false;return}
  if(!remember&&source)return;
  removed.clear();savedCard=null;feedback=frame;
  source=detail(frame)||examples.has(frame)?'contacts':frame;
  query=sampleQuery(frame);address='';offset=0;adding=false;origin='';
  if(blSingle||!remember){
   if(frame==='contacts'||blockedDetail(frame)||examples.has(frame))brSetBlocked(true);
  }
  if(examples.has(frame)){
   const rows=records(source);
   const p=rows.find(p=>p.id===(blockedDetail(frame)?'luca':'eli'));
   address=p.addr;shared=C.card(p);alias=shared?.name||'';
   picked=rows.find(p=>p.id==='maya').addr;recipientQuery='';
   // The receiving examples show Maya’s own address book before and after consent.
   if(frame==='contactsRemoved')removedLabel=mvLabel(p);
   if(['contactsRemoved','contactsReceived','contactsReview'].includes(frame))removed.add(address);
   if(chat(frame))mvState.recipient=frame==='contactsSent'?rows.find(p=>p.addr===picked):sender();
  }else if(detail(frame))address=records(source).find(p=>p.id===(blockedDetail(frame)?'luca':'maya'))?.addr||'';
 }
 /** Each row is a single accessible button. Show ambiguous names with their short address. */
 function row(rows,p){
  const name=mvLabel(p),sub=C.secondary(rows,p),short=sub===C.short(p);
  const label=[name,p.blocked?'Blocked':short?'':sub,'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
  const info=(p.blocked?bcIcon+'Blocked · ':'')+(short||p.blocked?'<bdi class="mv-code" dir="ltr">'+h(C.short(p))+'</bdi>':'<bdi>'+h(sub)+'</bdi>');
  return '<button type="button" class="mv-row" '+act('pick')+' aria-haspopup="menu" data-addr="'+p.addr+'" aria-label="'+h(label)+'" aria-description="Show contact details">'+
   mvAvatar(p.blocked?{name:p.name,addr:p.addr}:p)+'<span class="mv-txt"><strong><bdi>'+h(name)+'</bdi></strong>'+(sub?'<small>'+info+'</small>':'')+'</span>'+
   '<span class="mv-tail" aria-hidden="true">'+icon('next')+'</span></button>';
 }
 /** Search never introduces an unsaved network observation into this directory. */
 function results(rows,hits){
  if(!hits.length)return mvEmpty('lookup','No matching contacts','Try a different name or address.');
  return C.groups(hits).map(([letter,people])=>mvSection(h(letter),mvCard(people.map(p=>row(rows,p)).join('')))).join('');
 }
 /** Preserve the search field and the current insertion point across each edit. */
 function filter(input){
  query=input.value;
  const rows=records(source),hits=C.filter(rows,query),count=C.count(hits.length,rows.length,query);
  root().querySelector('[data-contacts-count]').textContent=count;
  root().querySelector('[data-contacts-results]').innerHTML=results(rows,hits);
  offset=0;body().scrollTop=0;
  clearTimeout(announce);
  const region=root().querySelector('[data-mv-status]');
  announce=setTimeout(()=>{if(region.isConnected)region.textContent=hits.length?count:'No matching contacts.'},400);
 }
 /** Saved profiles reached through Chats and Contacts share the same final actions. */
 function actions(person,snapshot=false,saved=false){
  const p=records('contacts',snapshot).find(item=>item.addr===person.addr)||(saved?person:null);
  if(!p)return '';
  const row=(key,label)=>mvCard(mvRow(label,'','',act(key)+' data-addr="'+p.addr+'"',C.actionIcon(key)));
  return '<div class="directory-actions">'+(C.card(p)?row('share','Share contact'):'')+row('remove','Remove from Contacts')+'</div>';
 }
 function menu(rows,p){
  const command=(key,text,glyph)=>'<button type="button" class="ctx-command" '+act(key)+' data-addr="'+p.addr+'">'+text+glyph+'</button>';
  return '<div class="ctx-layer directory-menu" role="dialog" aria-modal="true" aria-label="'+h(mvLabel(p))+'">'+
   '<div class="ctx-scrim" '+act('dismiss')+'></div><div class="ctx-stack">'+
   '<div class="mv-row directory-lift">'+mvAvatar(p)+mvText(mvLabel(p),C.secondary(rows,p))+'</div>'+
   '<div class="ctx-popup">'+(p.blocked?'':command('message','Message',icon('chatLine')))+
   (C.card(p)?command('share','Share contact',C.actionIcon('share')):'')+command('copy','Copy address',icon('copy'))+
   command('remove','Remove from Contacts',C.actionIcon('remove'))+'</div></div></div>';
 }
 function confirmation(p,rows){
  const suffix=C.secondary(rows,p)===C.short(p)&&p.name?' · '+p.addr.slice(-4):'';
  return maDialog('Remove '+mvLabel(p)+suffix+' from Contacts?',C.removeNote(p),[['cancelRemove','Cancel'],['confirmRemove','Remove',true]],'contacts');
 }
 const toast=text=>'<div class="directory-toast" role="status">'+(Object.values(C.unavailable).includes(text)?icon('info'):C.actionIcon('check',18))+'<span>'+h(text)+'</span></div>';
 const sender=()=>({name:'Alex Morgan',tone:'blue',addr:idDestination,signature:'Valid'});
 const publicLabel=card=>card.name||'LXMF contact';
 const initialAvatar=card=>mvAvatar({...card,tone:'blue'});
 const recent=['maya','noor','kai'];
 /** Resolve duplicates before filtering and show each saved address exactly once. */
 function choices(rows,card,q,selected){
  const all=C.recipients(rows,card,'',idDestination),hits=C.recipients(rows,card,q,idDestination);
  if(!all.length)return mvEmpty('lookup','No other contacts','Save another MagHop contact to share this card.');
  if(!hits.length)return mvEmpty('lookup','No matching contacts','Try a different name or address.');
  const person=p=>{
   const chosen=p.addr===selected,sub=C.secondary(all,p)===C.short(p)?C.short(p):'';
   return '<button type="button" class="mv-row" '+act('recipient')+' data-addr="'+p.addr+'" aria-pressed="'+chosen+'" aria-label="'+h(mvLabel(p)+', address ending in '+p.addr.slice(-4).split('').join(' '))+'">'+
    mvAvatar(p)+mvText(mvLabel(p),sub)+'<span class="directory-check">'+(chosen?C.actionIcon('check',15):'')+'</span></button>';
  };
  const top=q.trim()?[]:recent.map(id=>hits.find(p=>p.id===id)).filter(Boolean);
  return (top.length?mvSection('Recent',mvCard(top.map(person).join(''))):'')+
   C.groups(hits.filter(p=>!top.includes(p))).map(([letter,people])=>mvSection(h(letter),mvCard(people.map(person).join('')))).join('');
 }
 function sendButton(rows,card,selected){
  const people=C.recipients(rows,card,'',idDestination),p=people.find(p=>p.addr===selected);
  const target=p?(C.secondary(people,p)===C.short(p)?mvLabel(p)+' · '+p.addr.slice(-4):mvLabel(p).split(' ')[0]):'';
  return '<button type="button" class="mv-main" '+act('send')+(p?'':' disabled')+'>'+C.actionIcon('send',19)+(p?'Send to <bdi>'+h(target)+'</bdi>':'Send')+'</button>';
 }
 function picker(rows,card,q,selected){
  const label=publicLabel(card),addr=card.addr;
  return mvTitle('Share contact')+mvCard('<div class="directory-preview">'+initialAvatar(card)+
   '<div class="mv-txt"><strong><bdi>'+h(label)+'</bdi></strong><span class="mv-code">'+addr.slice(0,16)+'<br>'+addr.slice(16)+'</span></div></div>')+
   mvHint(C.shareNote(card))+
   '<h3>Send to</h3><div class="inbox-search">'+icon('lookup')+
   '<input data-contacts-recipient-search type="search" aria-label="Search recipients" placeholder="Name or address" dir="auto" autocorrect="off" autocomplete="off" autocapitalize="none" spellcheck="false" value="'+h(q)+'">'+
   '<button type="button" aria-label="Clear search" '+act('clearRecipients')+'>'+icon('close')+'</button></div>'+
   '<div data-contacts-recipients>'+choices(rows,card,q,selected)+'</div>';
 }
 function review(card,value){
  return mvTitle('Review contact')+'<div class="mv-person">'+initialAvatar(card)+mvTitle(publicLabel(card))+
   '<div class="directory-by">Shared by '+h(sender().name)+'</div></div>'+mvSection('LXMF address',mvAddressCard(card.addr))+
   mvField('Contact name (optional)','cardAlias',value,'Name','dir="auto" data-contacts-alias')+mvHint('This name is only for your contact list.')+
   mvCallout('info',C.trustNote(card));
 }
 /** Render the public payload on both sides. A saved alias can only affect the local action. */
 function transcript(peer,card,out,known){
  let log='<div class="mv-day">Today</div>';
  let caption='';
  if(!out){
   const [pending,owner,item]=C.receivedCards(rhMaya.addr);
   const staticCard=(time,content)=>'<div class="mv-message in" data-contacts-card><div class="mv-bub">'+content+'</div><div class="mv-receipt">'+time+'</div></div>';
   log+=staticCard(pending.time,C.waiting());
   log+=staticCard(owner.time,'<span class="directory-inside">'+initialAvatar(owner.card)+'<span><bdi>'+C.ownAddress+'</bdi><span class="mv-code">'+C.short(owner.card)+'</span></span></span>');
   caption=item.caption;
  }else if(card.addr===C.create().find(p=>p.id==='eli').addr&&peer.id==='maya'){
   for(const [text,time,mine] of [
    ['Are you joining us on Saturday?','09:31',true],
    ['Yes! I just need a ride to the trailhead.','09:34',false],
    ['Eli’s driving from town. He has two seats left.','09:37',true],
    ['Perfect! Can you share his contact?','09:40',false]
   ])log+=mvMessage(text,time,mine===out?'Delivered':'','',mvLabel(peer));
  }
  const action=known?'View contact':'Add contact';
  return log+'<div class="mv-message '+(out?'out':'in')+'" data-contacts-card>'+
   '<button type="button" class="mv-bub" '+act(known?'view':'review')+' aria-label="'+h((out?'You':'From '+mvLabel(peer))+', contact card, '+publicLabel(card)+', address ending in '+card.addr.slice(-4).split('').join(' ')+', '+ (caption?caption+', ':'')+action)+'">'+
   '<span class="directory-inside">'+initialAvatar(card)+'<span><bdi>'+h(publicLabel(card))+'</bdi><span class="mv-code">'+h(C.short(card))+'</span></span></span>'+
   (caption?'<span class="directory-caption">'+h(caption)+'</span>':'')+
   '<span class="directory-cta">'+(known?'':C.actionIcon('add',20))+action+'</span></button>'+
   '<div class="mv-receipt">09:41'+(out?' · '+icon(mvReceipts.Delivered)+'Delivered':'')+'</div></div>';
 }
 function position(container){
  container.querySelectorAll('.directory-end').forEach(el=>{el.scrollTop=el.scrollHeight});
  container.querySelectorAll('.directory-menu').forEach(layer=>{
   const phone=layer.closest('.phone'),addr=layer.querySelector('[data-addr]').dataset.addr;
   const source=phone.querySelector('[data-contacts=pick][data-addr="'+addr+'"]');
   if(source){source.style.visibility='hidden';ctxPlace(phone,source,layer.querySelector('.ctx-stack'))}
  });
 }
 /** Render both static board examples and in-flow selections. */
 function screen(frame,snapshot){
  const q=snapshot?sampleQuery(frame):query;
  let rows=records(frame,snapshot);
  const defaultId=blockedDetail(frame)?'luca':examples.has(frame)?'eli':'maya';
  const p=(!snapshot&&rows.find(item=>item.addr===address))||rows.find(item=>item.id===defaultId);
  const card=snapshot&&examples.has(frame)?C.card(p):shared;
  const selected=snapshot?rows.find(p=>p.id==='maya')?.addr:picked;
  let title='',content='',trailing='',foot='',overlay='',nav='',kind='',bodyClass='',composer='';
  if(frame==='contactsShare'){
   kind=' directory-picker';
   content=picker(rows,card,snapshot?'':recipientQuery,selected);
   foot=sendButton(rows,card,selected);
  }else if(chat(frame)){
   const out=frame==='contactsSent',peer=out?rows.find(p=>p.addr===selected)||mvState.recipient:sender();
   kind=' directory-chat';bodyClass=' mv-thread';
   nav=rhHeader(peer,rhObservation(0,{open:true}));
   content=transcript(peer,card,out,snapshot?frame!=='contactsReceived':rows.some(p=>p.addr===card.addr));
   composer=mvComposer(frame,peer,snapshot);
   if(frame==='contactsSaved'&&(snapshot||frame===feedback))overlay=toast('Contact saved');
  }else if(frame==='contactsReview'){
   kind=' directory-review';
   content=review(card,snapshot?card.name:alias);foot=mvButton('Save contact',act('save'));
  }else if(detail(frame)){
   if(frame==='contactsActions'||frame==='contactsRemove'){
    bodyClass=' directory-end';nav='<strong class="bk-navtitle">'+h(mvLabel(p))+'</strong>';
   }
   if(frame==='contactsRemove'||frame==='contactsRestricted')overlay=confirmation(p,rows);
   if(p.blocked){
    content='<div class="mv-person">'+mvAvatar({name:p.name,addr:p.addr})+mvTitle(mvLabel(p))+
     '<p class="directory-blocked">'+bcIcon+'Blocked</p></div>'+
     mvSection('LXMF address',mvAddressCard(p.addr))+mvHint('You won’t receive messages or calls from this address while it’s blocked.');
    content+=mvButton('Unblock…',act('unblock'),true)+actions(p,snapshot);
   }else{
    content=mvContact({...p,directory:true},false,rhEvidence(p,frame,snapshot),snapshot);
    foot=acContactActions(p,act('message'));
   }
  }else{
   if(frame==='contactsMenu')overlay=menu(rows,p);
   if(frame==='contactsRemoved'){
    if(snapshot)rows=rows.filter(item=>item.addr!==p.addr);
    if(snapshot||frame===feedback)overlay=toast((snapshot?mvLabel(p):removedLabel)+' removed from Contacts');
   }
   const hits=C.filter(rows,q);
   if(!rows.length){
    content=mvTitle('Contacts')+'<div class="mv-empty"><div class="mv-hero">'+C.icon(32)+'</div><h3>No contacts yet</h3><p>Save a contact to find them here, even before your first chat.</p></div>'+mvButton('Add contact',act('add'));
  }else{
   trailing=mvNavButton('inboxPlus','Add contact',act('add'));
   title='<div class="directory-head"><div class="directory-label">'+mvTitle('Contacts')+'<span data-contacts-count>'+h(C.count(hits.length,rows.length,q))+'</span></div>'+
    '<div class="inbox-search">'+icon('lookup')+'<input data-contacts-search type="search" aria-label="Search contacts" placeholder="Name or address" dir="auto" autocorrect="off" autocomplete="off" autocapitalize="none" spellcheck="false" value="'+h(q)+'">'+
    '<button type="button" aria-label="Clear search" '+act('clear')+'>'+icon('close')+'</button></div></div>';
   content='<div data-contacts-results>'+results(rows,hits)+'</div>';
   }
  }
  return '<div class="phone mv directory'+kind+(frame==='contactsLarge'?' ax':'')+'"><div class="mv-status" aria-hidden="true"><span>9:41</span>'+mvSvgStatus+'</div>'+
   '<div class="mv-nav">'+mvNavButton('back','Back',mvAct('back'))+nav+'<div class="mv-trailing">'+trailing+'</div></div>'+title+
   '<div class="mv-body'+bodyClass+'">'+content+'</div>'+(foot?'<div class="mv-foot">'+foot+'</div>':'')+composer+overlay+'<span class="mv-a11y" role="status" data-mv-status></span></div>';
 }
 /** Retain the query, visible row and focus when closing a profile or the directory itself. */
 function mount(frame){
  cancelPress();returnTo=null;
  if(!frames.has(frame)){
   if(frame===origin){
    const inbox=document.querySelector('#mock .inbox-body');
    if(inbox){inbox.scrollTop=originTop;inbox.querySelector('[data-contacts=open]')?.focus({preventScroll:true})}
    origin='';
   }
   return;
  }
  const phone=root();
  position(phone);expireToast(phone);feedback='';
  const layer=phone.querySelector('.directory-menu,.contacts-modal');
  if(layer)trap(layer,phone.querySelector('[data-contacts=pick][data-addr="'+address+'"],.directory-actions [data-contacts=remove]'));
  if(chat(frame)){
   mvState.recipient=frame==='contactsSent'?records(source).find(p=>p.addr===picked)||mvState.recipient:sender();
   if(shared)lastCard={p:mvState.recipient,preview:C.preview(shared,frame==='contactsSent'),time:'Now',unread:0};
   return;
  }
  if(detail(frame)||frame==='contactsReview'||frame==='contactsShare'||layer)return;
  body().scrollTop=offset;
  const next=phone.querySelector('[data-contacts=pick][data-addr="'+address+'"]');
  (next||(frame==='contactsRemoved'&&phone.querySelector('[data-contacts=clear],[data-contacts=add]'))||null)?.focus({preventScroll:true});
  adding=false;
 }
 /** A successful save goes back to the filtered list with one Back from the saved profile. */
 function saved(){
  if(!adding)return false;
  const index=historyIds.lastIndexOf(mid(source));
  if(index<0)return false;
  adding=false;
  historyIds.splice(index+1);
  visit(mid('saved'),false);
  return true;
 }
 /** Reuse the blocked-address sheet and require an explicit action to remove a restriction. */
 function confirmUnblock(p){
  root().insertAdjacentHTML('beforeend',bcSheet(p,true).replace('data-mv="bcCancel"',act('cancel')).replace('data-mv="bcAllow"',act('allow')));
  const modal=root().querySelector('.bc-dim');
  for(const node of root().children)if(node!==modal)node.inert=true;
  modal.querySelector('[data-contacts=cancel]').focus();
 }
 function go(frame,remember=true){
  restore=true;
  visit(mid(frame),remember);
 }
 function showToast(phone,text){
  phone.querySelector('.directory-toast')?.remove();
  phone.insertAdjacentHTML('beforeend',toast(text));
  expireToast(phone);
 }
 function expireToast(phone){
  const node=phone.querySelector('.directory-toast');
  if(node){clearTimeout(toastTimer);toastTimer=setTimeout(()=>node.remove(),2800)}
 }
 function trap(layer,focus){
  const phone=layer.closest('.phone');
  returnTo=focus;
  for(const node of phone.children)if(node!==layer&&!node.inert){node.inert=true;node.dataset.contactsInert=''}
  layer.querySelector('button').focus({preventScroll:true});
 }
 function closeLayer(phone){
  phone.querySelector('.directory-menu,.contacts-modal')?.remove();
  for(const node of phone.querySelectorAll('[data-contacts-inert]')){node.inert=false;delete node.dataset.contactsInert}
  if(returnTo?.isConnected){returnTo.style.visibility='';returnTo.focus({preventScroll:true})}
  returnTo=null;
 }
 function showMenu(row){
  const phone=root();
  if(!row.isConnected||phone.querySelector('.directory-menu'))return;
  address=row.dataset.addr;offset=body().scrollTop;
  const rows=records(source),p=rows.find(p=>p.addr===address);
  if(!p)return;
  phone.insertAdjacentHTML('beforeend',menu(rows,p));
  position(phone);trap(phone.lastElementChild,row);
 }
 function cancelPress(){clearTimeout(press?.timer);press=null}
 document.addEventListener('pointerdown',e=>{
  cancelPress();
  const row=e.target.closest('#mock [data-contacts=pick]');
  if(!row||e.button!==0||!e.isPrimary)return;
  press={x:e.clientX,y:e.clientY,timer:setTimeout(()=>showMenu(row),480)};
 });
 document.addEventListener('pointermove',e=>{
  if(press&&Math.hypot(e.clientX-press.x,e.clientY-press.y)>9)cancelPress();
 });
 for(const type of ['pointerup','pointercancel','scroll'])document.addEventListener(type,cancelPress,true);
 document.addEventListener('contextmenu',e=>{
  const row=e.target.closest('#mock [data-contacts=pick]');
  if(row){e.preventDefault();cancelPress();showMenu(row)}
 });
 function updateRecipients(input){
  recipientQuery=input.value;
  const rows=records(source),matches=C.recipients(rows,shared,recipientQuery,idDestination);
  if(picked&&!matches.some(p=>p.addr===picked)){
   picked='';root().querySelector('.mv-foot').innerHTML=sendButton(rows,shared,picked);
  }
  root().querySelector('[data-contacts-recipients]').innerHTML=choices(rows,shared,recipientQuery,picked);
  clearTimeout(announce);
  const hits=matches.length;
  announce=setTimeout(()=>{if(input.isConnected)mvSay(hits?hits+(hits===1?' recipient':' recipients'):'No matching contacts.')},400);
 }
 function removeContact(p){
  const hits=C.filter(records(source),query),at=hits.findIndex(item=>item.addr===p.addr);
  const next=hits[at+1]||hits[at-1];
  removedLabel=mvLabel(p);removed.add(p.addr);mvState.contacts.delete(p.addr);
  if(savedCard?.addr===p.addr)savedCard=null;
  // Leave the conversation, delivery records and blocked-address set intact.
  if(mvState.recipient.addr===p.addr)mvState.recipient={...p,name:C.card(p)?.name||'',saved:false};
  const index=historyIds.lastIndexOf(mid(source));
  if(index!==-1)historyIds.splice(index);
  while(detail(historyIds.at(-1)?.slice(4))||['contactsMenu','contactsRemoved','saved'].includes(historyIds.at(-1)?.slice(4)))historyIds.pop();
  address=next?.addr||'';returnTo=null;
  feedback='contactsRemoved';go('contactsRemoved',false);
 }
 /** Dispatch only inside the interactive phone, leaving exported boards inert. */
 document.addEventListener('click',async e=>{
  const button=e.target.closest('#mock [data-contacts]');
  if(!button)return;
  const key=button.dataset.contacts,phone=button.closest('.phone');
  if(key==='open'){
   origin=active.slice(4);originTop=button.closest('.inbox-body').scrollTop;
   source='contacts';query=address='';offset=0;adding=false;
   go(source);return;
  }
  if(key==='clear'){field().value='';field().focus({preventScroll:true});filter(field());return}
  if(key==='add'){adding=true;offset=body().scrollTop;visit(mid('add'));return}
  if(key==='dismiss'||key==='cancelRemove'){closeLayer(phone);return}
  if(key==='clearRecipients'){
   const input=phone.querySelector('[data-contacts-recipient-search]');
   input.value='';input.focus({preventScroll:true});updateRecipients(input);return;
  }
  if(key==='recipient'){
   const rows=records(source);
   picked=button.dataset.addr;
   for(const node of phone.querySelectorAll('[data-contacts=recipient]')){
    node.setAttribute('aria-pressed',String(node===button));
    node.querySelector('.directory-check').innerHTML=node===button?C.actionIcon('check',15):'';
   }
   phone.querySelector('.mv-foot').innerHTML=sendButton(rows,shared,picked);
   return;
  }
  if(key==='send'){
   const rows=records(source),subject=rows.find(p=>p.addr===shared.addr),peer=C.recipients(rows,shared,'',idDestination).find(p=>p.addr===picked);
   if(!subject||!C.card(subject))return showToast(phone,C.unavailable.share);
   if(!peer){picked='';phone.querySelector('.mv-foot').innerHTML=sendButton(rows,shared,picked);return showToast(phone,C.unavailable.recipient)}
   mvState.recipient=peer;go('contactsSent',false);return;
  }
  if((key==='review'||key==='save')&&brBlocked(shared.addr)){
   mvSay('This address is blocked.');
   if(!phone.querySelector('[data-contact-blocked]'))phone.querySelector('.mv-body').insertAdjacentHTML('beforeend','<div data-contact-blocked>'+mvHint('This address is blocked.')+'</div>');
   button.disabled=true;return;
  }
  if(key==='review'){alias=shared.name;go('contactsReview');return}
  if(key==='save'){
   const existing=records(source).find(p=>p.addr===shared.addr);
   if(!existing){
    savedCard={...shared,announcedName:shared.name,name:alias.trim(),saved:true,blocked:false,heard:null,tone:'blue'};
    removed.delete(shared.addr);
   }
   if(historyIds.at(-1)===mid('contactsReceived'))historyIds.pop();
   mvState.recipient=sender();
   if(!existing)feedback='contactsSaved';
   go('contactsSaved',false);return;
  }
  if(key==='view')address=shared.addr;
  if(button.dataset.addr)address=button.dataset.addr;
  if(!source)source='contacts';
  const p=records(source).find(item=>item.addr===address);
  if(!p)return showToast(phone,C.unavailable.open);
  if(key==='pick'||key==='view'){
   if(key==='pick')offset=body().scrollTop;
   mvState.recipient=p;
   go(p.blocked?'contactsBlocked':'contactsDetail');return;
  }
  if(key==='share'&&!C.card(p))return showToast(phone,C.unavailable.share);
  if(key==='share'){
   shared=C.card(p);recipientQuery='';picked='';
   go('contactsShare');return;
  }
  if(key==='remove'){
   const anchor=returnTo||button;
   closeLayer(phone);
   phone.insertAdjacentHTML('beforeend',confirmation(p,records(source)));
   trap(phone.lastElementChild,anchor);return;
  }
  if(key==='confirmRemove'){removeContact(p);return}
  if(key==='copy'){
   closeLayer(phone);
   try{await navigator.clipboard.writeText(p.addr);showToast(phone,'Address copied to clipboard')}
   catch{
    go(p.blocked?'contactsBlocked':'contactsDetail');
    root().querySelector('[data-mv=copy]')?.click();
   }
   return;
  }
  if(key==='unblock'&&p.blocked){confirmUnblock(p);return}
  if(key==='cancel'){draw();root().querySelector('[data-contacts=unblock]')?.focus();return}
  if(key==='allow'){
   if(p.addr===brState.addr)brSetBlocked(false);else bcAdded.delete(p.addr);
   draw();root().querySelector('[data-contacts=message]')?.focus();mvSay(mvLabel(p)+' unblocked.');return;
  }
  if(key==='message'&&!p.blocked)mvOpen(p);
 });
 document.addEventListener('input',e=>{
  if(e.target.matches('#mock [data-contacts-search]'))filter(e.target);
  if(e.target.matches('#mock [data-contacts-recipient-search]'))updateRecipients(e.target);
  if(e.target.matches('#mock [data-contacts-alias]'))alias=e.target.value;
 });
 document.addEventListener('keydown',e=>{
  if(e.isComposing)return;
  const modal=e.target.closest('#mock .directory-menu,#mock .contacts-modal');
  if(modal){
   if(e.key==='Escape'){e.preventDefault();closeLayer(modal.closest('.phone'))}
   if(e.key==='Tab'){
    const buttons=[...modal.querySelectorAll('button')],i=buttons.indexOf(document.activeElement);
    e.preventDefault();buttons[(i+(e.shiftKey?-1:1)+buttons.length)%buttons.length].focus();
   }
   return;
  }
  if(!e.target.closest('#mock .directory'))return;
  const row=e.target.closest('[data-contacts=pick]');
  if(row&&(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10')){e.preventDefault();showMenu(row);return}
  if(e.key==='Escape'){
   const cancel=root().querySelector('[data-contacts=cancel]');
   e.preventDefault();
   if(cancel)cancel.click();
   else if(field()?.value)root().querySelector('[data-contacts=clear]').click();
   else if(root().querySelector('[data-contacts-recipient-search]')?.value)root().querySelector('[data-contacts=clearRecipients]').click();
   else root().querySelector('[data-mv=back]').click();
  }
 });
 return {boards,frames,prepare,entry,mount,screen,saved,lookup,known,actions,position,latest:()=>lastCard};
})();
