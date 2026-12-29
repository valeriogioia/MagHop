(function prefs(){
  'use strict';
  const selfAddress = 'beee2e9c5c91c097b3d2a9e283ecabeb';
  // Shared iOS Core Image fixture for the example LXMF address. Include four quiet modules.
  const matrix = ["11111110001001110011101111111","10000010010111111000101000001","10111010101101010000001011101","10111010101100110111101011101","10111010111110011001001011101","10000010110110000110101000001","11111110101010101010101111111","00000000100100101010000000000","10111110010010001110001111100","01000000001001110101111111011","11001110010101111010010111000","00011101000111010011001010000","10010010011000110110110101100","00110000011000011001001010011","00000111011010000110010110100","11101100100000101000110001000","10111011001000000100010100100","11000100010001110011101011011","10101110011011110000111101000","10011000101011000001000010011","10111110101100110100111111110","00000000101110001011100010111","11111110001010011111101011000","10000010110100111000100011010","10111010100110010100111110110","10111010101011101010110000011","10111010101111010010001111110","10000010011100100000100110010","11111110101101110101001111100"];
  const path = matrix.map((row,y)=>Array.from(row,(bit,x)=>bit==='1'?`M${x+4} ${y+4}h1v1h-1z`:'').join('')).join('');
  const qr = `<svg class="pref-qr" aria-hidden="true" viewBox="0 0 37 37" shape-rendering="crispEdges"><rect width="37" height="37" fill="white"/><path d="${path}" fill="#101622"/></svg>`;
  const icon = (id,size=16)=>M.icon(id,size);
  const esc = text=>M.esc(String(text)).replaceAll('"','&quot;');
  const options = {
    showPhoto:['My Contacts','Everyone','Nobody'],
    showStatus:['My Contacts','Everyone I chat with','Nobody'],
    preview:['Name and message','Name only','No preview'],
    language:['Automatic','English','French','German','Italian','Spanish'],
    delay:['Immediately','1 minute','5 minutes','15 minutes']
  };
  const nav = {
    profile:['Profile','user','#367be4'],
    appearance:['Appearance','palette','#8e5ae8'],
    voice:['Voice notes','mic','#ee6b27'],
    notifications:['Notifications','bell','#e64054'],
    privacy:['Privacy','lock','#24886d'],
    identity:['Identity','key','#4b5cd3'],
    connection:['Connection','network','#1986bd'],
    activity:['Activity log','log','#68788a']
  };
  const sub = {
    appLock:['App Lock','privacy'], blocked:['Blocked contacts','privacy'],
    'chat-backups':['Mac backups','privacy'], 'chat-backup-confirm':['Mac backups','privacy'],
    backup:['Back up identity','identity'], card:['My contact card','identity'],
    deleteIdentity:['Identity','identity']
  };
  const p = {
    showPhoto:0,showStatus:0,preview:0,language:0,delay:0,auto:false,
    receipts:true,includeChats:false,skip:false,status:'Available',lock:false,touch:false,
    blocked:[{name:'Robin Blake',address:'ec68a039e4944abc83681099a583d96f'}],page:'',panel:'',unblock:0
  };
  const button = (text,action,style='')=>`<button class="pref-btn ${style}" data-act="prefs:${action}">${text}</button>`;
  const note = text=>`<div class="pref-note">${text}</div>`;
  const group = (...rows)=>`<div class="pref-group">${rows.join('')}</div>`;
  const title = text=>`<h3 class="pref-group-title">${text}</h3>`;
  const row = (label,value,action)=>action?
    `<button class="pref-row" data-act="${action}"><span>${label}</span><span class="pref-end">${value}${icon('chevron',13)}</span></button>`:
    `<div class="pref-row"><span>${label}</span>${value}</div>`;
  const picker = (id,label)=>`<select data-pref="${id}" aria-label="${label}">${options[id].map((s,i)=>`<option value="${i}" ${i===p[id]?'selected':''}>${s}</option>`).join('')}</select>`;
  const select = (label,id)=>row(label,picker(id,label));
  const toggle = (label,id,checked=p[id],hint='')=>row(label,`<button class="pref-switch" role="switch" aria-label="${label}" aria-checked="${checked}"${hint?' aria-describedby="'+hint+'"':''} data-act="prefs:toggle:${id}"></button>`);
  const glyph = (id,n=19)=>`<span class="pref-glyph">${icon(id,n)}</span>`;
  const address = ()=>`<button data-act="prefs:copy" class="pref-address" aria-label="Copy address ${selfAddress.match(/.{4}/g).join(' ')}"><bdi dir="ltr">${selfAddress.match(/.{8}/g).join('<wbr>')}</bdi>${icon('copy',14)}</button>`;
  const mark = '<img src="macos/AppIcon.appiconset/icon_128x128@2x.png" alt="" class="pref-mark">';
  const hero = (symbol,name,subtitle)=>`<div class="pref-hero">${symbol}<span><strong>${name}</strong>${note(subtitle)}</span></div>`;
  const photoPolicy = ()=>['Only saved contacts who use MagHop can see your photo.','Anyone who uses MagHop and has your address can see your photo.','Your photo stays on this device.'][p.showPhoto];

  function profile(){
    return hero(M.avatar(M.state.name,64),esc(M.state.name),button(M.state.photo?'Edit Photo…':'Add Photo…','photo'))+
      group(row('Public name',esc(M.state.name),'prefs:name'),row('Personal status',esc(p.status||'None'),'prefs:status'))+
      note('People on the network can see your public name. Your status is shared privately.')+
      title('Sharing')+group(select('Profile photo','showPhoto'),select('Personal status','showStatus'))+
      note(photoPolicy())+group(row(`${icon('qr')} Show my code`,'','screen:card'));
  }
  // Draw both previews in the active color scheme. Never include real chat content.
  function themePreview(id,text){
    const checked=M.state.theme===id;
    const people=['','',''].map(()=>'<i></i>').join('');
    return `<button aria-pressed="${checked}" data-act="prefs:theme:${id}" class="pref-choice">
      <div class="pref-art pref-${id}" aria-hidden="true">
        <div class="pref-mini-list"><small><b></b><b></b><b></b></small>${people}</div>
        <div class="pref-mini-thread"><header><i></i></header><b></b><b></b><b></b><footer></footer></div>
      </div>
      <span>${text}<i>${checked?icon('check',12):''}</i></span>
    </button>`;
  }
  function appearance(){
    const choices=['System','Light','Dark'];
    return title('Theme')+
      `<div class="pref-previews">${themePreview('pop','Pop')}${themePreview('glass','Glass')}</div>`+
      title('Color scheme')+
      `<div class="pref-segment">${choices.map(label=>`<button aria-pressed="${M.state.scheme===label.toLowerCase()}" data-act="prefs:scheme:${label.toLowerCase()}">${label}</button>`).join('')}</div>`+
      note(M.state.scheme==='system'?'Match the appearance of macOS.':'Keep this appearance when macOS switches between Light and Dark.')+
      `<div class="pref-live"><span>See you at the trailhead?</span><span>I’ll bring the map.</span></div>`;
  }
  function voice(){
    return title('Recording and playback')+group(toggle('Skip pause at the start','skip'))+
      note('Trim opening silence from new recordings and skip it when listening. Received files stay intact.')+
      title('Transcription')+group(toggle('Automatic transcription','auto'),select('Transcription language','language'))+
      note('Transcribe new voice notes you receive on this device. You can still transcribe any playable voice note manually.')+
      note('Automatic uses your device language. Transcripts stay on this device.');
  }
  function notifications(){
    return group(row('Notifications','<span class="pref-ok">On</span>'),row('Manage in System Settings…',icon('arrow'),'prefs:system'))+
      title('Notification previews')+
      group(...options.preview.map((item,k)=>`<button class="pref-row" aria-pressed="${p.preview===k}" data-act="prefs:notice:${k}">${item}<i class="pref-radio"></i></button>`))+
      note('Also applies when App Lock is on. macOS may hide more.')+
      `<div class="pref-banner">${mark}<span><strong>${p.preview===2?'MagHop':'Alice'}</strong>${p.preview?'New message':'See you at six!'}</span><small>now</small></div>`;
  }
  function privacy(){
    const n=p.blocked.length;
    return group(row('App Lock',p.lock?(p.touch?'PIN & Touch ID':'PIN'):'Off','screen:appLock'),
      row('Blocked contacts',n?`${n} ${n===1?'address':'addresses'}`:'None','screen:blocked'),
      row('Notification previews',options.preview[p.preview],'screen:notifications'),
      row('Mac backups',p.includeChats?'Chats included':'Chats excluded','screen:chat-backups'))+
      title('Profile')+group(select('Profile photo','showPhoto'))+note(photoPolicy())+
      title(MediaPrivacy.section)+group(toggle(MediaPrivacy.label,'metadata',MediaPrivacy.enabled,'media-privacy-note'))+
      `<div class="pref-note" id="media-privacy-note">${MediaPrivacy.note(false)}</div>`+
      title('Offline delivery')+group(toggle('Send delivery receipts','receipts'))+
      note(p.receipts?'Let senders know when you collect their messages from a relay.':'Neither side will get receipts for new messages stored on a relay.')+
      note('Direct messages always send a delivery proof.');
  }
  function chatBackups(){
    return group(toggle('Include chats in Mac backups','includeChats'))+
      note(p.includeChats?'Anyone who restores a backup may read your chats. Protect your backup with encryption.':'MagHop asks macOS to exclude chats. You can’t restore chats from a backup that left them out.')+
      title('What this covers')+
      note('Messages, contacts, saved names, attachments and reactions. MagHop always asks macOS to exclude transcripts, profile photos, heard peers and the activity log.')+
      title('When this applies')+
      note('This affects future backups that respect macOS exclusions. Other backup tools may copy these files. Changing this setting leaves earlier backups and files on this Mac in place.')+
      note('MagHop doesn’t run a backup for you. To save your identity key, make a separate encrypted backup.')+
      '<div class="pref-actions">'+button('Back up identity…','backup','pref-link')+'</div>';
  }
  function appLock(){
    return hero(glyph('lock',28),'App Lock',p.lock?'Require your PIN when you return to MagHop.':'Protect your conversations with a six-digit PIN.')+
      (p.lock?group(toggle('Use Touch ID','touch'),select('Lock after','delay'))+
        note('When you switch apps, MagHop hides your chats immediately, even during the delay.')+
        group(row('Change PIN…','','prefs:change'),row('Turn off App Lock…','','prefs:turnOff'))+
        `<div class="pref-actions">${button('Lock now','lock','pref-main')}</div>`:
        group(row('Turn on App Lock…','','prefs:create'))+
        note('Keep your PIN safe. You can’t reset it. You can also use Touch ID once you have a PIN.'))+
      note('You can set notification previews separately in Notifications.');
  }
  function blocked(){
    return note('You won’t receive messages from blocked contacts. Unblocking won’t recover messages they sent while blocked.')+
      (p.blocked.length?group(...p.blocked.map(({name,address},i)=>row(`${M.avatar(name,30,false,address,true)} ${esc(name)}`,button('Unblock…','unblock:'+i)))):hero(glyph('shield',25),'No blocked contacts','Block someone from their contact details.'));
  }
  function identity(){
    return hero(M.avatar(M.state.name,54),esc(M.state.name),address())+
      group(row(`${icon('qr')} Show my code`,'','screen:card'))+
      title('Manage identity')+
      group(row(`${icon('download')} Back up identity`,'','screen:backup'),
        row(`${icon('upload')} Import identity…`,'','prefs:import'))+
      note('Use Import for an unencrypted private key from another app. To restore an encrypted MagHop backup, choose Restore from backup during setup.')+
      group(row(`<span class="pref-destructive">${icon('trash')} Delete identity…</span>`,'','prefs:delete'));
  }
  function card(isShare=false){
    return `<div class="pref-card">${isShare?mark:M.avatar(M.state.name,44)}<strong>${esc(M.state.name)}</strong>${qr}${address()}
      ${note('Anyone with this address can message you.')}${button(icon('share',15)+' Share…','share','pref-main')}</div>`;
  }
  function backup(){
    return hero(glyph('key',25),'Encrypted identity backup',esc(M.state.name)+' · …'+selfAddress.slice(-8))+
      group(row('Included','Identity key and blocked addresses'),
        row('File type','MagHop identity backup'))+
      note('Chats, saved contacts, settings and your public name are left out. This file won’t keep your devices in sync.')+
      title('Recovery')+note('Keep the file somewhere safe, away from this device. You need the backup password to restore your identity. It can’t be reset.')+
      `<div class="pref-actions">${button('Cancel','identity')}${button('Create backup…','password','pref-main')}</div>`;
  }
  const pages={'chat-backups':chatBackups,'chat-backup-confirm':chatBackups,profile,appearance,voice,notifications,privacy,identity,appLock,blocked,card,backup,deleteIdentity:identity};
  const titles={
    excludeChats:'Keep chats out of Mac backups?',
    name:'Public name',status:'Personal status',photo:'Profile photo',crop:'Crop Photo',remove:'Remove photo?',
    consent:'Transcribe new voice notes?',unblock:'Unblock contact?',share:'Share contact card',forgot:'Forgot PIN?',
    create:'Create PIN',confirm:'Confirm PIN',verify:'Enter your PIN',enroll:'Use Touch ID?',turnOff:'Turn off App Lock?',
    password:'Backup password',location:'Save backup',saved:'Backup saved',delete:'Delete this identity?',deleted:'Identity deleted'
  };
  const cancel = ()=>button('Cancel','cancel');
  const actions = (label,id,style='pref-main')=>`<div class="pref-actions">${cancel()}${button(label,id,style)}</div>`;
  const masked = n=>`<div aria-label="${n} digits entered" class="pref-dots">${'•'.repeat(n)}</div>`;
  function contents(id){
    switch(id){
    case 'excludeChats':return note('MagHop will ask macOS to leave chats, contacts and attachments out of future backups. You can’t recover them from a backup that leaves them out.')+
      note('Files on this Mac and earlier backups will stay as they are.')+actions('Exclude chats','exclude');
    case 'name':case 'status':{
      const status=id==='status';
      return `<input class="pref-text" type="text" autocomplete="off" dir="auto" aria-label="${titles[id]}" value="${esc(status?p.status:M.state.name)}">`+
        (status?`<div class="pref-suggestions">${['Available','Busy','Away','Back later','Clear'].map((t,i)=>button(t,'suggest:'+i)).join('')}</div>`:
          note('This is the name you announce on the network.'))+
        '<div class="pref-limit" role="status"></div>'+actions('Save','save');
    }
    case 'photo':
      return note('Try a sample portrait in this preview.')+
        `<div class="pref-actions">${cancel()}${M.state.photo?button('Remove Photo…','remove','pref-destructive'):''}${button(M.state.photo?'Adjust Crop':'Choose Photo…','crop','pref-main')}</div>`;
    case 'crop':
      return `<div class="pref-crop"><img src="macos/portrait.jpg" alt="Sample profile photo" style="transform:scale(${Number(M.state.photoScale||1)})"></div><input aria-label="Zoom" class="pref-zoom" type="range" min="1" max="2" step=".05" value="${Number(M.state.photoScale||1)}">`+
        actions('Use Photo','usePhoto');
    case 'remove':return note('This only removes your MagHop profile photo. The original stays in your photo library.')+actions('Remove Photo','clearPhoto','pref-danger');
    case 'consent':return note('Transcription happens on this device. No audio or text is sent. Only new voice notes you receive will be transcribed automatically.')+actions('Turn On','allow');
    case 'unblock':return note(`Allow new messages from ${esc(p.blocked[p.unblock].name)}?`)+actions('Unblock','allowContact');
    case 'share':
      return `<div class="pref-export"><b ${AvatarTone.attrs(selfAddress)}>${esc(M.state.name.split(/\s+/).slice(0,2).map(s=>Array.from(s)[0]||'').join('').toUpperCase())}</b><strong>${esc(M.state.name)}</strong>${qr}<bdi dir="ltr">${selfAddress}</bdi></div>`+
        note('Share an image and text with your public name and address. Your photo and status are left out.')+
        `<div class="pref-actions">${cancel()}${button('Share…','shareDemo','pref-main')}</div>`;
    case 'forgot':return note('Your PIN can’t be reset. If Touch ID still works, unlock and back up your identity first. A backup can restore your address and blocked contacts. It can’t restore chats.')+
      `<div class="pref-actions">${button('Back','cancel')}</div>`;
    case 'create':case 'confirm':case 'verify':
      return note(id==='create'?'Choose six digits. This PIN can’t be reset.':id==='verify'?'Confirm your current PIN to continue.':'Enter the same six digits again.')+
        masked(6)+actions('Use sample PIN','pin');
    case 'enroll':return note('Use your fingerprint to unlock MagHop on this device. Your PIN still works.')+
      `<div class="pref-actions">${button('Not Now','cancel')}${button('Simulate Touch ID','enrolled','pref-main')}</div>`;
    case 'turnOff':return note('Anyone using this account on this Mac will be able to open your chats.')+actions('Turn Off','confirmOff','pref-danger');
    case 'password':return note('Choose at least 12 characters. If you forget the password, you can’t restore this file.')+
      group(row('Password','•••••••••••••'),row('Confirm','•••••••••••••'))+actions('Use sample password','location');
    case 'location':return group(row('Save as','<bdi>MagHop identity.reticulumbackup</bdi>'),row('Where','Documents'))+note('This preview doesn’t create a file.')+actions('Save','saved');
    case 'saved':return note('MagHop identity.reticulumbackup in Documents')+
      `<div class="pref-actions">${button('Done','identity','pref-main')}</div>`;
    case 'delete':return note(`Remove ${esc(M.state.name)} (…${selfAddress.slice(-8)}) from this device? Without a backup of your private key, you can’t recover this identity or use its address again.`)+
      `<div class="pref-actions">${cancel()}${button('Back up first','backup')}${button('Delete identity','deleted','pref-danger')}</div>`;
    case 'deleted':return note('This identity has been removed from the demo device.')+
      `<div class="pref-actions">${button('Set up MagHop','setup','pref-main')}</div>`;
    }
  }
  function panel(id){
    return `<div class="pref-cover"><section class="pref-panel" role="alertdialog" aria-modal="true" aria-labelledby="pref-panel-title"><h3 id="pref-panel-title">${titles[id]}</h3>${contents(id)}</section></div>`;
  }
  function locked(){
    return `<section class="pref-locked" aria-label="App Lock"><div ${p.panel?'inert':''}>${mark}<h2>MagHop is locked</h2>${note('Enter your six-digit PIN to unlock.')}
      ${masked(0)}${button('Use sample PIN','unlock','pref-main')}${p.touch?button('Simulate Touch ID','unlock'):''}
      ${button('Forgot PIN?','forgot','pref-link')}</div>${p.panel?panel(p.panel):''}</section>`;
  }
  function html(page){
    if(page!==p.page){
      p.panel = page==='deleteIdentity'?'delete':'';
      if(page==='chat-backup-confirm'){p.includeChats=true;p.panel='excludeChats'}
      p.page=page;
    }
    if(page==='locked')return locked();
    const [heading,parent]=sub[page]||[nav[page][0],page];
    const list=Object.entries(nav).map(([id,[label,symbol,tone]])=>
      `<button data-act="screen:${id}" ${id===parent?'aria-current="page"':''} aria-label="${label}" title="${label}">
        <i style="background:${tone}">${icon(symbol,15)}</i><span>${label}</span></button>`).join('');
    return `<div class="pref-window" role="dialog" aria-modal="true" aria-label="Settings">
      <aside class="pref-side" ${p.panel?'inert':''}>
        <div class="pref-caption">${M.traffic()}</div>
        <div class="pref-settings-title">Settings</div>
        <nav aria-label="Settings">${list}</nav>
      </aside>
      <section class="pref-content" ${p.panel?'inert':''}>
        <div class="pref-heading">${sub[page]&&page!=='deleteIdentity'?`<button data-act="screen:${parent}" aria-label="Back to ${nav[parent][0]}">${icon('back')}</button>`:''}
          <h2>${heading}</h2><button class="pref-x" data-act="close" title="Close Settings" aria-label="Close Settings">${icon('close',14)}</button>
        </div>
        <div class="pref-body">${pages[page]()}</div>
      </section>
      ${p.panel?panel(p.panel):''}</div>`;
  }
  function show(id=''){
    p.panel=id;
    M.render();
    if(id){
      const target=document.querySelector('.pref-panel input,.pref-panel button');
      if(target?.matches('.pref-text'))validate(target);
      target?.focus({preventScroll:true});
    }
  }
  function dismiss(){
    if(!p.panel||!document.querySelector('.pref-panel'))return false;
    const was=p.panel;
    p.panel='';
    if(was==='deleted')M.go('onboarding');
    else if(p.page==='deleteIdentity')M.go('identity');
    else if(p.page==='chat-backup-confirm')M.go('chat-backups');
    else M.render();
    const previous=was==='excludeChats'?'toggle:includeChats':was==='delete'?'delete':was==='verify'?'change':was;
    document.querySelector('[data-act="prefs:'+previous+'"]')?.focus({preventScroll:true});
    return true;
  }
  function requestPIN(next){
    p.next=next;
    if(p.lock)show('verify');
    else unlocked(next);
  }
  function unlocked(next){
    if(next==='import'){
      p.panel='';
      M.state.replaceIdentity=true;
      return M.go('import');
    }
    if(next==='delete'){p.panel='';M.go('deleteIdentity');document.querySelector('.pref-panel button')?.focus({preventScroll:true});return}
    if(next==='disableTouch'){p.touch=false;return show()}
    show(next);
  }
  function click(action,button){
    const [id,key]=action.split(':');
    switch(id){
    case 'theme':return M.appearance(key,M.state.scheme);
    case 'scheme':return M.appearance(M.state.theme,key);
    case 'cancel':return dismiss();
    case 'exclude':p.includeChats=false;return dismiss();
    case 'toggle':
      if(key==='metadata'){
        MediaPrivacy.enabled=!MediaPrivacy.enabled;
        button.setAttribute('aria-checked',String(MediaPrivacy.enabled));
        return;
      }
      if(key==='includeChats'&&p.includeChats)return show('excludeChats');
      if(key==='touch')return requestPIN(p.touch?'disableTouch':'enroll');
      if(key==='auto'&&!p.auto)return show('consent');
      p[key]=!p[key];return M.render();
    case 'allow':p.auto=true;return show();
    case 'notice':p.preview=Number(key);return M.render();
    case 'system':return M.toast('Preview only · System Settings → Notifications → MagHop');
    case 'copy':return M.copy(selfAddress);
    case 'shareDemo':show();return M.toast('Preview only · Share an image and text');
    case 'unblock':p.unblock=Number(key);return show('unblock');
    case 'allowContact':p.blocked.splice(p.unblock,1);show();return M.toast('Contact unblocked');
    case 'identity':case 'backup':p.panel='';return M.go(id);
    case 'save':{
      const input=document.querySelector('.pref-text');
      if(!input||!validate(input))return;
      if(p.panel==='name')M.state.name=input.value.trim();
      else p.status=input.value.trim();
      return show();
    }
    case 'suggest':{
      const input=document.querySelector('.pref-text');
      input.value=['Available','Busy','Away','Back later',''][Number(key)];
      validate(input);return input.focus();
    }
    case 'usePhoto':case 'clearPhoto':
      M.state.photo=id==='usePhoto';
      M.state.photoScale=Number(document.querySelector('.pref-zoom')?.value||1);
      return show();
    case 'import':case 'delete':case 'turnOff':return requestPIN(id);
    case 'change':return requestPIN('create');
    case 'enrolled':p.touch=true;return show();
    case 'confirmOff':p.touch=false;p.lock=false;return show();
    case 'pin':
      if(p.panel==='verify')return unlocked(p.next);
      if(p.panel==='create')return show('confirm');
      if(p.panel==='confirm'){
        const first=!p.lock;
        p.lock=true;
        return show(first?'enroll':'');
      }
      return;
    case 'lock':return M.go('locked');
    case 'unlock':return M.go('chat');
    case 'setup':p.panel='';return M.go('onboarding');
    default:if(titles[id])show(id);
    }
  }
  // Match the status byte boundary without cutting combined emoji.
  function validate(input){
    const status=p.panel==='status';
    const text=input.value.trim();
    const bytes=new TextEncoder().encode(text).length;
    const save=document.querySelector('.pref-panel [data-act="prefs:save"]');
    let warning='';
    if(status&&bytes>50){
      const parts=Array.from(new Intl.Segmenter(undefined,{granularity:'grapheme'}).segment(text),part=>part.segment);
      let cut=0,length=bytes;
      while(length>50){
        length-=new TextEncoder().encode(parts.pop()).length;
        cut++;
      }
      warning=`Remove ${cut} character${cut!==1?'s':''}`;
    }
    save.disabled=status?bytes>50:!text;
    document.querySelector('.pref-limit').textContent=warning||(status&&bytes>=40?`${bytes} of 50 bytes`:'');
    return !save.disabled;
  }
  document.addEventListener('change',e=>{
    if(!e.target.matches('.pref-window select[data-pref]'))return;
    const id=e.target.dataset.pref;
    p[id]=Number(e.target.value);
    M.render();
    document.querySelector(`.pref-window select[data-pref="${id}"]`)?.focus({preventScroll:true});
  });
  document.addEventListener('input',e=>{
    if(e.isComposing)return;
    if(e.target.matches('.pref-text'))validate(e.target);
    if(e.target.matches('.pref-zoom'))document.querySelector('.pref-crop img').style.transform=`scale(${e.target.value})`;
  });
  document.addEventListener('keydown',e=>{
    if(e.key==='Tab'&&document.querySelector('.pref-panel')){
      const fields=[...document.querySelectorAll('.pref-panel :is(button,input,select):not(:disabled)')];
      const first=fields[0],last=fields.at(-1);
      if(!fields.includes(document.activeElement)||document.activeElement===(e.shiftKey?first:last)){
        e.preventDefault();e.stopPropagation();(e.shiftKey?last:first)?.focus();
      }
      return;
    }
    if(e.isComposing||e.key!=='Enter'||!e.target.matches('.pref-text'))return;
    e.preventDefault();e.stopPropagation();
    click('save');
  },true);
  window.prefs={
    html, click, dismiss,
    // A saved name may also belong to a different person.
    block(name,address){ if(!this.isBlocked(address))p.blocked.push({name,address}) },
    unblock(address){ p.blocked=p.blocked.filter(person=>person.address!==address) },
    isBlocked(address){ return p.blocked.some(person=>person.address===address) }
  };
})();
