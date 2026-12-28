// Local interaction fixtures. The timeline simulates a checked clip with a still poster.
(() => {
  const D=Duo, {esc,icon,state}=D;
  const $=selector=>document.querySelector(selector);
  const screen=$('#duo-screen'), thread=$('#duo-thread');
  const poster='shared/chat/cabin.jpg', sample='The bridge is open again.';
  const current=()=>state.screen;
  const sizes=[3.8,9.6,28.4], qualities=['Small','Medium','Original'];
  let caption=sample, file=true, quality=0, seconds=18, stage='ready', relay=5;
  let timer, preparing, player, elapsed=0, muted=false, subtitles=false, playing=false;
  let origin, savedTime=0;
  const duration=n=>'0:'+String(n).padStart(2,'0');
  const draftMode=()=>current()==='video-draft'||current()==='video-open-draft-failed';
  const size=()=>Math.round(sizes[quality]*seconds/18*10)/10;
  const total=()=>Math.round((size()+(file ? 0.2 : 0))*10)/10;
  const text=(key,label,extra='')=>`<button type="button" data-video="${key}" ${extra}>${esc(label)}</button>`;
  const button=(key,label,symbol)=>`<button type="button" data-video="${key}" aria-label="${label}" title="${label}">${icon(symbol,24)}</button>`;
  const progress=(label,n)=>`<progress max="100" value="${n}" aria-label="${label}"></progress>`;
  // Only a finished export has a size. Choosing Send snapshots the edits for this row.
  // The draft example uses a 5 MB relay. The late-decision board uses a smaller relay.
  const limitLabel=mb=>mb<1?Math.round(mb*1000)+' KB':mb+' MB';
  const snapshot=()=>({file,seconds,quality,relay,size:size(),total:total(),strip:MediaPrivacy.enabled});
  const pending=phase=>['preparing','direct','waiting','sending','queued'].includes(phase);
  const errors={
    failed:'Couldn’t prepare video.',
    metadata:MediaPrivacy.error('Lake trail.mov'),
    limit:'Video too large. Shorten it or choose Small.',
    stopped:'Sending stopped.'
  };
  const phases={
    preparing:'Preparing video…',direct:'Send directly?',queued:'Queued',waiting:'Waiting for link',sending:'Sending',sent:'Sent'
  };
  const scenes={'video-open-preparing':'preparing','video-open-direct':'direct','video-open-limit':'limit','video-cover-failed':'failed','video-cover-metadata':'metadata'};
  let fixture,restore,editing,selected;
  // Gallery scenes are stable. Live sends retain a separate job on each timeline item.
  function setup(id){
    const phase=scenes[id];
    fixture=phase?{
      id:'sample-video',kind:'video',text:sample,time:'09:41',mine:true,
      clip:{phase,relay:phase==='direct' ? 0.256 : 5,quality:phase==='limit'?2:0,seconds:18,file:false,size:phase==='limit'?28.4:3.8,total:phase==='limit'?28.4:3.8,strip:phase==='metadata'}
    }:null;
    if(!draftMode())return;
    caption=restore?.text??sample;
    const c=restore?.clip;
    quality=c?.quality??0;file=c?.file??true;seconds=c?.seconds??18;
    relay=c?.relay??5;
    editing=restore?.original;
    stage=c?.phase==='metadata'?'metadata':c?.phase==='limit'?'ready':id==='video-open-draft-failed'?'failed':'preparing';
    if(c?.strip)MediaPrivacy.enabled=true;
    restore=null;
  }
  function resolve(row){
    return row.dataset.msg==='sample-video'?fixture:D.sentVideo(row.dataset.msg);
  }
  function receipt(m){
    const {phase,total}=m.clip;
    const name=phases[phase],error=errors[phase];
    if(error){
      const edit=phase==='limit'||phase==='metadata';
      const stopped=phase==='stopped';
      return `<div class="dt-time ${stopped?'dv-status':'dv-problem'}">${m.time} ${icon(stopped?'stopped':'alert',16)} ${stopped?'Not delivered: Sending stopped.':'Not sent'}</div>
        ${stopped?'':'<p class="dv-reason">'+esc(error)+'</p>'}
        <div class="dv-actions">${edit?text('edit','Edit draft'):text('retry-send','Try again')}</div>`;
    }
    const label=phase==='sending'?'Sending '+Math.min(1.4,total/2).toFixed(1)+' MB of '+total.toFixed(1)+' MB':name;
    const glyph=phase==='sent'?'check':phase==='sending'?'send':'clock';
    return `<div class="dt-time dv-status">${m.time} ${icon(glyph,16)} ${label}</div>`+
      (phase==='direct'?`<div class="dv-choice">
        <p>${total.toFixed(1)} MB exceeds this relay’s ${limitLabel(m.clip.relay)} limit. Delivery will wait for a direct connection.</p>
        <div class="dv-actions">${text('edit','Edit draft')}${text('direct','Send directly')}</div></div>`:'');
  }
  function transition(m,phase,notice=''){
    const c=m.clip;
    clearTimeout(c.job);
    c.phase=phase;
    if(phase==='direct')notice='Over the '+limitLabel(c.relay)+' relay limit. Send directly?';
    if(phase==='limit')notice='Not sent. '+errors.limit+' Edit draft.';
    D.refreshVideo(m,notice);
    const later=(to,ms)=>{c.job=setTimeout(()=>transition(m,to),ms)};
    if(phase==='preparing'){
      const to=c.total>25?'limit':c.total>c.relay&&!c.direct?'direct':'queued';
      later(to,3200);
    }
    if(phase==='queued'&&!m.queued)later('waiting',650);
    if(phase==='waiting')later('sending',1000);
    if(phase==='sending')later('sent',2500);
  }
  function start(m){
    const phase=m.clip.phase;
    transition(m,phase,phase==='preparing'?'Preparing video.':'Message queued.');
  }
  // A long press, keyboard action or More opens the same message commands.
  function menu(row){
    selected=resolve(row);
    if(!selected)return;
    const phase=selected.clip.phase;
    D.present('Video message',
      (selected.text?text('copy','Copy'):'')+
      (pending(phase)?text('stop','Stop sending'):errors[phase]?text(phase==='metadata'||phase==='limit'?'edit':'retry-send',phase==='metadata'||phase==='limit'?'Edit draft':'Try again'):'')+
      text('details','Message info'));
  }
  // Never replace a draft typed after this video was sent.
  function editMessage(m){
    if(state.drafts[state.contact]||thread.querySelector('.dt-reply'))return D.toast('Send or clear your current draft first.');
    clearTimeout(m.clip.job);
    restore={text:m.text,clip:m.clip,original:m===fixture?null:m};
    if(m.clip.phase==='direct')m.clip.phase='stopped';
    D.show('video-draft');
  }
  function post(direct){
    const clip={...snapshot(),direct,phase:stage==='preparing'?'preparing':'queued'};
    const original=editing,body=caption;
    state.drafts[state.contact]='';
    if(original){
      original.clip=clip;original.text=body;
      D.show('open');start(original);
    }else{
      D.show('open');
      D.sendMessage(body,'video',clip);
    }
  }
  const preview=()=>current()==='video-download'?'Attachment':draftMode()?'Which way did you go?':fixture?.clip.phase==='preparing'?'I’ll send the map too.':sample;
  const readyClip=()=>['video-open','video-cover'].includes(current());
  const messages=()=>fixture?[
    fixture,...(current()==='video-open-preparing'?[{id:'later',kind:'text',text:'I’ll send the map too.',time:'09:42',mine:true}]:[])
  ]:[
    {id:'path',kind:'text',text:'Which way did you go?',time:'09:40',mine:current()!=='video-open'},
    ...(draftMode()||current()==='video-seated'?[]:[{id:'video',kind:'video',text:sample,time:'09:42',mine:current()==='video-open'}])
  ];
  function transfer(){
    const failed=new URL(location.href).searchParams.get('stage')==='interrupted';
    return `<div class="dv-transfer" role="group" aria-label="Incoming attachment">${icon('file',28)}
      <div><strong>${failed?'Transfer interrupted':'Downloading attachment'}</strong>
      <span>1.4 MB of 3.8 MB</span>${progress(failed?'Transfer interrupted':'Downloading attachment',38)}</div></div>`;
  }
  function bubble(m){
    const receiving=current()==='video-download'&&m.id==='video';
    const title=m.mine?'You':'Maya Chen';
    const outgoing=!!m.clip?.phase;
    const status=outgoing?(phases[m.clip.phase]||errors[m.clip.phase]):m.mine?(m.pending?'Sent':'Delivered'):'';
    const unknown=outgoing&&['preparing','failed','metadata'].includes(m.clip.phase);
    const warning=outgoing&&errors[m.clip.phase]&&m.clip.phase!=='stopped';
    const time=duration(m.clip?.seconds||18);
    const video=`<div class="dv-poster" data-length="${m.clip?.seconds||18}" data-size="${m.clip?.size||3.8}">
      <img src="${poster}" alt="Cabin by a mountain lake">
      ${unknown?'':button('play','Play video with sound, '+time,'play')}
      <span class="dv-clock">${time}</span>${unknown?'':button('expand','Full screen','expand')}</div>
      ${m.clip?.file?'<span class="dt-file">'+icon('file')+'Trail map.pdf · 200 KB</span>':''}
      <div class="dv-caption">${esc(m.text)}${button('info','Video info and actions','more')}</div>`;
    return `<article class="dt-msg dt-video${outgoing?' dv-outgoing':''}${m.mine?' dt-out':''}" data-msg="${m.id}" aria-label="${title}, ${m.time} ${warning?'Not sent. ':''}${esc(status)}" ${outgoing?'tabindex="0" aria-haspopup="dialog" aria-keyshortcuts="Shift+F10"':''}>
      <div class="dt-bubble">${receiving?transfer():video}</div>
      ${outgoing?receipt(m):'<div class="dt-time">'+m.time+(m.mine?icon(m.pending?'check':'doubleCheck',18):'')+'</div>'}</article>`;
  }
  function draft(){
    if(!draftMode())return;
    const failed=stage==='failed',privacy=stage==='metadata',known=stage==='ready',large=known&&total()>25;
    const bar=$('.dt-compose');
    let node=$('.dv-draft');
    if(!node){node=document.createElement('section');node.className='dv-draft';bar.before(node)}
    node.innerHTML=`<div class="dv-item"><img src="${poster}" alt="Video preview"><div><strong>Lake trail.mov</strong>
      <span>${duration(seconds)}${known?' · '+size()+' MB':''}</span></div>${text('trim','Shorten')}${button('remove','Remove video','close')}</div>
      ${file?'<div class="dv-item">'+icon('file')+'<div>Trail map.pdf · 200 KB</div>'+button('file','Remove file','close')+'</div>':''}
      <div class="dv-quality" role="group" aria-label="Video quality">${qualities.map((q,i)=>text('quality-'+i,q,'aria-pressed="'+(i===quality)+'"')).join('')}</div>
      ${known?`<div class="dv-total"><strong>${total().toFixed(1)} MB total</strong>${large?'Message too large':total()>relay?'Direct delivery only':''}</div>`:''}
      ${known&&!large&&total()>1&&total()<=relay?'<p>Older versions of MagHop may refuse messages over 1 MB.</p>':''}
      ${failed?'<div class="dv-total dv-problem"><span>Couldn’t prepare video. Your draft is safe.</span>'+text('retry','Try again')+'</div>':''}
      ${large?'<p>Shorten the video or remove a file to stay within 25 MB.</p>':''}
      <p class="${privacy?'dv-problem':''}">${privacy?esc(errors.metadata):MediaPrivacy.draft(MediaPrivacy.enabled)}</p>`;
    if(privacy)for(const button of node.querySelectorAll('.dv-quality button,[data-video=trim]'))button.disabled=true;
    bar.lastElementChild.disabled=failed||privacy||large;
  }
  function prepare(){
    clearTimeout(preparing);
    stage='preparing';
    draft();
    preparing=setTimeout(()=>{stage='ready';draft()},3200);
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
      <div>${button('sound',muted?'Unmute':'Mute',muted?'silent':'volume')}${button('play','Play video with sound','play')}<button type="button" data-video="cc" aria-label="Captions" aria-pressed="false" title="Captions">${icon('captions',24)}</button></div>
      <div>${text('save','Save to Photos')}${text('files','Save to Files')}${button('share','Share video','share')}</div></div>`);
    player=$('.dv-controls');elapsed=node?offset:savedTime;subtitles=false;
    paint();if(resume)play(player);
    player.querySelector('[data-video=play]').focus({preventScroll:true});
  }
  function confirm(){
    if(stage==='preparing')return post(false);
    if(stage!=='ready'||total()>25)return;
    if(total()<=relay)return post(false);
    const recipient=D.people.find(p=>p.id===state.contact);
    D.present('Send directly?',`<p>${total().toFixed(1)} MB exceeds this relay’s ${limitLabel(relay)} limit. It can only arrive when ${esc(recipient.name)} is reachable directly.</p>
      <p>Older versions of MagHop may refuse messages over 1 MB.</p>${text('send','Send directly')}${text('dismiss','Keep editing')}`);
  }
  function media(){
    D.present('Shared in chat',`<h3>Media</h3><input class="dv-search" type="search" aria-label="Search media" placeholder="Search media">
      ${text('photo','Photos')}${text('videos','Videos')}${text('watch','Lake trail.mov · 0:18')}`);
  }
  function run(key,buttonNode){
    const node=buttonNode.closest('[data-length]');
    if(key.startsWith('quality-')){
      quality=Number(key.slice(-1));
      if(quality!==2||MediaPrivacy.enabled)return prepare();
      clearTimeout(preparing);
      stage='ready';
      return draft();
    }
    const row=buttonNode.closest('.dv-outgoing');
    const item=row?resolve(row):selected;
    switch(key){
      case 'copy':
        D.dismiss();if(!navigator.clipboard)return D.toast('Couldn’t copy.');
        return navigator.clipboard.writeText(item.text).then(()=>D.toast('Copied')).catch(()=>D.toast('Couldn’t copy.'));
      case 'details':{
        const c=item.clip,unknown=['preparing','failed','metadata'].includes(c.phase);
        return D.present('Message info','<p>Lake trail.mov · '+duration(c.seconds)+(unknown?'':' · '+c.size+' MB')+'</p>'+
          (c.file?'<p>Trail map.pdf · 200 KB</p>':'')+'<p>'+esc(phases[c.phase]||errors[c.phase])+'</p>');
      }
      case 'stop':
        D.dismiss();if(pending(item.clip.phase))transition(item,'stopped','Sending stopped.');return;
      case 'direct':
        item.clip.direct=true;return transition(item,'queued','Message queued.');
      case 'retry-send':
        D.dismiss();return item.clip.direct?transition(item,'queued','Message queued.'):transition(item,'preparing','Preparing video.');
      case 'edit':
        D.dismiss();return editMessage(item);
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
        if(row)return menu(row);
        const bubble=buttonNode.closest('.dt-video');
        const video=bubble.querySelector('.dv-poster').dataset;
        return D.present('Message info','<p>Lake trail.mov · '+duration(video.length)+' · '+video.size+' MB</p>'+
          (bubble.querySelector('.dt-file')?'<p>Trail map.pdf · 200 KB</p>':'')+'<p>Direct delivery</p>'+
          text('save','Save to Photos')+text('files','Save to Files')+text('share','Share video'));
      }
      case 'trim':return D.present('Shorten video',`<p>${MediaPrivacy.trim(MediaPrivacy.enabled)}</p><img src="${poster}" alt="Video preview" style="width:100%;border-radius:12px">
        <label>End time <output>${duration(seconds)}</output><input type="range" min="1" max="18" value="${seconds}" aria-label="End time"></label>${text('done','Done')}${text('dismiss','Cancel')}`);
      case 'done':seconds=Number($('#duo-sheet input').value);D.dismiss();return prepare();
      case 'remove':D.show('open');$('#duo-draft').value=caption;$('#duo-draft').dispatchEvent(new Event('input',{bubbles:true}));return;
      case 'file':file=!file;D.dismiss();return draft();
      case 'retry':return prepare();
      case 'send':D.dismiss();return post(true);
      case 'dismiss':return D.dismiss();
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
    messages,bubble,draft,confirm,media,preview,pause,setup,resolve,menu,start,
    isDraft:draftMode,readyClip,caption:()=>caption,setCaption:value=>caption=value,
    begin(){restore={text:state.drafts[state.contact]||sample};D.show('video-draft')},
    attachFile:()=>D.present('Files',file?'<p>Trail map.pdf is already attached.</p>':text('file','Add Trail map.pdf')),
    enter(){
      if(current()==='video-seated')full();
      if(readyClip()&&savedTime){player=$('.dv-poster');elapsed=savedTime;paint()}
      const stageName=new URL(location.href).searchParams.get('stage');
      if(draftMode()&&stageName==='failed'){stage='failed';draft()}
      else if(draftMode()&&stage==='preparing'&&!new URL(location.href).searchParams.has('board'))prepare();
    },
    leave(){
      if(player&&(readyClip()||current()==='video-seated'))savedTime=elapsed;
      clearTimeout(preparing);stage='ready';closePlayer();
    }
  };
})();
