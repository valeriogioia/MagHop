(function duoSheets(){
  'use strict';
  const selfAddress = 'beee2e9c5c91c097b3d2a9e283ecabeb';
  window.Duo.selfAddress=selfAddress;
  // Shared iOS Core Image fixture for the example LXMF address. Include four quiet modules.
  const matrix = ["11111110001001110011101111111","10000010010111111000101000001","10111010101101010000001011101","10111010101100110111101011101","10111010111110011001001011101","10000010110110000110101000001","11111110101010101010101111111","00000000100100101010000000000","10111110010010001110001111100","01000000001001110101111111011","11001110010101111010010111000","00011101000111010011001010000","10010010011000110110110101100","00110000011000011001001010011","00000111011010000110010110100","11101100100000101000110001000","10111011001000000100010100100","11000100010001110011101011011","10101110011011110000111101000","10011000101011000001000010011","10111110101100110100111111110","00000000101110001011100010111","11111110001010011111101011000","10000010110100111000100011010","10111010100110010100111110110","10111010101011101010110000011","10111010101111010010001111110","10000010011100100000100110010","11111110101101110101001111100"];
  const path = matrix.map((row,y)=>Array.from(row,(bit,x)=>bit==='1'?`M${x+4} ${y+4}h1v1h-1z`:'').join('')).join('');
  const qr = `<svg class="pref-qr" aria-hidden="true" viewBox="0 0 37 37" shape-rendering="crispEdges"><rect width="37" height="37" fill="white"/><path d="${path}" fill="#101622"/></svg>`;
  const D=window.Duo;
  const {state,icon,esc}=D;
  const cover=document.querySelector('#duo-cover'),sheet=document.querySelector('#duo-sheet');
  const inactiveSelector='#duo-screen > :is(section,nav), #duo-reference, #duo-caption';
  const isolate=on=>document.querySelectorAll(inactiveSelector).forEach(el=>el.inert=on);
  const choice=(key,name,symbol,selected=false)=>
    `<button data-option="${key}">${symbol?icon(symbol):''}${esc(name)}${selected?'<span class="duo-picked">'+icon('check')+'</span>':''}</button>`;
  let previous;
  D.dismiss=(restore=true)=>{
    if(cover.hidden)return;
    cover.hidden=true;
    sheet.onclick=null;
    sheet.classList.remove('duo-context');
    sheet.replaceChildren();
    isolate(false);
    if(restore)previous?.focus({preventScroll:true});
  };
  function present(title,contents,source){
    if(cover.hidden){
      previous=source||document.activeElement;
      cover.dataset.side=previous?.closest('#duo-thread,#duo-rail')?'right':'left';
    }
    sheet.onclick=null;
    sheet.classList.toggle('duo-context',Boolean(source));
    sheet.classList.toggle('duo-overflow',title==='More');
    sheet.innerHTML=source?'<span id="duo-sheet-title" class="dt-notice">'+esc(title)+'</span>'+contents:`<header><h2 id="duo-sheet-title">${esc(title)}</h2>
      <button aria-label="Close" data-option="close">${icon('close')}</button></header>${contents}`;
    cover.hidden=false;
    isolate(true);
    // Keep the external appearance and position controls usable for a menu board.
    if(source||D.view().id==='cover-card')for(const node of document.querySelectorAll('#duo-reference,#duo-caption'))node.inert=false;
    sheet.scrollTop=0;
    (source?sheet:sheet.querySelector('button')).focus({preventScroll:true});
  }
  D.present=present;

  // Full pages on a horizontal fold have two independently scrollable regions.
  const settings=document.querySelector('#duo-settings');
  const dark=matchMedia('(prefers-color-scheme: dark)');
  const systemScheme=()=>dark.matches?'dark':'light';
  dark.addEventListener('change',()=>{
    if(state.followSystem){state.scheme=systemScheme();D.appearance()}
  });
  const preview=(key,label)=>`<button data-theme-pick="${key}" aria-label="${label}">
    <span class="ds-example" aria-hidden="true"><span>By the lake?</span><span>On my way!</span></span>
    <span class="ds-name">${label}<span>${icon('check',16)}</span></span></button>`;
  function refresh(){
    if(settings.hidden)return;
    for(const button of settings.querySelectorAll('[data-theme-pick],[data-mode-pick]')){
      const {themePick,modePick}=button.dataset;
      const selected=themePick?themePick===state.theme:modePick===(state.followSystem?'system':state.scheme);
      button.setAttribute('aria-pressed',String(selected));
    }
  }
  function enter(id){
    settings.hidden=id!=='seated-settings';
    if(settings.hidden)return false;
    const person=D.avatar({name:'Alex Morgan',addr:selfAddress},58);
    const status=D.peers.disconnected()?'Disconnected':'Connected';
    settings.innerHTML=`
      <div class="ds-top"><div class="ds-scroll">
        <header><h1 tabindex="-1">Settings</h1><button data-option="done">Done</button></header>
        <div class="ds-account"><button data-option="profile">${person}<span><b>Alex Morgan</b><small>Edit profile</small></span></button>
          <button data-option="qr" aria-label="Show my code">${icon('qr',28)}</button></div>
        <div class="ds-group">
          <button data-option="notifications">${icon('bell')}Notifications${icon('right',17)}</button>
          <button data-option="privacy">${icon('lock')}Privacy${icon('right',17)}</button>
          <button data-option="connection">${icon('network')}Connection<small>${status}</small>${icon('right',17)}</button>
        </div>
      </div></div>
      <div class="ds-bottom"><div class="ds-scroll">
        <h2 id="ds-theme">Theme</h2>
        <div class="ds-themes" role="group" aria-labelledby="ds-theme">${preview('pop','Pop')}${preview('glass','Glass')}</div>
        <h2 id="ds-mode">Appearance</h2>
        <div class="ds-modes" role="group" aria-labelledby="ds-mode">
          <button data-mode-pick="system">System</button><button data-mode-pick="light">Light</button><button data-mode-pick="dark">Dark</button>
        </div>
      </div></div>`;
    refresh();
    settings.querySelector('h1').focus({preventScroll:true});
    return true;
  }
  function done(){
    D.backToChats();
    document.querySelector('#duo-list [data-list-action=settings]')?.focus({preventScroll:true});
  }
  settings.addEventListener('click',event=>{
    const button=event.target.closest('button');
    if(!button)return;
    const {option,themePick,modePick}=button.dataset;
    if(option==='done')return done();
    if(option)return D.action(option);
    if(themePick)state.theme=themePick;
    if(modePick){
      state.followSystem=modePick==='system';
      state.scheme=state.followSystem?systemScheme():modePick;
    }
    D.appearance();
  });
  settings.addEventListener('keydown',event=>{
    if(event.key==='Escape'){event.preventDefault();done()}
  });
  D.settings={enter,refresh};
  D.action=command=>{
    const person=D.people.find(p=>p.id===state.contact);
    switch(command){
      case 'plus':return present('Chats',choice('new','New chat','chat')+choice('add','Add contact','contacts'));
      case 'new':return present('New chat',D.people.map(p=>
        `<button data-option="select:${p.id}">${D.avatar(p,36)}${esc(p.name)}</button>`).join(''));
      case 'add':return present('Add contact',choice('new','Find by name','search')+choice('qr','Show my code','qr')+
        '<a href="MagHop-iOS.html?screen=mvp-add#library" target="_blank" rel="noopener">View QR and address entry in iOS ↗</a>');
      case 'mediaDetails':
        MediaPrivacy.enabled=!MediaPrivacy.enabled;
        D.video?.draft();
        D.action('privacy');
        sheet.querySelector('[role=switch]').focus();
        return;
      case 'profile':return D.status.begin();
      case 'status-privacy':return D.status.begin(true);
      case 'privacy':return present('Privacy',choice('status-privacy','Status privacy','chat')+'<p>'+MediaPrivacy.section+'</p>'+
        '<button role="switch" aria-checked="'+MediaPrivacy.enabled+'" aria-describedby="d-media-note" data-option="mediaDetails">'+MediaPrivacy.label+
        '<span class="duo-picked">'+(MediaPrivacy.enabled?'On':'Off')+'</span></button><p id="d-media-note">'+MediaPrivacy.note(true)+'</p>');
      case 'notifications':return D.instant.begin();
      case 'settings':
        if(D.view().pose==='Seated')return D.show('seated-settings');
        return present('Settings',choice('profile','Edit profile','user')+choice('notifications','Notifications','bell')+choice('privacy','Privacy','lock')+choice('qr','Show my code','qr')+choice('connection','Connection','network')+
        '<p>Theme</p>'+choice('theme:pop','Pop',null,state.theme==='pop')+choice('theme:glass','Glass',null,state.theme==='glass')+
        '<p>Appearance</p>'+choice('mode:light','Light',null,state.scheme==='light')+choice('mode:dark','Dark',null,state.scheme==='dark'));
      case 'qr':return present('My contact card',`<strong>Alex Morgan</strong>${qr}
        <button data-option="copy" aria-label="Copy LXMF address" aria-description="${selfAddress.split('').join(' ')}">
          <span>LXMF address${icon('copy',18)}</span>
          <code dir="ltr"><bdi>${selfAddress.slice(0,16)}</bdi><bdi>${selfAddress.slice(16)}</bdi></code>
        </button><p>Anyone with this address can message you.</p>`);
      case 'connection':return D.peers.begin();
      case 'info':return present('Contact info',`<strong>${esc(person.name)}</strong><p style="text-align:center">${person.live?'Connected':'Last heard · '+esc(person.time)}</p>`+
        choice('search','Search in chat','search')+(D.video.readyClip()?choice('media','Shared in chat','grid'):'')+(person.id==='maya'?choice('photo','View shared photo','photo'):'')+
        (D.directory.byChat(person)?choice('contact-details','Contact details','contacts'):''));
      case 'more':return present('More',choice('mute',person.muted?'Unmute':'Mute')+
        '<a href="MagHop-iOS.html?screen=mvp-block-local#library">Block</a>'+
        '<a href="MagHop-iOS.html?screen=mvp-report-compose#library">Report</a>'+choice('delete','Delete chat'));
      case 'mute':person.muted=!person.muted;D.dismiss();return D.toast(person.muted?'Chat muted':'Chat unmuted');
      case 'delete':return present('Delete chat?', '<p>This removes the conversation with '+esc(person.name)+' from this device.</p>'+
        choice('confirm-delete','Delete chat')+choice('close','Cancel'));
      case 'confirm-delete':
        D.people=D.people.filter(p=>p!==person);
        if(!D.people.length)return location.reload();
        state.contact=D.people[0].id;
        D.backToChats();
        return D.toast('Chat deleted');
      case 'photo':return present(person.name,'<img class="duo-enlarge" src="shared/chat/cabin.jpg" alt="Wooden cabin by a mountain lake">');
      case 'media':return D.video.media();
      case 'attach':return D.video.isDraft()?D.video.attachFile():present('Attach',choice('library','Photo library','photo')+choice('camera','Camera','camera')+choice('file','Files','file')+choice('record','Voice note','mic'));
      case 'library':case 'camera':return present(command==='library'?'Photo library':'Camera',choice('sample','Photo','photo')+choice('video','Video','play'));
      case 'video':D.dismiss();return D.video.begin();
      case 'sample':return present('Photo','<img style="width:100%;border-radius:16px" src="shared/chat/cabin.jpg" alt="Wooden cabin by a mountain lake">'+
        '<p>'+esc(state.drafts[state.contact]||'Found the cabin. Worth the climb!')+'</p>'+choice('send:photo','Send sample photo','send'));
      case 'file':return present('Files','<p>Trail map.pdf</p>'+choice('send:file','Send sample file','send'));
      case 'record':return present('Voice note','<p>18-second sample · No microphone access needed.</p>'+choice('send:voice','Send sample voice note','send'));
    }
  };
  sheet.addEventListener('click',async event=>{
    const option=event.target.closest('button')?.dataset.option;
    if(!option)return;
    const [key,value]=option.split(':');
    switch(key){
      case 'copy':
        try{await navigator.clipboard.writeText(selfAddress);D.toast('Address copied')}
        catch{D.toast('Select the address to copy it.')}
        return;
      case 'theme':case 'mode':
        if(key==='mode')state.followSystem=false;
        state[key==='mode'?'scheme':'theme']=value;
        D.appearance();
        D.action('settings');
        sheet.querySelector('[data-option="'+option+'"]').focus({preventScroll:true});
        return;
      case 'contact-details':return D.directory.openDetails(D.directory.byChat(D.people.find(p=>p.id===state.contact)));
      case 'select':return D.select(value);
      case 'close':return D.dismiss();
      case 'sync':D.dismiss();return D.sync();
      case 'search':D.dismiss();return D.searchThread();
      case 'send':{
        const draft=state.drafts[state.contact];
        D.dismiss();
        D.sendMessage(value==='photo'?draft||'Found the cabin. Worth the climb!':value==='file'?'Trail map.pdf':'Voice note',value);
        // Keep a separate, unsent text draft when sending a sample voice note or file.
        if(draft&&value!=='photo'){
          state.drafts[state.contact]=draft;
          D.updateThread();
        }
        return;
      }
      default:return D.action(key);
    }
  });
  cover.addEventListener('click',e=>{if(e.target===cover||e.target===sheet&&sheet.classList.contains('duo-context'))D.dismiss()});
  document.addEventListener('keydown',event=>{
    if(cover.hidden)return;
    if(event.key==='Escape'){event.preventDefault();D.dismiss();return}
    if(event.key!=='Tab')return;
    const items=sheet.querySelectorAll('button:not([hidden]),a,input');
    if(event.shiftKey&&(document.activeElement===sheet||document.activeElement===items[0])){event.preventDefault();items[items.length-1].focus()}
    else if(!event.shiftKey&&document.activeElement===items[items.length-1]){event.preventDefault();items[0].focus()}
  });
})();
