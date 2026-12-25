/* Local sample chats. Keep this panel mounted when the device changes shape. */
(() => {
  const {icon, esc} = Duo;
  const person = (id,name,preview,time,tone,unread=0) => ({id,name,preview,time,tone,unread,live:id==='maya'});
  Duo.people = [
    person('maya','Maya Chen','Voice note','09:42','sky'),
    person('luca','Luca Rossi','See you by the lake.','09:31','peach',2),
    person('noor','Noor Ali','Sounds good!','09:16','lilac'),
    person('eli','Eli Brooks','Trail map.pdf','08:54','sky'),
    person('sofia','Sofia García','Have a great trip!','Yesterday','peach'),
    person('kai','Kai Nakamura','I’ll bring coffee','Yesterday','mint'),
    person('ava','Ava Patel','I saved you a seat.','Yesterday','rose',1),
    person('ren','Ren Tanaka','See you Saturday!','Monday','mint'),
    person('alex','Alex Silva','Which platform?','Sunday','lilac'),
    person('ines','Inés Costa','On my way.','Friday','peach')
  ];
  Duo.avatar = (p,size=50) => {
    const initials = p.name.trim().split(/\s+/).slice(0,2).map(s=>Array.from(s)[0]).join('').toUpperCase();
    const photo = p.id==='maya'||p.id==='luca';
    const portrait = photo?'<img alt="" src="ipad/shared/portrait.jpg" style="object-position:'+(p.id==='maya'?'left':'right')+' center">':esc(initials);
    return '<span class="duo-avatar" aria-hidden="true" data-tone="'+(p.tone||'sky')+'" style="--av-size:'+size+'px">'+portrait+(p.live?'<i></i>':'')+'</span>';
  };

  const rays = '<svg class="duo-list-rays" aria-hidden="true" viewBox="0 0 24 23" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round"><path d="M3 13 6 3M9 15l8-10m-3 15 8-5"/></svg>';
  const labels = {disconnected:'Disconnected',checking:'Connected, checking for messages...',receiving:'Connected, receiving 0 of 1',idle:'Connected'};
  const fold = text => text.normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().trim();
  const action = (id,glyph,label,size) => '<button data-list-action="'+id+'" aria-label="'+label+'" title="'+label+'">'+icon(glyph,size)+'</button>';
  let root, scroll, field, split, anchor, unread=false, phase='checking', active=false;

  let percent=0;
  function updateStatus(){
    const button=root.querySelector('.duo-status'), refresh=root.querySelector('.duo-sync');
    const sample=!active&&Duo.state.screen==='relay-download';
    const current=Duo.peers.disconnected()?'disconnected':sample?'receiving':phase;
    const receiving=current==='receiving', amount=sample?42:percent;
    const inline=Duo.view().pose==='Cover';
    const label=labels[current]+(receiving?', current transfer '+amount+' percent':'');
    button.title=label;
    button.setAttribute('aria-label',label);
    button.dataset.phase=current;
    button.querySelector('span').textContent=labels[current];
    button.querySelector('.duo-progress')?.remove();
    if(inline)button.insertAdjacentHTML('beforeend',duoRing(amount));
    refresh.disabled=current==='disconnected';
    refresh.setAttribute('aria-busy',String(active));
    refresh.dataset.phase=current;
    refresh.innerHTML=receiving&&!inline?duoRing(amount):icon('refresh',21);
  }
  Duo.sync = () => {
    if(active||Duo.peers.disconnected())return;
    if(Duo.state.screen==='relay-download')Duo.show('chats');
    active=true;
    phase='checking';
    updateStatus();
    setTimeout(()=>{
      phase='receiving';
      percent=10;
      updateStatus();
      const transfer=setInterval(()=>{
        percent+=16;
        if(percent>=100){
          clearInterval(transfer);
          active=false;
          phase='idle';
          Duo.toast('1 message received');
        }
        updateStatus();
      },250);
    },900);
  };

  function chatRow(p){
    const selected=split&&Duo.state.contact===p.id;
    if(Duo.peers.disconnected())p={...p,live:false};
    if(selected&&Duo.view().video)p={...p,preview:Duo.video.preview()};
    const label=[p.name,p.live?'Connected':'',p.preview,p.time,p.unread?p.unread+' unread '+(p.unread===1?'message':'messages'):''].filter(Boolean).join(', ');
    const mic=p.id==='maya'&&p.preview==='Voice note'&&!split?icon('mic',17):'';
    return '<button class="duo-chat-row" data-person="'+esc(p.id)+'" aria-label="'+esc(label)+'"'+(selected?' aria-current="true"':'')+'>'+
      Duo.avatar(p,split?50:56)+
      '<span class="duo-row-content"><span><strong>'+esc(p.name)+'</strong><time>'+esc(p.time)+'</time></span>'+
      '<span class="duo-row-preview">'+mic+'<span>'+esc(p.preview)+'</span>'+(p.unread?'<b>'+p.unread+'</b>':'')+'</span></span></button>';
  }
  // Reserve the fold between whole rows in the single scrolling list.
  function placeFold(){
    if(Duo.state.screen!=='seated-chats'||!scroll.clientHeight)return;
    const rows=scroll.querySelectorAll('[data-person]');
    const index=Math.round(scroll.scrollTop / (rows[0]?.offsetHeight||1))+2;
    rows.forEach((row,i)=>row.classList.toggle('after-fold',i===index));
  }
  function remember(){
    if(!scroll.clientHeight)return;
    placeFold();
    const row=Array.from(scroll.children).find(el=>el.dataset.person&&el.offsetTop+el.offsetHeight>scroll.scrollTop);
    if(row)anchor={id:row.dataset.person,offset:scroll.scrollTop-row.offsetTop};
  }
  function populate(reset=false){
    const term=fold(field.value);
    const matches=Duo.people.filter(p=>(!p.peer||p.preview)&&(!unread||p.unread)&&(!term||fold(p.name+' '+p.preview).includes(term)));
    const focused=scroll.contains(document.activeElement)?document.activeElement.dataset.person:null;
    if(reset)anchor=null;
    root.querySelector('[data-list-action=clear]').hidden=!field.value;
    for(const button of root.querySelectorAll('[data-filter]'))button.setAttribute('aria-pressed',String((button.dataset.filter==='unread')===unread));
    scroll.innerHTML=matches.length?matches.map(chatRow).join(''):
      '<div class="duo-list-none"><strong role="status">'+(term?'No matching chats':'No unread chats')+'</strong><button data-list-action="'+(term?'clear':'all')+'">'+(term?'Clear search':'Show all chats')+'</button></div>';
    if(!scroll.clientHeight)return;
    placeFold();
    const rows=Array.from(scroll.children);
    const first=anchor&&rows.find(row=>row.dataset.person===anchor.id);
    scroll.scrollTop=first?first.offsetTop+anchor.offset:0;
    if(focused)rows.find(row=>row.dataset.person===focused)?.focus({preventScroll:true});
    remember();
  }

  function onClick(event){
    const button=event.target.closest('button');
    if(!button)return;
    const {person,filter,listAction}=button.dataset;
    if(person){remember();Duo.select(person);return}
    if(filter||listAction==='all'){unread=filter==='unread';populate(true);return}
    if(listAction==='clear'){field.value='';populate(true);field.focus();return}
    if(listAction==='contacts'){remember();Duo.directory.begin();return}
    if(listAction==='refresh'){Duo.sync();return}
    if(listAction)Duo.action(listAction);
  }
  function onKey(event){
    if(event.isComposing||event.defaultPrevented)return;
    const key=event.key;
    if(key==='Escape'&&field.value){
      event.preventDefault();event.stopPropagation();
      field.value='';populate(true);field.focus();return;
    }
    const rows=Array.from(scroll.querySelectorAll('[data-person]'));
    if(!rows.length)return;
    if(key==='Enter'&&event.target===field){event.preventDefault();rows[0].click();return}
    if(!['ArrowDown','ArrowUp'].includes(key))return;
    const index=rows.indexOf(event.target);
    if(index<0&&event.target!==field)return;
    event.preventDefault();
    const next=key==='ArrowDown'?rows[Math.min(index+1,rows.length-1)]:rows[index-1]||field;
    next.focus();
  }

  // Pull from the top edge only. The hint overlays the rows, so no insets change.
  function enablePull(){
    let start=null;
    function begin(point){
      if(active||Duo.peers.disconnected()||scroll.scrollTop>0)return;
      start={x:point.clientX,y:point.clientY,scale:scroll.getBoundingClientRect().width/scroll.offsetWidth};
    }
    function move(point,event){
      if(!start)return;
      const dx=(point.clientX-start.x)/start.scale,dy=(point.clientY-start.y)/start.scale;
      if(dy < -5||scroll.scrollTop>0||Math.abs(dx)>Math.max(8,dy)){finish(false);return}
      if(dy<7&&!start.pulled)return;
      if(event.cancelable)event.preventDefault();
      start.pulled=true;
      start.armed=dy>=64;
      scroll.dataset.pull=start.armed?'Release to check':'Pull to refresh';
    }
    function finish(released){
      const run=released&&start?.armed;
      delete scroll.dataset.pull;
      start=null;
      if(run)Duo.sync();
    }
    scroll.addEventListener('touchstart',event=>{
      if(event.touches.length===1)begin(event.touches[0]);else finish(false);
    },{passive:true});
    scroll.addEventListener('touchmove',event=>move(event.touches[0],event),{passive:false});
    scroll.addEventListener('touchend',()=>finish(true));
    scroll.addEventListener('touchcancel',()=>finish(false));
    scroll.addEventListener('pointerdown',event=>{
      if(event.pointerType==='mouse'&&event.button===0)begin(event);
    });
    scroll.addEventListener('pointermove',event=>{
      if(!start||event.pointerType!=='mouse')return;
      move(event,event);
      if(start?.pulled)scroll.setPointerCapture(event.pointerId);
    });
    scroll.addEventListener('pointerup',event=>{if(event.pointerType==='mouse')finish(true)});
    scroll.addEventListener('pointerleave',event=>{if(event.pointerType==='mouse'&&!scroll.hasPointerCapture(event.pointerId))finish(false)});
    scroll.addEventListener('pointercancel',event=>{if(event.pointerType==='mouse')finish(false)});
  }

  function mount(){
    root=document.getElementById('duo-list');
    root.setAttribute('aria-label','Chats');
    root.innerHTML='<div class="duo-list-view"><header>'+
      '<div class="duo-list-heading"><h1>Chats'+rays+'</h1>'+action('plus','plus','New chat or add contact',30)+'</div>'+
      '<button class="duo-status" data-list-action="connection" aria-description="Opens Connection"><i aria-hidden="true"></i><span></span></button>'+
      '<div class="duo-list-search">'+icon('search',21)+'<input type="search" aria-label="Search chats" placeholder="Search chats" autocomplete="off" spellcheck="false">'+action('clear','close','Clear search',17)+'</div>'+
      '<div class="duo-list-filters" role="group" aria-label="Chat filters and actions"><button data-filter="all"><span>All</span></button><button data-filter="unread"><span>Unread</span></button>'+
      '<button data-list-action="contacts" title="Contacts" aria-label="Contacts">'+SavedContacts.icon(21)+'<span>Contacts</span></button>'+
      '<button class="duo-sync" data-list-action="refresh" aria-label="Check for messages" title="Check for messages"></button></div></header>'+
      '<div class="duo-list-scroll"></div>'+
      '<footer>'+action('settings','gear','Settings',27)+action('qr','qr','Show my code',27)+'</footer></div>';
    scroll=root.querySelector('.duo-list-scroll');
    field=root.querySelector('input');
    root.addEventListener('click',onClick);
    root.addEventListener('keydown',onKey);
    field.addEventListener('input',()=>populate(true));
    scroll.addEventListener('scroll',remember,{passive:true});
    enablePull();
    updateStatus();
  }
  Duo.updateList = () => {
    if(!root)mount();
    split=Duo.view().split;
    root.classList.toggle('duo-split-list',split);
    updateStatus();
    populate();
  };
})();
