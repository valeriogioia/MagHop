/* Active peers · shared iPad and Mac design fixtures. */
(() => {
  const pad=!!window.PadScenes;
  const catalog=window.PadScenes||window.MacScenes;
  const scenes={
    'peer-server':['Active peers on a server','Select a row on the server or Connection to see who announced. An announce does not establish a live link.'],
    'peer-pressed':['Active peer · pressed','Highlight the whole row while pressed. A hold or secondary click opens the same actions.'],
    'peer-focused':['Active peer · focused','Use Tab or the arrow keys to reach a peer. Return, Space or Shift+F10 opens the same choice.'],
    'peer-new':['A new peer','Check the full LXMF address before choosing Message or Add contact. A name and photo are unverified.'],
    'peer-saved':['A saved contact','The person with a checkmark is saved on this device. Choose Message or Contact details.'],
    'peer-blocked':['A blocked peer','No messaging or adding is available while blocked. Unblock… asks for confirmation.'],
    'peer-unblock':['Confirm unblock','Cancel keeps the block. Unblock returns to the same person without opening a chat.'],
    'peer-unnamed':['A peer without a name','Use the address to distinguish unnamed people. Add contact requires a local name.'],
    'peer-review':['Review contact','Enter a name and confirm the full address. Saving returns to the same list.'],
    'peer-added':['Contact saved','Stay on the server. Message opens the saved destination. The confirmation stays visible in this example.'],
    'peer-stale':['Peer after disconnection','An open choice survives removal from the live list. Message queues a draft when sent. Adding a contact works offline.']
  };
  Object.assign(catalog.Network,scenes);
  if(!document.getElementById('app'))return;

  const A=ActivePeers, esc=t=>M.esc(t);
  const byAddress=address=>peers.find(p=>p.addr===address);
  const rowFor=address=>document.querySelector('[data-ap-address="'+address+'"]');
  const app=document.getElementById('app');
  let peers=A.create(), selection, view, demo, feedback, timer, hold, source, draft='', stale=false;
  const checked='<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.9" aria-hidden="true"><circle cx="9" cy="7" r="3.6"/><path d="M2 20c0-8.5 14-8.5 14 0m-1-9 2.5 2.5L22 9"/></svg>';
  const badge=p=>p.blocked?M.icon('ban',16)+'Blocked':p.saved?checked+'In contacts':'';
  const face=(p,n)=>M.avatar(p.name||'?',n,false,p.addr);
  const command=(id,title,cls='')=>'<button type="button" class="ap-command '+cls+'" data-ap="'+id+'">'+title+'</button>';
  const speak=p=>[A.label(p),p.blocked?'Blocked':p.saved?'In contacts':'',A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');

  /** Gallery states use fixed board IDs. All user actions resolve the full address. */
  function prepare(id){
    if(stale)M.state.connected=true;
    stale=id==='peer-stale';
    clearTimeout(timer);
    demo=id;selection=feedback=source=null;view='';draft='';
    if(!scenes[id]&&!['connection','server-order'].includes(id))return;
    peers=A.create();
    M.state.connected=!stale;
    if(id==='peer-added'){peers[0].saved=true;feedback=peers[0].addr;return}
    const selected={'peer-new':0,'peer-saved':1,'peer-blocked':2,'peer-unblock':2,'peer-unnamed':3,'peer-review':3,'peer-stale':0}[id];
    if(selected===undefined)return;
    const p=peers[selected];
    if(stale)p.heard=36;
    selection=p.addr;
    view=id==='peer-review'?'review':id==='peer-unblock'?'confirm':'choice';
  }

  /** Render the same full-width targets on both screens. */
  function rows(){
    const recent=peers.filter(p=>p.heard<=30);
    return '<div class="net-label ap-title" id="ap-title" role="heading" aria-level="3" tabindex="-1">Active peers · '+recent.length+'<span>Last 30 min</span></div>'+
      '<div class="net-stack ap-rows" role="group" aria-labelledby="ap-title">'+recent.map(p=>{
        const ambiguous=!p.name||recent.some(other=>other.addr!==p.addr&&A.label(other)===A.label(p));
        const state=p.id==='new'&&demo==='peer-pressed'?' ap-pressed':p.id==='new'&&demo==='peer-focused'?' ap-focused':'';
        return '<button class="net-row ap-row'+state+'" data-ap-peer="'+p.id+'" data-ap-address="'+p.addr+'" aria-label="'+esc(speak(p))+'" aria-description="Show actions" aria-haspopup="dialog" aria-expanded="false">'+
          face(p,pad?34:30)+'<span class="net-meta"><strong dir="auto">'+esc(A.label(p))+'</strong>'+
          (ambiguous?'<small class="ap-short">'+A.short(p)+'</small>':'')+'</span>'+
          (p.blocked||p.saved?'<span class="ap-tag">'+badge(p)+'</span>':'')+
          '<span class="net-aside net-muted">'+p.heard+' min ago</span><span class="net-tip">'+M.icon('chevron',13)+'</span></button>';
      }).join('')+'</div>';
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
    const heading='<div class="ap-hero">'+face(p,pad?62:54)+'<h2 id="ap-person" dir="auto">'+title+'</h2>'+
      (review?'<p>'+label+' · '+A.last(p)+'</p>':confirm?'':'<p>'+A.last(p)+'</p>')+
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
    return '<section class="ap-pop" role="'+(confirm?'alertdialog':'dialog')+'" aria-modal="true" aria-labelledby="ap-person" aria-describedby="ap-summary">'+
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
    const p=byAddress(selection);
    app.querySelector('.ap-notice')?.remove();
    app.querySelector('.ap-layer')?.remove();
    const panel=app.querySelector('.net-window'),parent=panel||app.querySelector('.mac-window,.mh-window');
    if(!parent||!panel&&!source)return;
    if(feedback&&panel){
      panel.querySelector('.net-header').insertAdjacentHTML('beforeend','<div class="ap-notice"><div class="ap-toast"><span role="status">Contact saved</span>'+command('message','Message')+'</div></div>');
    }
    if(!p||!view||!panel&&!source?.matches('[data-ap="chat-add"]'))return;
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
    const host=app.querySelector('.net-window')||app.querySelector('.mac-window,.mh-window');
    if(host)host.inert=false;
    row?.setAttribute('aria-expanded','false');
    view='';selection=source=null;
    if(target?.matches('h2'))target.tabIndex=-1;
    target?.focus({preventScroll:true});
  }

  /** Restore focus to the saved destination and leave the underlying settings window open. */
  function save(p){
    if(!draft.trim())return;
    p.name=draft.trim();p.saved=true;
    M.savePeer(p);
    const body=app.querySelector('.net-body'),offset=body?.scrollTop;
    close();feedback=p.addr;M.render();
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
      p.blocked=false;view='choice';M.render();
      app.querySelector('.net-body').scrollTop=offset;position();return;
    }
    if(p.blocked)return;
    if(id==='message'||id==='details'&&p.saved){
      close();clearFeedback();M.openPeer(p,id==='details');
    }
  }

  /** Preserve edits across a resized window. A whitespace-only name cannot be saved. */
  document.addEventListener('input',e=>{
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
    }else if(row){
      if(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10'||e.key==='Enter'||e.key===' ')open(row);
      else if(['ArrowDown','ArrowUp'].includes(e.key)){
        const rows=[...app.querySelectorAll('[data-ap-peer]')];
        rows[rows.indexOf(row)+(e.key==='ArrowDown'?1:-1)]?.focus();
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
  window.WidePeers={prepare,rows,mount,banner,isSample:id=>Object.hasOwn(scenes,id)};
})();
