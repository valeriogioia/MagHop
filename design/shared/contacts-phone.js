/* Saved contacts · native navigation within the Chats stack. */
const phoneContacts=(()=>{
 const C=SavedContacts;
 const boards=[
  ['mvp-contacts','Contacts',[
   ['contacts','Contacts','Tap Contacts in the Chats filter row to browse everyone saved for this identity, including people with no chat or recent announcement. It also works offline.','Directory|Use the local address book only. Group by saved name in the user’s locale. Put names without a leading letter under # at the end. A row opens contact details. The plus adds a contact.','chats,contactsSearch,contactsDetail,contactsBlocked,contactsEmpty,add'],
   ['contactsSearch','Search contacts','Search the saved name or any part of the full LXMF address. Keep the short address on both Alex Park rows, even if an address narrows the results to one.','Search|Filter on device. Clear returns to the complete list. Going back from a contact restores the query and scroll position.','contacts,contactsNone,contactsLarge'],
   ['contactsDetail','Saved contact','Verify the full address before choosing Message. Use the existing contact profile and its shared items. Browsing a contact never creates a chat.','Identity|Open or resume the conversation for that exact destination. Neither a matching name nor a recent announce establishes identity.','contacts,thread,shPhotos'],
   ['contactsBlocked','Blocked contact','Keep a saved blocked contact in the directory. Use initials, the blocked label and the address. Omit the photo, personal status, activity, call and message actions.','Safety|Show the full address and ask for confirmation before unblocking. Cancel leaves the restriction in place.','contacts,bcList,bcUnblock']]],
  ['mvp-contacts-states','Contact list states',[
   ['contactsEmpty','No contacts','Offer Add contact when the current identity has no saved contacts. This is separate from having no chats.','Add|Open the usual QR, name or address picker. A successful save updates the local directory. No system contacts permission is required.','empty,add,contacts'],
   ['contactsNone','No matching contacts','Keep the query visible and make Clear search available. Search never expands to nearby peers, other identities or the network.','Recovery|Remove the filter to browse everyone saved. The plus still opens Add contact.','contactsSearch,contacts,add'],
   ['contactsLarge','Large text','Keep names and short addresses readable at AX5. Place metadata on a separate line and let the results scroll.','VoiceOver|Label the field Search contacts. Speak the result count once after typing pauses. Each row is one button. Include the restriction and address ending for blocked or ambiguous names.','contactsSearch,contactsBlocked,contacts']]]
 ];
 const frames=new Set(boards.flatMap(b=>b[2].map(row=>row[0])));
 const detail=frame=>frame==='contactsDetail'||frame==='contactsBlocked';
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
  return C.filter(base);
 }
 /** Resolve saved aliases across the directory, Add contact and subsequent messages. */
 const known=()=>source?records(source):[];
 const lookup=addr=>mvState.contacts.get(addr)||known().find(p=>p.addr===addr);
 /** Restore by full address so duplicate names remain independent through navigation. */
 function prepare(frame,remember){
  if(!frames.has(frame)){
   if(blSingle){source=origin='';adding=false}
   return;
  }
  if(restore){restore=false;return}
  if(!remember&&source)return;
  source=detail(frame)?'contacts':frame;
  query=sampleQuery(frame);address='';offset=0;adding=false;origin='';
  if(blSingle||!remember){
   if(frame==='contacts'||frame==='contactsBlocked')brSetBlocked(true);
  }
  if(detail(frame))address=records(source).find(p=>p.id===(frame==='contactsBlocked'?'luca':'maya'))?.addr||'';
 }
 /** Each row is a single accessible button. Show ambiguous names with their short address. */
 function row(rows,p){
  const name=mvLabel(p),sub=C.secondary(rows,p),short=sub===C.short(p);
  const label=[name,p.blocked?'Blocked':short?'':sub,'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
  const info=(p.blocked?bcIcon+'Blocked · ':'')+(short||p.blocked?'<bdi class="mv-code" dir="ltr">'+h(C.short(p))+'</bdi>':'<bdi>'+h(sub)+'</bdi>');
  return '<button type="button" class="mv-row" '+act('pick')+' data-addr="'+p.addr+'" aria-label="'+h(label)+'" aria-description="Show contact details">'+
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
 /** Keep familiar Contacts navigation, group rows and contact profile actions. */
 function screen(frame,snapshot){
  const q=snapshot?sampleQuery(frame):query,rows=records(frame,snapshot),hits=C.filter(rows,q);
  let title='',content='',trailing='',foot='';
  if(detail(frame)){
   const p=(!snapshot&&rows.find(item=>item.addr===address))||rows.find(item=>item.id===(frame==='contactsBlocked'?'luca':'maya'));
   if(p.blocked){
    content='<div class="mv-person">'+mvAvatar({name:p.name,addr:p.addr})+mvTitle(mvLabel(p))+
     '<p class="directory-blocked">'+bcIcon+'Blocked</p></div>'+
     mvSection('LXMF address',mvAddressCard(p.addr))+mvHint('You won’t receive messages or calls from this address while it’s blocked.');
    content+=mvButton('Unblock…',act('unblock'),true);
   }else{
    content=mvContact({...p,directory:true},false,rhEvidence(p,frame,snapshot),snapshot);
    foot=acContactActions(p,act('message'));
   }
  }else if(!rows.length){
   content=mvTitle('Contacts')+'<div class="mv-empty"><div class="mv-hero">'+C.icon(32)+'</div><h3>No contacts yet</h3><p>Save a contact to find them here, even before your first chat.</p></div>'+mvButton('Add contact',act('add'));
  }else{
   trailing=mvNavButton('inboxPlus','Add contact',act('add'));
   title='<div class="directory-head"><div class="directory-label">'+mvTitle('Contacts')+'<span data-contacts-count>'+h(C.count(hits.length,rows.length,q))+'</span></div>'+
    '<div class="inbox-search">'+icon('lookup')+'<input data-contacts-search type="search" aria-label="Search contacts" placeholder="Name or address" dir="auto" autocorrect="off" autocomplete="off" autocapitalize="none" spellcheck="false" value="'+h(q)+'">'+
    '<button type="button" aria-label="Clear search" '+act('clear')+'>'+icon('close')+'</button></div></div>';
   content='<div data-contacts-results>'+results(rows,hits)+'</div>';
  }
  return '<div class="phone mv directory'+(frame==='contactsLarge'?' ax':'')+'"><div class="mv-status" aria-hidden="true"><span>9:41</span>'+mvSvgStatus+'</div>'+
   '<div class="mv-nav">'+mvNavButton('back','Back',mvAct('back'))+'<div class="mv-trailing">'+trailing+'</div></div>'+title+
   '<div class="mv-body">'+content+'</div>'+(foot?'<div class="mv-foot">'+foot+'</div>':'')+'<span class="mv-a11y" role="status" data-mv-status></span></div>';
 }
 /** Retain the query, visible row and focus when closing a profile or the directory itself. */
 function mount(frame){
  if(!frames.has(frame)){
   if(frame===origin){
    const inbox=document.querySelector('#mock .inbox-body');
    if(inbox){inbox.scrollTop=originTop;inbox.querySelector('[data-contacts=open]')?.focus({preventScroll:true})}
    origin='';
   }
   return;
  }
  if(detail(frame))return;
  body().scrollTop=offset;
  root().querySelector('[data-contacts=pick][data-addr="'+address+'"]')?.focus({preventScroll:true});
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
 /** Dispatch only inside the interactive phone, leaving exported boards inert. */
 document.addEventListener('click',e=>{
  const button=e.target.closest('#mock [data-contacts]');
  if(!button)return;
  const key=button.dataset.contacts;
  if(key==='open'){
   origin=active.slice(4);originTop=button.closest('.inbox-body').scrollTop;
   source='contacts';query=address='';offset=0;adding=false;restore=true;
   visit(mid(source));return;
  }
  if(key==='clear'){field().value='';field().focus({preventScroll:true});filter(field());return}
  if(key==='add'){adding=true;offset=body().scrollTop;visit(mid('add'));return}
  if(key==='pick')address=button.dataset.addr;
  const p=records(source).find(item=>item.addr===address);
  if(!p)return;
  if(key==='pick'){
   offset=body().scrollTop;restore=true;mvState.recipient=p;
   visit(mid(p.blocked?'contactsBlocked':'contactsDetail'));return;
  }
  if(key==='unblock'&&p.blocked){confirmUnblock(p);return}
  if(key==='cancel'){draw();root().querySelector('[data-contacts=unblock]')?.focus();return}
  if(key==='allow'){
   if(p.addr===brState.addr)brSetBlocked(false);else bcAdded.delete(p.addr);
   draw();root().querySelector('[data-contacts=message]')?.focus();mvSay(mvLabel(p)+' unblocked.');return;
  }
  if(key==='message'&&!p.blocked)mvOpen(p);
 });
 document.addEventListener('input',e=>{if(e.target.matches('#mock [data-contacts-search]'))filter(e.target)});
 document.addEventListener('keydown',e=>{
  if(!e.target.closest('#mock .directory')||e.isComposing)return;
  if(e.key==='Escape'){
   const cancel=root().querySelector('[data-contacts=cancel]');
   e.preventDefault();
   if(cancel)cancel.click();
   else if(field()?.value)root().querySelector('[data-contacts=clear]').click();
   else root().querySelector('[data-mv=back]').click();
  }
 });
 return {boards,frames,prepare,entry,mount,screen,saved,lookup,known};
})();
