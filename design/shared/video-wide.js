/* Video examples extend the Mac and iPad chat fixtures. Never open a dropped file,
   use a camera, save a file or transmit data from this design reference. */
(() => {
  const pad=Boolean(window.PadScenes), catalog=window.PadScenes||window.MacScenes;
  const scenes={
    attach:['Attach a video',pad?'Photo library and Camera both support photos and videos. Files accepts a movie too.':'Attach File… opens the system picker. Dropping or pasting a video uses the same composer.'],
    draft:['Video draft','One video, text and optional files share the 25 MB limit. Small is the default. Remove metadata is off.'],
    'draft-private':['Video draft · Remove metadata on','Remove date, location and camera details from the outgoing copy at every quality, including Original. Keep the source unchanged.'],
    ...(pad?{files:['Video from Files','Files sends the original bytes with metadata intact, even with Remove metadata on. Keep quality and trim controls out of this tray.']} : {}),
    ...(pad?{keyboard:['Video and keyboard','Keep Chats and the conversation side by side. Keep the draft and Send above the keyboard. Press ⌘ Return to send.']} : {}),
    trim:['Shorten video','Remove metadata is off. Keep the details when preparing the trimmed copy. Cancel leaves the previous selection intact.'],
    'trim-private':['Shorten video · Remove metadata on','Remove metadata from the trimmed copy, even with Original quality. Cancel leaves the previous selection intact.'],
    'metadata-error':['Video metadata removal failed','Block Send. Offer Remove video and preserve the caption and other files. Never send an unprocessed copy as a fallback.'],
    preparing:['Preparing video','Keep the text editable. Cancel stops preparation and retains the draft. The received size is unknown until preparation finishes.'],
    cancelled:['Video preparation cancelled','Keep the original video and caption. Offer Prepare again and Remove.'],
    failed:['Video preparation failed','Keep the draft. Try again, shorten the original or remove the video.'],
    limit:['Video over the limit','Even Small can exceed 25 MB when combined with other files. Shorten the video or remove a file.'],
    direct:['Send video directly','Apply the relay’s actual limit to the whole message. Explain the compatibility risk for recipients using MagHop 0.1.0.'],
    waiting:['Video waiting for link','Waiting for a direct path is separate from preparing the local video. Stop sending ends the retry window.'],
    send:['Sending video','Use confirmed transfer progress. The local poster stays visible. Stop sending keeps the unsent message.'],
    sent:['Sent video','A sent video keeps its full frame, caption, files and one receipt. Open the receipt for details.'],
    receive:['Receiving video','Keep an incoming transfer neutral. Only its size and progress are known.'],
    interrupted:['Video transfer interrupted','Offer Try again. Resume if the transport can continue the same resource. Otherwise show progress from the start.'],
    checking:['Checking video','Complete the integrity and format checks locally before creating a poster or enabling playback.'],
    chat:['Video in chat','Tap Play for sound. Quote the video with a short label. Keep the reaction separate from its receipt.'],
    inline:['Inline video','Playback pauses when the bubble leaves view or the app loses the foreground. This still-frame demo simulates timing and controls.'],
    player:['Video player',pad?'Open full screen at the same position. Show subtitles only when the file contains them.':'Open a player window. Use Space to play or pause and the arrow keys to seek five seconds. Escape returns to the chat.'],
    save:['Save video',pad?'Save Video requests access to add to Photos when necessary. Save to Files opens the document picker.':'Save… opens a system save panel with the original filename and extension.'],
    unsupported:['Unsupported video','A checked file can still be saved or shared if the format cannot play here.'],
    missing:['Video removed','Keep the caption and receipt when the local video is gone. Remove Play, Save and Share.'],
    info:['Video message info','Show each attachment, total message size, the route used and timing.'],
    delete:['Remove video','Remove only the local copy after confirmation. A copy already exported or sent stays elsewhere.'],
    media:['Shared videos','In Shared in chat, choose Media and filter by Videos. Find a clip by its caption or filename.']
  };
  for(const [id,entry] of Object.entries(scenes))catalog.Messages['video-'+id]=entry;
  const app=document.getElementById('app');
  if(!app)return; // The board galleries use the catalog only.

  const $=selector=>app.querySelector(selector);
  const scope=pad?'mh':'mac', icon=(id,size=18)=>M.icon(id,size);
  const caption='The bridge is open again.', filename='Lake trail.mov';
  const picture='<img src="shared/chat/cabin.jpg" alt="">';
  const qualities=['Small','Medium','Original'];
  const compose=['draft','files','keyboard','trim','preparing','cancelled','failed','metadata-error','limit','direct'];
  const incoming=['receive','interrupted','checking'];
  const outgoing=['waiting','send','sent'];
  const screen=()=>M.state.screen.startsWith('video-')?M.state.screen.slice(6).replace(/-private$/,''):'';
  /** Keep the reference links in sync with the current source and privacy setting. */
  function go(page){
    if(page==='draft'&&v.fromFiles)page='files';
    else if(MediaPrivacy.enabled&&['draft','trim'].includes(page))page+='-private';
    M.go('video-'+page);
  }
  const time=seconds=>'0:'+String(Math.floor(seconds)).padStart(2,'0');
  const label=seconds=>seconds+' second'+(seconds===1?'':'s');
  const control=(action,title,cls='',attrs='')=>`<button type="button" class="${cls}" data-video="${action}" ${attrs}>${title}</button>`;
  const glyph=(action,symbol,name,cls='')=>control(action,icon(symbol,20),cls,`aria-label="${name}" title="${name}"`);
  let v={},clock,job;

  /** Opening a board gives a stable sample. Following a link preserves caption, quality and playback position. */
  function enter(id,fixture,owner,sampleFile,previous){
    clearTimeout(job);
    pause();
    const page=screen();
    if(!page){v={};return}
    if(fixture&&compose.includes(page)){
      MediaPrivacy.enabled=id.endsWith('-private')||['metadata-error','files'].includes(page);
    }
    if(fixture||!v.owner||v.owner!==owner){
      v={owner,sampleFile,quality:0,seconds:18,fromFiles:page==='files',file:page!=='files'&&(compose.includes(page)||page==='info'||page==='sent'),
        largeFile:page==='limit',elapsed:['inline','player','save'].includes(page)?6:0,
        returnTo:'chat',muted:false,subtitles:false,reacted:true,stopped:false};
      if(fixture&&compose.includes(page)){owner.draft=caption;owner.preview=true}
    }
    if(page==='media'||(page==='player'&&previous==='video-media'))v.returnTo='media';
    if(page==='trim'){v.start=0;v.end=Math.max(1,v.seconds-5)}
    if(page==='preparing')v.progress=42;
    if(page==='send'||page==='waiting')v.stopped=false;
    v.overlay='';
  }

  /** Sizes are deterministic fixtures. Production uses the final encoded LXMF message size. */
  function sizes(){
    const video=v.fromFiles?16:Math.round([3.8,9.6,28.4][v.quality]*v.seconds/18*10)/10;
    const total=video+(v.file?(v.largeFile?22.1:.124):0);
    return {video:video.toFixed(1)+' MB',total:total.toFixed(1)+' MB',over:total>25};
  }

  /** Use the existing caption field, send command and text limit while the tray is present. */
  function updateSend(button,overText){
    if(!compose.includes(screen()))return;
    button.classList.remove('idle');
    button.dataset.act='send';
    button.setAttribute('aria-label','Send message');
    button.title='Send message';
    button.innerHTML=icon('arrow',19);
    button.disabled=overText||sizes().over||!['draft','files','keyboard','limit'].includes(screen());
  }

  function trySend(){
    if(!compose.includes(screen()))return false;
    if(!$('.'+scope+'-entry .go')?.disabled)go('direct');
    return true;
  }

  /** Simulate a file handoff using the declared type only. Keep real file contents out of the preview. */
  function pick(files){
    const videos=Array.from(files).filter(f=>f.type.startsWith('video/')||/\.(mov|mp4|m4v|webm|mkv)$/i.test(f.name));
    if(!videos.length){
      if(!compose.includes(screen()))return false;
      if(Array.from(files).some(f=>f.type.startsWith('image/')))M.toast('Send photos separately from a video.');
      else {v.file=true;M.render()}
      return true;
    }
    if(Array.from(files).some(f=>f.type.startsWith('image/'))){
      M.toast('Send photos separately from a video.');return true;
    }
    if(videos.length>1||compose.includes(screen())){M.toast('Only one video per message.');return true}
    go('draft');
    if(v.owner.files.some(f=>f.type==='photo')){M.go('chat');M.toast('Remove the photo before adding a video.');return true}
    v.file=files.length>1||v.owner.files.length>0;
    v.owner.files=[];
    prepare();
    M.toast('Preview only · Using a sample video');
    return true;
  }

  /** Stay in the same composer while the operation is cancellable. */
  function prepare(){
    go('preparing');
    job=setTimeout(()=>{if(screen()==='preparing')go(sizes().over?'limit':'draft')},2200);
  }

  function meter(percent,name){
    return `<progress value="${percent}" max="100" aria-label="${name}">${percent}%</progress>`;
  }

  /** Extend the attachment tray with a poster, quality and a separate total. */
  function tray(page){
    const {video,total,over}=sizes(),busy=page==='preparing';
    const problem=['failed','cancelled'].includes(page),blocked=page==='metadata-error';
    const name=blocked||v.fromFiles?'Lake.mp4':filename;
    const status=busy?`<strong>Preparing video… 42%</strong>${meter(42,'Preparing video')}`:
      problem?`<strong>${page==='failed'?'Couldn’t prepare video':'Preparation cancelled'}</strong>${control('prepare',page==='failed'?'Try again':'Prepare again','vw-link')}`:
      `<strong>${name}</strong><span>${time(v.seconds)} · ${video}</span>`;
    const controls=blocked||v.fromFiles?'':busy?control('cancel-prepare','Cancel','vw-link'):
      `<label class="vw-quality"><span>Quality</span><select data-quality aria-label="Video quality">${qualities.map((q,i)=>`<option ${v.quality===i?'selected':''}>${q}</option>`).join('')}</select></label>${control('trim','Shorten','vw-link')}`;
    const warn=over?`<strong>Message too large</strong> ${v.quality===0?'Shorten the video or remove a file to stay within 25 MB.':'Choose Small, shorten the video or remove a file to stay within 25 MB.'}`:
      'Over the 256 KB relay limit. Send directly when connected.';
    return `<section class="vw-tray" aria-label="Video draft">
      <div class="vw-file">${v.fromFiles?icon('file',26):'<div class="vw-thumb">'+picture+'</div>'}
        <div class="vw-name" role="status">${status}</div>${controls}${blocked?control('remove','Remove video','vw-link'):glyph('remove','close','Remove video')}</div>
      ${v.file?`<div class="vw-file vw-extra">${icon('file',20)}<strong>${v.largeFile?'Trail archive.zip':'Trail map.pdf'}</strong><span>${v.largeFile?'22.1 MB':'124 KB'}</span>${glyph('remove-file','close','Remove file')}</div>`:''}
      ${busy||problem||blocked?'':`<div class="vw-charge ${over?'vw-alert':''}"><strong>${total} total</strong><span>${warn}</span></div>`}
      ${blocked?`<div class="vw-charge vw-alert" role="alert">${icon('alert',18)}<span>${MediaPrivacy.error(name)}</span></div>`:
        `<div class="vw-meta">${MediaPrivacy.draft(MediaPrivacy.enabled,v.fromFiles)}</div>`}
    </section>`;
  }

  /** A partially received resource has neither a poster nor video-specific metadata. */
  function receive(page){
    const checking=page==='checking',interrupted=page==='interrupted';
    const title=checking?'Checking attachment…':interrupted?'Transfer interrupted':'Downloading attachment…';
    const progress=checking?'3.8 MB':'1.6 MB of 3.8 MB';
    return `<div class="vw-transfer" role="status">${icon(checking?'clock':interrupted?'alert':'download',23)}
      <div class="vw-name"><strong>${title}</strong><span>${progress}</span>${checking?'':meter(42,'Downloading attachment')}</div>
      ${interrupted?control('resume','Try again','vw-link'):''}</div>`;
  }

  /** Keep original proportions and a single accessible play target. */
  function poster(){
    return `<div class="vw-poster">${picture}
      ${control('play-inline',icon('play',25),'vw-start',`aria-label="Play video with sound, ${label(v.seconds)}"`)}
      <span class="vw-length">${time(v.seconds)}</span>${glyph('player','expand',pad?'Full screen':'Open in window','vw-expand')}
    </div>`;
  }

  /** Restore receipt and local transfer state below the media. */
  function transfer(page){
    if(page==='sent')return control('info','09:42 · '+icon('done',14)+' Delivered','stamp');
    if(v.stopped)return `<div class="vw-state"><strong>Not delivered: Sending stopped.</strong>${control('send','Try again','vw-link')}</div>`;
    const waiting=page==='waiting',size=sizes().total;
    return `<div class="vw-state"><div role="status">${waiting?'Waiting for path':`Sending 1.6 MB of ${size}${meter(41,'Sending video')}`}</div>${control('stop','Stop sending','vw-danger')}</div>`;
  }

  function textBubble(text,mine=false,quote=false){
    return `<div class="vw-msg ${mine?'mine':''}"><div class="bubble">${quote?control('jump','<b>'+M.esc(v.owner.name)+'</b>Video · 0:18','quoted'):''}${text}</div>
      <span class="stamp">${mine?(quote?'09:42':'09:38')+' · '+icon('done',14)+' Delivered':'09:40'}</span></div>`;
  }

  /** The chat demo reuses the real message column, receipt styles, colors and composer. */
  function conversation(page){
    const header='<div class="dayline">Today</div>';
    if(compose.includes(page)||page==='attach'){
      return header+textBubble('Which trail did you take?',true)+textBubble('The one by the lake. Is the bridge open?');
    }
    if(incoming.includes(page))return header+textBubble('How does the trail look?',true)+
      `<div class="vw-msg"><div class="bubble">${receive(page)}</div></div>`;
    const mine=outgoing.includes(page),unsupported=page==='unsupported',missing=page==='missing'||v.removed;
    const video=page==='inline'?player(false):poster();
    const clip=missing?`<div class="vw-transfer">${icon('file',24)}Video no longer on this device.</div>`:
      unsupported?`<div class="vw-transfer">${icon('file',25)}<div class="vw-name"><strong>Can’t play this format</strong><span>Trail.webm · 3.8 MB</span></div></div>
        <div class="vw-options">${control('save',pad?'Save to Files':'Save…','vw-link')}${control('share','Share…','vw-link')}</div>`:video;
    const text=mine?(v.sentCaption??caption):caption;
    const attachment=mine&&v.file?'<div class="vw-extra">'+icon('file',20)+' Trail map.pdf · 124 KB</div>':'';
    const reply=page==='chat'?textBubble('Let’s take that route.',true,true):'';
    const reaction=!mine&&page==='chat'&&v.reacted?control('unreact','❤️','react-badge','aria-label="Remove heart reaction"'):'';
    const stamp=mine?transfer(page):control('info','09:41 '+icon('info',13),'stamp','aria-label="09:41, Message info"');
    return header+textBubble(mine?'Is the bridge open?':'How does the trail look?',!mine)+
      `<div class="vw-msg vw-video ${mine?'mine':''}"><div class="bubble ${unsupported||missing?'':'picture'}">${clip}${attachment}<p>${M.esc(text)}</p>${reaction}</div>${stamp}</div>`+reply;
  }

  /** Player shows an illustrative frame and simulates scrubbing, captions and the media clock. */
  function player(wide){
    const header=wide?`<div class="vw-top">
      ${glyph('close-player','close','Close player')}<strong>${filename}</strong>
      ${glyph('save','download',pad?'Save video':'Save…')}${glyph('share','share','Share…')}
      ${pad?'':glyph('full','expand','Toggle full screen')}</div>`:'';
    return `<div class="vw-player ${wide?'vw-wide':'vw-inset'}" role="group" aria-label="Video player">
      ${header}<div class="vw-screen">${picture}
        <span class="vw-subtitles" ${v.subtitles?'':'hidden'}>We’re almost there.</span>
      </div>
      <div class="vw-transport">
        ${glyph('play',v.playing?'pause':'play',v.playing?'Pause':'Play with sound')}
        <time>${time(v.elapsed)}</time>
        <input aria-label="Video position" data-position type="range" min="0" max="${v.seconds}" value="${v.elapsed}" aria-valuetext="${label(v.elapsed)} of ${label(v.seconds)}">
        <span>${time(v.seconds)}</span>
        ${control('mute',v.muted?'Muted':'Sound','',`aria-label="${v.muted?'Unmute':'Mute'}" aria-pressed="${v.muted}"`)}
        ${wide?control('subtitles','CC','vw-cc',`aria-label="Captions" aria-pressed="${v.subtitles}"`):glyph('player','expand',pad?'Full screen':'Open in window')}
      </div>
    </div>`;
  }

  /** Reuse one sheet model for decisions and system panels. */
  function sheet(title,body,actions,kind=''){
    return `<section class="vw-sheet ${kind}" aria-label="${M.esc(title)}">
      <h2>${title}</h2>${body}<div class="vw-end">${actions}</div></section>`;
  }
  const cancel=()=>control('back','Cancel');
  const action=(a,t)=>control(a,t,'vw-primary');

  function trim(){
    const timeline=Array(8).fill(picture).join('');
    return sheet('Shorten video',`<div class="vw-edit">${picture}</div>
      <div class="vw-film" style="--end:${v.end/v.seconds*100}%">${timeline}</div>
      <div class="vw-trimline"><output>${time(v.end-v.start)} selected</output><span>Original · ${time(v.seconds)}</span></div>
      <div class="vw-handles">${['start','end'].map(k=>`<label>${k==='start'?'Start':'End'}<input type="range" data-edge="${k}" min="0" max="${v.seconds}" value="${v[k]}"><span>${time(v[k])}</span></label>`).join('')}</div>
      <p>${MediaPrivacy.trim(MediaPrivacy.enabled)}</p>`,cancel()+action('trim-done','Done'),'vw-trim');
  }

  function picker(save){
    const name=v.unsupported?'Trail.webm':filename;
    const destination=save?'Downloads':'Movies';
    return sheet(save?'Save video':'Open',`
      ${save?`<label class="vw-input">Save As<input value="${name}" spellcheck="false"></label>`:''}
      <div class="vw-browser">
        <aside><small>Favorites</small>${['Desktop','Documents','Downloads','Movies'].map(place=>`<span class="${place===destination?'vw-here':''}">${icon('folder',15)}${place}</span>`).join('')}</aside>
        <div><strong>${destination}</strong>${save?`<div class="vw-item">${icon('folder',21)}Trip notes</div><div class="vw-item">${icon('file',21)}Trail map.pdf</div>`:
        control('start-draft',picture+'<strong>'+name+'</strong><span>0:18 · 28.4 MB</span>','vw-item vw-highlight')+
        '<div class="vw-item">'+icon('folder',21)+'Creek trail</div>'}</div>
      </div>`,cancel()+action(save?'saved':'start-draft',save?'Save':'Open'),'vw-picker');
  }

  /** Display iPad system actions without requesting Photos or Files access. */
  function share(){
    const name=v.unsupported?'Trail.webm':filename;
    return sheet(name,`<p>Video file · ${sizes().video}</p><div class="vw-share">
      ${pad&&!v.unsupported?control('saved',icon('photo')+'Save Video'):''}
      ${control(pad?'saved':'save',icon('folder')+(pad?'Save to Files':'Save…'))}
      ${control('shared',icon('share')+'Share…')}</div>`,control('back','Cancel'));
  }

  function info(){
    const entries=[['Video',filename+' · '+time(v.seconds)+' · '+sizes().video]];
    if(v.file)entries.push(['File','Trail map.pdf · 124 KB']);
    entries.push(['Total',sizes().total],['Route','Direct · 2 hops'],['Sent','Today, 09:41'],['Delivered','Today, 09:42']);
    return sheet('Message info','<dl>'+entries.map(([key,value])=>`<div><dt>${key}</dt><dd>${value}</dd></div>`).join('')+'</dl>',
      (v.removed?'':control('delete','Remove video…','vw-danger')+control('save',pad?'Save':'Save…'))+action('back','Done'));
  }

  /** Choose actions based on the actual source and delivery ceiling. */
  function dialog(page){
    switch(page){
      case 'attach':return pad?'':picker(false);
      case 'pick-files':return sheet('Files','<div class="vw-share">'+
        '<button data-act="sample:file">'+icon('file')+'Trail map.pdf</button>'+
        '<button data-act="sample:music">'+icon('sound')+'Directions.m4a</button>'+
        control('start-file',icon('file')+'Lake.mp4')+'</div>',cancel());
      case 'library':case 'camera':return sheet(page==='library'?'Photo library':'Camera',
        '<p>Choose an example for this preview.</p><div class="vw-share">'+
        '<button data-act="sample:photo">'+icon('photo')+'Photo</button>'+control('start-draft',icon('play')+'Video')+'</div>',cancel());
      case 'trim':return trim();
      case 'direct':return sheet('Send directly?',`<p>This message is ${sizes().total}. The relay accepts up to 256 KB. MagHop can only send it when ${M.esc(v.owner.name)} is reachable directly.</p>
        <p>MagHop 0.1.0 can receive up to 1 MB. This message may not arrive.</p>`,cancel()+action('send','Send directly'));
      case 'stop':return sheet('Stop sending?', '<p>MagHop will stop trying to send this message. You can try again later.</p>',cancel()+control('confirm-stop','Stop sending','vw-danger'));
      case 'player':return player(true);
      case 'save':return pad?share():picker(true);
      case 'share':return share();
      case 'info':return info();
      case 'delete':return sheet('Remove video from this device?','<p>The message and caption will stay in this chat. Saved copies and the other person’s video won’t change.</p>',cancel()+control('remove-local','Remove video','vw-danger'));
      default:return '';
    }
  }

  /** Keep keyboard focus in modal samples and respect the normal Chats layout. */
  function mount(){
    const page=screen(),flow=$('.'+scope+'-flow');
    if(!page||page==='media'||!flow)return;
    const snippet=$('.'+scope+'-row.active .snippet .clip');
    if(snippet)snippet.textContent=incoming.includes(page)?'Receiving attachment…':compose.includes(page)?'The one by the lake. Is the bridge open?':page==='chat'?'You: Let’s take that route.':caption;
    flow.classList.add('vw-flow');
    flow.innerHTML=conversation(page);
    if(compose.includes(page))$('.'+scope+'-send')?.insertAdjacentHTML('beforebegin',tray(page));
    const content=dialog(v.overlay||page);
    if(content){
      const player=page==='player'&&!v.overlay;
      $('.'+scope+'-window').inert=true;
      app.insertAdjacentHTML('beforeend',`<div class="scrim vw-layer ${player?'vw-cinema':'dim'}" role="dialog" aria-modal="true" aria-label="${M.esc(scenes[page]?.[0]||'Video')}">${content}</div>`);
      const initial=player?$('[data-video="play"]'):$('.vw-layer button');
      initial?.focus({preventScroll:true});
    }
    const inline=$('.vw-inset');
    observer?.disconnect();
    if(inline)observer?.observe(inline);
  }

  /** Activate a sample system photo or camera picker from the standard attachment menu. */
  function source(kind){
    if(kind==='files'&&compose.includes(screen())){v.file=true;M.render();return}
    if(compose.includes(screen())){M.toast('Remove the video before adding another photo or video.');return}
    if(kind!=='files'&&$('.tray img')){M.toast('Remove the photo before adding a video.');return}
    go('attach');
    v.overlay=kind==='files'?'pick-files':kind;
    $('#pop')?.remove();
    M.render();
    $('#pop')?.remove();
  }

  function back(){
    if(v.overlay){v.overlay='';M.render();return}
    if(screen()==='attach')M.go('chat');
    else if(compose.includes(screen()))go(sizes().over?'limit':'draft');
    else if(screen()==='delete')go('info');
    else if(screen()==='save')go(v.saveOrigin||'player');
    else if(screen()==='player')go(v.returnTo);
    else go(v.backTo||'chat');
  }

  /** Preserve one clock across player transitions and expose seek position to assistive technology. */
  function updateTime(seconds){
    v.elapsed=Math.min(v.seconds,Math.max(0,seconds));
    const scrub=$('[data-position]');
    if(!scrub)return;
    scrub.value=v.elapsed;
    scrub.setAttribute('aria-valuetext',label(v.elapsed)+' of '+label(v.seconds));
    $('.vw-transport time').textContent=time(v.elapsed);
  }

  function pause(){
    clearInterval(clock);v.playing=false;
    const button=$('[data-video="play"]');
    if(button){button.innerHTML=icon('play',20);button.setAttribute('aria-label','Play');button.title='Play'}
  }

  function play(){
    const button=$('[data-video="play"]');
    if(!button)return;
    if(v.playing){pause();return}
    if(v.elapsed===v.seconds)updateTime(0);
    v.playing=true;
    button.innerHTML=icon('pause',20);button.title='Pause';button.setAttribute('aria-label','Pause');
    clock=setInterval(()=>{
      if(!button.isConnected||v.elapsed>=v.seconds){pause();return}
      updateTime(v.elapsed+1);
      if(v.elapsed>=v.seconds)pause();
    },1000);
  }

  const observer=window.IntersectionObserver?new IntersectionObserver(entries=>{
    if(entries.some(entry=>!entry.isIntersecting))pause();
  }):null;
  document.addEventListener('visibilitychange',()=>{if(document.hidden)pause()});
  window.addEventListener('pagehide',pause);

  /** Keep video-specific actions out of the existing message and file action dispatchers. */
  app.addEventListener('click',event=>{
    const button=event.target.closest('[data-video]');
    if(!button)return;
    event.preventDefault();
    const act=button.dataset.video;
    switch(act){
      case 'start-file':v.file=false;v.fromFiles=true;return go('files');
      case 'start-draft':v.file=false;v.fromFiles=false;return prepare();
      case 'remove':
        if(v.file&&!v.owner.files.length)v.owner.files=[v.largeFile?{title:'Trail archive.zip',type:'file',kb:22100}:v.sampleFile('file')];
        return M.go('chat');
      case 'remove-file':
        v.file=false;
        if(screen()!=='limit')return M.render();
        return go(sizes().over?'limit':'draft');
      case 'cancel-prepare':return go('cancelled');
      case 'prepare':return prepare();
      case 'trim-done':v.seconds=v.end-v.start;return prepare();
      case 'stop':case 'share':pause();v.overlay=act;return M.render();
      case 'confirm-stop':v.stopped=true;v.overlay='';return M.render();
      case 'resume':go('receive');
        job=setTimeout(()=>{
          if(screen()!=='receive')return;
          go('checking');job=setTimeout(()=>{if(screen()==='checking')go('chat')},1100);
        },2000);
        return;
      case 'send':
        if(screen()==='direct'){v.sentCaption=v.owner.draft;v.owner.draft=''}
        go('send');
        job=setTimeout(()=>{if(screen()==='send'&&!v.stopped&&!v.overlay)go('sent')},4800);
        return;
      case 'play-inline':go('inline');$('[data-video="play"]')?.focus({preventScroll:true});return play();
      case 'player':case 'info':case 'save':{
        const wasPlaying=v.playing;
        if(act==='player')v.returnTo=screen();
        else if(act==='save')v.saveOrigin=screen();
        else v.backTo=screen();
        if(screen()==='unsupported')v.unsupported=true;
        go(act);
        if(wasPlaying&&act==='player')play();
        return;
      }
      case 'play':return play();
      case 'mute':v.muted=!v.muted;button.textContent=v.muted?'Muted':'Sound';button.setAttribute('aria-label',v.muted?'Unmute':'Mute');button.setAttribute('aria-pressed',String(v.muted));return;
      case 'subtitles':v.subtitles=!v.subtitles;$('.vw-subtitles').hidden=!v.subtitles;button.setAttribute('aria-pressed',String(v.subtitles));return;
      case 'full':$('.vw-cinema').classList.toggle('vw-large');return;
      case 'saved':case 'shared':back();return M.toast(act==='saved'?'Preview only · No file was saved.':'Preview only · Nothing was shared.');
      case 'remove-local':v.removed=true;return go('missing');
      case 'unreact':v.reacted=false;button.remove();return;
      case 'jump':$('.vw-video')?.scrollIntoView({block:'center'});return;
      case 'close-player':case 'back':return back();
      default:return go(act);
    }
  });

  app.addEventListener('change',event=>{
    if(event.target.matches('[data-quality]')){v.quality=event.target.selectedIndex;prepare()}
  });
  app.addEventListener('input',event=>{
    const target=event.target;
    if(target.matches('[data-position]'))updateTime(+target.value);
    if(target.matches('[data-edge]')){
      const key=target.dataset.edge;
      v[key]=key==='start'?Math.min(+target.value,v.end-1):Math.max(+target.value,v.start+1);
      target.value=v[key];
      target.nextElementSibling.textContent=time(v[key]);
      $('.vw-trimline output').textContent=time(v.end-v.start)+' selected';
      const film=$('.vw-film');
      film.style.setProperty('--start',v.start/v.seconds*100+'%');
      film.style.setProperty('--end',v.end/v.seconds*100+'%');
    }
  });
  document.addEventListener('keydown',event=>{
    if(event.isComposing||event.defaultPrevented||!screen()||event.target.closest('#guide'))return;
    if(event.key==='Escape'&&$('.vw-layer')){event.preventDefault();back();return}
    if(!$('[data-position]')||event.target.matches('textarea,input:not([data-position])'))return;
    if(event.key===' '&&!event.target.closest('button:not([data-video="play"])')){event.preventDefault();play()}
    if(['ArrowLeft','ArrowRight'].includes(event.key)){event.preventDefault();updateTime(v.elapsed+(event.key==='ArrowRight'?5:-5))}
  });
  window.WideVideo={enter,mount,updateSend,trySend,pick,source};
})();
