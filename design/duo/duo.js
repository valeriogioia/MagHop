/* Local design fixtures. Icons use the same paths as the iPad reference. */
(() => {
  'use strict';
  const paths = {
    bell:'M5 10a7 7 0 0 1 14 0v3l2 4H3l2-4zM10 20q2 3 4 0M12 2v1',
    reply:'M10 5 2 12l8 7v-4c5 0 9 1 12 5-1-8-4-11-12-11z',
    copy:'M8 8h13v13H8zM15 5V3H3v12h2',
    folder:'M2 5h8l2 2h10v13H2zM2 10h20',
    expand:'M3 9V3h6M15 3h6v6M21 15v6h-6M9 21H3v-6',
    share:'M12 15V2m-5 5 5-5 5 5M7 10H4v12h16V10h-3',
    captions:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3ZM6 12h4m3 0h5M6 16h7m3 0h2',
    volume:'M3 9h4l5-4v14l-5-4H3zM15 8q4 4 0 8m3-11q7 7 0 14',
    silent:'M3 9h4l5-4v14l-5-4H3zM16 9l6 6M16 15l6-6',
    close:'M6 6l12 12M6 18L18 6',
    back:'m15 5-7 7 7 7',
    plus:'M12 4v16M4 12h16',
    down:'m6 9 6 6 6-6',
    check:'m4 12 5 5L20 6',
    contacts:'M12 8a3.5 3.5 0 1 0-7 0 3.5 3.5 0 1 0 7 0M1.5 20c0-8.6 14-8.6 14 0zM15 5c5.7 0 5.7 6.7 0 6.7M16 14c4 0 6 2 6 5h-3',
    gear:'M10 2h4l.6 2.7 1.8.8 2.4-1.3 2.1 2.3-1.1 2.4.7 1.6 2.1.3v3.1l-2.4.6-.7 1.7 1.2 2.2-2.4 2.4-2.5-1.3-1.6.7-.5 2.1h-3.5l-.6-2.5-1.7-.6-2.2 1.2-2.6-2.5 1.4-2.3-.8-1.7-2.3-.6v-3.2l2.5-.6.7-1.6L3.4 6l2.4-2.2 2.4 1.4 1.3-.6zM15.5 12a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0',
    search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0m-2 5 6 6',
    mic:'M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0zm-4 6q0 7 7 7t7-7m-7 7v4m-3 0h6',
    user:'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0M3.5 21c0-9 17-9 17 0z',
    info:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0m-10-4v.4M11 11h1v5h1',
    lock:'M6 10h12q2 0 2 2v8q0 2-2 2H6q-2 0-2-2v-8q0-2 2-2M7 10V7a5 5 0 0 1 10 0v3M12 15v2',
    alert:'M10.3 4a2 2 0 0 1 3.4 0l8 14a2 2 0 0 1-1.7 3H4a2 2 0 0 1-1.7-3ZM12 9v5M12 17v.2',
    stopped:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9 9h6v6H9z',
    clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
    smile:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M8 14q4 5 8 0M9 9v.8M15 9v.8',
    photo:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3M2 16l5-5 6 5 4-3 5 5M17 9a1.5 1.5 0 1 1-3 0 1.5 1.5 0 1 1 3 0',
    camera:'M5 6h2l2-3h6l2 3h3q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V8q0-2 3-2M16 13a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
    qr:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h3v3h4v4m-7 0v-1m7-6v1M6.5 6.5v.1m11-.1v.1m-11 11v.1',
    sound:'M3 10v4m4-8v12m5-15v18m5-14v10m4-7v4',
    refresh:'M20 11A8 8 0 1 0 19 16M20 5v6h-6',
    clip:'m21 11-9.3 9.3a5.8 5.8 0 0 1-8.2-8.2l9.3-9.3a4 4 0 0 1 5.7 5.6l-9.4 9.4a2 2 0 0 1-2.8-2.9l8.4-8.4',
    grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
    file:'M5 2h9l5 5v15H5zM14 2v6h5M9 12h6m-6 4h4',
    more:'M5 12h.2M12 12h.2M19 12h.2',
    play:'M6 4v16l14-8Z',
    pause:'M6 5h4v14H6zM14 5h4v14h-4z',
    send:'M12 20V4m-7 7 7-7 7 7',
    network:'M3 16 11 5m2 0 8 11M5 18h14M14 4a2 2 0 1 1-4 0 2 2 0 1 1 4 0M5 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0M23 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
    right:'m9 5 7 7-7 7',
    doubleCheck:'M2 12l5 5L18 6M11 15l2 2L23 6',
    heart:'M12 21 3.5 12C-2 5 7-1 12 6 17-1 26 5 20.5 12Z',
    shift:'M12 3 2 14h6v7h8v-7h6Z',
    delete:'M9 5h12v14H9l-7-7zM11 9l6 6m0-6-6 6',
    cover:'M6 4h12v16H6zM9 8h6M9 12h6M9 16h4',
    upright:'M5 2h14v20H5zM10 19h4',
    book:'M2 4q6-1 10 2 4-3 10-2v15q-6-1-10 2-4-3-10-2zM12 6v15',
    keyboard:'M2 3h20v13H2zM6 7h.2M10 7h.2M14 7h.2M18 7h.2M7 12h10M9 19l3 2 3-2',
    chat:'M4 5h16v12H9l-5 4ZM8 10h8',
    globe:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2C6 6 6 18 12 22C18 18 18 6 12 2Z',
    open:'M2 5h20v14H2zM11 5v14',
    seated:'M5 3h14v11H5zM5 14l-3 6h20l-3-6M10 17h4'
  };
  const icon = (name,size=22) => `<svg width="${size}" height="${size}" aria-hidden="true" viewBox="0 0 24 24" fill="${['play','pause'].includes(name)?'currentColor':'none'}" stroke="currentColor" stroke-width="${name==='more'?3.5:1.75}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
  const esc = text => String(text??'').replace(/[<>"'&]/g,c=>({'<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;','&':'&amp;'})[c]);
  const $ = sel => document.querySelector(sel);
  const screens = Object.fromEntries(duoViews.map(view=>[view.id,view]));
  const view = () => screens[state.screen];
  const inPose = pose => duoViews.filter(item=>item.pose===pose);
  const url = new URL(location.href);
  const get = name => url.searchParams.get(name);
  const root=document.documentElement;
  const screen=$('#duo-screen'), device=$('#duo-device'), stage=$('#duo-stage');
  const state={
    screen:Object.hasOwn(screens,get('screen'))?get('screen'):'open',
    theme:get('theme')==='glass'?'glass':'pop',
    scheme:get('scheme')==='dark'?'dark':'light',
    contact:'maya',drafts:{}
  };
  if(view().pose==='Seated'&&!view().list&&!view().video&&!view().peer)state.drafts.maya='I’ll bring the map';
  if(url.searchParams.has('board'))root.dataset.board='';

  let timer;
  function toast(message){
    clearTimeout(timer);
    $('#duo-toast').textContent=message;
    timer=setTimeout(()=>$('#duo-toast').textContent='',1900);
  }
  function fit(){
    const {width:w,height:h}=view();
    const seated=view().pose==='Seated'&&!view().list;
    const scale=Math.min(1.3,(stage.clientWidth-30)/(seated?859:w+24),
      (stage.clientHeight-42)/(seated?837:h+24));
    device.style.setProperty('--fit',Math.max(.15,scale));
  }
  function rail(){
    const items=view().list
      ?[['plus','plus','New chat or add contact'],['settings','gear','Settings']]
      :[['search','search','Search in chat'],['info','info','Contact info'],['more','more','More']];
    if(view().pose==='Cover'&&!view().list)items.unshift(['back','back','Back to Chats']);
    $('#duo-rail').innerHTML=items.map(([action,symbol,name])=>
      `<button data-command="${action}" title="${name}" aria-label="${name}">${icon(symbol,28)}</button>`).join('');
  }
  function appearance(){
    root.dataset.theme=state.theme;
    root.dataset.mode=state.scheme;
    Duo.settings.refresh();
    for(const button of document.querySelectorAll('#duo-reference button')){
      const {pose,themeChoice,scheme}=button.dataset;
      button.setAttribute('aria-pressed',String(pose===view().pose||themeChoice===state.theme||scheme===state.scheme));
    }
    const query=new URLSearchParams({screen:state.screen,theme:state.theme,scheme:state.scheme});
    const boards='duo/Boards.html?'+query;
    const setup=new URLSearchParams({device:'duo',screen:'first-choice',theme:state.theme,scheme:state.scheme});
    if(get('radio')==='0')setup.set('radio','0');
    $('#duo-setup').href='radio/index.html?'+setup;
    $('#duo-boards').href=boards;
    $('#duo-system-link').href=boards+'#system';
    $('#duo-png').href=`duo/boards/${state.theme}-${state.scheme}/${state.screen}.png`;
    for(const key of ['screen','theme','scheme'])url.searchParams.set(key,state[key]);
    // Some file URL readers restrict history updates. The prototype still works there.
    try{history.replaceState(null,'',url.href)}catch{}
  }
  function show(id,keepPeers=false,keepDirectory=false){
    if(!Object.hasOwn(screens,id))return;
    Duo.dismiss(false);
    Duo.video.leave();
    Duo.releaseThread();
    state.screen=id;
    if(id.startsWith('jump-'))Duo.readHistory();
    if(id==='relay-sending')Duo.openRelayExample();
    if(id==='seated-menu')state.contact='maya';
    if(view().video&&!Duo.video.isDraft())state.contact='maya';
    Duo.video.setup(id);
    const {width,height,pose,title,note,list,split}=view();
    const options=inPose(pose).filter(item=>!item.status&&!item.instant&&!item.radio&&!item.peer&&!item.directory&&!item.video&&!item.id.startsWith('jump-'));
    $('#duo-views').innerHTML=options.length<2?'':options.map(item=>
      `<button data-view="${item.id}" aria-pressed="${item.id===id}">${item.title}</button>`).join('');
    $('#duo-views').insertAdjacentHTML('beforeend',
      '<select aria-label="Notification examples"><option value="">Alerts</option>'+duoViews.filter(item=>item.instant).map(item=>
      '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    $('#duo-views').insertAdjacentHTML('beforeend',
      '<select aria-label="Personal status examples"><option value="">Status</option>'+duoViews.filter(item=>item.status||item.id==='contacts-cover-public').map(item=>
      '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.pose+' · '+item.title+'</option>').join('')+'</select>');
    const routes=inPose(pose).filter(item=>item.radio);
    $('#duo-views').insertAdjacentHTML('beforeend',routes.length===1
      ? '<button data-view="'+routes[0].id+'" aria-pressed="'+(id===routes[0].id)+'">Connection</button>'
      : '<select aria-label="Connection examples"><option value="">Connection</option>'+routes.map(item=>
        '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    const jumps=inPose(pose).filter(item=>item.id.startsWith('jump-'));
    $('#duo-views').insertAdjacentHTML('beforeend',jumps.length===1
      ? '<button data-view="'+jumps[0].id+'" aria-pressed="'+(id===jumps[0].id)+'">Jump</button>'
      : '<select aria-label="Jump to latest examples"><option value="">Jump</option>'+jumps.map(item=>
        '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    if(inPose(pose).some(item=>item.video))$('#duo-views').insertAdjacentHTML('beforeend',
      '<select aria-label="Video examples"><option value="">Video</option>'+inPose(pose).filter(item=>item.video).map(item=>
      '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    if(inPose(pose).some(item=>item.peer))$('#duo-views').insertAdjacentHTML('beforeend',
      '<select aria-label="Active peer examples"><option value="">Peers</option>'+inPose(pose).filter(item=>item.peer).map(item=>
      '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    if(inPose(pose).some(item=>item.directory))$('#duo-views').insertAdjacentHTML('beforeend',
      '<select aria-label="Contacts examples"><option value="">Contacts</option>'+inPose(pose).filter(item=>item.directory).map(item=>
      '<option value="'+item.id+'"'+(id===item.id?' selected':'')+'>'+item.title+'</option>').join('')+'</select>');
    screen.dataset.pose=pose;
    screen.dataset.content=split?'split':list?'list':'thread';
    device.dataset.screen=screen.dataset.screen=id;
    device.dataset.layout=screen.dataset.layout=view().layout;
    device.style.setProperty('--w',width+'px');
    device.style.setProperty('--h',height+'px');
    $('#duo-pose').textContent=pose+' · '+title;
    $('#duo-hint').textContent=note;
    document.title=pose+' · '+title+' · MagHop for iPhone Duo';
    rail();
    appearance();
    fit();
    const directory=Duo.directory.enter(id,keepDirectory);
    const settings=Duo.settings.enter(id);
    const alerts=Duo.instant.enter(id);
    const status=Duo.status.enter(id);
    if(Duo.peers.enter(id,keepPeers)||directory||settings||alerts||status)return;
    Duo.updateList();
    Duo.updateThread();
    Duo.video.enter();
    if(id==='cover-card')Duo.action('qr');
    if(id==='seated-menu')Duo.messageMenu($('#duo-thread [data-msg=directions]'));
  }
  function select(id){
    const person=Duo.people.find(p=>p.id===id);
    if(!person)return;
    person.unread=0;
    state.contact=id;
    show(inPose(view().pose).find(item=>!item.list).id);
  }
  function start(){
    $('#duo-boards').insertAdjacentHTML('afterbegin',icon('grid',17));
    $('#duo-views').onchange=event=>{if(event.target.value)show(event.target.value)};
    $('#duo-views').onclick=event=>{
      const id=event.target.closest('button')?.dataset.view;
      if(id){
        if(id==='chat'&&state.screen==='relay-sending')state.contact='maya';
        show(id);
        if($('#duo-cover').hidden&&id!=='jump-typing')$('#duo-views [aria-pressed=true]')?.focus({preventScroll:true});
      }
    };
    for(const button of document.querySelectorAll('[data-pose]')){
      button.insertAdjacentHTML('afterbegin',icon(button.dataset.pose.toLowerCase(),17));
    }
    $('#duo-reference').addEventListener('click',event=>{
      const button=event.target.closest('button');
      if(!button)return;
      const {pose,themeChoice,scheme}=button.dataset;
      if(pose){
        if(pose===view().pose)return;
        if(Duo.instant.visible())return Duo.instant.fold(pose);
        if(Duo.status.visible())return Duo.status.fold(pose);
        if(Duo.directory.visible())return Duo.directory.fold(pose);
        if(Duo.peers.visible())return Duo.peers.fold(pose);
        const choices=inPose(pose);
        const video=view().video&&choices.find(item=>item.title==='Video');
        if(video)return show(video.id);
        if(pose==='Cover'&&!view().list&&Duo.hasRelayExample())return show('relay-sending');
        return show((choices.find(item=>item.list===view().list)||choices[0]).id);
      }
      if(themeChoice)state.theme=themeChoice;
      if(scheme){state.scheme=scheme;state.followSystem=false}
      appearance();
    });
    $('#duo-rail').addEventListener('click',event=>{
      const key=event.target.closest('button')?.dataset.command;
      if(key==='contacts-back')Duo.directory.back();
      else if(key==='peer-back')Duo.peers.back();
      else if(key==='back')Duo.backToChats();
      else if(key==='search')Duo.searchThread();
      else if(key)Duo.action(key);
    });
    $('#duo-reset').onclick=()=>location.reload();
    show(state.screen);
    new ResizeObserver(fit).observe(stage);
  }
  const backToChats=()=>show(inPose(view().pose)[0].id);
  window.Duo={state,view,backToChats,esc,icon,show,select,toast,start,appearance};
})();
