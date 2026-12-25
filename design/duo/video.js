// Local interaction fixtures. The timeline simulates a checked clip with a still poster.
(() => {
  const D=Duo, {esc,icon,state}=D;
  const $=selector=>document.querySelector(selector);
  const screen=$('#duo-screen'), thread=$('#duo-thread');
  const poster='shared/chat/cabin.jpg', sample='The bridge is open again.';
  const current=()=>state.screen;
  const sizes=[3.8,9.6,28.4], qualities=['Small','Medium','Original'];
  let caption=sample, file=true, quality=0, seconds=18, stage='ready';
  let timer, preparing, player, elapsed=0, muted=false, subtitles=false, playing=false;
  let origin, savedTime=0;
  const duration=n=>'0:'+String(n).padStart(2,'0');
  const draftMode=()=>current()==='video-draft';
  const size=()=>Math.round(sizes[quality]*seconds/18*10)/10;
  const total=()=>Math.round((size()+(file ? 0.2 : 0))*10)/10;
  const text=(key,label,extra='')=>`<button type="button" data-video="${key}" ${extra}>${esc(label)}</button>`;
  const button=(key,label,symbol)=>`<button type="button" data-video="${key}" aria-label="${label}" title="${label}">${icon(symbol,24)}</button>`;
  const progress=(label,n)=>`<progress max="100" value="${n}" aria-label="${label}"></progress>`;
  const preview=()=>current()==='video-download'?'Attachment':draftMode()?'Which way did you go?':sample;
  const readyClip=()=>['video-open','video-cover'].includes(current());
  const messages=()=>[
    {id:'path',kind:'text',text:'Which way did you go?',time:'09:40',mine:current()!=='video-open'},
    ...(draftMode()||current()==='video-seated'?[]:[{id:'video',kind:'video',text:sample,time:'09:42',mine:current()==='video-open'}])
  ];
  function transfer(){
    const failed=stage==='interrupted';
    return `<div class="dv-transfer" role="group" aria-label="Incoming attachment">${icon('file',28)}
      <div><strong>${failed?'Transfer interrupted':'Downloading attachment'}</strong>
      <span>1.4 MB of 3.8 MB</span>${progress('Downloading attachment',38)}</div>
      ${failed?text('resume','Try again'):button('interrupt','Pause download','pause')}</div>`;
  }
  function bubble(m){
    const receiving=current()==='video-download'&&m.id==='video';
    const title=m.mine?'You':'Maya Chen';
    const status=m.mine?(m.pending?'Sent':'Delivered'):'';
    const time=duration(m.clip?.seconds||18);
    const video=`<div class="dv-poster" data-length="${m.clip?.seconds||18}" data-size="${m.clip?.size||3.8}">
      <img src="${poster}" alt="Cabin by a mountain lake">
      ${button('play','Play video with sound, '+time,'play')}
      <span class="dv-clock">${time}</span>${button('expand','Full screen','expand')}</div>
      ${m.clip?.file?'<span class="dt-file">'+icon('file')+'Trail map.pdf · 200 KB</span>':''}
      <div class="dv-caption">${esc(m.text)}${button('info','Video info and actions','more')}</div>`;
    return `<article class="dt-msg dt-video${m.mine?' dt-out':''}" data-msg="${m.id}" aria-label="${title}, ${m.time} ${status}">
      <div class="dt-bubble">${receiving?transfer():video}</div>
      <div class="dt-time">${m.time}${m.mine?icon(m.pending?'check':'doubleCheck',18):''}</div></article>`;
  }
  function draft(){
    if(!draftMode())return;
    const busy=stage==='preparing',failed=stage==='failed'||stage==='cancelled',large=total()>25;
    const bar=$('.dt-compose');
    let node=$('.dv-draft');
    if(!node){node=document.createElement('section');node.className='dv-draft';bar.before(node)}
    node.innerHTML=`<div class="dv-item"><img src="${poster}" alt="Video preview"><div><strong>Lake trail.mov</strong>
      <span>${duration(seconds)} · ${size()} MB</span></div>${text('trim','Shorten')}${button('remove','Remove video','close')}</div>
      ${file?'<div class="dv-item">'+icon('file')+'<div>Trail map.pdf · 200 KB</div>'+button('file','Remove file','close')+'</div>':''}
      <div class="dv-quality" role="group" aria-label="Video quality">${qualities.map((q,i)=>text('quality-'+i,q,'aria-pressed="'+(i===quality)+'"')).join('')}</div>
      <div class="dv-total"><strong>${total().toFixed(1)} MB total</strong>
      ${busy?'Preparing video'+progress('Preparing video',46)+text('cancel','Cancel'):
      failed?(stage==='cancelled'?'Preparation canceled':'Couldn’t prepare video')+text('retry','Try again'):large?'Message too large':'Direct delivery only'}</div>
      ${large?'<p>Shorten the video or remove a file to stay within 25 MB.</p>':''}
      <p>Videos keep their original date and location, if available.</p>`;
    bar.lastElementChild.disabled=busy||failed||large;
  }
  function prepare(){
    clearTimeout(preparing);
    stage='preparing';
    draft();
    preparing=setTimeout(()=>{stage='ready';draft()},1800);
  }
  function pause(){
    clearInterval(timer);playing=false;
    if(player)paint();
  }
  function paint(){
    if(!player)return;
    const key=player.querySelector('[data-video=play]');
    const label=playing?'Pause video':elapsed?'Resume video':'Play video'+(muted?'':' with sound');
    key.innerHTML=icon(playing?'pause':'play',26);
    key.title=label;key.setAttribute('aria-label',label);
    const clock=player.querySelector('.dv-clock');
    const seek=player.querySelector('input');
    const time=duration(elapsed)+' / '+duration(Number(player.dataset.length));
    clock.textContent=time;
    if(seek){seek.value=elapsed;seek.setAttribute('aria-valuetext',time)}
  }
  function play(node){
    if(node!==player){pause();player=node;elapsed=0}
    if(playing)return pause();
    D.pauseVoice();
    const length=Number(player.dataset.length);
    if(elapsed>=length)elapsed=0;
    playing=true;paint();
    timer=setInterval(()=>{
      if(!player?.isConnected)return pause();
      elapsed++;
      if(elapsed>=length)return pause();
      paint();
    },1000);
  }
  function closePlayer(){
    pause();player=null;
    for(const node of thread.querySelectorAll('.dv-full'))node.remove();
    for(const node of screen.querySelectorAll('[data-player-hidden]')){
      node.inert=false;delete node.dataset.playerHidden;
    }
    screen.classList.remove('dv-viewing');
  }
  function full(node){
    const length=Number(node?.dataset.length||18);
    const resume=player===node&&playing, offset=player===node?elapsed:0;
    closePlayer();D.pauseVoice();
    origin=node;
    screen.classList.add('dv-viewing');
    for(const element of screen.querySelectorAll('#duo-thread :is(.duo-upper,.duo-lower)>*,#duo-rail,#duo-list')){
      element.inert=true;element.dataset.playerHidden='';
    }
    thread.querySelector('.duo-upper').insertAdjacentHTML('beforeend',`<div class="dv-full dv-frame">
      <img src="${poster}" alt="Cabin by a mountain lake">${button('close','Close player','close')}
      <span class="dv-subtitles" hidden>The bridge is open again.</span></div>`);
    thread.querySelector('.duo-lower').insertAdjacentHTML('beforeend',`<div class="dv-full dv-controls" data-length="${length}">
      <div><strong>Lake trail.mov</strong><span class="dv-clock"></span></div>
      <input type="range" min="0" max="${length}" value="0" aria-label="Video position">
      <div>${button('sound',muted?'Unmute':'Mute',muted?'silent':'volume')}${button('play','Play video with sound','play')}${text('cc','CC','aria-label="Captions" aria-pressed="false"')}</div>
      <div>${text('save','Save to Photos')}${text('files','Save to Files')}${button('share','Share video','share')}</div></div>`);
    player=$('.dv-controls');elapsed=node?offset:savedTime;subtitles=false;
    paint();if(resume)play(player);
    player.querySelector('[data-video=play]').focus({preventScroll:true});
  }
  function confirm(){
    if(stage!=='ready'||total()>25)return;
    const recipient=D.people.find(p=>p.id===state.contact);
    D.present('Send directly?',`<p>This message is larger than the relay’s limit. It can only arrive when ${esc(recipient.name)} is reachable directly.</p>
      <p>Older versions of MagHop may refuse messages over 1 MB.</p>${text('send','Send directly')}${text('dismiss','Cancel')}`);
  }
  function media(){
    D.present('Shared in chat',`<h3>Media</h3><input class="dv-search" type="search" aria-label="Search media" placeholder="Search media">
      ${text('photo','Photos')}${text('videos','Videos')}${text('watch','Lake trail.mov · 0:18')}`);
  }
  function run(key,buttonNode){
    const node=buttonNode.closest('[data-length]');
    if(key.startsWith('quality-')){
      quality=Number(key.slice(-1));
      if(quality!==2)return prepare();
      clearTimeout(preparing);
      stage='ready';
      return draft();
    }
    switch(key){
      case 'play':return play(node);
      case 'expand':return full(node);
      case 'close':{
        savedTime=elapsed;
        closePlayer();
        if(current()==='video-seated')return D.show('seated-chat');
        player=origin||$('.dv-poster');
        if(player){paint();player.querySelector('[data-video=expand]').focus({preventScroll:true})}
        return;
      }
      case 'sound':muted=!muted;buttonNode.outerHTML=button('sound',muted?'Unmute':'Mute',muted?'silent':'volume');return;
      case 'cc':subtitles=!subtitles;buttonNode.setAttribute('aria-pressed',subtitles);$('.dv-subtitles').hidden=!subtitles;return;
      case 'save':case 'files':case 'share':
        pause();return D.present(key==='save'?'Save to Photos':key==='share'?'Share video':'Save to Files',
          '<p>Lake trail.mov · Original date and location included when available.</p><p>'+(
            key==='save'?'Allow Photos access if asked.':key==='share'?'Choose a destination in the system share sheet.':'Choose a destination in Files.')+'</p>'+text('dismiss','Done'));
      case 'info':{
        pause();
        const bubble=buttonNode.closest('.dt-video');
        const video=bubble.querySelector('.dv-poster').dataset;
        return D.present('Message info','<p>Lake trail.mov · '+duration(video.length)+' · '+video.size+' MB</p>'+
          (bubble.querySelector('.dt-file')?'<p>Trail map.pdf · 200 KB</p>':'')+'<p>Direct delivery</p>'+
          text('save','Save to Photos')+text('files','Save to Files')+text('share','Share video'));
      }
      case 'trim':return D.present('Shorten video',`<p>Use the system trim handles to keep part of the clip.</p><img src="${poster}" alt="Video preview" style="width:100%;border-radius:12px">
        <label>End time <output>${duration(seconds)}</output><input type="range" min="1" max="18" value="${seconds}" aria-label="End time"></label>${text('done','Done')}${text('dismiss','Cancel')}`);
      case 'done':seconds=Number($('#duo-sheet input').value);D.dismiss();return prepare();
      case 'remove':D.show('open');$('#duo-draft').value=caption;$('#duo-draft').dispatchEvent(new Event('input',{bubbles:true}));return;
      case 'file':file=!file;D.dismiss();return draft();
      case 'cancel':clearTimeout(preparing);stage='cancelled';return draft();
      case 'retry':return prepare();
      case 'send':D.dismiss();D.show('open');D.sendMessage(caption,'video');return;
      case 'dismiss':return D.dismiss();
      case 'interrupt':stage='interrupted';return D.updateThread();
      case 'resume':return D.show('video-cover');
      case 'photo':return D.action('photo');
      case 'videos':case 'watch':D.dismiss();return full();
    }
  }
  screen.addEventListener('click',event=>{
    const target=event.target.closest('[data-video]');
    if(target)run(target.dataset.video,target);
  });
  screen.addEventListener('input',event=>{
    const input=event.target;
    if(input.closest('.dv-controls')){elapsed=Number(input.value);paint()}
    if(input.matches('#duo-sheet input[type=range]'))$('#duo-sheet output').textContent=duration(Number(input.value));
    if(input.matches('.dv-search'))$('[data-video=watch]').hidden=!('lake trail.mov '+sample).toLowerCase().includes(input.value.toLowerCase());
  });
  document.addEventListener('visibilitychange',()=>{if(document.hidden)pause()});
  thread.addEventListener('scroll',()=>{
    if(!playing||!player.classList.contains('dv-poster'))return;
    const video=player.getBoundingClientRect(), log=$('#duo-log').getBoundingClientRect();
    if(video.bottom<=log.top||video.top>=log.bottom)pause();
  },true);
  D.video={
    messages,bubble,draft,confirm,media,preview,pause,
    isDraft:draftMode,readyClip,caption:()=>caption,setCaption:value=>caption=value,snapshot:()=>({file,seconds,size:size()}),
    begin(){caption=state.drafts[state.contact]||sample;D.show('video-draft')},
    attachFile:()=>D.present('Files',file?'<p>Trail map.pdf is already attached.</p>':text('file','Add Trail map.pdf')),
    enter(){
      if(current()==='video-seated')full();
      if(readyClip()&&savedTime){player=$('.dv-poster');elapsed=savedTime;paint()}
      const stageName=new URL(location.href).searchParams.get('stage');
      if(draftMode()&&stageName==='failed'){stage='failed';draft()}
    },
    leave(){
      if(player&&(readyClip()||current()==='video-seated'))savedTime=elapsed;
      clearTimeout(preparing);stage='ready';closePlayer();
    }
  };
})();
