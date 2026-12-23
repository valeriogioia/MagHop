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
  let peers=A.create(),address='',page='connection',panel='',draft='',fromChat=false,offline=false;
  let result='',example='',scrollTop=0,press,consumeRelease=false;
  const visible=()=>!root.hidden;
  const selected=()=>peers.find(p=>p.addr===address);
  const byId=id=>peers.find(p=>p.id===id);
  const pose=()=>D.view().pose;
  const seated=()=>pose()==='Seated';
  const compact=()=>pose()==='Cover'||pose()==='Upright';
  const threadId=p=>p.id==='saved'?'maya':'peer-'+p.addr;
  const portrait=(p,n)=>p.name?D.avatar({name:p.name,id:threadId(p),tone:p.id==='new'?'lilac':'peach'},n):
    `<span class="duo-avatar" style="--av-size:${n}px" aria-hidden="true">${icon('user',n*.56)}</span>`;
  /** Open a sheet by immutable address. A stale selection survives removal from the visible list. */
  function choose(addr){
    address=addr;
    draft=selected().name;
    panel='choice';example=result='';draw();
  }
  /** An ordinary, pressed, selected or focused instance of the same peer button. */
  function peerRow(p){
    const status=p.blocked?'Blocked':p.saved?'In contacts':'';
    const spoken=[A.label(p),status,A.last(p),'Address ending in '+p.addr.slice(-4).split('').join(' ')].filter(Boolean).join(', ');
    const hint='Show actions';
    const repeated=peers.some(other=>other.addr!==p.addr&&other.heard<=30&&other.name.trim().toLowerCase()===p.name.trim().toLowerCase());
    const sub=[p.name&&!repeated?'':A.short(p),p.blocked?'Blocked':'',p.heard+' min ago'].filter(Boolean).join(' · ');
    const state=p.id==='new'&&example==='peer-pressed'?' dp-pressed':p.id==='new'&&example==='peer-focus'?' dp-focus':address===p.addr&&panel?' dp-current':'';
    return `<button type="button" class="dp-row${state}" data-peer="${p.id}" data-address="${p.addr}"
      aria-label="${esc(spoken)}" aria-description="${hint}" aria-haspopup="dialog" aria-keyshortcuts="Shift+F10">
      ${portrait(p,42)}<span class="dp-who"><b>${esc(A.label(p))}</b><small>${esc(sub)}</small></span>
      ${p.blocked?'<span class="dp-block">'+blocked+'</span>':p.saved?'<span class="dp-saved">'+saved+'</span>':''}${icon('right',18)}</button>`;
  }
  /** Reuse one list for the server and aggregate Connection view. */
  function source(){
    const server=page==='server',recent=peers.filter(p=>p.heard<=30);
    const back=pose()==='Cover'?'':button('back',icon('back',24)+(server?'Connection':'Chats'),'dp-back');
    const status=offline?'Disconnected':'Connected';
    const top=`<header>${back}<h1>${server?'Prometheus One':'Connection'}</h1>
      <p class="dp-status${offline?' dp-offline':''}"><i></i>${status}${server?' · 1.maghop.app:4242':''}</p></header>`;
    const link=server?'':button('server',icon('network')+'<span class="dp-who"><b>Prometheus One</b><small>1.maghop.app:4242</small></span>'+icon('right',18),'dp-server');
    const rows=`<section class="dp-list" aria-labelledby="dp-group"><h2 id="dp-group" tabindex="-1">Active peers · ${recent.length}</h2>
      <div class="dp-card">${recent.map(peerRow).join('')}</div>
      <p>Heard in the last 30 minutes. They may not be reachable now.</p></section>`;
    const extras=server?'':`<footer><p>Offline delivery · Automatic</p>${button('sync',icon('refresh',18)+'Check for messages','dp-back',offline?'disabled':'')}</footer>`;
    const savedHint=result?`<div class="dp-result"><span role="status">${esc(result)}</span>${button('message','Message')}</div>`:'';
    return `<section class="dp-source" ${compact()&&panel?'inert':''}>${top}${link}${rows}${extras}${savedHint}</section>`;
  }
  /** Keep address digits selectable. The copy button and its label are separate from Message. */
  function identity(p){
    const heading=panel==='review'?'Review contact':panel==='details'?'Contact details':panel==='confirm'?'Unblock '+A.label(p)+'?':A.label(p);
    const subtitle=p.blocked?'Blocked · '+A.last(p):A.last(p);
    const content=panel==='review'?
      `<label class="dp-entry" for="dp-name">Contact name<input id="dp-name" type="text" autocomplete="off" placeholder="Enter a name" value="${esc(draft)}"></label>`:'';
    const facts=`<div class="dp-id"><div class="dp-identity">${portrait(p,60)}<div>
      <h2 tabindex="-1" id="dp-title">${esc(heading)}</h2><p>${panel==='details'?esc(A.label(p))+' · ':''}${esc(subtitle)}</p></div></div>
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
  /** Across a fold, put the entire selector in one safe pane. */
  function draw(focus=''){
    const p=selected(),choice=panel&&p?identity(p):'';
    const sourceMarkup=source();
    if(seated()){
      root.innerHTML=`<div class="duo-upper">${choice||'<div class="dp-guide">'+icon('contacts',40)+'<h2>Active peers</h2><p>Choose someone below to see their address.</p></div>'}</div>
        <div class="duo-lower">${sourceMarkup}</div>`;
    }else{
      const aside=compact()&&!choice?'':`<div class="dp-layer">${choice||'<div class="dp-guide">'+icon('contacts',40)+'<h2>Active peers</h2><p>Choose a person to see their address.</p></div>'}</div>`;
      root.innerHTML=sourceMarkup+aside;
    }
    const sourceScroll=find('.dp-source');
    sourceScroll.scrollTop=scrollTop;
    sourceScroll.onscroll=()=>{scrollTop=sourceScroll.scrollTop};
    rail.innerHTML=pose()==='Cover'?button('back',icon('back',28),'','data-command="peer-back" aria-label="Back"'):'';
    if(panel==='review')focus='#dp-name';
    if(panel==='confirm')focus='.dp-buttons [data-peer-action=back]';
    const target=focus?find(focus):choice?find('#dp-title'):null;
    target?.focus({preventScroll:true});
  }
  /** Close the current step, preserving the original row or its section when the peer has left. */
  function back(){
    if(fromChat&&panel==='review')return D.select(D.state.contact);
    if(panel==='choice'){
      panel='';
      return draw(selected()?.heard<=30?'[data-address="'+address+'"]':'#dp-group');
    }
    if(panel){panel='choice';draw();return}
    if(page==='server'){page='connection';scrollTop=0;draw('[data-peer-action=server]');return}
    D.backToChats();
    document.querySelector('.duo-status')?.focus({preventScroll:true});
  }
  /** Reuse the saved conversation or start an empty one with no implied messages. */
  function message(){
    const p=selected();
    if(!p||p.blocked)return;
    const id=threadId(p);
    let chat=D.people.find(x=>x.id===id);
    if(!chat){chat={id,tone:p.id==='new'?'lilac':'peach',preview:'',time:'',unread:0};D.people.unshift(chat)}
    Object.assign(chat,{name:A.label(p),peer:p,offline,live:!offline&&Boolean(chat.live)});
    D.select(id);
  }
  function handle(action){
    const p=selected();
    switch(action){
      case 'back':return back();
      case 'server':page='server';scrollTop=0;panel=result=example='';return draw();
      case 'sync':D.backToChats();return D.sync();
      case 'copy':
        if(navigator.clipboard?.writeText)navigator.clipboard.writeText(p.addr).then(()=>D.toast('Address copied')).catch(()=>D.toast('Select the address to copy it.'));
        else D.toast('Select the address to copy it.');
        return;
      case 'add':draft=p.name;panel='review';break;
      case 'save':
        if(!draft.trim()||p.blocked)return;
        p.saved=true;p.name=draft.trim();
        panel='';result='Contact saved';
        for(const chat of D.people)if(chat.peer?.addr===address)chat.name=p.name;
        if(fromChat){D.select(D.state.contact);D.toast(result);return}
        return draw(p.heard<=30?'[data-address="'+address+'"]':'#dp-group');
      case 'details':panel='details';break;
      case 'message':return message();
      case 'unblock':panel='confirm';break;
      case 'confirm':p.blocked=false;panel='choice';D.toast('Contact unblocked');break;
    }
    draw();
  }
  function holdEnd(){clearTimeout(press?.timer);press=null}
  root.addEventListener('pointerdown',event=>{
    consumeRelease=false;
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
    if(e.target.matches('.dp-layer')&&panel&&compact())return back();
    const row=e.target.closest('[data-address]');
    if(row)return choose(row.dataset.address);
    const action=e.target.closest('[data-peer-action]')?.dataset.peerAction;
    if(action)handle(action);
  };
  root.oninput=e=>{
    if(e.target.id!=='dp-name')return;
    draft=e.target.value;
    find('[data-peer-action=save]').disabled=!draft.trim();
  };
  screen.addEventListener('keydown',e=>{
    if(!visible()||e.isComposing)return;
    const row=e.target.closest('[data-address]');
    find('.dp-focus')?.classList.remove('dp-focus');
    if(e.key==='Escape'){e.preventDefault();back()}
    if(e.key==='Enter'&&e.target.id==='dp-name'){e.preventDefault();handle('save')}
    if(row&&(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10')){e.preventDefault();choose(row.dataset.address)}
    if(row&&['ArrowUp','ArrowDown'].includes(e.key)){
      const rows=Array.from(root.querySelectorAll('[data-address]'));
      e.preventDefault();rows[rows.indexOf(row)+(e.key==='ArrowDown'?1:-1)]?.focus();
    }
    if(e.key==='Tab'&&panel&&compact()){
      const targets=find('.dp-choice').querySelectorAll('button:enabled,input');
      if(e.shiftKey&&(e.target===targets[0]||e.target.id==='dp-title')){e.preventDefault();targets[targets.length-1].focus()}
      else if(!e.shiftKey&&e.target===targets[targets.length-1]){e.preventDefault();targets[0].focus()}
    }
  });
  /** Keep selection, typed name and last observation intact while changing device position. */
  function fold(next){
    const id={Cover:'peer-server',Open:'peer-open',Seated:'peer-seated',Book:'book',Upright:'upright'}[next];
    D.show(id,true);
  }
  function begin(){
    D.dismiss(false);
    page='connection';panel=result=example=address='';scrollTop=0;fromChat=false;
    fold(pose());
  }
  function fromBanner(p){
    const index=peers.findIndex(x=>x.addr===p.addr);
    if(index>=0)peers[index]=p;
    address=p.addr;draft=p.name;fromChat=true;panel='review';result=example='';
    fold(pose());
  }
  function enter(id,keep){
    holdEnd();
    const active=keep||D.view().peer;
    root.hidden=!active;screen.toggleAttribute('data-peers',active);
    if(!active){root.replaceChildren();return false}
    D.pauseVoice();
    if(!keep){
      peers=A.create();fromChat=false;example=id;scrollTop=0;result='';
      page=id==='peer-open'||id==='peer-focus'?'connection':'server';
      offline=id==='peer-offline';
      const sample=byId(id.slice(5))||byId(id==='peer-review'?'unnamed':'new');
      address=sample.addr;draft=sample.name;
      if(offline)sample.heard=36;
      panel=id==='peer-review'?'review':['peer-server','peer-pressed','peer-focus'].includes(id)?'':'choice';
    }
    draw(example==='peer-focus'?'[data-peer=new]':'');
    return true;
  }
  D.peers={enter,begin,visible,fold,back,fromBanner,disconnected:()=>offline};
})();
