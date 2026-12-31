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
  const fixtures=C.create(),book=fixtures.map(p=>({...p,blocked:false}));
  const blocked=new Set();
  let flow=null,returnChat='';
  let people=book,chosen='',query='',editing=false,offset=0,offline=false,countTimer;
  const selected=()=>displayed(people.find(p=>p.addr===chosen));
  const displayed=p=>p&&!p.name?{...p,name:C.short(p)}:p;
  const filtered=()=>C.filter(people,query).map(displayed);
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
  // Both sources contain the same text for Sofia. Show the public source once.
  const publicCopy={addr:'b8d5c660c870a602d49651f68540c62b',text:'Back Monday'};
  const isPublic=p=>p.addr===publicCopy.addr&&p.status===publicCopy.text;
  /** A blocked entry has initials and its address only. Photos never stand in for identity. */
  function face(p,size){
    return D.avatar({id:p.blocked?'blocked':p.id,name:p.name,addr:p.addr,live:live(p)},size);
  }
  /** Use one focus stop, including an explicit suffix for namesakes on a short results list. */
  function row(p){
    const note=C.secondary(people,p);
    const spoken=[p.name,p.blocked?'Blocked':live(p)?'Connected':'',!p.blocked&&note===p.status?note:'','Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
    return `<button type="button" class="dc-row dp-row" data-addr="${p.addr}" aria-keyshortcuts="Shift+F10" aria-label="${esc(spoken)}" aria-description="Show contact details" ${p.addr===chosen?'aria-current="true"':''}>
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
    const source=p.status&&!p.blocked?(isPublic(p)?icon('globe',16)+' Public':icon('lock',16)+' Shared privately')+' · ':'';
    const close=compact()&&pose()!=='Cover'?navButton():!compact()?button('back',icon('close'),'dc-close','aria-label="Close contact details"'):'';
    const action=p.blocked?button('unblock','Unblock…','dp-secondary'):button('message',icon('chat',21)+'Message','dp-primary');
    return `<aside class="dc-detail">
      <header>${close}<h2>Contact details</h2></header>
      <section class="dc-profile">${face(p,84)}
        <h3 id="dc-name" tabindex="-1" dir="auto">${esc(p.name)}</h3>
        ${p.status&&!p.blocked?'<p dir="auto">'+esc(p.status)+'</p>':''}
        <small>${source}${label}</small>
      </section>
      <div class="dc-meta">${address(p)}
        <div class="dp-buttons">${action}</div>
        ${offline&&!p.blocked?'<p class="dp-wait">'+icon('clock',17)+'Messages will wait for a connection.</p>':''}
        <div class="dc-bottom">
          ${p.blocked?'':button('share',C.actionIcon('share')+'Share contact'+icon('right',17))}
          ${button('remove',C.actionIcon('remove')+'Remove from Contacts')}
        </div>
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
    if(flow){root.dataset.flow=flow.kind;return drawFlow(keys)}
    delete root.dataset.flow;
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
    editing=false;find(fieldSelector())?.blur();layout();
    if(flow){find('.dc-overview h2').focus({preventScroll:true});return}
    find('h1')?.focus({preventScroll:true});
  }
  function clear(){
    const field=find('#dc-search');
    field.value=query='';field.focus({preventScroll:true});
    update(true);
  }
  /** Restore the saved row and list offset before returning to Chats. */
  function back(){
    if(flow)editing=false;
    if(flow?.kind==='share'){
      flow=null;return draw();
    }
    if(returnChat)return D.select(returnChat);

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
  function ensureChat(p){
    let chat=chatFor(p);
    if(!chat){
      chat={id:'peer-'+p.addr,name:p.name,peer:p,preview:'',time:'',unread:0,live:false};
      D.people.unshift(chat);
    }
    return chat;
  }
  function message(p){
    if(!p||p.blocked)return;
    const chat=ensureChat(p);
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
      D.dismiss(false);p.blocked=false;blocked.delete(p.addr);draw();D.toast('Contact unblocked');
    };
  }
  /** Save a reviewed entry locally, replacing only the same destination. */
  function record(person,rows=people){
    const p=rows.find(p=>p.addr===person.addr);
    if(p){p.name=person.name;return p}
    const entry={...person,blocked:blocked.has(person.addr)||Boolean(person.blocked),saved:true,status:person.status||'',heard:person.heard??null};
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
  // Context menu and detail buttons share a single action path. Use the
  // address captured on press even if the directory moves while a menu is up.
  function menu(row){
    const p=people.find(p=>p.addr===row.dataset.addr);
    if(!p||root.inert)return;
    const entry=(id,text,glyph)=>button(id,text+glyph);
    D.present(p.name,`<div class="dt-preview dc-lift">${face(p,44)}<b dir="auto">${esc(p.name)}</b></div>
      <div class="dt-actions dc-options">${p.blocked?'':entry('message','Message',icon('chat',21))+entry('share','Share contact',C.actionIcon('share'))}
      ${entry('copy','Copy address',icon('copy',20))}${entry('remove','Remove from Contacts',C.actionIcon('remove'))}</div>`,row);
    sheet.onclick=e=>{
      const key=e.target.closest('button')?.dataset.dc;
      if(!key)return;
      D.dismiss();
      handle(key,p);
    };
  }
  function bindMenu(){
    let hold;
    const cancel=()=>{clearTimeout(hold?.timer);hold=null};
    root.addEventListener('pointerdown',e=>{
      cancel();
      const row=e.target.closest('.dc-row');
      if(!row||e.button!==0)return;
      hold={x:e.clientX,y:e.clientY,timer:setTimeout(()=>{cancel();if(row.isConnected)menu(row)},480)};
    });
    root.addEventListener('pointermove',e=>{
      if(hold&&Math.hypot(e.clientX-hold.x,e.clientY-hold.y)>8)cancel();
    });
    for(const key of ['pointerup','pointercancel','pointerleave'])root.addEventListener(key,cancel);
    function open(e){
      const row=e.target.closest('.dc-row');
      if(row){e.preventDefault();cancel();menu(row)}
    }
    root.addEventListener('contextmenu',open);
    root.addEventListener('keydown',e=>{if(e.key==='ContextMenu'||(e.shiftKey&&e.key==='F10'))open(e)});
  }
  function confirmRemove(p){
    if(!p)return;
    const source=chosen===p.addr?find('[data-dc=remove]'):find('[data-addr="'+p.addr+'"]');
    const duplicate=C.secondary(people,p)===C.short(p);
    const title='Remove '+p.name+(duplicate?' ('+C.short(p)+')':'')+' from Contacts?';
    D.present(title,`<div class="dc-confirm"><h2>${esc(title)}</h2><p>${esc(C.removeNote(p))}</p>
      <div><button data-option="close">Cancel</button>${button('confirm-remove','Remove')}</div></div>`,source);
    if(source?.closest('.dc-detail'))document.querySelector('#duo-cover').dataset.side='right';
    sheet.querySelector('[data-option=close]').focus({preventScroll:true});
    sheet.querySelector('[data-dc=confirm-remove]').onclick=()=>{
      D.dismiss(false);
      const index=people.indexOf(p);
      if(index<0)return;
      const before=filtered(),rowIndex=before.indexOf(p);
      const next=before[rowIndex+1]||before[rowIndex-1];
      people.splice(index,1);
      // A block belongs to the destination and survives removal or re-adding.
      if(p.blocked)blocked.add(p.addr);
      D.peers.unsave(p.addr);
      const chat=chatFor(p);
      if(chat){
        chat.name=C.card(p)?.name||C.short(p);
        if(chat.peer){chat.peer.saved=false;chat.peer.name=chat.name}
      }
      editing=false;
      chosen='';returnChat='';
      if(!people.length)query='';
      draw(next?'[data-addr="'+next.addr+'"]':'');
      D.toast(p.name+' removed from Contacts');
    };
  }
  const saved=addr=>people.find(p=>p.addr===addr);
  const byChat=person=>people.find(p=>chatFor(p)===person);
  function openDetails(p,fromThread=true){
    if(!p)return D.toast(C.unavailable.open);
    offline=D.peers.disconnected();
    flow=null;returnChat=fromThread?D.state.contact:'';
    chosen=p.addr;query='';editing=false;offset=0;
    fold(pose());focusRow(p.addr,false);
  }
  function openCard(card,sender){
    if(saved(card.addr))return openDetails(saved(card.addr));
    if(blocked.has(card.addr))return D.toast('This address is blocked.');
    returnChat=D.state.contact;
    offline=D.peers.disconnected();
    flow={card,sender,kind:'review',name:card.name};editing=false;
    fold(pose());
  }
  function startShare(p,recipient=''){
    const card=C.card(p);
    if(!card)return D.toast(C.unavailable.share);
    editing=false;
    flow={kind:'share',card,recipient,search:''};
    draw();
  }
  function sendCard(){
    const p=saved(flow.card.addr);
    const card=p&&C.card(p);
    const target=eligible().find(p=>p.addr===flow.recipient);
    if(!card)return D.toast(C.unavailable.share);
    if(!target){flow.recipient='';updateRecipients();return D.toast(C.unavailable.recipient)}
    const chat=ensureChat(target);
    if(offline)D.peers.goOffline();
    D.postContact(chat,card);
    D.select(chat.id);
  }
  function saveCard(){
    const {card,name}=flow;
    if(!saved(card.addr)&&!blocked.has(card.addr)){
      const p=fixtures.find(p=>p.addr===card.addr);
      const local=record({addr:card.addr,id:p?.id||'local-'+card.addr,name:name.trim(),publicName:card.name},people);
      const chat=chatFor(local);
      if(chat){
        chat.name=local.name||C.short(local);
        if(chat.peer){chat.peer.saved=true;chat.peer.name=chat.name}
      }
      D.toast('Contact saved');
    }
    back();
  }
  const eligible=(q='')=>C.recipients(people,flow.card,q,D.selfAddress).map(displayed);
  const fieldSelector=()=>flow?.kind==='share'?'#dc-recipient':flow?'#dc-private-name':'#dc-search';
  function flowHeader(title){
    return `<header><h2 tabindex="-1">${title}</h2>${button('back',icon('close',21),'dc-close','aria-label="Cancel"')}</header>`;
  }
  function address(card){
    return `<div class="dp-address"><div>LXMF address<code dir="ltr" aria-label="${card.addr.match(/.{4}/g).join(' ')}">${card.addr}</code></div>
      ${button('copy',icon('copy',20),'dp-copy','aria-label="Copy LXMF address"')}</div>`;
  }
  function drawFlow(keys){
    const {kind,card,sender}=flow;
    const sharing=kind==='share';
    const name=card.name||'LXMF contact';
    const avatar=D.avatar({name:card.name||'?',addr:card.addr},compact()?50:72);
    const hint=C.shareNote(card);
    const preview=`<div class="dc-preview">
      <div class="dc-public">${avatar}<span><b dir="auto">${esc(name)}</b>${sharing?'':'<small>Shared by '+esc(sender)+'</small>'}</span></div>
      ${address(card)}</div>`;
    const recipients=`<div class="dc-picker">
      <h2>Send to</h2><div class="dc-search"><div class="duo-list-search">${icon('search',20)}
        <input id="dc-recipient" type="search" autocapitalize="off" autocomplete="off" autocorrect="off" spellcheck="false" aria-label="Search recipients" placeholder="Name or address" value="${esc(flow.search)}">
        ${button('clear-recipient',icon('close',17),'dp-clear','aria-label="Clear recipient search"')}</div>${button('done','Done','dp-done')}</div>
      <div id="dc-destinations" role="group" aria-label="Choose one contact"></div></div>`;
    const trust=`<p class="dc-trust">${icon('info',19)}<span>${esc(C.trustNote(card))}</span></p>`;
    const trustAbove=pose()==='Seated'&&!sharing;
    const form=`<div class="dc-local">
      <label class="dp-entry">Contact name (optional)<input id="dc-private-name" autocomplete="off" dir="auto" placeholder="Contact name" value="${esc(flow.name)}"></label>
      <p>This name is only for your contact list.</p>
      ${trustAbove?'':trust}</div>`;
    const action=`<div class="dp-buttons dc-commit">${sharing?button('send-card','Send','dp-primary','disabled'):button('save-card','Save contact','dp-primary')}</div>`;
    const upperAction=pose()==='Seated'&&sharing;
    root.innerHTML=`<div class="dc-overview">${flowHeader(sharing?'Share contact':'Review contact')}${preview}
      ${sharing?'<p>'+esc(hint)+'</p>':''}${trustAbove?trust:''}${upperAction?action:''}</div>
      <div class="dc-task">${sharing?recipients:form}${upperAction?'':action}</div>${keys}`;
    rail.innerHTML='';
    layout();
    if(sharing)updateRecipients();
    find(editing?fieldSelector():'.dc-overview h2').focus({preventScroll:true});
  }
  function recipientRow(p){
    const checked=p.addr===flow.recipient, name=esc(p.name);
    const suffix=C.secondary(people,p)===C.short(p)?'<small>'+C.short(p)+'</small>':'';
    return `<button type="button" class="dp-row" data-recipient="${p.addr}" aria-pressed="${checked}" aria-label="${name}, address ending in ${p.addr.slice(-4).split('').join(' ')}">${face(p,39)}
      <span class="dp-who"><b dir="auto">${name}</b>${suffix}</span>
      <span class="dc-tick">${checked?C.actionIcon('check',22):''}</span></button>`;
  }
  function updateRecipients(keepOffset=false){
    const list=find('#dc-destinations'),top=list.scrollTop,search=flow.search;
    const matches=eligible(search),recent=search.trim()?[]:['maya','noor','kai'].map(id=>matches.find(p=>p.id===id)).filter(Boolean);
    const groups=C.groups(matches.filter(p=>!recent.includes(p)));
    if(recent.length)groups.unshift(['Recent',recent]);
    find('[data-dc=clear-recipient]').hidden=!search;
    list.innerHTML=groups.length?groups.map(([title,rows])=>`<section class="dc-group"><h2>${esc(title)}</h2>
      <div class="dp-card">${rows.map(recipientRow).join('')}</div></section>`).join(''):
      '<p class="dc-no-match" role="status">'+(search?'No matching contacts':'Save another contact to share this card.')+'</p>';
    list.scrollTop=keepOffset?top:0;
    const send=find('[data-dc=send-card]'),to=matches.find(p=>p.addr===flow.recipient);
    send.disabled=!to;
    const duplicate=to&&C.secondary(people,to)===C.short(to);
    const label=to?'Send to '+(duplicate?to.name+' · '+C.short(to):to.name.split(' ')[0]):'Send';
    send.innerHTML=C.actionIcon('send',20)+'<span dir="auto">'+esc(label)+'</span>';
  }
  function handle(key,p=selected()){
    if(key==='share'&&p)return startShare(p);
    if(key==='remove')return confirmRemove(p);
    if(key==='send-card')return sendCard();
    if(key==='save-card')return saveCard();
    if(key==='clear-recipient'){
      const input=find('#dc-recipient');
      input.value=flow.search='';input.focus({preventScroll:true});
      return updateRecipients();
    }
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
      case 'message':return message(p);
      case 'copy':
        if(navigator.clipboard?.writeText)navigator.clipboard.writeText(flow?.card.addr||p.addr).then(()=>D.toast('Address copied')).catch(()=>D.toast('Select the address to copy it.'));
        else D.toast('Select the address to copy it.');
        return;
      case 'unblock':return unblock();
    }
  }
  root.addEventListener('pointerdown',e=>{if(e.target.closest('[data-key]'))e.preventDefault()});
  bindMenu();
  root.onclick=e=>{
    if(root.inert)return;
    const button=e.target.closest('button');
    if(!button)return;
    const {addr,dc,key,recipient}=button.dataset;
    if(recipient){
      flow.recipient=recipient;
      done();updateRecipients(true);
      find('[data-recipient="'+recipient+'"]').focus({preventScroll:true});
      return;
    }
    if(addr)return show(addr);
    if(key)return D.keyboard.press(key,find(fieldSelector()),find('.dt-keys'),done);
    handle(dc);
  };
  root.addEventListener('focusin',e=>{
    if(!e.target.matches(fieldSelector())||editing)return;
    if(flow){editing=true;layout();return}
    editing=true;
    if(chosen){
      chosen='';find('.dc-detail').outerHTML=details();
      find('[aria-current=true]')?.removeAttribute('aria-current');
    }
    layout();
  });
  root.oninput=e=>{
    if(e.target.id==='dc-private-name'){flow.name=e.target.value;return}
    if(e.target.id==='dc-recipient'){
      flow.search=e.target.value;
      if(!eligible(flow.search).some(p=>p.addr===flow.recipient))flow.recipient='';
      return updateRecipients();
    }
    if(e.target.id!=='dc-search')return;
    query=e.target.value;update(true);
  };
  /** Keyboard commands respect the topmost sheet and preserve the original list. */
  document.addEventListener('keydown',e=>{
    if(!visible()||root.inert||e.isComposing||e.defaultPrevented)return;
    const field=find(fieldSelector());
    if(field&&(e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'){
      e.preventDefault();field.focus({preventScroll:true});field.select();return;
    }
    if(!root.contains(e.target))return;
    if(e.key==='Escape'){
      e.preventDefault();
      if(flow&&editing)return done();
      if(flow||chosen)return back();
      if(query)return clear();
      return back();
    }
    if(e.target===field&&e.key==='Enter'){e.preventDefault();return done()}
    const rows=[...root.querySelectorAll('.dc-row,[data-recipient]')],index=rows.indexOf(e.target);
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
    flow=null;returnChat='';query=chosen='';editing=false;offset=0;offline=D.peers.disconnected();
    fold(pose());
  }
  function enter(id,keep){
    clearTimeout(countTimer);
    const received=id==='contacts-cover-received',sent=id==='contacts-open-sent';
    const active=keep||D.view().directory&&!received&&!sent;
    const eli=fixtures.find(p=>p.id==='eli');
    if(!keep){flow=null;returnChat=''}
    const toast=document.querySelector('#duo-toast');
    if(toast.dataset.example){delete toast.dataset.example;toast.textContent=''}
    // Switch perspective for the incoming example. Eli is absent from the
    // receiving address book until Maya explicitly saves the shared card.
    if(!keep&&(received||sent||id==='contacts-seated-review')){
      people=book;
      const index=book.findIndex(p=>p.addr===eli.addr);
      if(!sent&&index>=0)book.splice(index,1);
      if(sent&&index<0)record(eli,book);
      let person=D.people.find(p=>p.id===(sent?'maya':'alex-morgan'));
      if(!person){
        person={id:'alex-morgan',name:'Alex Morgan',addr:D.selfAddress,live:false,unread:0};
        D.people.unshift(person);
      }
      D.postContact(person,C.card(eli),sent,true);
      if(id==='contacts-seated-review'){
        query=chosen='';editing=false;offline=false;
        root.hidden=false;screen.setAttribute('data-directory','');
        D.pauseVoice();
        returnChat=person.id;flow={card:C.card(eli),sender:person.name,kind:'review',name:C.card(eli).name};
        draw();return true;
      }
    }
    root.hidden=!active;screen.toggleAttribute('data-directory',active);
    if(!active){root.replaceChildren();return false}
    D.pauseVoice();
    if(!keep){
      const demo=/-(menu|share|remove|removed|blocked)$/.test(id);
      people=id.endsWith('-empty')?[]:demo?C.create():book;
      if(id.endsWith('-removed'))people.splice(people.findIndex(p=>p.addr===eli.addr),1);
      query=id.endsWith('-search')?'Alex':id.endsWith('-none')?'Robin':'';
      editing=!!query;
      offline=id==='contacts-seated';
      const target=id==='contacts-cover-public'?'sofia':id.endsWith('-remove')||id.endsWith('-share')?'eli':id.endsWith('-blocked')?'luca':['contacts-open','contacts-seated'].includes(id)?'maya':'';
      chosen=people.find(p=>p.id===target)?.addr||'';
      offset=0;
    }
    if(!keep&&id.endsWith('-share')){
      startShare(selected(),people.find(p=>p.id==='maya').addr);
      return true;
    }
    draw();
    if(!keep&&chosen)focusRow(chosen,false);
    if(!keep&&id.endsWith('-menu'))menu(find('[data-addr="'+eli.addr+'"]'));
    if(!keep&&id.endsWith('-remove'))confirmRemove(selected());
    if(!keep&&id.endsWith('-removed')){
      toast.dataset.example='removed';
      toast.textContent='Eli Brooks removed from Contacts';
    }
    return true;
  }
  D.directory={begin,enter,fold,back,visible,record,saved,byChat,openCard,openDetails};
})();
