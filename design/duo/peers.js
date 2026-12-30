/* Active peers · local design examples. Only the address identifies the chosen peer. */
(() => {
  const D=Duo, A=ActivePeers, {icon,esc}=D;
  const root=document.querySelector('#duo-peers'),screen=document.querySelector('#duo-screen');
  const rail=document.querySelector('#duo-rail');
  const find=s=>root.querySelector(s);
  const badgeSvg=path=>'<svg width="20" height="20" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"><path d="'+path+'"/></svg>';
  const saved=badgeSvg('M14 7.5a4 4 0 1 1-8 0 4 4 0 0 1 8 0M2 20c0-7 11-9 14-4M15 10l2.5 2.5L22 7.5');
  const blocked=badgeSvg('M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0M5 5l14 14');
  const button=(act,body,style='',attrs='')=>`<button type="button" class="${style}" data-peer-action="${act}" ${attrs}>${body}</button>`;
  let combined=false;
  let peers=A.create(),address='',page='connection',panel='',draft='',fromChat=false,offline=false;
  let result='',example='',scrollTop=0,press,consumeRelease=false;
  const visible=()=>!root.hidden;
  const selected=()=>peers.find(p=>p.addr===address)||pinned;
  const byId=id=>peers.find(p=>p.id===id);
  const pose=()=>D.view().pose;
  const seated=()=>pose()==='Seated';
  const compact=()=>pose()==='Cover'||pose()==='Upright';
  const threadId=p=>p.id==='saved'?'maya':'peer-'+p.addr;
  const portrait=(p,n)=>p.name?D.avatar({name:p.name,id:threadId(p),addr:p.addr},n):
    `<span class="duo-avatar" ${AvatarTone.attrs(p.addr)} style="--av-size:${n}px" aria-hidden="true">${icon('user',n*.56)}</span>`;
  /** Open a sheet by immutable address. A stale selection survives removal from the visible list. */
  function choose(addr){
    address=addr;
    pinned=peers.find(p=>p.addr===addr);
    if(!pinned)return;
    if(editing)resultsTop=find('#dp-results').scrollTop;
    draft=selected().name;
    panel='choice';example=result='';draw();
  }
  /** Show only the note in the row. Its source belongs in the expanded view. */
  const statusLine=note=>note?`<small class="dp-personal"><bdi dir="auto">${esc(note.text)}</bdi></small>`:'';
  /** An ordinary, pressed, selected or focused instance of the same peer button. */
  function peerRow(p){
    const status=p.blocked?'Blocked':p.saved?'In contacts':'';
    const hint='Show actions';
    const repeated=S.ambiguous(recent(),p);
    const announced=S.matchedAlias(p,query)?'Announced as '+p.announcedName:'';
    const note=A.personal(p);
    const spoken=[A.label(p),note?.spoken,announced,status,A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
    const time=p.heard?p.heard+' min ago':'Just now';
    const sub=[p.name&&!repeated?'':A.short(p),p.blocked?'Blocked':'',note?'':time].filter(Boolean).join(' · ');
    const name='<b dir="auto">'+esc(A.label(p))+'</b>';
    const heading=note?'<span class="dp-name">'+name+'<small>'+time+'</small></span>':name;
    const state=p.id==='new'&&example==='peer-pressed'?' dp-pressed':p.id==='new'&&example==='peer-focus'?' dp-focus':address===p.addr&&panel?' dp-current':'';
    return `<button type="button" class="dp-row${state}" data-peer="${p.id}" data-address="${p.addr}"
      aria-label="${esc(spoken)}" aria-description="${hint}" aria-haspopup="dialog" aria-keyshortcuts="Shift+F10">
      ${portrait(p,42)}<span class="dp-who">${heading}${statusLine(note)}${announced?'<small>'+esc(announced)+'</small>':''}${sub?'<small>'+esc(sub)+'</small>':''}</span>
      ${p.blocked?'<span class="dp-block">'+blocked+'</span>':p.saved?'<span class="dp-saved">'+saved+'</span>':''}${icon('right',18)}</button>`;
  }
  // A local filter, distinct from the broader New chat history.
  const S=PeerSearch;
  const revoked=new Set();
  let query='',editing=false,resultsTop=0,searchExample='',pinned=null;
  const recent=()=>offline?[]:S.scope(combined?D.radio.scope(peers,page):peers);
  const filtered=()=>S.filter(recent(),query);
  const showKeys=()=>editing&&!panel&&(compact()||seated());
  function searchField(){
    return `<div class="dp-search"><div class="duo-list-search">
      ${icon('search',20)}<input id="dp-search" type="search" autocorrect="off" autocomplete="off" autocapitalize="off" spellcheck="false"
        aria-label="Search active peers" aria-keyshortcuts="Meta+f" aria-controls="dp-results" enterkeyhint="done" placeholder="Name or address" value="${esc(query)}">
      ${button('clear',icon('close',17),'dp-clear','aria-label="Clear search"'+(query?'':' hidden'))}</div>
      ${button('done','Done','dp-done')}</div>`;
  }
  function resultBody(all,matches){
    if(offline)return '<div class="dp-empty">'+icon('network',27)+'<b>Disconnected</b><p>Reconnect to see active peers.</p></div>';
    if(!all.length)return '<div class="dp-empty">'+icon('contacts',27)+'<b>No active peers</b><p>People will appear here as you hear from them.</p></div>';
    if(matches.length)return `<div class="dp-card">${matches.map(peerRow).join('')}</div>
      <p>These people may not be reachable now.</p>`;
    const complete=S.complete(query);
    return `<div class="dp-empty">${icon('search',27)}<b>No matching peers</b>
      <p>${complete?'This address isn’t in the active list.':'Try a different name or address.'}</p>
      ${button('wider',complete?'Review in New chat':'Search in New chat','dp-wider')}</div>`;
  }
  /** Reuse one list for the server and aggregate Connection view. */
  function source(separate){
    const server=page==='server',all=recent(),matches=filtered();
    const back=pose()==='Cover'?'':button('back',icon('back',24)+(server?'Connection':'Chats'),'dp-back');
    const status=offline?'Disconnected':'Connected';
    const top=`<header>${back}<h1>${server?'Prometheus One':'Connection'}</h1>
      <p class="dp-status${offline?' dp-offline':''}"><i></i>${status}${server?' · 1.maghop.app:4242':''}</p></header>`;
    const link=server?'':button('server',icon('network')+'<span class="dp-who"><b>Prometheus One</b><small>1.maghop.app:4242</small></span>'+icon('right',18),'dp-server');
    const rows=`<section class="dp-list" aria-labelledby="dp-group">
      ${all.length||editing||query?searchField():''}
      <div class="dp-heading"><h2 id="dp-group" tabindex="-1">${S.heading(matches.length,all.length,query)}</h2><span>Last 30 min</span></div>
      <span class="dt-notice" id="dp-live" role="status" aria-atomic="true"></span>
      <div id="dp-results">${resultBody(all,matches)}</div></section>`;
    const summary=combined&&!server?D.radio.summary(top):'';
    const intro=summary?(separate?'':summary):top+link;
    const extras=server||summary?'':`<footer><p>Offline delivery · Automatic</p>${button('sync',icon('refresh',18)+'Check for messages','dp-back',offline?'disabled':'')}</footer>`;
    const savedHint=result?`<div class="dp-result"><span role="status">${esc(result)}</span>${button('message','Message')}</div>`:'';
    const content=`<section class="dp-source" ${compact()&&panel?'inert':''}>${intro}${rows}${extras}${savedHint}</section>`;
    return {content,summary};
  }
  function guidance(){
    if(!recent().length)return 'You can still find people you heard earlier in New chat.';
    return filtered().length?'Choose a person to check their address.':'New chat can also find people you heard earlier.';
  }
  /** Only the rows change while typing. The input, selection and keyboard stay mounted. */
  function refresh(typed=false){
    const all=recent(),matches=filtered(),list=find('#dp-results');
    const focused=document.activeElement.closest('[data-address]')?.dataset.address;
    const anchor=[...list.querySelectorAll('[data-address]')].find(row=>row.offsetTop+row.offsetHeight>list.scrollTop);
    const top=anchor?anchor.offsetTop-list.scrollTop:0;
    find('#dp-group').textContent=S.heading(matches.length,all.length,query);
    list.innerHTML=resultBody(all,matches);
    const guide=find('.dp-guide p');
    if(guide)guide.textContent=guidance();
    const clear=find('[data-peer-action=clear]');
    if(clear)clear.hidden=!query;
    if(typed){
      list.scrollTop=resultsTop=0;
      S.announce(find('#dp-live'),matches.length,all.length);
    }else{
      const current=id=>[...list.querySelectorAll('[data-address]')].find(row=>row.dataset.address===id);
      const restored=anchor&&current(anchor.dataset.address);
      if(restored)list.scrollTop=restored.offsetTop-top;
      if(focused)(current(focused)||find('#dp-search')||find('#dp-group')).focus({preventScroll:true});
    }
  }
  function editingLayout(){
    root.classList.toggle('dp-editing',editing);
    root.classList.toggle('dp-typing',showKeys());
    const host=find('.dt-keys');
    if(showKeys()&&host&&!host.childElementCount)D.keyboard.draw(host);
  }
  function startSearch(){
    if(editing||panel)return;
    scrollTop=find('.dp-source').scrollTop;
    editing=true;
    editingLayout();
    find('.dp-source').scrollTop=0;
    find('#dp-results').scrollTop=resultsTop;
  }
  function endSearch(){
    editing=false;
    const field=find('#dp-search');
    field?.blur();
    editingLayout();
    const source=find('.dp-source');
    if(!query&&!recent().length)return draw('#dp-group');
    find('#dp-group').focus({preventScroll:true});
    source.scrollTop=scrollTop;
    if(query&&field)field.scrollIntoView({block:'nearest'});
  }
  function clearSearch(){
    const field=find('#dp-search');
    field.value=query='';
    field.focus({preventScroll:true});
    refresh(true);
  }
  /** New chat expands the scope only after a tap. Opening a chat remains a separate action. */
  function wider(){
    const sheet=document.querySelector('#duo-sheet');
    D.present('New chat',`<label class="duo-list-search">${icon('search',20)}
      <input type="search" value="${esc(query)}" aria-label="Search in New chat" placeholder="Name or address"></label>
      <div class="dp-history"></div>`);
    const field=sheet.querySelector('input'),body=sheet.querySelector('.dp-history');
    const history=[...new Map([S.earlier(),...peers].map(p=>[p.addr,p])).values()];
    function update(){
      const hits=S.match(history,field.value);
      const addr=S.complete(field.value);
      if(hits.length){
        body.innerHTML='<p>Everyone you’ve heard</p>'+hits.map(p=>`<button data-history="${p.addr}">${portrait(p,38)}
          <span class="dp-who"><b>${esc(A.label(p))}</b>${statusLine(A.personal(p))}<small>${A.short(p)}${p.blocked?' · Blocked':''}</small></span>${icon('right',18)}</button>`).join('');
      }else if(addr){
        body.innerHTML=`<p>Check the LXMF address before you start a chat.</p><code>${addr}</code>
          <button data-open="${addr}">${icon('chat')}Open chat</button>`;
      }else body.innerHTML='<p>No matches in New chat.</p>';
    }
    field.oninput=update;
    update();
    body.onclick=e=>{
      const row=e.target.closest('button');
      if(!row)return;
      const addr=row.dataset.history||row.dataset.open;
      const candidate=history.find(p=>p.addr===addr)||{id:'address',addr,name:'',heard:Infinity};
      D.dismiss(false);
      if(row.dataset.open){address=addr;pinned=candidate;return message()}
      if(!peers.some(p=>p.addr===addr))peers.push(candidate);
      choose(addr);
    };
  }
  /** Keep address digits selectable. The copy button and its label are separate from Message. */
  function identity(p){
    const heading=panel==='review'?'Review contact':panel==='details'?'Contact details':panel==='confirm'?'Unblock '+A.label(p)+'?':A.label(p);
    const subtitle=!Number.isFinite(p.heard)?'Not heard yet':p.blocked?'Blocked · '+A.last(p):A.last(p);
    const personal=panel==='choice'||panel==='details'?A.personal(p):null;
    const source=personal?(personal.source==='public'?'Public':'Shared privately')+' · ':'';
    const fullNote=personal?'<bdi class="dp-full-note" dir="auto">'+esc(personal.text)+'</bdi>':'';
    const name=panel==='details'?esc(A.label(p)):'';
    const content=panel==='review'?
      `<label class="dp-entry" for="dp-name">Contact name<input id="dp-name" type="text" autocomplete="off" placeholder="Enter a name" value="${esc(draft)}"></label>`:'';
    const facts=`<div class="dp-id"><div class="dp-identity">${portrait(p,60)}<div>
      <h2 tabindex="-1" id="dp-title">${esc(heading)}</h2>
      ${personal&&name?'<b>'+name+'</b>':''}${fullNote}<p>${!personal&&name?name+' · ':''}${source}${esc(subtitle)}</p></div></div>
      <div class="dp-address"><div><span>LXMF address</span><code dir="ltr" aria-label="${p.addr.match(/.{4}/g).join(' ')}">${p.addr}</code></div>
      ${button('copy',icon('copy',19),'dp-copy','aria-label="Copy LXMF address"')}</div></div>`;
    const note=panel==='review'?A.privacy:panel==='confirm'?'You’ll be able to exchange messages and calls again.':
      p.blocked?'Unblock this person to exchange messages and calls.':A.notice;
    const message=button('message',icon('chat',21)+'Message','dp-primary');
    const actions=panel==='review'?button('save','Save contact','dp-primary',draft.trim()?'':'disabled')+button('back','Cancel','dp-secondary'):
      panel==='confirm'?button('back','Cancel','dp-primary')+button('confirm','Unblock','dp-secondary'):
      p.blocked?button('unblock','Unblock…','dp-secondary'):
      message+(panel==='details'?'':p.saved?button('details','Contact details','dp-secondary'):button('add','Add contact','dp-secondary'));
    const close=button('back',icon(panel==='choice'?'close':'back',20),'dp-close','aria-label="'+(panel==='choice'?'Close':'Back')+'"');
    return `<section class="dp-choice" role="${panel==='confirm'?'alertdialog':'dialog'}" aria-labelledby="dp-title" ${compact()?'aria-modal="true"':''}>
      ${close}${facts}${content}<p>${esc(note)}</p>
      ${offline&&panel==='choice'&&!p.blocked?'<p class="dp-wait">'+icon('clock',17)+'Messages will wait for a connection.</p>':''}
      <div class="dp-buttons">${actions}</div></section>`;
  }
  /** A folded screen keeps the source in one safe region and the keyboard in the other. */
  function draw(focus=''){
    const p=selected(),choice=panel&&p?identity(p):'';
    const separate=combined&&page==='connection'&&!compact();
    root.classList.toggle('dr-wide',separate);
    root.setAttribute('aria-label',combined&&page==='connection'?'Connection':'Active peers');
    const {content:sourceMarkup,summary}=source(separate);
    const guide=`<div class="dp-guide">${icon('contacts',40)}<h2>Peer details</h2><p>${guidance()}</p></div>`;
    const keys='<div class="dt-keys" role="group" aria-label="Onscreen keyboard"></div>';
    if(seated()){
      root.innerHTML=`<div class="duo-upper">${choice||summary||guide}</div>
        <div class="duo-lower">${sourceMarkup}</div>${keys}`;
    }else if(separate){
      root.innerHTML=`<div class="dp-layer">${choice||summary}</div>`+sourceMarkup;
    }else{
      const aside=compact()&&!choice?'':`<div class="dp-layer">${choice||guide}</div>`;
      root.innerHTML=sourceMarkup+aside+(compact()?keys:'');
    }
    editingLayout();
    const sourceScroll=find('.dp-source'),matches=find('#dp-results');
    sourceScroll.scrollTop=editing?0:scrollTop;
    matches.scrollTop=resultsTop;
    sourceScroll.onscroll=()=>{if(!editing)scrollTop=sourceScroll.scrollTop};
    matches.onscroll=()=>{if(editing)resultsTop=matches.scrollTop};
    rail.innerHTML=pose()==='Cover'?button('back',icon('back',28),'','data-command="peer-back" aria-label="Back"'):'';
    if(panel==='review')focus='#dp-name';
    if(panel==='confirm')focus='.dp-buttons [data-peer-action=back]';
    const target=focus?find(focus):choice?find('#dp-title'):editing?find('#dp-search'):null;
    target?.focus({preventScroll:true});
  }
  /** Close the current step, preserving the original row or its section when the peer has left. */
  function back(){
    if(fromChat&&panel==='review')return D.select(D.state.contact);
    if(panel==='choice'){
      panel='';
      return draw(filtered().some(p=>p.addr===address)?'[data-address="'+address+'"]':editing?'#dp-search':'#dp-group');
    }
    if(panel){panel='choice';draw();return}
    if(query)return clearSearch();
    if(editing)return endSearch();
    if(page==='server'){page='connection';scrollTop=resultsTop=0;draw(combined?'[data-peer-action=tcp]':'[data-peer-action=server]');return}
    D.backToChats();
    document.querySelector('.duo-status')?.focus({preventScroll:true});
  }
  /** Reuse the saved conversation or start an empty one with no implied messages. */
  function message(){
    const p=selected();
    if(!p||p.blocked)return;
    const id=threadId(p);
    let chat=D.people.find(x=>x.id===id);
    if(!chat){chat={id,addr:p.addr,preview:'',time:'',unread:0};D.people.unshift(chat)}
    Object.assign(chat,{name:A.label(p),peer:p,offline,live:!offline&&Boolean(chat.live)});
    D.select(id);
  }
  function handle(action){
    const p=selected();
    switch(action){
      case 'tcp':case 'radio':case 'relay':
        return D.radio.open(action,()=>handle('server'),()=>handle('sync'),focus=>{
          if(visible()&&combined&&!panel&&page==='connection')draw(editing?'#dp-search':focus);
        });
      case 'back':return back();
      case 'server':page='server';scrollTop=resultsTop=0;editing=false;panel=query=result=example='';return draw();
      case 'clear':return clearSearch();
      case 'done':return endSearch();
      case 'wider':return wider();
      case 'sync':D.backToChats();return D.sync();
      case 'copy':
        if(navigator.clipboard?.writeText)navigator.clipboard.writeText(p.addr).then(()=>D.toast('Address copied')).catch(()=>D.toast('Select the address to copy it.'));
        else D.toast('Select the address to copy it.');
        return;
      case 'add':draft=p.name;panel='review';break;
      case 'save':
        if(!draft.trim()||p.blocked)return;
        p.announcedName??=p.name;p.saved=true;p.name=draft.trim();
        D.directory.record(p);
        panel='';result='Contact saved';
        for(const chat of D.people)if(chat.peer?.addr===address)chat.name=p.name;
        if(fromChat){D.select(D.state.contact);D.toast(result);return}
        return draw(filtered().some(x=>x.addr===p.addr)?'[data-address="'+address+'"]':'#dp-group');
      case 'details':
        if(D.directory.saved(p.addr))return D.directory.openDetails(D.directory.saved(p.addr),false);
        panel='details';break;
      case 'message':return message();
      case 'unblock':panel='confirm';break;
      case 'confirm':revoked.add(p.addr);p.statusRevoked=true;p.blocked=false;panel='choice';D.toast('Contact unblocked');break;
    }
    draw();
  }
  function holdEnd(){clearTimeout(press?.timer);press=null}
  root.addEventListener('pointerdown',event=>{
    consumeRelease=false;
    if(event.target.closest('[data-key]'))event.preventDefault();
    const row=event.target.closest('[data-address]');
    if(!row||event.button!==0)return;
    holdEnd();
    press={x:event.clientX,y:event.clientY,timer:setTimeout(()=>{
      // Keep the release on this stable container after replacing the pressed row.
      holdEnd();consumeRelease=true;
      try{root.setPointerCapture(event.pointerId)}catch{}
      choose(row.dataset.address);
    },500)};
  });
  root.addEventListener('pointermove',event=>{if(press&&Math.hypot(event.clientX-press.x,event.clientY-press.y)>8)holdEnd()});
  for(const name of ['pointerup','pointercancel','pointerleave'])root.addEventListener(name,holdEnd);
  root.oncontextmenu=e=>{
    const row=e.target.closest('[data-address]');
    if(row){e.preventDefault();holdEnd();consumeRelease=true;choose(row.dataset.address)}
  };
  root.onclick=e=>{
    if(consumeRelease&&e.detail){consumeRelease=false;e.preventDefault();return}
    const key=e.target.closest('[data-key]')?.dataset.key;
    if(key)return D.keyboard.press(key,find('#dp-search'),find('.dt-keys'),endSearch);
    if(e.target.matches('.dp-layer')&&panel&&compact())return back();
    const row=e.target.closest('[data-address]');
    if(row)return choose(row.dataset.address);
    const action=e.target.closest('[data-peer-action]')?.dataset.peerAction;
    if(action)handle(action);
  };
  root.addEventListener('focusin',e=>{if(e.target.id==='dp-search')startSearch()});
  root.oninput=e=>{
    if(e.target.id==='dp-search'){
      query=e.target.value;
      refresh(true);
      return;
    }
    if(e.target.id!=='dp-name')return;
    draft=e.target.value;
    find('[data-peer-action=save]').disabled=!draft.trim();
  };
  document.addEventListener('keydown',e=>{
    if(!visible()||root.inert||panel||e.isComposing)return;
    const field=find('#dp-search');
    if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'&&field){
      e.preventDefault();field.focus({preventScroll:true});
    }
  });
  screen.addEventListener('keydown',e=>{
    if(!visible()||e.isComposing||root.inert)return;
    if(e.target.id==='dp-search'&&e.key==='ArrowDown'){e.preventDefault();find('.dp-row')?.focus();return}
    if(e.target.id==='dp-search'&&e.key==='Enter'){e.preventDefault();return endSearch()}
    const row=e.target.closest('[data-address]');
    find('.dp-focus')?.classList.remove('dp-focus');
    if(e.key==='Escape'){e.preventDefault();back()}
    if(e.key==='Enter'&&e.target.id==='dp-name'){e.preventDefault();handle('save')}
    if(row&&(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10')){e.preventDefault();choose(row.dataset.address)}
    if(row&&['ArrowUp','ArrowDown'].includes(e.key)){
      const rows=Array.from(root.querySelectorAll('[data-address]'));
      e.preventDefault();
      const next=rows.indexOf(row)+(e.key==='ArrowDown'?1:-1);
      (next<0?find('#dp-search'):rows[next])?.focus();
    }
    if(e.key==='Tab'&&panel&&compact()){
      const targets=find('.dp-choice').querySelectorAll('button:enabled,input');
      if(e.shiftKey&&(e.target===targets[0]||e.target.id==='dp-title')){e.preventDefault();targets[targets.length-1].focus()}
      else if(!e.shiftKey&&e.target===targets[targets.length-1]){e.preventDefault();targets[0].focus()}
    }
  });
  /** Keep selection, typed name and last observation intact while changing device position. */
  function fold(next){
    if(combined)return D.show(D.radio.scene(next),true);
    const id={Cover:'peer-server',Open:'peer-open',Seated:'peer-seated',Book:'book',Upright:'upright'}[next];
    const exampleId=searchExample&&['Cover','Open','Seated'].includes(next)?'peer-search-'+next.toLowerCase()+'-'+searchExample:id;
    D.show(exampleId,true);
  }
  function begin(){
    D.dismiss(false);
    combined=!offline;
    page='connection';panel=result=example=address=query=searchExample='';scrollTop=resultsTop=0;fromChat=editing=false;
    pinned=null;
    fold(pose());
  }
  function fromBanner(p){
    combined=false;
    const index=peers.findIndex(x=>x.addr===p.addr);
    if(index>=0)peers[index]=p;
    else peers.push(p);
    pinned=p;editing=false;query=searchExample='';
    address=p.addr;draft=p.name;fromChat=true;panel='review';result=example='';
    fold(pose());
  }
  function enter(id,keep){
    holdEnd();
    const active=keep||D.view().peer||D.view().radio;
    root.hidden=!active;screen.toggleAttribute('data-peers',active);
    if(!active){root.replaceChildren();return false}
    D.pauseVoice();
    if(!keep){
      revoked.clear();
      searchExample=id.startsWith('peer-search-')?id.split('-').pop():'';
      query=searchExample?S.query(searchExample):'';
      editing=!!query;
      peers=searchExample?S.create():A.create();
      fromChat=false;example=id;scrollTop=resultsTop=0;result='';pinned=null;
      offline=id==='peer-offline'||searchExample==='offline';
      combined=D.view().radio;
      if(combined){
        D.radio.reset(id);
        page='connection';
        panel=address=draft='';
      }else if(searchExample){
        page=searchExample==='one'?'server':'connection';
        panel=address=draft='';
        if(searchExample==='zero'||offline)peers=[];
      }else{
        page=id==='peer-open'||id==='peer-focus'?'connection':'server';
        const sample=byId(id.slice(5))||byId(id==='peer-review'?'unnamed':'new');
        address=sample.addr;draft=sample.name;
        if(offline)sample.heard=36;
        panel=id==='peer-review'?'review':['peer-server','peer-pressed','peer-focus'].includes(id)?'':'choice';
      }
    }
    draw(example==='peer-focus'?'[data-peer=new]':'');
    return true;
  }
  document.addEventListener('peer-search-update',event=>{
    if(!visible()||!Array.isArray(event.detail?.rows))return;
    const hadField=!!find('#dp-search');
    for(const p of event.detail.rows)if(p.blocked||p.statusRevoked)revoked.add(p.addr);
    peers=event.detail.rows.map(p=>revoked.has(p.addr)?{...p,statusRevoked:true}:p);
    // Keep the latest accepted state if an open sheet subsequently outlives its row.
    if(panel){
      pinned=selected();
      if(pinned?.blocked&&['review','details'].includes(panel)||!pinned?.blocked&&panel==='confirm')panel='choice';
    }
    if(typeof event.detail.offline==='boolean'&&offline!==event.detail.offline){
      offline=event.detail.offline;
      const status=find('.dp-status');
      if(!status)return draw();
      status.classList.toggle('dp-offline',offline);
      status.innerHTML='<i></i>'+(offline?'Disconnected':'Connected')+(page==='server'?' · 1.maghop.app:4242':'');
      const sync=find('[data-peer-action=sync]');
      if(sync)sync.disabled=offline;
    }
    if(!editing&&hadField!==!!(recent().length||query))return draw();
    if(panel&&selected()){
      // Refresh actions by address without replacing the filter or keyboard.
      const current=find('.dp-choice');
      if(current&&(panel==='choice'||panel==='details')){
        const action=current.contains(document.activeElement)?document.activeElement.dataset.peerAction:null;
        const focused=current.contains(document.activeElement);
        const top=current.scrollTop;
        current.outerHTML=identity(selected());
        find('.dp-choice').scrollTop=top;
        if(focused)(find('.dp-choice [data-peer-action="'+action+'"]')||find('#dp-title')).focus({preventScroll:true});
      }
    }
    refresh();
  });
  function unsave(addr){
    for(const p of peers)if(p.addr===addr){
      p.saved=false;
      if(p.announcedName!==undefined)p.name=p.announcedName;
    }
  }
  D.peers={unsave,enter,begin,visible,fold,back,fromBanner,goOffline:()=>{offline=true},disconnected:()=>offline};
})();
