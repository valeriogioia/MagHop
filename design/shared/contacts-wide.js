/* Saved destinations in the Mac and iPad design references. */
(() => {
  const pad=!!window.PadScenes;
  const scenes={
    contacts:['Contacts','Open the address book beside Unread. Browse saved names for this identity even without a connection or a chat. Names without a leading letter appear under # at the end.'],
    'contacts-search':['Search contacts','Search the entire saved list by name or address. Compare the short addresses of people with the same name.'],
    'contacts-detail':['Saved contact','Check the full address before choosing Message. Go back to the same contact, search and scroll position.'],
    'contacts-blocked':['Blocked contact','Keep the saved name and address. Suppress the photo, personal status and Message. Unblocking requires confirmation.'],
    'contacts-none':['No matching contacts','Clear search to see everyone saved on this device. A search never queries the network.'],
    'contacts-empty':['No contacts yet','Add a contact without starting a conversation. Saved contacts stay separate from the people MagHop has heard on the network.']
  };
  Object.assign((window.PadScenes||window.MacScenes).Messages,scenes);
  const app=document.getElementById('app');
  if(!app)return;

  const C=SavedContacts, kind=pad?'mh':'mac';
  const $=q=>app.querySelector(q);
  const field=()=>$('#directory-search');
  const list=()=>$('#directory-list');
  const control=id=>$('[data-directory="'+id+'"]');
  const row=addr=>$('[data-directory-address="'+addr+'"]');
  const esc=t=>M.esc(t);
  const isDirectory=id=>Object.hasOwn(scenes,id);
  const samples=C.create(),luca=samples.find(p=>p.id==='luca');
  const normal=samples.map(p=>p.id==='luca'?{...p,blocked:false,heard:11,status:'At the lake 🎣'}:p);
  const saved=new Map(normal.map(p=>[p.addr,p]));
  const firstSave=new Map();
  let sampleBlock=false,empty=false,adding=false,term='',selected='',confirming=false,offset=0,origin='',focus='',notice;

  /** Project the current identity only. Fixture overrides stay in their own examples. */
  function contacts(){
    const items=[...(empty?firstSave:saved).values()];
    return C.filter(items.map(p=>({...p,blocked:blocked(p.addr)})),'');
  }
  const blocked=addr=>sampleBlock&&addr===luca.addr||prefs.isBlocked(addr);
  const current=()=>contacts().find(p=>p.addr===selected);
  const entry=()=>`<button class="directory-open" data-act="screen:contacts" aria-label="Contacts" title="Contacts" aria-haspopup="dialog">${C.icon(pad?21:17)}<span>Contacts</span></button>`;

  /** Returning from Add contact reuses the same sheet instead of opening a chat. */
  function prepare(id,fixture,previous){
    if(adding&&!fixture&&['add','scan'].includes(id))return;
    adding=false;confirming=false;focus='';sampleBlock=false;empty=false;
    if(!isDirectory(id))return;
    origin=fixture?'chat':previous;
    offset=0;selected='';term='';
    if(fixture){
      sampleBlock=id==='contacts-blocked';empty=id==='contacts-empty';
      if(empty)firstSave.clear();
      if(id==='contacts-detail')selected=normal.find(p=>p.id==='maya').addr;
      if(sampleBlock)selected=luca.addr;
      if(id==='contacts-search')term='Alex';
      if(id==='contacts-none')term='Robin';
    }
    focus=term?'search':'panel';
  }

  /** Ordinary saves and peer actions use exactly the same address as the directory. */
  function remember(p){
    const addr=p.addr||p.address;
    const book=empty?firstSave:saved;
    const existing=book.get(addr);
    book.set(addr,{id:addr,saved:true,status:'',heard:p.addr?p.heard:null,...existing,name:p.name,addr});
  }

  /** Unblocking cannot immediately restore the previous photo or status. */
  function revoke(addr){
    const p=saved.get(addr);
    if(p){p.status='';p.heard=null;p.revoked=true}
  }
  /** Use initials only while a contact is blocked. */
  const avatar=(p,size)=>M.avatar(p.name,size,false,p.blocked||p.revoked?'blocked':p.addr);
  const action=(id,label,style='')=>`<button type="button" class="${kind}-btn ${style}" data-directory="${id}">${label}</button>`;
  const address=p=>`<button class="${kind}-address" data-directory="copy" aria-label="Copy LXMF address, ${esc(p.addr.split('').join(' '))}"><code dir="ltr">${esc(p.addr.slice(0,16))}<wbr>${esc(p.addr.slice(16))}</code>${M.icon('copy',17)}</button>`;

  /** A whole row opens details. Highlight a namesake's address even after narrowing to one. */
  function contactRow(p,all){
    const secondary=C.secondary(all,p),suffix=p.addr.slice(-4).split('').join(' ');
    const label=[p.name,p.blocked?'Blocked':secondary===p.status?secondary:'','Address ending in '+suffix].filter(Boolean).join(', ');
    return `<button type="button" class="${kind}-row directory-row" data-directory="open" data-directory-address="${esc(p.addr)}" aria-label="${esc(label)}" aria-description="Show contact details">
      ${avatar(p,pad?40:34)}<span class="item-copy"><strong dir="auto">${esc(p.name)}</strong>
      ${secondary?'<small dir="auto">'+(p.blocked?M.icon('ban',14):'')+esc(secondary)+'</small>':''}</span>${M.icon('chevron',pad?17:14)}</button>`;
  }
  function results(all,hits){
    if(!hits.length)return `<div class="directory-empty">${all.length?M.icon('search',36):C.icon(40)}
       <h2>${all.length?'No matching contacts':'No contacts yet'}</h2>
       <p>${all.length?'Try a different name or address.':'Save a name and LXMF address to find them here.'}</p>
       ${all.length?action('clear','Clear search','link'):action('add','Add contact','main')}</div>`;
    return C.groups(hits).map(([letter,group])=>`<section class="directory-group" aria-label="${esc(letter)}">
      <h3>${esc(letter)}</h3><div>${group.map(p=>contactRow(p,all)).join('')}</div></section>`).join('');
  }

  /** Keep the address fully visible and make a conversation an explicit choice. */
  function detail(p){
    const activity=p.heard==null?'Not heard yet':p.heard<120?'Active':p.heard<1440?'Heard recently':'Last heard '+Math.floor(p.heard/1440)+' days ago';
    const copy=confirming?'<p>You’ll be able to exchange messages and calls again.</p>':
      p.blocked?'<p>You’ve blocked this contact.</p>':p.revoked?'<p>Not heard yet</p>':ContactStatus.header({address:p.addr},activity,false);
    const alias=!p.blocked&&p.announcedName&&p.announcedName!==p.name?
      '<div class="ins-data"><div>Announced name <strong dir="auto">'+esc(p.announcedName)+'</strong></div></div>':'';
    const controls=confirming?action('cancel','Cancel','main')+action('confirm','Unblock'):
      p.blocked?action('unblock','Unblock…'):action('message',M.icon('message',18)+'Message','main');
    return `<div class="directory-detail">
      <div class="ins-top">${avatar(p,pad?82:72)}<h2 dir="auto">${esc(p.name)}</h2>
      ${copy}</div>${alias}
      <div class="mini-heading">LXMF address</div>${address(p)}
      <div class="directory-actions">${controls}</div></div>`;
  }

  /** Reuse the platform's panel, navigation controls, search field and row kit. */
  function html(){
    const all=contacts(),p=all.find(p=>p.addr===selected),hits=C.filter(all,term);
    const title=p?(confirming?'Unblock contact?':'Contact details'):'Contacts';
    const count=p||!all.length?'':`<small id="directory-count">${esc(C.count(hits.length,all.length,term))}</small>`;
    const add=!p&&all.length?`<button type="button" data-directory="add" title="Add contact" aria-label="Add contact">${M.icon('plus',pad?24:19)}</button>`:'';
    const back=p?`<button type="button" data-directory="back" aria-label="Back to Contacts" title="Back to Contacts">${M.icon('back',pad?21:17)}</button>`:'';
    const chrome=pad&&p?back:M.traffic().replace('data-act="close"','data-directory="close"')+back;
    const bar=`<div class="panel-top"><div>${chrome}</div><div><strong>${title}</strong>${count}</div><div>${add}</div></div>`;
    const search=all.length?M.searchField('directory-search','Name or address',term,'Search contacts'):'';
    const body=p?detail(p):search+`<div id="directory-list">${results(all,hits)}</div><span class="contact-spoken" id="directory-live" role="status" aria-atomic="true"></span>`;
    return `<section class="${kind}-panel directory" role="dialog" tabindex="-1" aria-modal="true" aria-label="${title}">${bar}<div class="${kind}-scroll">${body}</div></section>`;
  }

  /** Move focus into the sheet without preselecting a destructive or closing action. */
  function mount(){
    if(!$('.directory'))return;
    if(list())list().scrollTop=offset;
    const target=focus==='search'?field():focus==='panel'?$('.directory'):control(focus);
    if(target)target.focus({preventScroll:true});
    focus='';
  }

  /** Update only the scrolling rows while the user is typing. */
  function search(){
    term=field().value;
    const all=contacts(),matches=C.filter(all,term);
    list().innerHTML=results(all,matches);
    list().scrollTop=offset=0;
    const label=C.count(matches.length,all.length,term);
    $('#directory-count').textContent=label;
    clearTimeout(notice);
    const live=$('#directory-live');
    notice=setTimeout(()=>{if(live.isConnected)live.textContent=label},400);
  }
  function showList(){
    const addr=selected;
    confirming=false;selected='';
    M.render();
    (row(addr)||field()||control('add'))?.focus({preventScroll:true});
  }
  function close(){
    sampleBlock=false;adding=false;empty=false;
    M.state.screen=origin||'chat';M.render();
    $('[data-act="screen:contacts"]')?.focus({preventScroll:true});
  }
  function returnFromAdd(){
    adding=false;M.state.screen='contacts';focus='add';M.render();
  }
  /** Return true if a save was initiated by Contacts. No chat is created in that case. */
  function savedContact(p){
    remember(p);
    if(!adding)return false;
    term='';offset=0;
    returnFromAdd();
    const target=row(p.address);
    target?.scrollIntoView({block:'nearest'});
    target?.focus({preventScroll:true});M.toast('Contact saved.');
    return true;
  }
  function act(id,button){
    const p=current();
    switch(id){
      case 'open':offset=list().scrollTop;selected=button.dataset.directoryAddress;focus='back';return M.render();
      case 'clear':field().value='';field().dispatchEvent(new Event('input',{bubbles:true}));return field().focus();
      case 'close':return close();
      case 'back':if(confirming)return act('cancel');return showList();
      case 'copy':return M.copy(p.addr);
      case 'message':if(p&&!p.blocked)return M.openPeer(p,false);return;
      case 'unblock':confirming=true;focus='cancel';return M.render();
      case 'cancel':confirming=false;focus='unblock';return M.render();
      case 'confirm':
        if(!confirming||!p?.blocked)return;
        revoke(p.addr);sampleBlock=false;prefs.unblock(p.addr);
        confirming=false;focus='message';M.render();return M.toast('Contact unblocked.');
      case 'add':offset=list().scrollTop;adding=true;return M.go('add');
    }
  }
  /** Escape unwinds confirmation, details, search text, then the directory. */
  function dismiss(){
    if(adding){returnFromAdd();return true}
    if(!$('.directory'))return false;
    act(confirming?'cancel':selected?'back':term?'clear':'close');
    return true;
  }
  app.addEventListener('click',e=>{
    const button=e.target.closest('button[data-directory]');
    if(button)act(button.dataset.directory,button);
  });
  app.addEventListener('input',e=>{if(e.target===field())search()});
  app.addEventListener('scroll',e=>{if(e.target===list())offset=e.target.scrollTop},true);
  document.addEventListener('keydown',e=>{
    if(!$('.directory')||e.isComposing||e.defaultPrevented||document.querySelector('#guide[open]'))return;
    const rows=[...app.querySelectorAll('.directory-row')],i=rows.indexOf(e.target);
    if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'&&field()){field().focus();field().select()}
    else if(e.target===field()&&e.key==='ArrowDown')(rows[0]||control('clear'))?.focus();
    else if(i!==-1&&e.key==='ArrowDown')rows[i+1]?.focus();
    else if(i!==-1&&e.key==='ArrowUp')(rows[i-1]||field())?.focus();
    else if(e.target===field()&&e.key==='Enter'&&rows[0])rows[0].click();
    else if(e.target===control('clear')&&e.key==='ArrowUp')field().focus();
    else return;
    e.preventDefault();
  });
  window.WideContacts={entry,html,mount,prepare,isDirectory,dismiss,savedContact,remember,blocked,revoke,adding:()=>adding};
})();
