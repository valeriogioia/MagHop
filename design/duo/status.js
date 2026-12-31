/* MH-030. Local examples only. No identity data is read, written or announced. */
(() => {
  'use strict';
  const D=Duo, {esc,icon}=D;
  const root=document.querySelector('#duo-status'), screen=document.querySelector('#duo-screen');
  const find=s=>root.querySelector(s), visible=()=>!root.hidden;
  const greeting='Hello! I’m using MagHop';
  const retention='Your old status may stay visible for up to 24 hours in MagHop and longer in other apps.';
  const options={
    everyone:['Everyone','globe','Anyone on the network, including servers and people without MagHop. Your status isn’t encrypted.','Anyone on the network can read your status.'],
    contacts:['My Contacts','contacts','People you’ve saved as contacts.','Only your contacts can see your status.'],
    chats:['Everyone I chat with','chat','People you’ve messaged first or replied to, even if they aren’t saved.','Your status is shared privately with people you chat with.'],
    nobody:['Nobody','lock','Only you, on this device.','Your status stays on this device.']
  };
  const presets=['Available','Busy','Away','Back later'];
  const sceneFor={Open:'status-open',Book:'status-book',Upright:'status-upright',Seated:'status-seated'};
  const profileScenes={everyone:'status-profile',contacts:'status-private',chats:'status-chats',nobody:'status-nobody'};
  const btn=(key,text,css='',attrs='')=>`<button data-ps="${key}" class="${css}" ${attrs}>${text}</button>`;
  const heading=text=>`<h1 tabindex="-1">${text}</h1>`;
  const pane=html=>`<div class="dn-pane"><div class="dn-inner">${html}</div></div>`;
  const clean=text=>text.replace(/\r\n|[\r\n\t\u2028\u2029]/g,' ').replace(/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g,'');
  const utf8=new TextEncoder(), clusters=new Intl.Segmenter('en',{granularity:'grapheme'});
  const length=text=>utf8.encode(text).length;
  let saved={text:greeting,scope:'everyone'},draft,name='Alex Morgan',page,carry,restored,large;
  // Keep the draft in this history entry when the shared radio reference opens.
  let returnedName=history.state?.duoSetup;
  function nextConnection(){
    const {theme,scheme}=D.state;
    const params=new URLSearchParams(location.search),kept=params.get('retained');
    const supportsRadio=params.get('radio')!=='0';
    if(kept==='server'||kept==='both'){
      if(!supportsRadio){
        const pose=['Open','Seated'].includes(D.view().pose)?D.view().pose.toLowerCase():'cover';
        return D.show('peer-search-'+pose+'-zero');
      }
      return D.show(kept==='both'?'connection-radio':'radio-add');
    }
    const screen=supportsRadio&&kept==='radio'?'first-connected':'first-choice';
    const query=new URLSearchParams({device:'duo',screen,theme,scheme});
    if(screen==='first-choice')query.set('origin','duo-name');
    if(!supportsRadio)query.set('radio','0');
    history.replaceState({duoSetup:{name,large,restored}},'');
    location.assign('radio/index.html?'+query);
  }
  const split=()=>D.view().split;
  const seated=()=>D.view().pose==='Seated';
  const pair=(a,b)=>split()||seated()?pane(a)+pane(b):pane(a+b);
  const scopeLabel=key=>icon(options[key][1],21)+options[key][0];
  const changed=()=>!!saved.text&&saved.scope==='everyone'&&(draft.scope!==saved.scope||draft.text.trim()!==saved.text);

  /** Keep the disclosure in the name step, even with large text or a restored key. */
  function setup(){
    const note=restored?'Your name is public on the network. Change it in Settings.':
      'Your name and status “'+greeting+'” are public on the network. Change both in Settings.';
    const top='<img class="ps-mark" src="mockups/mvp-app-icon.png" alt="MagHop">'+heading('Choose your name')+
      '<label for="ps-name">Display name</label><input id="ps-name" dir="auto" value="'+esc(name)+'" aria-describedby="ps-disclosure" autocomplete="off">'+
      '<p id="ps-disclosure" class="ps-note">'+note+'</p>';
    const actions=btn('next','Continue','dn-main')+(restored?'':'<a href="MagHop-iOS.html?screen=mvp-rFile#library">Restore from backup</a>'+
      '<a href="MagHop-iOS.html?screen=mvp-ikSource#library">Import identity</a>');
    return pair(top,'<div class="ps-actions">'+actions+'</div>');
  }

  /** Only the saved note changes the profile disclosure. The photo setting stays independent. */
  function profile(){
    const head=btn('settings',icon('back',19)+'Settings','dn-link')+heading('My profile');
    const me='<div class="ps-avatar">'+D.avatar({name,addr:D.selfAddress},86)+'</div>';
    const note=saved.text?'<bdi dir="auto">'+esc(saved.text)+'</bdi>':'Set a status';
    const rows='<div class="ps-group"><div class="ps-row">'+icon('user')+
      '<span>Display name<small dir="auto">'+esc(name)+'</small></span></div>'+
      btn('edit',icon('chat')+'<span>Personal status<small>'+note+'</small></span>'+icon('right',17),'ps-row')+'</div>';
    const footer='<p class="ps-note">Your name is public. '+(saved.text?options[saved.scope][3]:'You haven’t set a status.')+'</p>';
    const photo='<div class="ps-group"><div class="ps-row">'+icon('photo')+'<span>Profile photo<small>My Contacts</small></span></div></div>';
    return pair(head+me,rows+footer+photo);
  }

  /** Each button stages its audience, pending the editor’s single Save. */
  function privacy(){
    const rows=Object.entries(options).map(([key,[label,symbol,detail]])=>
      btn('choose-'+key,icon(symbol)+'<span>'+label+'<small>'+detail+'</small></span>'+icon('check',22),
        'ps-row','aria-pressed="'+(key===draft.scope)+'"')).join('');
    const list='<div role="group" aria-label="Who can see my status?" class="ps-group ps-choices">'+rows+'</div>';
    const tip='<p class="ps-note">My Contacts and Everyone I chat with use end-to-end encryption in MagHop.</p>';
    if(split())return pane('<h2>Status privacy</h2>'+list+tip);
    return pair(btn('back',icon('back',19)+'Personal status','dn-link')+heading('Status privacy'),list+tip);
  }

  /** Show the audience at the point of writing, before any public text can be saved. */
  function editor(){
    const nav='<header>'+btn('cancel','Cancel','dn-link')+btn('save','Save','ps-save')+'</header>';
    const audience=btn('privacy','<span>'+scopeLabel(draft.scope)+'</span>'+icon('right',17),'ps-audience','aria-label="Status privacy, '+options[draft.scope][0]+'"');
    const reason=draft.scope==='everyone'?'Anyone on the network can read this, including servers.':options[draft.scope][3];
    const message='<div class="ps-group ps-entry"><textarea rows="2" placeholder="What’s on your mind?" dir="auto" aria-label="Personal status" aria-describedby="ps-who ps-help ps-correction">'+esc(draft.text)+'</textarea>'+
      '<div class="ps-tools"><span id="ps-count"></span>'+btn('clear','Clear','dn-link')+'</div>'+audience+'</div>'+
      '<p class="ps-note" id="ps-who">'+reason+'</p><p id="ps-correction"></p><span class="dt-notice" id="ps-crossing" role="status"></span><p id="ps-lag" class="ps-note">'+retention+'</p>';
    const actions='<section class="ps-presets"><h3>Suggestions</h3><div>'+presets.map((label,i)=>btn('pick-'+i,label)).join('')+
      '</div><p id="ps-help" class="ps-note"></p></section>';
    const first=nav+heading('Personal status')+message;
    return split()?pane(first+actions)+privacy():pair(first,actions);
  }

  /** Never split a grapheme or rewrite marked input. Only warn when crossing the limit. */
  function validate(){
    const bytes=length(draft.text),over=bytes>50;
    const field=find('textarea'), error=find('#ps-correction');
    if(field.hasAttribute('aria-invalid')&&field.getAttribute('aria-invalid')!==String(over)){
      find('#ps-crossing').textContent=over?'Status too long.':'Within the limit.';
    }
    field.setAttribute('aria-invalid',String(over));
    const save=find('[data-ps=save]'),showDelay=changed();
    field.setAttribute('aria-describedby','ps-who ps-help ps-correction'+(showDelay?' ps-lag':''));
    save.disabled=over;
    if(showDelay)save.setAttribute('aria-describedby','ps-lag');
    else save.removeAttribute('aria-describedby');
    find('[data-ps=clear]').disabled=!draft.text;
    find('#ps-count').textContent=bytes>=40?bytes+' of 50 bytes':'';
    find('#ps-lag').hidden=!showDelay;
    if(over){
      let sum=0,remove=0;
      for(const {segment} of clusters.segment(draft.text))if((sum+=length(segment))>50)remove++;
      error.textContent='Remove '+remove+' character'+(remove===1?'':'s')+'.';
    }else error.textContent='';
    find('#ps-help').textContent=saved.text&&!draft.text.trim()?'Save to clear your status.':'Up to 50 bytes. Emoji can use several bytes.';
    presets.forEach((text,i)=>find('[data-ps=pick-'+i+']').setAttribute('aria-pressed',String(text===draft.text)));
  }

  function draw(focus,selection){
    root.dataset.page=page;
    root.classList.toggle('ps-large',large&&page==='setup');
    root.innerHTML=page==='setup'?setup():page==='profile'?profile():page==='privacy'&&!split()?privacy():editor();
    if(find('textarea'))validate();
    if(page==='setup')find('[data-ps=next]').disabled=!name.trim();
    const target=focus&&find(focus);
    (target||find('h1'))?.focus({preventScroll:!target});
    if(target&&selection)target.setSelectionRange(...selection);
  }

  /** Carry the draft between positions. A fold never commits it. */
  function open(next,pose=D.view().pose,focus,selection){
    page=next;
    const cover=page==='profile'?(saved.text?profileScenes[saved.scope]:'status-empty'):
      page==='setup'?(large?'status-large':restored?'status-restored':'status-setup'):
      page==='editor'&&saved.text&&!draft.text?'status-clear':'status-'+page;
    carry={focus,selection};
    D.show(sceneFor[pose]||cover);
  }
  function fold(pose){
    const active=document.activeElement;
    const field=active.matches('#duo-status :is(input,textarea)');
    const focus=field?active.tagName:active.dataset.ps?'[data-ps="'+active.dataset.ps+'"]':null;
    open(page,pose,focus,field?[active.selectionStart,active.selectionEnd]:null);
  }
  function enter(id){
    const active=D.view().status;
    root.hidden=!active;screen.toggleAttribute('data-profile',active);
    document.querySelector('#duo-png').textContent=active&&carry?'Sample PNG':'View PNG';
    if(!active){root.replaceChildren();return false}
    document.querySelector('#duo-rail').innerHTML='';
    D.pauseVoice();
    if(!carry){
      restored=id==='status-restored';large=id==='status-large';
      name='Alex Morgan';
      const scope=Object.keys(profileScenes).find(key=>profileScenes[key]===id);
      if(restored||id==='status-empty')saved={text:'',scope:'contacts'};
      else if(id==='status-upright')saved={text:'On a hike 🏔️',scope:'contacts'};
      else if(scope&&scope!=='everyone')saved={text:'Available',scope};
      else saved={text:greeting,scope:'everyone'};
      draft={...saved};
      if(id==='status-clear')draft.text='';
      if(['status-editor','status-open','status-book','status-seated'].includes(id))draft.text='On vacation until the 10th';
      page=['status-setup','status-restored','status-large'].includes(id)?'setup':
        scope||id==='status-empty'||id==='status-upright'?'profile':id==='status-privacy'?'privacy':'editor';
    }
    if(returnedName){
      ({name,restored,large}=returnedName);
      returnedName=null;page='setup';carry={focus:'#ps-name'};
    }
    if(carry){
      const label={editor:'Personal status',privacy:'Status privacy',profile:'My profile',setup:'Choose your name'}[page];
      document.querySelector('#duo-pose').textContent=D.view().pose+' · '+label;
      document.querySelector('#duo-hint').textContent='Your changes stay in this example. The PNG shows a sample for this position.';
    }
    const next=carry;carry=null;
    draw(next?.focus,next?.selection);
    return true;
  }
  function begin(privacyOnly=false){
    draft={...saved};large=false;
    open(privacyOnly?'privacy':'profile');
  }
  function back(){
    if(page==='privacy'&&!split())return open('editor',D.view().pose,'[data-ps=privacy]');
    if(page==='editor'||page==='privacy')return open('profile',D.view().pose,'[data-ps=edit]');
    if(page==='profile'){D.backToChats();D.action('settings')}
  }
  root.addEventListener('keydown',e=>{
    if(e.isComposing)return;
    if(e.key==='Escape'){e.preventDefault();back()}
    if(e.key==='Enter'&&e.target.id==='ps-name')find('[data-ps=next]').click();
  });
  function input(e){
    if(e.isComposing)return;
    const field=e.target;
    if(field.id==='ps-name'){
      name=clean(field.value);find('[data-ps=next]').disabled=!name.trim();
    }else if(field.matches('textarea')){
      draft.text=clean(field.value);
      if(field.value!==draft.text){
        const position=clean(field.value.slice(0,field.selectionStart)).length;
        field.value=draft.text;field.setSelectionRange(position,position);
      }
      validate();
    }
  }
  root.addEventListener('input',input);
  root.addEventListener('compositionend',input);
  root.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.ps;
    if(!action)return;
    if(action==='settings'||action==='cancel'||action==='back')return back();
    if(action==='next'){name=name.trim();return nextConnection()}
    if(action==='edit'){draft={...saved};return open('editor')}
    if(action==='privacy'){
      if(split())return find('[data-ps=choose-'+draft.scope+']').focus();
      return open('privacy');
    }
    if(action.startsWith('choose-')){
      draft.scope=action.slice(7);return open('editor',D.view().pose,'[data-ps=privacy]');
    }
    if(action==='clear'||action.startsWith('pick-')){
      draft.text=action==='clear'?'':presets[Number(action.slice(5))];
      const field=find('textarea');field.value=draft.text;validate();field.focus();
    }
    if(action==='save'&&length(draft.text)<=50){
      saved={text:draft.text.trim(),scope:draft.scope};
      open('profile',D.view().pose,'[data-ps=edit]');
      D.toast(saved.text?'Status saved':'Status cleared');
    }
  });
  D.status={enter,begin,visible,fold};
})();
