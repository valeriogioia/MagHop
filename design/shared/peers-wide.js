/* Active peers · shared iPad and Mac design fixtures. */
(() => {
  const pad=!!window.PadScenes;
  const catalog=window.PadScenes||window.MacScenes;
  const scenes={
    'peer-server':['Active peers on a server','A personal status appears under the name when available. Choose the row to read it in full. The time shows when this server last heard the person.'],
    'peer-pressed':['Active peer · pressed','Highlight the whole row while pressed. A hold or secondary click opens the same actions.'],
    'peer-focused':['Active peer · focused','Use Tab or the arrow keys to reach a peer. Return, Space or Shift+F10 opens the same choice.'],
    'peer-new':['A new peer','Check the full LXMF address before choosing Message or Add contact. A name and photo are unverified.'],
    'peer-saved':['A saved contact','The person with a checkmark is saved on this device. Choose Message or Contact details.'],
    'peer-blocked':['A blocked peer','No messaging or adding is available while blocked. Unblock… asks for confirmation.'],
    'peer-unblock':['Confirm unblock','Cancel keeps the block. Unblock returns to the same person without opening a chat.'],
    'peer-unnamed':['A peer without a name','Use the address to distinguish unnamed people. Add contact requires a local name.'],
    'peer-review':['Review contact','Enter a name and confirm the full address. Saving returns to the same list.'],
    'peer-added':['Contact saved','Stay on the server. Message opens the saved destination. The confirmation stays visible in this example.'],
    'peer-stale':['Peer after disconnection','An open choice survives removal from the live list. Message queues a draft when sent. Adding a contact works offline.'],
    'peer-search-empty':['Find active peers','Use Name or address just above the list. Search only the last 30 minutes on connected servers. Press ⌘F to focus.'],
    'peer-search-matches':['Active peers · two matches','Compare the short addresses. ↓ focuses the first match. ↑ from the first returns to the field. Return opens actions. Escape dismisses actions, clears the query, then leaves search.'],
    'peer-search-one':['Search one server','Juniper is the name Maya Chen announces. Match either name locally, within this server only. Keep the saved name first.'],
    'peer-search-none':['No matching peers','Search in New chat carries the query to everyone heard on this device. A complete address offers Review in New chat. Nothing is sent or saved.'],
    'peer-search-zero':['No active peers','A working connection can be quiet. Show the 30-minute window and wait for an announcement before offering search.'],
    'peer-search-offline':['Active peers · disconnected','No live list while disconnected. Keep the server controls and offer Connect.']
  };
  Object.assign(catalog.Network,scenes);
  if(!document.getElementById('app'))return;

  const A=ActivePeers, esc=t=>M.esc(t);
  const byAddress=address=>peers.find(p=>p.addr===address)||remembered.get(address);
  const rowFor=address=>document.querySelector('[data-ap-address="'+address+'"]');
  const app=document.getElementById('app');
  let peers=A.create(), selection, view, demo, feedback, timer, hold, source, draft='', stale=false;
  const checked='<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.9" aria-hidden="true"><circle cx="9" cy="7" r="3.6"/><path d="M2 20c0-8.5 14-8.5 14 0m-1-9 2.5 2.5L22 9"/></svg>';
  const badge=p=>p.blocked?M.icon('ban',16)+'Blocked':p.saved?checked+'In contacts':'';
  const face=(p,n)=>M.avatar(p.name||'?',n,false,p.addr);
  const command=(id,title,cls='')=>'<button type="button" class="ap-command '+cls+'" data-ap="'+id+'">'+title+'</button>';
  const speak=(p,note)=>[A.label(p),note?.spoken,p.blocked?'Blocked':p.saved?'In contacts':'',A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
  /** Keep authorship separate from the time of the latest network observation. */
  const statusLine=note=>note?'<small class="ap-personal"><bdi dir="auto">'+esc(note.text)+'</bdi></small>':'';

  /** Gallery states use fixed board IDs. All user actions resolve the full address. */
  function prepare(id){
    if(stale||fixture==='offline')M.state.connected=true;
    fixture=id.startsWith('peer-search-')?id.slice('peer-search-'.length):'';
    queries.clear();remembered.clear();historyMode=false;autofocus=false;
    const robin=P.earlier();
    remembered.set(robin.addr,robin);
    if(fixture){
      const onServer=fixture==='one',term=P.query(fixture);
      queries.set(onServer?'relay.north.example:4242':'connection',term);
      autofocus=!!term;
    }
    stale=id==='peer-stale';
    clearTimeout(timer);
    demo=id;selection=feedback=source=null;view='';draft='';
    if(!scenes[id]&&!['connection','server-order'].includes(id))return;
    peers=fixture==='zero'?[]:fixture?P.create():A.create();
    M.state.connected=!stale&&fixture!=='offline';
    if(id==='peer-added'){peers[0].saved=true;feedback=peers[0].addr;return}
    const selected={'peer-new':0,'peer-saved':1,'peer-blocked':2,'peer-unblock':2,'peer-unnamed':3,'peer-review':3,'peer-stale':0}[id];
    if(selected===undefined)return;
    const p=peers[selected];
    if(stale)p.heard=36;
    selection=p.addr;
    view=id==='peer-review'?'review':id==='peer-unblock'?'confirm':'choice';
  }

  /** Keep each search inside its own list. A row is always identified by address. */
  const search=()=>app.querySelector('#ap-search');
  const P=PeerSearch;
  let scope='', available=false, viaRadio=false, online=false, autofocus=false, fixture='', historyMode=false;
  const queries=new Map(), remembered=new Map();
  /** Merge live sources before the 30-minute address filter. Server details omit the RNode. */
  function recent(){
    if(!online)return [];
    const radio=viaRadio?peers.filter(p=>p.addr===ConnectionRadio.peer):[];
    return P.scope(available?peers.concat(radio):radio);
  }
  const size=n=>n?P.scope(peers).length:0;
  const activeQuery=()=>queries.get(scope)||'';

  function peerRow(p,all,term){
    const ambiguous=!p.name||P.ambiguous(all,p);
    const state=p.id==='new'&&demo==='peer-pressed'?' ap-pressed':p.id==='new'&&demo==='peer-focused'?' ap-focused':'';
    const alias=P.matchedAlias(p,term);
    const note=A.personal(p);
    const name=speak(p,note)+(alias?', announced as '+alias:'');
    return '<button class="net-row ap-row'+state+'" data-ap-peer="'+esc(p.id)+'" data-ap-address="'+p.addr+'" aria-label="'+esc(name)+'" aria-description="Show actions" aria-haspopup="dialog" aria-expanded="false">'+
      face(p,pad?34:30)+'<span class="net-meta"><strong dir="auto">'+esc(A.label(p))+'</strong>'+statusLine(note)+
      (alias?'<small>Announced as <bdi>'+esc(alias)+'</bdi></small>':'')+
      (ambiguous?'<small class="ap-short">'+A.short(p)+'</small>':'')+'</span>'+
      (p.blocked||p.saved?'<span class="ap-tag">'+badge(p)+'</span>':'')+
      '<span class="net-aside net-muted">'+(p.heard?p.heard+' min ago':'Just now')+'</span><span class="net-tip">'+M.icon('chevron',13)+'</span></button>';
  }
  function results(all,hits,term){
    const address=P.complete(term);
    const heading=online?P.heading(hits.length,all.length,term):'Active peers';
    let body;
    if(hits.length){
      body='<div class="net-stack ap-rows" role="group" aria-labelledby="ap-title">'+hits.map(p=>peerRow(p,all,term)).join('')+'</div>';
    }else{
      let message;
      if(!online)message='<strong>Disconnected</strong><p>Connect to see active peers.</p>';
      else if(!all.length)message='<strong>No active peers</strong><p>No one has been heard in the last 30 minutes.</p>';
      else message='<strong>No matching peers</strong><p>'+(address?'Check the full address before starting a chat.':'Try a different name or address.')+'</p>'+
        command('broaden',address?'Review in New chat':'Search in New chat');
      body='<div class="net-stack ap-empty">'+message+'</div>';
    }
    return '<div class="net-label ap-title" id="ap-title" role="heading" aria-level="3" tabindex="-1">'+heading+'<span>Last 30 min</span></div>'+body;
  }
  function rows(key,connected,hasPeers,radioReady=false){
    scope=key;online=connected;available=hasPeers;viaRadio=radioReady;
    const all=recent(),term=activeQuery(),show=all.length||term;
    return '<section class="ap-region">'+(show?
      M.searchField('ap-search','Name or address',term,'Search active peers')+
      '<span id="ap-count" role="status" aria-atomic="true"></span>':'')+
      '<div class="ap-results">'+results(all,P.filter(all,term),term)+'</div></section>';
  }
  /** Preserve the field, its caret, and the scroll anchor on a live update. */
  function refresh(live=false){
    const field=search(),region=app.querySelector('.ap-results');
    if(!field||!region)return;
    const term=field.value,all=recent(),hits=P.filter(all,term);
    queries.set(scope,term);
    const old=region.querySelector('.ap-rows'),offset=old?.scrollTop||0;
    const focused=document.activeElement?.dataset.apAddress;
    const anchor=live&&old&&[...old.children].find(r=>r.offsetTop+r.offsetHeight>offset);
    const delta=anchor?anchor.offsetTop-offset:0;
    region.innerHTML=results(all,hits,term);
    const list=region.querySelector('.ap-rows');
    if(live&&focused&&!list)field.focus({preventScroll:true});
    if(live&&list){
      const target=anchor&&rowFor(anchor.dataset.apAddress);
      list.scrollTop=target?target.offsetTop-delta:offset;
      if(focused)(rowFor(focused)||field).focus({preventScroll:true});
      if(selection)rowFor(selection)?.setAttribute('aria-expanded','true');
    }
    if(!live)P.announce(app.querySelector('#ap-count'),hits.length,all.length);
    if(view)position();
  }
  document.addEventListener('peer-search-update',e=>{
    if(!app.querySelector('.ap-region')||!Array.isArray(e.detail?.rows))return;
    // Expiring from Active peers does not erase the local history or a pinned selection.
    for(const p of peers)remembered.set(p.addr,p);
    const previous=byAddress(selection);
    const incoming=e.detail.rows.map(p=>{
      const old=remembered.get(p.addr);
      // A repeated announce never restores a status cleared by a block or revocation.
      const item=p.blocked||p.statusRevoked||old?.blocked||old?.statusRevoked?{...p,statusRevoked:true}:p;
      remembered.set(item.addr,item);
      return item;
    });
    peers=P.scope(incoming);
    const nextPeer=byAddress(selection);
    if(previous&&nextPeer&&(previous.blocked!==nextPeer.blocked||A.personal(previous)?.text!==A.personal(nextPeer)?.text)){
      updateOpenPeer(nextPeer);
    }
    if(typeof e.detail.offline==='boolean')M.state.connected=!e.detail.offline;
    if(!search()){M.render();return}
    // Sync only the summary, server counts and connection controls around the live field.
    const next=document.createElement('template');
    next.innerHTML=network.html(M.state.screen);
    for(const selector of ['.net-face','.net-stack','.net-footer']){
      const path='.net-body > '+selector;
      const replacement=next.content.querySelector(path);
      if(replacement)app.querySelector(path)?.replaceWith(replacement);
    }
    refresh(true);
  });

  /** Refresh the affected popover without disturbing the live list, its keyboard focus or its scroll offset. */
  function updateOpenPeer(p){
    const pop=app.querySelector('.ap-pop');
    if(!pop)return;
    if(p.blocked&&view==='review'||!p.blocked&&view==='confirm')view='choice';
    if(view!=='choice')return;
    const active=pop.contains(document.activeElement)?document.activeElement:null;
    const top=pop.querySelector('.ap-inner').scrollTop;
    pop.outerHTML=content(p);
    const body=app.querySelector('.ap-inner');
    body.scrollTop=top;
    if(active)(body.querySelector('[data-ap="'+active.dataset.ap+'"]')||body.querySelector('.ap-close')).focus({preventScroll:true});
  }

  /** Reuse New chat, including locally heard people outside the active window. */
  function broaden(){
    const term=activeQuery();
    historyMode=true;
    M.go('new');
    const who=app.querySelector('#who');
    who.value=term;
    who.dispatchEvent(new Event('input',{bubbles:true}));
    who.focus({preventScroll:true});
  }
  function historyResults(term,known,standard){
    if(!historyMode||!term.trim())return standard;
    const address=P.complete(term);
    const candidates=[...peers,...remembered.values(),...known.map(p=>({addr:p.address,name:p.name,elapsed:p.elapsed}))];
    const unique=new Map(candidates.reverse().map(p=>[p.addr,p]));
    const found=P.match([...unique.values()],term);
    if(!found.length){
      return address?'<div class="ap-address"><span>LXMF address</span><code>'+address+'</code></div>'+
        '<p class="helper">Check this address with your contact before messaging.</p>'+command('write','Message'):standard;
    }
    return found.map(p=>'<button class="'+(pad?'mh':'mac')+'-row" data-ap="known" data-ap-address="'+p.addr+'">'+face(p,36)+
      '<span class="ap-known"><strong dir="auto">'+esc(A.label(p))+'</strong>'+statusLine(A.personal(p))+'<small>'+A.short(p)+' · '+
      (p.blocked?'Blocked':esc(p.elapsed||A.last(p)))+'</small></span>'+M.icon('chevron',15)+'</button>').join('');
  }
  function historyPeer(button){
    const address=button.dataset.apAddress;
    const p=byAddress(address);
    if(!p)return M.openKnown(address);
    if(p.blocked){
      selection=p.addr;source=button;view='choice';mount();return;
    }
    M.openPeer(p,false);
  }

  /** Only a known address can show the first-message action. */
  function banner(address){
    const p=byAddress(address);
    if(!p||p.saved||p.blocked)return '';
    return '<div class="ap-banner" data-ap-chat="'+p.addr+'"><span>'+A.short(p)+' · Not in contacts</span>'+command('chat-add','Add contact')+'</div>';
  }

  /** Keep the full address selectable as one unbroken, unmodified value. */
  function content(p){
    const label=esc(A.label(p)),review=view==='review',confirm=view==='confirm';
    const title=confirm?'Unblock '+label+'?':review?'Review contact':label;
    const address='<div class="ap-address"><span>LXMF address</span><code dir="ltr">'+p.addr+'</code></div>';
    const note=view==='choice'?A.personal(p):null;
    const sourceLabel=note?(note.source==='public'?'Public':'Shared privately')+' · ':'';
    const last=esc(p.elapsed||A.last(p));
    const heading='<div class="ap-hero">'+face(p,pad?62:54)+'<h2 id="ap-person" dir="auto">'+title+'</h2>'+
      (note?'<div class="ap-full-note" id="ap-status"><bdi dir="auto">'+esc(note.text)+'</bdi><p>'+sourceLabel+last+'</p></div>':
        review?'<p>'+label+' · '+last+'</p>':confirm?'':'<p>'+last+'</p>')+
      (p.blocked&&!confirm?'<span class="ap-tag">'+badge(p)+'</span>':'')+'</div>';
    let info,actions;
    if(confirm){
      info='<p>You’ll be able to exchange messages and calls again.</p>';
      actions=command('cancel','Cancel','primary')+command('confirm','Unblock');
    }else if(review){
      info='<label>Contact name<input name="peerName" dir="auto" autocomplete="off" placeholder="Enter a name" value="'+esc(draft)+'" required></label><p>'+A.privacy+'</p>';
      actions=command('save','Save contact','primary')+command('cancel','Cancel');
    }else{
      info=(M.state.connected?'':'<p class="ap-offline">Messages will wait for a connection.</p>')+
        '<p>'+A.notice+'</p>';
      actions=p.blocked?command('unblock','Unblock…'):command('message','Message','primary')+
        (p.saved?command('details','Contact details'):command('add','Add contact'));
    }
    return '<section class="ap-pop" role="'+(confirm?'alertdialog':'dialog')+'" aria-modal="true" aria-labelledby="ap-person" aria-describedby="'+(note?'ap-status ':'')+'ap-summary">'+
      '<div class="ap-inner"><button type="button" aria-label="Close" class="ap-close" data-ap="close">'+M.icon('close',16)+'</button>'+
      heading+'<div id="ap-summary">'+address+info+'</div><div class="ap-actions">'+actions+'</div></div></section>';
  }

  /** Pin the pointer to the row, respecting the scaled iPad viewport and detached states. */
  function position(){
    const pop=app.querySelector('.ap-pop');
    if(!pop)return;
    const row=rowFor(selection);
    const frame=app.getBoundingClientRect(),scale=frame.width/app.clientWidth;
    const gap=pad?19:17,edge=12;
    const room=app.clientWidth, height=app.clientHeight;pop.style.setProperty('--ap-height',height+'px');
    const rect=row?.getBoundingClientRect();
    const right=rect?(rect.right-frame.left)/scale+gap:room;
    const side=room-right-edge>=246;
    pop.classList.toggle('ap-side',side);
    pop.style.width=Math.min(side?room-right-edge:room-2*edge,pad?310:292)+'px';
    const anchor=side?(rect.top+rect.height/2-frame.top)/scale:height/2;
    const y=Math.max(pad?32:edge,Math.min(height-pop.offsetHeight-(pad?24:edge),anchor-pop.offsetHeight/2));
    pop.style.left=(side?right:(room-pop.offsetWidth)/2)+'px';
    pop.style.top=y+'px';
    pop.style.setProperty('--pin',Math.max(28,Math.min(pop.offsetHeight-28,anchor-y))+'px');
    pop.parentNode.classList.toggle('ap-detached',!side);
  }

  /** Keep the source scroll position while the popover is visible. */
  function mount(){
    if(autofocus&&search()){autofocus=false;search().focus({preventScroll:true})}
    const p=byAddress(selection);
    app.querySelector('.ap-notice')?.remove();
    app.querySelector('.ap-layer')?.remove();
    const panel=app.querySelector('.net-window'),parent=panel||app.querySelector('.mac-panel,.mh-panel')||app.querySelector('.mac-window,.mh-window');
    if(!parent||!panel&&!source)return;
    if(feedback&&panel){
      panel.querySelector('.net-header').insertAdjacentHTML('beforeend','<div class="ap-notice"><div class="ap-toast"><span role="status">Contact saved</span>'+command('message','Message')+'</div></div>');
    }
    if(!p||!view||!panel&&!source?.matches('[data-ap="chat-add"],[data-ap="known"]'))return;
    const row=rowFor(selection);
    if(row){
      row.setAttribute('aria-expanded','true');
      row.scrollIntoView({block:'nearest'});
      source=row;
    }
    parent.inert=true;
    app.insertAdjacentHTML('beforeend','<div class="ap-layer">'+content(p)+'</div>');
    const pop=app.querySelector('.ap-pop');
    const field=pop.querySelector('input');
    if(field)pop.querySelector('[data-ap=save]').disabled=!field.value.trim();
    position();
    (field||pop.querySelector('.ap-command'))?.focus({preventScroll:true});
  }

  /** After dismissal restore the actual row, or the section heading if that row left. */
  function close(){
    const row=rowFor(selection);
    const target=row||(source?.isConnected?source:app.querySelector('#ap-title')||app.querySelector('.net-header h2'));
    app.querySelector('.ap-layer')?.remove();
    const host=app.querySelector('.net-window,.mac-panel,.mh-panel')||app.querySelector('.mac-window,.mh-window');
    if(host)host.inert=false;
    row?.setAttribute('aria-expanded','false');
    view='';selection=source=null;
    if(target?.matches('h2'))target.tabIndex=-1;
    target?.focus({preventScroll:true});
  }

  /** Restore focus to the saved destination and leave the underlying settings window open. */
  function save(p){
    if(!draft.trim())return;
    p.announcedName ||= p.name;
    p.name=draft.trim();p.saved=true;
    M.savePeer(p);
    const body=app.querySelector('.net-body'),offset=body?.scrollTop;
    const listOffset=body?.querySelector('.ap-rows')?.scrollTop;
    close();feedback=p.addr;M.render();
    const list=app.querySelector('.ap-rows');
    if(list&&listOffset!=null)list.scrollTop=listOffset;
    if(body)app.querySelector('.net-body').scrollTop=offset;
    const target=rowFor(p.addr)||app.querySelector('#ap-title')||app.querySelector('.net-header h2');
    if(target?.matches('h2'))target.tabIndex=-1;
    target?.focus({preventScroll:true});
    if(!body){feedback=null;M.toast('Contact saved')}
    clearTimeout(timer);
    timer=setTimeout(()=>{if(!app.querySelector('.ap-toast:focus-within'))clearFeedback()},4200);
  }

  /** Remove a passive confirmation before choosing a different person. */
  function clearFeedback(){
    clearTimeout(timer);feedback=null;app.querySelector('.ap-notice')?.remove();
  }

  /** Opening actions never depend on the row's index, label or position. */
  function open(row){
    const p=byAddress(row.dataset.apAddress);
    if(!p)return;
    clearFeedback();
    app.querySelectorAll('.ap-pressed,.ap-focused').forEach(el=>el.classList.remove('ap-pressed','ap-focused'));
    demo='';source=row;selection=p.addr;view='choice';mount();
  }

  /** Cancel always preserves the contact, block and unsent draft. */
  function act(id,button){
    if(id==='broaden')return broaden();
    if(id==='known')return historyPeer(button);
    if(id==='write'){
      const addr=P.complete(app.querySelector('#who').value);
      if(addr&&!byAddress(addr)){
        const destination={name:'',addr,heard:null,elapsed:'Not heard yet'};
        remembered.set(addr,destination);
        M.openPeer(destination,false);
      }
      return;
    }
    if(id==='chat-add'){
      selection=button.closest('[data-ap-chat]').dataset.apChat;source=button;
      id='add';
    }
    const p=byAddress(selection||feedback);
    if(!p)return;
    if(id==='close')return close();
    if(id==='cancel'){
      if(source?.matches('[data-ap=chat-add]'))return close();
      view='choice';mount();return;
    }
    if(id==='add'&&!p.blocked&&!p.saved){draft=p.name;view='review';mount();return}
    if(id==='save'&&!p.blocked)return save(p);
    if(id==='unblock'&&p.blocked){view='confirm';mount();return}
    if(id==='confirm'&&p.blocked){
      const offset=app.querySelector('.net-body')?.scrollTop;
      const listOffset=app.querySelector('.ap-rows')?.scrollTop;
      p.statusRevoked=true;p.blocked=false;view='choice';M.render();
      const list=app.querySelector('.ap-rows');
      if(list&&listOffset!=null)list.scrollTop=listOffset;
      if(offset!=null)app.querySelector('.net-body').scrollTop=offset;
      position();return;
    }
    if(p.blocked)return;
    if(id==='message'||id==='details'&&p.saved){
      close();clearFeedback();M.openPeer(p,id==='details');
    }
  }

  /** Preserve edits across a resized window. A whitespace-only name cannot be saved. */
  document.addEventListener('input',e=>{
    if(e.target===search()){
      if(!e.isComposing)refresh();
      return;
    }
    if(!e.target.matches('.ap-pop [name=peerName]'))return;
    draft=e.target.value;
    app.querySelector('[data-ap=save]').disabled=!draft.trim();
  });

  /** Support keyboard navigation and a touch hold without intercepting scrolling. */
  document.addEventListener('keydown',e=>{
    if(e.isComposing||document.querySelector('#guide[open]'))return;
    const row=e.target.closest('[data-ap-peer]'),pop=app.querySelector('.ap-pop');
    if(pop){
      if(e.key==='Escape')act(view==='choice'?'close':'cancel');
      else if(e.key==='Tab'){
        const all=[...pop.querySelectorAll('button:enabled,input')];
        all[(all.indexOf(e.target)+(e.shiftKey?-1:1)+all.length)%all.length].focus();
      }else if(e.key==='Enter'&&e.target.matches('[name=peerName]'))act('save');
      else return;
    }else if(search()&&(e.metaKey||e.ctrlKey)&&!e.shiftKey&&e.key.toLowerCase()==='f'){
      search().focus();search().select();
    }else if(search()&&e.key==='Escape'&&(e.target.closest('.ap-region')||activeQuery())){
      if(search().value){
        search().value='';
        search().dispatchEvent(new Event('input',{bubbles:true}));
        search().focus({preventScroll:true});
      }else{
        const title=app.querySelector('.net-header h2');
        title.tabIndex=-1;title.focus({preventScroll:true});
      }
    }else if(e.target===search()){
      if(e.key==='ArrowDown')app.querySelector('.ap-row,[data-ap=broaden]')?.focus();
      else if(e.key==='Enter')app.querySelector('.ap-row')?.click();
      else return;
    }else if(e.target.matches('[data-ap=broaden]')&&e.key==='ArrowUp'){
      search().focus();
    }else if(row){
      if(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10'||e.key==='Enter'||e.key===' ')open(row);
      else if(['ArrowDown','ArrowUp'].includes(e.key)){
        const rows=[...app.querySelectorAll('[data-ap-peer]')];
        const index=rows.indexOf(row)+(e.key==='ArrowDown'?1:-1);
        (index===-1?search():rows[index])?.focus();
      }else return;
    }else return;
    e.preventDefault();e.stopImmediatePropagation();
  },true);
  document.addEventListener('click',e=>{
    const row=e.target.closest('[data-ap-peer]'),cmd=e.target.closest('[data-ap]');
    if(row)open(row);
    else if(cmd)act(cmd.dataset.ap,cmd);
    else if(e.target.matches('.ap-layer'))close();
    else return;
    e.stopPropagation();
  },true);
  document.addEventListener('contextmenu',e=>{
    const row=e.target.closest('[data-ap-peer]');
    if(row){e.preventDefault();clearTimeout(hold);open(row)}
  });
  document.addEventListener('pointerdown',e=>{
    const row=e.target.closest('[data-ap-peer]');
    if(row&&e.pointerType!=='mouse'){
      clearTimeout(hold);
      hold=setTimeout(()=>{if(row.isConnected)open(row)},450);
    }
  });
  for(const name of ['pointerup','pointercancel','pointermove'])document.addEventListener(name,()=>clearTimeout(hold));
  new ResizeObserver(position).observe(app);
  /** Keep an observed peer in place when its saved name is changed or forgotten. */
  function setSaved(address,saved,name){
    const p=byAddress(address);
    if(!p)return;
    p.saved=saved;
    p.name=name;
    if(!saved&&feedback===address)clearFeedback();
  }
  window.WidePeers={prepare,rows,mount,banner,size,historyResults,setSaved,
    isSample:id=>Object.hasOwn(scenes,id),
    isServer:id=>!id.startsWith('peer-search-')||id==='peer-search-one'};
})();
