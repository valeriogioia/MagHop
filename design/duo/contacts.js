/* Saved destinations are independent of Chats and the current set of peers. */
(() => {
  const D=Duo,C=SavedContacts,{icon,esc}=D;
  const screen=document.querySelector('#duo-screen'),root=document.querySelector('#duo-contacts');
  const rail=document.querySelector('#duo-rail'),sheet=document.querySelector('#duo-sheet');
  const find=s=>root.querySelector(s);
  const visible=()=>!root.hidden,pose=()=>D.view().pose;
  const compact=()=>['Cover','Upright'].includes(pose());
  const button=(key,label,style='',attrs='')=>`<button type="button" class="${style}" data-dc="${key}" ${attrs}>${label}</button>`;
  const chatIDs=new Set(['maya','luca','noor','eli','sofia','kai']);
  const book=C.create().map(p=>({...p,blocked:false}));
  let people=book,chosen='',query='',editing=false,offset=0,offline=false,countTimer;
  const selected=()=>people.find(p=>p.addr===chosen);
  const filtered=()=>C.filter(people,query);
  const keyboard=()=>editing&&(compact()||pose()==='Seated');
  const navButton=()=>compact()&&selected()
    ?button('back',icon('back',23)+'Contacts','dp-back','aria-label="Back to Contacts"')
    :button('chats',icon('back',23)+'Chats','dp-back','aria-label="Back to Chats"');
  const add=()=>button('add',icon('plus',26),'dc-add','aria-label="Add contact" title="Add contact"');
  /** Use the same elapsed-time tiers as a conversation. */
  const time=p=>p.heard==null?'Not heard yet':p.heard<120?'Active':p.heard<1440?'Heard recently':
    p.heard<2880?'Last heard 1 day ago':'Last heard '+Math.floor(p.heard/1440)+' days ago';
  const chatFor=p=>D.people.find(person=>person.peer?.addr===p.addr||(chatIDs.has(p.id)&&person.id===p.id));
  const live=p=>!p.blocked&&!offline&&chatFor(p)?.live;
  /** A blocked entry has initials and its address only. Photos never stand in for identity. */
  function face(p,size){
    const tone=['sky','lilac','peach','mint','rose'][parseInt(p.addr.slice(-2),16)%5];
    return D.avatar({id:p.blocked?'blocked':p.id,name:p.name,tone,live:live(p)},size);
  }
  /** Use one focus stop, including an explicit suffix for namesakes on a short results list. */
  function row(p){
    const note=C.secondary(people,p);
    const spoken=[p.name,p.blocked?'Blocked':live(p)?'Connected':'',!p.blocked&&note===p.status?note:'','Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
    return `<button type="button" class="dc-row dp-row" data-addr="${p.addr}" aria-label="${esc(spoken)}" aria-description="Show contact details" ${p.addr===chosen?'aria-current="true"':''}>
      ${face(p,42)}<span class="dp-who"><b dir="auto">${esc(p.name)}</b>${note?'<small dir="auto">'+esc(note)+'</small>':''}</span>${icon('right',17)}</button>`;
  }
  /** Keep the search and count outside the scrolling alphabetical sections. */
  function directory(){
    return `<div class="dc-source">
      <header>${pose()==='Cover'?'':navButton()}<h1 tabindex="-1">Contacts</h1>${people.length?add():''}</header>
      ${people.length?`<div class="dc-search"><div class="duo-list-search">${icon('search',20)}
        <input id="dc-search" type="search" autocorrect="off" spellcheck="false" autocapitalize="off" autocomplete="off" placeholder="Name or address" value="${esc(query)}" aria-label="Search contacts" aria-controls="dc-results" enterkeyhint="done">
        ${button('clear',icon('close',17),'dp-clear','aria-label="Clear search"')}</div>${button('done','Done','dp-done')}</div>
        <p id="dc-count"></p><span id="dc-live" role="status" aria-atomic="true" class="dt-notice"></span>`:''}
      <div id="dc-results"></div></div>`;
  }
  /** Refresh results without replacing the input or interrupting the current edit. */
  function update(typed=false){
    const list=find('#dc-results');
    if(!list)return;
    const matches=filtered();
    if(!people.length){
      list.innerHTML=`<div class="dc-empty">${C.icon(44)}<h2>No contacts yet</h2><p>Save a contact to find them here.</p>
        ${button('add',icon('plus',21)+'Add contact','dp-primary')}</div>`;
      return;
    }
    const label=C.count(matches.length,people.length,query);
    find('#dc-count').textContent=label;
    find('[data-dc=clear]').hidden=!query;
    if(typed){
      offset=0;
      clearTimeout(countTimer);
      const region=find('#dc-live');
      countTimer=setTimeout(()=>{if(region.isConnected)region.textContent=label},400);
    }
    list.innerHTML=matches.length?C.groups(matches).map(([letter,rows])=>`<section class="dc-group">
      <h2>${esc(letter)}</h2><div class="dp-card">${rows.map(row).join('')}</div></section>`).join(''):
      `<div class="dc-empty">${icon('search',30)}<h2>No matching contacts</h2><p>Try a different name or address.</p>${button('reset','Clear search','dp-wider')}</div>`;
    list.scrollTop=offset;
    list.onscroll=()=>{offset=list.scrollTop};
  }
  /** Reserve the far pane for details, outside the hinge and system column. */
  function details(){
    const p=selected();
    if(!p)return `<aside class="dc-detail dc-guide">${C.icon(46)}<h2>Contact details</h2><p>Choose a saved contact to see their address.</p></aside>`;
    const label=p.blocked?'Blocked':live(p)?'Connected':time(p);
    const close=compact()&&pose()!=='Cover'?navButton():!compact()?button('back',icon('close'),'dc-close','aria-label="Close contact details"'):'';
    const action=p.blocked?button('unblock','Unblock…','dp-secondary'):button('message',icon('chat',21)+'Message','dp-primary');
    return `<aside class="dc-detail">
      <header>${close}<h2>Contact details</h2></header>
      <section class="dc-profile">${face(p,84)}
        <h3 id="dc-name" tabindex="-1" dir="auto">${esc(p.name)}</h3>
        ${p.status&&!p.blocked?'<p dir="auto">'+esc(p.status)+'</p>':''}
        <small>${label}</small>
      </section>
      <div class="dc-meta"><div class="dp-address"><div>LXMF address<code dir="ltr" aria-label="${p.addr.match(/.{4}/g).join(' ')}">${p.addr}</code></div>
        ${button('copy',icon('copy',20),'dp-copy','aria-label="Copy LXMF address"')}</div>
        <div class="dp-buttons">${action}</div>
        ${offline&&!p.blocked?'<p class="dp-wait">'+icon('clock',17)+'Messages will wait for a connection.</p>':''}
      </div>
    </aside>`;
  }
  /** Move the same list above the seated keyboard and restore it below after Done. */
  function layout(){
    root.classList.toggle('dc-editing',editing);
    root.classList.toggle('dc-typing',keyboard());
    const keys=find('.dt-keys');
    if(keys&&keyboard()&&!keys.childElementCount)D.keyboard.draw(keys);
  }
  function draw(focus=''){
    const p=selected();
    const keys='<div class="dt-keys" role="group" aria-label="Onscreen keyboard"></div>';
    root.innerHTML=compact()?(p?details():directory()+keys):directory()+details()+(pose()==='Seated'?keys:'');
    rail.innerHTML=pose()==='Cover'?button('back',icon('back',28),'',`data-command="contacts-back" aria-label="Back to ${p?'Contacts':'Chats'}"`):'';
    layout();
    update();
    const target=focus?find(focus):p?find('#dc-name'):editing?find('#dc-search'):find('h1');
    target?.focus({preventScroll:true});
  }
  function show(addr){
    offset=find('#dc-results')?.scrollTop||0;
    chosen=addr;editing=false;draw();
  }
  function done(){
    editing=false;find('#dc-search')?.blur();layout();
    find('h1')?.focus({preventScroll:true});
  }
  function clear(){
    const field=find('#dc-search');
    field.value=query='';field.focus({preventScroll:true});
    update(true);
  }
  /** Restore the saved row and list offset before returning to Chats. */
  function back(){
    if(chosen){
      const addr=chosen;
      chosen='';editing=false;draw('[data-addr="'+addr+'"]');return;
    }
    if(editing)return done();
    toChats();
  }
  function toChats(){
    D.backToChats();
    document.querySelector('[data-list-action=contacts]')?.focus({preventScroll:true});
  }
  /** Reuse one conversation per address. Opening a blank thread sends nothing. */
  function message(){
    const p=selected();
    if(!p||p.blocked)return;
    let chat=chatFor(p);
    if(!chat){
      chat={id:'peer-'+p.addr,name:p.name,peer:p,preview:'',time:'',unread:0,tone:'sky',live:false};
      D.people.unshift(chat);
    }
    if(offline)D.peers.goOffline();
    D.select(chat.id);
  }
  function unblock(){
    const p=selected();
    if(!p?.blocked)return;
    D.present('Unblock '+p.name+'?',`<p>You’ll be able to exchange messages and calls again.</p>
      <code>${p.addr}</code><button data-option="close">Cancel</button><button data-dc-confirm>Unblock</button>`);
    sheet.querySelector('[data-option=close]').focus({preventScroll:true});
    sheet.querySelector('[data-dc-confirm]').onclick=()=>{
      D.dismiss(false);p.blocked=false;draw();D.toast('Contact unblocked');
    };
  }
  /** Save a reviewed entry locally, replacing only the same destination. */
  function record(person,rows=book){
    const p=rows.find(p=>p.addr===person.addr);
    if(p){p.name=person.name;return p}
    const entry={...person,saved:true,status:person.status||'',heard:person.heard??null};
    rows.push(entry);
    return entry;
  }
  /** Keep the existing Add contact entry and offer a working local address review. */
  function addAddress(){
    D.present('Enter LXMF address',`<label class="dp-entry">LXMF address<input aria-label="LXMF address" placeholder="32 hexadecimal digits" autocapitalize="off" autocomplete="off" autocorrect="off" spellcheck="false"></label>
      <button data-review disabled>Continue</button>`);
    const field=sheet.querySelector('input'),next=sheet.querySelector('[data-review]');
    field.oninput=()=>{next.disabled=!PeerSearch.complete(field.value)};
    field.focus({preventScroll:true});
    next.onclick=()=>{
      const addr=PeerSearch.complete(field.value);
      if(!addr)return;
      const previous=people.find(p=>p.addr===addr);
      if(previous){
        D.dismiss(false);query='';show(addr);D.toast('Already in contacts');return;
      }
      D.present('Review contact',`<p>LXMF address</p><code>${addr}</code><label class="dp-entry">Contact name<input autocomplete="off"></label>
        <p>Saved on this device. They won’t be notified.</p><button disabled data-save>Save contact</button>`);
      const name=sheet.querySelector('input'),save=sheet.querySelector('[data-save]');
      name.oninput=()=>{save.disabled=!name.value.trim()};
      name.focus({preventScroll:true});
      save.onclick=()=>{
        if(!name.value.trim())return;
        record({addr,name:name.value.trim(),id:'local-'+addr},people);
        D.dismiss(false);
        query='';offset=0;editing=false;chosen='';draw();
        focusRow(addr);
        D.toast('Contact saved');
      };
    };
  }
  function focusRow(addr,focus=true){
    const row=find('[data-addr="'+addr+'"]');
    if(!row)return;
    const list=find('#dc-results');
    const ideal=Math.max(0,row.offsetTop-list.clientHeight/2);
    const group=[...list.querySelectorAll('.dc-group')].reduce((best,item)=>
      Math.abs(item.offsetTop-ideal)<Math.abs(best.offsetTop-ideal)?item:best);
    list.scrollTop=focus?ideal:group.offsetTop;
    if(focus)row.focus({preventScroll:true});
  }
  function handle(key){
    switch(key){
      case 'back':return back();
      case 'chats':return toChats();
      case 'clear':case 'reset':return clear();
      case 'done':return done();
      case 'add':
        done();D.action('add');
        sheet.querySelector('[data-option=qr]').insertAdjacentHTML('beforebegin',`<button data-dc-address>${icon('user')}Enter LXMF address</button>`);
        sheet.querySelector('[data-dc-address]').onclick=addAddress;
        return;
      case 'message':return message();
      case 'copy':
        if(navigator.clipboard?.writeText)navigator.clipboard.writeText(chosen).then(()=>D.toast('Address copied')).catch(()=>D.toast('Select the address to copy it.'));
        else D.toast('Select the address to copy it.');
        return;
      case 'unblock':return unblock();
    }
  }
  root.addEventListener('pointerdown',e=>{if(e.target.closest('[data-key]'))e.preventDefault()});
  root.onclick=e=>{
    const button=e.target.closest('button');
    if(!button)return;
    const {addr,dc,key}=button.dataset;
    if(addr)return show(addr);
    if(key)return D.keyboard.press(key,find('#dc-search'),find('.dt-keys'),done);
    handle(dc);
  };
  root.addEventListener('focusin',e=>{
    if(e.target.id!=='dc-search'||editing)return;
    editing=true;
    if(chosen){
      chosen='';find('.dc-detail').outerHTML=details();
      find('[aria-current=true]')?.removeAttribute('aria-current');
    }
    layout();
  });
  root.oninput=e=>{
    if(e.target.id!=='dc-search')return;
    query=e.target.value;update(true);
  };
  /** Keyboard commands respect the topmost sheet and preserve the original list. */
  document.addEventListener('keydown',e=>{
    if(!visible()||root.inert||e.isComposing||e.defaultPrevented)return;
    const field=find('#dc-search');
    if(field&&(e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'){
      e.preventDefault();field.focus({preventScroll:true});field.select();return;
    }
    if(!root.contains(e.target))return;
    if(e.key==='Escape'){
      e.preventDefault();
      if(chosen)return back();
      if(query)return clear();
      return back();
    }
    if(e.target===field&&e.key==='Enter'){e.preventDefault();return done()}
    const rows=[...root.querySelectorAll('.dc-row')],index=rows.indexOf(e.target);
    if((e.target!==field&&index<0)||!['ArrowDown','ArrowUp'].includes(e.key))return;
    e.preventDefault();
    const target=e.key==='ArrowDown'?rows[index+1]:rows[index-1]||field;
    target?.focus();
  });
  /** Keep the same query, address, scroll position and editing state while folding. */
  function fold(next){
    const id={Cover:'contacts-cover',Open:'contacts-open',Seated:'contacts-seated',Book:'book',Upright:'upright'}[next];
    D.show(id,false,true);
  }
  function begin(){
    people=book;query=chosen='';editing=false;offset=0;offline=D.peers.disconnected();
    fold(pose());
  }
  function enter(id,keep){
    clearTimeout(countTimer);
    const active=keep||D.view().directory;
    root.hidden=!active;screen.toggleAttribute('data-directory',active);
    if(!active){root.replaceChildren();return false}
    D.pauseVoice();
    if(!keep){
      people=id.endsWith('-empty')?[]:id.endsWith('-blocked')?C.create():book;
      query=id.endsWith('-search')?'Alex':id.endsWith('-none')?'Robin':'';
      editing=!!query;
      offline=id==='contacts-seated';
      const target=id.endsWith('-blocked')?'luca':['contacts-open','contacts-seated'].includes(id)?'maya':'';
      chosen=people.find(p=>p.id===target)?.addr||'';
      offset=0;
    }
    draw();
    if(!keep&&chosen)focusRow(chosen,false);
    return true;
  }
  D.directory={begin,enter,fold,back,visible,record};
})();
