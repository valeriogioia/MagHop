/* MH-030. One in-memory status for the current identity. The editor owns both pending changes. */
window.WideStatus=(()=>{
  'use strict';
  const hello='Hello! I’m using MagHop';
  const start='Your name and status “'+hello+'” are public on the network. Change both in Settings.';
  const old='Your old status may stay visible for up to 24 hours in MagHop and longer in other apps.';
  const suggestions=['Available','Busy','Away','Back later'];
  const options={
    everyone:{
      title:'Everyone',icon:'globe',
      detail:'Anyone on the network, including servers and people without MagHop. Your status isn’t encrypted.',
      hint:'Anyone on the network can read this, including servers.',
      footer:'Anyone on the network can read your status.'
    },
    contacts:{
      title:'My Contacts',icon:'user',
      detail:'People you’ve saved as contacts.',
      hint:'Only your contacts can see your status.',
      footer:'Only your contacts can see your status.'
    },
    chats:{
      title:'Everyone I chat with',icon:'message',
      detail:'People you’ve messaged first or replied to, even if they aren’t saved.',
      hint:'Your status is shared privately with people you chat with.',
      footer:'Your status is shared privately with people you chat with.'
    },
    nobody:{
      title:'Nobody',icon:'lock',
      detail:'Only you, on this device.',
      hint:'Your status stays on this device.',
      footer:'Your status stays on this device.'
    }
  };
  const existing={'onboarding-imported':'Identity imported.','onboarding-restored':'Identity restored with 3 blocked contacts.'};
  const profiles={
    profile:{text:hello,access:'everyone'},
    'status-private':{text:'Available',access:'contacts'},
    'status-chats':{text:'Back later',access:'chats'},
    'status-nobody':{text:'Away',access:'nobody'},
    'status-empty':{text:'',access:'everyone'}
  };
  const screens=[...Object.keys(profiles),'status-edit','status-privacy','status-clear'];
  const fresh=()=>({...profiles.profile});
  let saved=fresh(),draft=null,choosing=false,origin='status';
  let choice='',fromProfile=false;
  const bytes=value=>new TextEncoder().encode(value).length;
  const normalize=value=>value.replace(/\r\n|[\r\n\t]/g,' ');

  function nameStep(id){
    if(id==='onboarding')return {title:'',note:start};
    if(Object.hasOwn(existing,id))return {title:existing[id],note:'Your name is public on the network. You can change it in Settings.'};
  }
  function setup(id){
    saved=id==='onboarding'?fresh():{text:'',access:'contacts'};
  }
  function prepare(id,fixture){
    draft=null;
    choosing=false;
    fromProfile=false;
    if(!fixture||!screens.includes(id))return;
    if(Object.hasOwn(profiles,id))saved={...profiles[id]};
    else{
      saved=fresh();
      draft={...saved};
      if(id==='status-edit')draft.text='On vacation until the 10th';
      if(id==='status-clear')draft.text='';
      choosing=id==='status-privacy';
      choice=draft.access;
      origin='status';
    }
  }
  function footer(){
    return 'Your name is public. '+(saved.text?options[saved.access].footer:'You haven’t set a status.');
  }
  function audience(){
    const option=options[saved.access];
    return '<span class="ws-access">'+M.icon(option.icon,15)+option.title+'</span>';
  }
  function action(key,label,main=false){
    return '<button class="pref-btn'+(main?' pref-main':'')+'" data-act="prefs:status:'+key+'">'+label+'</button>';
  }
  function privacy(){
    const choices=Object.entries(options).map(([key,item])=>
      '<label class="ws-option">'+M.icon(item.icon,19)+'<span><strong>'+item.title+'</strong><small>'+item.detail+'</small></span>'+
      '<input type="radio" name="status-audience" value="'+key+'"'+(key===choice?' checked':'')+'></label>').join('');
    return '<h3 id="ws-heading">Status privacy</h3>'+
      '<div class="ws-scroll"><div class="ws-choices" role="radiogroup" aria-labelledby="ws-heading">'+choices+'</div>'+
      '<div class="pref-note">My Contacts and Everyone I chat with use end-to-end encryption in MagHop.</div></div>'+
      '<div class="pref-actions">'+action('back','Cancel')+action('done','Done',true)+'</div>';
  }
  function warning(){
    const text=normalize(draft.text);
    const count=bytes(text);
    const stale=saved.text&&saved.access==='everyone'&&(text.trim()!==saved.text||draft.access!=='everyone');
    if(count<=50)return {stale,valid:true,limit:count>=40?count+' of 50 bytes':''};
    const segments=Array.from(new Intl.Segmenter(undefined,{granularity:'grapheme'}).segment(text));
    let cut=0,size=count;
    while(size>50){size-=bytes(segments.pop().segment);cut++}
    return {stale,valid:false,limit:'Remove '+cut+(cut===1?' character':' characters')};
  }
  function editor(){
    const option=options[draft.access],check=warning();
    return '<div class="ws-heading"><h3 id="ws-heading">Personal status</h3>'+action('clear','Clear')+'</div>'+
      '<div class="ws-scroll"><textarea id="ws-text" rows="2" dir="auto" aria-label="Personal status" aria-describedby="ws-audience ws-hint ws-limit" placeholder="What’s on your mind?" autofocus>'+
      M.esc(draft.text)+'</textarea><div id="ws-limit">'+check.limit+'</div>'+
      '<span id="ws-alert" class="contact-spoken" role="status"></span>'+
      '<button class="ws-audience" data-act="prefs:status:choose" id="ws-audience"><span>Who can see it</span><strong>'+
      M.icon(option.icon,17)+option.title+M.icon('chevron',13)+'</strong></button>'+
      '<div id="ws-hint" class="pref-note">'+option.hint+'</div>'+
      '<div id="ws-stale" class="pref-note"'+(check.stale?'':' hidden')+'>'+old+'</div>'+
      '<div class="ws-suggestions">'+suggestions.map((label,i)=>action(i,label)).join('')+'</div></div>'+
      '<div class="pref-actions">'+action('cancel','Cancel')+action('save','Save',true)+'</div>';
  }
  function panel(){
    return '<div class="pref-cover"><section class="pref-panel ws-panel" role="dialog" aria-modal="true" aria-labelledby="ws-heading">'+
      (choosing?privacy():editor())+'</section></div>';
  }
  function update(input){
    const value=normalize(input.value);
    if(value!==input.value){
      const offset=input.selectionStart;
      input.value=value;
      input.setSelectionRange(offset,offset);
    }
    draft.text=value;
    sync();
  }
  function sync(){
    if(!draft||choosing)return;
    const field=document.querySelector('#ws-text');
    if(!field)return;
    const check=warning();
    document.querySelector('#ws-stale').hidden=!check.stale;
    field.setAttribute('aria-describedby','ws-audience ws-hint ws-limit'+(check.stale?' ws-stale':''));
    if(check.stale&&!draft.text.trim())document.querySelector('#ws-hint').textContent='Save to clear your status.';
    else document.querySelector('#ws-hint').textContent=options[draft.access].hint;
    if(check.valid)document.querySelector('#ws-alert').textContent='';
    else if(field.getAttribute('aria-invalid')==='false')document.querySelector('#ws-alert').textContent=check.limit;
    document.querySelector('#ws-limit').textContent=check.limit;
    const save=document.querySelector('[data-act="prefs:status:save"]');
    save.disabled=!check.valid;
    if(check.stale)save.setAttribute('aria-describedby','ws-stale');
    else save.removeAttribute('aria-describedby');
    document.querySelector('[data-act="prefs:status:clear"]').disabled=!draft.text;
    field.setAttribute('aria-invalid',String(!check.valid));
  }
  function redraw(target){
    M.render();
    document.querySelector(target)?.focus({preventScroll:true});
  }
  function finish(){
    draft=null;choosing=false;
    if(M.state.screen==='profile')M.render();
    else M.go('profile');
    document.querySelector('[data-act="prefs:'+origin+'"]')?.focus({preventScroll:true});
  }
  function dismiss(){
    if(!draft)return false;
    if(choosing&&!fromProfile){choosing=false;redraw('#ws-audience')}
    else finish();
    return true;
  }
  function click(command){
    const [id,key]=command.split(':');
    if(id!=='status'&&id!=='statusPrivacy')return false;
    if(!key){
      origin=id;
      draft={...saved};
      choosing=id==='statusPrivacy';
      choice=draft.access;fromProfile=choosing;
      redraw(choosing?'.ws-option input:checked':'#ws-text');
      return true;
    }
    if(!draft)return true;
    switch(key){
      case 'cancel':case 'back':return dismiss();
      case 'choose':choice=draft.access;choosing=true;fromProfile=false;redraw('.ws-option input:checked');break;
      case 'done':
        draft.access=document.querySelector('.ws-option input:checked').value;
        choosing=false;
        redraw('#ws-audience');break;
      case 'save':
        if(warning().valid){
          saved={text:normalize(draft.text).trim(),access:draft.access};
          finish();
        }
        break;
      default:{
        const input=document.querySelector('#ws-text');
        input.value=suggestions[Number(key)]||'';
        update(input);input.focus();
      }
    }
    return true;
  }
  document.addEventListener('change',e=>{
    if(choosing&&e.target.matches('.ws-option input:checked'))choice=e.target.value;
  });
  document.addEventListener('input',e=>{
    if(!e.isComposing&&e.target.id==='ws-text')update(e.target);
  });
  document.addEventListener('compositionend',e=>{if(e.target.id==='ws-text')update(e.target)});
  document.addEventListener('keydown',e=>{
    if(e.isComposing||e.key!=='Enter'||e.target.id!=='ws-text')return;
    e.preventDefault();e.stopPropagation();click('status:save');
  },true);
  return {nameStep,setup,prepare,footer,audience,panel,sync,dismiss,click,
    profile:id=>screens.includes(id),get active(){return !!draft},get text(){return saved.text}
  };
})();
