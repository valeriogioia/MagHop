/* MH-011. Local controls, sample contacts and an original 32-frame GIF. */
(() => {
  const $ = id => document.getElementById(id);
  const root = document.documentElement, query = new URLSearchParams(location.search);
  const exportMode = query.has('board');
  const units = {iphone:['iPhone',393,852], ipad:['iPad',1194,834], mac:['Mac',1336,822], duo:['iPhone Duo',466,678]};
  const scenes = {
    chat:['In chat','Tap the picture to pause or replay. Open the corner control for a larger view. The GIF badge stays legible over every frame.'],
    draft:['Before sending','The attachment is a GIF. Remove it, edit the caption or send the sample. No quality selector or video conversion.'],
    delivered:['Delivered','Keep the caption with its original GIF. The receipt belongs to the whole message.'],
    viewer:['Full screen','The picture fits without cropping. Play or pause anywhere on it. Save keeps the animation. Share opens the system sheet.'],
    relay:['Over the relay limit','Keep the draft unless the sender accepts direct delivery. Use the actual relay limit. This example uses 256 KB.'],
    limit:['Over 25 MB','The limit applies to the whole encoded message. Keep the text, disable Send and offer removal.'],
    previews:['Previews','Use GIF in Chats and quotes. Only the full notification preview can include GIF. Hidden previews keep the generic text.'],
    manual:['At rest','The first frame remains visible. Tap to play again. Leaving the conversation stops playback.'],
    private:['Remove metadata','Remove private details from the outgoing copy while preserving every frame and its timing.'],
    failed:['Privacy failure','Keep the unsent draft and block the original. Remove the item or choose another.'],
    large:['Largest text','Wrap the caption, time and status. Keep GIF controls clear of the text and the fold.']
  };
  const names = ['maya','luca','noor','eli','sofia','kai','ada','ines'];
  const contacts = SavedContacts.create();
  const notes = ['GIF','See you by the lake.','I’ll take that one.','Trail map.pdf','Have a good trip!','I’ll bring coffee.','Back in range now.','Cedar trail is clear.'];
  const dates = ['09:42','09:31','09:17','08:54','Yesterday','Yesterday','Monday','Sunday'];
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  let device = Object.hasOwn(units,query.get('device'))?query.get('device'):'iphone';
  let scene = Object.hasOwn(scenes,query.get('scene'))?query.get('scene'):'chat';
  let theme = query.get('theme')==='glass'?'glass':'pop', mode=query.get('scheme')==='dark'?'dark':'light';
  let caption = 'Flying over the ridge!', source = 'media', removed=false, overlay='', previous='chat';
  let paused=false, observer, player, elapsed=0, timer=0, last=0, visible=false, mutedPreview=0;
  let resting=scene==='manual', running=false, textOnly=false;
  const manual = () => $('behavior').value!=='auto' || reduce.matches;
  const escape = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
  const paths = {
    back:'m15 4-8 8 8 8', close:'M5 5l14 14M19 5 5 19', arrow:'M12 20V4m-7 7 7-7 7 7',
    search:'M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0Zm-2 6 6 6', plus:'M4 12h16M12 4v16',
    expand:'M14 4h6v6m0-6-7 7M10 20H4v-6m0 6 7-7', pause:'M8 5v14m8-14v14',
    save:'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5', share:'M12 15V2m-5 5 5-5 5 5M7 10H4v11h16V10h-3',
    paper:'M19 11 11 19A5.6 5.6 0 1 1 3 11l8-8a4.25 4.25 0 0 1 6 6l-7 7a2.1 2.1 0 1 1-3-3l7-7',
    check:'M2 12l4 4 9-9m-4 7 2 2 9-9', more:'M4 12h.2M12 12h.2M20 12h.2',
    info:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 11v6m0-10h.1',
    mic:'M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0ZM5 11a7 7 0 0 0 14 0M12 18v4',
    gear:'M10 2h4l.6 2.7 2 .8 2.3-1.2 2.6 2.7-1.4 2.3.8 2.1 2 .4v3l-2.8.6-.7 1.6 1.2 2-2.4 2.4-2.3-1.3-2 .7-.4 2.2h-3.6l-.6-2.5-2-.9-2 1.2-2.5-2.5 1.4-2.3-.9-1.9-2.3-.4v-3.5l2.5-.5.8-2.1-1.1-2L6 4l2.1 1.3L10 4Z M16 12a4 4 0 1 1-8 0 4 4 0 1 1 8 0Z',
    side:'M2 4h20v16H2ZM9 4v16', wifi:'M2 9Q12 0 22 9M6 13q6-6 12 0M10 17q2-2 4 0'
  };
  const icon = (id,size=22) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${id==='more'?4:id==='pause'?3:1.9}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${paths[id]}"/></svg>`;
  const button = (key,label,inner,cl='') => `<button data-action="${key}" aria-label="${escape(label)}" class="${cl}">${inner}</button>`;
  const avatar = id => {
    const p = contacts.find(item=>item.id===id);
    return `<span aria-hidden="true" class="face ${id==='maya'?'live':''}" ${AvatarTone.attrs(p.addr,id)}>${p.name.split(' ').map(s=>s[0]).join('')}</span>`;
  };
  const stamp = sent => `<div class="when">09:42 ${sent?icon('check',16)+(device==='mac'||device==='ipad'?' Delivered':''):''}</div>`;
  const badge = () => '<span class="gif-tag">GIF</span>';
  const sticker = () => `<span class="mini-pic">${badge()}</span>`;
  const drafting = () => ['draft','private','failed','limit','relay'].includes(scene);
  const mac = () => device==='mac', duo=()=>device==='duo', wide=()=>mac()||device==='ipad';

  function sidebar(){
    const active = textOnly?'You: '+escape(caption):scene==='delivered'?'You: GIF':drafting()?'Draft · GIF':'GIF';
    return `<section class="sidebar">
      ${mac()?'<div class="traffic-lights"><i></i><i></i><i></i></div>':''}
      <div class="side-title"><b>Chats</b>${mac()?'':icon('gear')}<em>${icon('plus')}</em></div>
      <div class="connected">Connected</div><div class="search-mock">${icon('search',16)}Search chats</div>
      <div class="filter"><strong>All</strong><strong>Unread</strong><span>Contacts</span>↻</div>
      <div class="directory">${names.map((id,k)=>`<div class="contact">${avatar(id)}<div><strong>${contacts.find(p=>p.id===id).name}</strong><time>${dates[k]}</time><p>${k===0?active:notes[k]}</p></div></div>`).join('')}
      </div><div class="profile"><i ${AvatarTone.attrs(null,'self')}>AM</i><div>Alex Morgan<small>My profile</small></div>${mac()?icon('gear'):''}</div>
    </section>`;
  }
  function status(){
    if (mac()) return '';
    const battery = '<i class="battery"></i>';
    return duo()?`<aside class="rail"><i class="lens"></i><strong>9:42</strong>${icon('wifi')}${battery}${icon('back',28)}${icon('search')}${icon('info')}${icon('more')}</aside>`:
      `<div class="sys"><span>9:42${wide()?'　Fri Dec 18':''}</span>${icon('wifi',19)}${battery}</div>`;
  }
  function header(){
    return `<header class="person">${duo()?'':icon(wide()?'side':'back',wide()?20:24)}${avatar('maya')}
      <span><strong>Maya Chen</strong><small>Connected</small></span>
      ${duo()?'':icon('search',20)+icon('info',20)+icon('more',20)}</header>`;
  }
  function picture(full=false){
    return `<div class="picture">${button('play','Animated picture'+(caption?', '+caption:''),'<span class="frame"></span>'+badge()+'<span class="transport"></span>','player')}
      ${full?'':button('view','Open full screen',icon('expand',20),'expand')}</div>`;
  }
  function bubble(){
    const sent=scene==='delivered', text=escape(caption);
    return `<div class="message animated ${sent?'sent':''}">${picture()}${text?`<div class="caption" aria-hidden="true">${text}</div>`:''}</div>${stamp(sent)}`;
  }
  function previews(){
    const title = mutedPreview===2?'MagHop':'Maya Chen';
    const body = mutedPreview?'New message':'GIF';
    return `<div class="preview-content"><h2>Notification previews</h2>
      ${['Name and message','Name only','No preview'].map((name,k)=>button('preview'+k,name,name+(mutedPreview===k?icon('check'):''))).join('')}
      <div class="banner"><img src="../mockups/mvp-app-icon.png" alt=""><div><strong>${title}</strong>${body}</div><small>now</small></div>
      <h2>Chats</h2><div class="sample">${avatar('maya')}<div><strong>Maya Chen</strong>GIF</div><time>09:42</time></div>
      <h2>Reply</h2><div class="message sent"><div class="quote"><div><strong>Maya Chen</strong>GIF</div>${sticker()}</div>See you up there!</div></div>`;
  }
  function tray(){
    const large=scene==='limit', failed=scene==='failed';
    const note = source==='files'?'Added from Files. This GIF keeps its original metadata.':
      failed?'Couldn’t remove metadata. Remove this GIF or choose another.':
      scene==='private'?'Date, location and camera details will be removed.':'This GIF keeps its metadata, including date and location.';
    return `<div class="tray"><div>${sticker()}<div><strong>GIF</strong><small>${large?'26.6 MB':'284 KB'}</small></div>
      ${button('remove','Remove GIF',icon('close',17))}</div>
      <p class="${failed?'warn':''}">${note}</p>
      ${large?'<p class="warn"><strong>Message too large</strong>Remove a file to stay within 25 MB.</p>':''}</div>`;
  }
  function compose(){
    const has=drafting()&&!removed;
    return `<footer class="compose">${has?tray():''}<div class="edit">
      ${button('attach',mac()?'Attach File…':'Add attachment',icon('paper',25))}
      <textarea rows="1" placeholder="Message" aria-label="Message">${drafting()?escape(caption):''}</textarea>
      <button data-action="send" class="send" aria-label="${drafting()?'Send':'Voice note'}" ${has&&['failed','limit'].includes(scene)?'disabled':''}>${icon(drafting()?'arrow':'mic',23)}</button>
    </div></footer>`;
  }
  function thread(){
    const text=(body,sent,time)=>`<div class="message ${sent?'sent':''}">${body}</div><div class="when">${time} ${sent?icon('check',16):''}</div>`;
    return `<section class="conversation">${header()}
      <div class="log"><div class="flow">
       <div class="date">Today</div>
       ${wide()?text('Looks like a perfect morning.',true,'09:35'):''}
       ${text('Made it to the top!',false,'09:38')}
       ${text('How’s the view?',true,'09:40')}
       ${drafting()||scene==='delivered'?text('I feel like I could fly.',false,'09:41'):''}
       ${drafting()?'':textOnly?text(escape(caption),true,'09:42'):bubble()}
      </div></div>${compose()}</section>`;
  }
  function viewer(){
    return `<section class="viewer"><div>${button('back','Close',icon('close'))}<strong>${previous==='delivered'?'You':'Maya Chen'}</strong><span>09:42</span></div>
      ${picture(true)}<footer>${button('save','Save GIF',icon('save')+(mac()?'Save…':'Save'))}${button('share','Share GIF',icon('share')+'Share')}</footer></section>`;
  }
  function dialog(){
    const body={
      relay:'<h2>Send directly?</h2><p>This message is 284 KB. The relay accepts up to 256 KB. MagHop can only send it when Maya Chen is reachable directly.</p>'+button('direct','Send directly','Send directly'),
      share:'<h2>Share GIF</h2><p>AirMail.gif · 284 KB</p>'+button('copy','Share sample','Preview sharing'),
      attach:'<h2>Add attachment</h2>'+button('media','Photo library','Photo library')+button('files','Files','Files')+button('media','Paste GIF','Paste GIF'),
      save:'<h2>Save GIF</h2><a href="airmail.gif" download="AirMail.gif" data-download>Save to Files</a>'+button('photo','Save to Photos','Save to Photos')
    };
    return overlay?`<div class="veil"><section role="dialog" aria-modal="true" aria-label="GIF actions">${body[overlay]}${button('cancel',overlay==='relay'?'Keep editing':'Cancel',overlay==='relay'?'Keep editing':'Cancel')}</section></div>`:'';
  }
  /** A 4 × 8 strip decoded from the bundled GIF gives deterministic pause and traversal counts. */
  function draw(){
    const n=Math.floor(elapsed/60)%32;
    player.style.backgroundPosition=((n%4)*100/3)+'% '+(Math.floor(n/4)*100/7)+'%';
  }
  function update(){
    if(!player)return;
    const mark = document.querySelector('.transport'), control=player.parentElement;
    mark.innerHTML=running?icon('pause',15):'<i></i>';
    control.setAttribute('aria-description', running?'Pause':paused?'Resume':'Replay');
    control.title=control.getAttribute('aria-description');
    control.dataset.playing=String(running);
  }
  function stop(){
    cancelAnimationFrame(timer);last=0;running=false;update();
  }
  function tick(now){
    if (!running)return;
    if(last)elapsed+=now-last;
    last=now;
    if(elapsed>=1920*(manual()?1:3)){
      resting=true;paused=false;elapsed=0;stop();draw();return;
    }
    draw();timer=requestAnimationFrame(tick);
  }
  function play(){
    if (!player||!visible||document.hidden||overlay||running)return;
    running=true;resting=paused=false;last=0;update();timer=requestAnimationFrame(tick);
  }
  function observe(){
    player=document.querySelector('.frame');visible=false;
    if(!player)return;
    if(exportMode&&!resting){elapsed=540;running=true}
    draw();update();
    if(exportMode)return;
    observer=new IntersectionObserver(([entry])=>{
      visible=entry.isIntersecting&&entry.intersectionRatio>0;
      if(!visible){stop();if(manual()){elapsed=0;draw()}return}
      if(!paused&&!resting&&!manual()&&!exportMode)play();
    });
    observer.observe(player);
  }
  function fit(){
    const area=$('demo'), [,w,h]=units[device];
    const factor=exportMode?1:Math.min((area.clientWidth-34)/w,(area.clientHeight-34)/h,1.15);
    $('artboard').style.cssText=`width:${w}px;height:${h}px;transform:translate(-50%,-50%) scale(${factor})`;
  }
  function group(id,choices,selected){
    $(id).innerHTML=Object.entries(choices).map(([v,name])=>`<button data-value="${v}" aria-pressed="${v===selected}">${name}</button>`).join('');
  }
  function render(){
    stop();observer?.disconnect();
    Object.assign(root.dataset,{theme,mode,device,scene});
    group('devices',Object.fromEntries(Object.entries(units).map(([key,[name]])=>[key,name])),device);
    group('themes',{pop:'Pop',glass:'Glass'},theme);group('modes',{light:'Light',dark:'Dark'},mode);
    $('scene').value=scene;
    $('description').textContent=scenes[scene][1];
    $('behaviorNote').textContent=manual()?'Rest on the first frame. Tap to play once.':'Play three times in view, then rest on the first frame.';
    $('board').href='boards/'+theme+'-'+mode+'/'+device+'-'+scene+'.png';
    $('board').hidden=!['chat','draft','viewer','relay','limit','previews','manual','delivered'].includes(scene);
    $('screen').innerHTML=`<div class="workspace" ${overlay?'inert':''}>${scene==='viewer'?(duo()?status():'')+viewer():status()+(wide()?sidebar():'')+(scene==='previews'?previews():thread())}</div>${dialog()}<span class="feedback" role="status"></span>`;
    fit();observe();
    const log=document.querySelector('.log');if(log)log.scrollTop=log.scrollHeight;
    document.querySelector('.veil button')?.focus({preventScroll:true});
    const editor=document.querySelector('textarea');if(editor)grow(editor);
    if(!exportMode)try{history.replaceState(null,'',`?device=${device}&scene=${scene}&theme=${theme}&scheme=${mode}`)}catch{}
  }
  function grow(editor){
    editor.style.height='auto';
    editor.style.height=Math.min(108,Math.max(42,editor.scrollHeight+2))+'px';
  }
  function open(id,keepCaption=false){
    scene=id;elapsed=0;paused=false;resting=id==='manual';overlay=id==='relay'?'relay':'';
    if(!keepCaption){textOnly=false;caption='Flying over the ridge!';removed=false;source='media'}
    render();
  }
  function notify(text){
    const target=document.querySelector('.feedback');target.textContent=text;
    setTimeout(()=>target.textContent='',2100);
  }
  function action(key){
    if(key==='play'){
      if(running){paused=true;stop()}else play();
      return;
    }
    if(key==='view'){previous=scene;open('viewer',true);document.querySelector('.viewer button').focus();return}
    if(key==='back'){open(previous,true);document.querySelector('.expand')?.focus();return}
    if(key==='remove'){removed=true;render();document.querySelector('textarea').focus();return}
    if(key==='send'){
      if(!drafting()){notify('Choose a GIF to try this example.');return}
      if(removed && !caption.trim()){notify('Add a message first.');return}
      if(!removed && scene==='relay'){overlay='relay';render();return}
      textOnly=removed;open('delivered',true);return;
    }
    if(key==='direct'){open('delivered',true);return}
    if(key==='attach'&&mac()){
      // The OS file picker is represented by a local selection. No custom chooser.
      action('media');notify('Sample GIF selected.');return;
    }
    if(key==='attach'||key==='save'||key==='share'){
      if(key==='save'&&mac()){
        const link=document.createElement('a');link.href='airmail.gif';link.download='AirMail.gif';link.click();return;
      }
      overlay=key;render();return;
    }
    if(key==='media'||key==='files'){
      source=key;removed=false;textOnly=false;open('draft',true);return;
    }
    if(key==='cancel'||key==='copy'||key==='photo'){
      const sourceAction=overlay==='relay'?'send':overlay;
      overlay='';render();document.querySelector('[data-action="'+sourceAction+'"]')?.focus();if(key!=='cancel')notify('Preview only. No data leaves this device.');return;
    }
    if(key.startsWith('preview')){mutedPreview=Number(key.slice(-1));render()}
  }
  document.addEventListener('click',e=>{
    const v=e.target.closest('[data-value]'),a=e.target.closest('[data-action]');
    if(v){
      if(v.parentElement.id==='devices'){device=v.dataset.value;if(mac())source='media'}
      if(v.parentElement.id==='themes')theme=v.dataset.value;
      if(v.parentElement.id==='modes')mode=v.dataset.value;
      render();
    }else if(a)action(a.dataset.action);
    else if(e.target.closest('[data-download]'))setTimeout(()=>action('cancel'),100);
  });
  document.addEventListener('input',e=>{if(e.target.matches('textarea')){caption=e.target.value;grow(e.target)}});
  document.addEventListener('keydown',e=>{
    if(!overlay&&e.target.matches('textarea')&&(e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='v'){
      e.preventDefault();action('media');notify('Sample GIF pasted.');return;
    }
    if(e.key==='Tab'&&overlay){
      const items=Array.from(document.querySelectorAll('.veil button,.veil a'));
      if(e.shiftKey&&e.target===items[0]){e.preventDefault();items.at(-1).focus()}
      else if(!e.shiftKey&&e.target===items.at(-1)){e.preventDefault();items[0].focus()}
    }
    if(e.key==='Escape'){if(overlay)action('cancel');else if(scene==='viewer')action('back')}
    if(e.code==='Space'&&player&&e.target===document.body){e.preventDefault();action('play')}
    if(e.key==='Enter'&&e.target.matches('textarea')&&(mac()?!e.shiftKey:e.metaKey)){
      e.preventDefault();document.querySelector('.send')?.click();
    }
  });
  document.addEventListener('visibilitychange',()=>{
    if(document.hidden){stop();if(manual()&&player){elapsed=0;draw()}}else if(!paused&&!resting&&!manual()&&!exportMode)play();
  });
  function motion(){paused=false;resting=manual();elapsed=0;render()}
  reduce.addEventListener('change',motion);
  window.addEventListener('resize',fit);
  $('behavior').onchange=motion;
  $('scene').innerHTML=Object.entries(scenes).map(([key,[label]])=>`<option value="${key}">${label}</option>`).join('');
  $('scene').onchange=e=>open(e.target.value);
  root.toggleAttribute('data-export',exportMode);
  open(scene);
})();
