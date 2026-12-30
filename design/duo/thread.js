/* Duo conversation: one draft, timeline and player per contact, independent of posture. */
(() => {
  const D = window.Duo;
  const {esc,icon,state} = D;
  const conversations = new Map();
  const seated = () => D.view().pose === 'Seated';
  const typing = () => D.view().layout === 'seated';
  const lowerReply = () => D.view().layout === 'seated-chat' && !D.view().video;
  const sound = new Audio('shared/chat/directions.m4a');
  const duration = 18;
  let root, active, selectedVoice, stopTimer, speed = 1;
  let keyboard = 'letters', shifted = false, results = [], resultIndex = 0;
  const el = selector => root.querySelector(selector);
  const control = (act,label,symbol,size=24) =>
    '<button type="button" class="dt-icon" data-dt="'+act+'" aria-label="'+label+'" title="'+label+'">'+icon(symbol,size)+'</button>';
  const message = (id,text,time,mine=false,kind='text') => ({id,kind,text,time,mine});
  const photo = 'shared/chat/cabin.jpg';
  const photoAlt = 'Wooden cabin beside a turquoise mountain lake';
  const wave = [5,9,15,7,5,11,24,18,8,7,16,24,11,5,8,13,22,15,19,10,5,11,16,8,5,12,8,5,7,4];
  const clock = seconds => '0:'+String(Math.floor(seconds)).padStart(2,'0');

  function conversation(person) {
    if (!conversations.has(person.id)) {
      const maya = person.id === 'maya';
      const history = maya ? [
        ...JumpLatest.history().map((item,i)=>message('hike-'+i,item.text,item.time,Boolean(item.delivery))),
        message('plan','Let’s meet by the lake tomorrow.','17:20'),
        message('map','I’ve got a paper map.','17:25',true),
        message('view','How’s the view up there?','09:36',true)
      ] : [];
      const messages = maya ? [
        {...message('cabin','Found the cabin. Worth the climb!','09:38',false,'photo'),heart:true},
        message('trail','Wow. Which trail did you take?','09:40',true),
        message('directions','Voice note','09:42',false,'voice')
      ] : person.peer?[]:[message('latest',person.preview,person.time,false,person.id==='eli'?'file':'text')];
      conversations.set(person.id,{person,history,messages,extra:[],anchor:null,lowerOffset:0});
    }
    return conversations.get(person.id);
  }

  // Only an explicit gallery choice sets the reading position. Folding preserves it.
  D.readHistory=()=>{
    state.contact='maya';
    const chat=conversation(D.people.find(person=>person.id===state.contact));
    const [index,inset]={
      'jump-latest':[0,11], 'jump-open':[3,11], 'jump-book':[6,7],
      'jump-upright':[4,8], 'jump-seated':[3,10], 'jump-typing':[4,7]
    }[state.screen];
    chat.anchor={id:'hike-'+index,offset:-inset};
    chat.lowerOffset=0;
    state.drafts.maya??='I’ll bring the map';
  };
  let jump;
  D.releaseThread=()=>{
    jump?.dispose();
    jump=null;
  };
  function bindJump(){
    const send=el('.dt-compose button:last-child');
    const composer=el('.dt-entry');
    const host=composer.parentElement;
    const scrollers=[...root.querySelectorAll('#duo-log,.dt-tail')];
    jump=JumpLatest.bind({
      host,composer,send,scroller:scrollers,
      target:()=>[...root.querySelectorAll('[data-msg]')].at(-1),
      // A projected bounding box would displace the button in the folded preview.
      place:button=>{
        button.style.left=send.offsetLeft+'px';
        button.style.top=composer.offsetTop-52+'px';
      }
    });
  }

  // The card is a normal thread item. Its display name always comes from the
  // public payload, while View / Add resolves against the current local book.
  D.postContact=(person,card,mine=true,example=false)=>{
    const chat=conversation(person);
    const item={...message('card-'+chat.extra.length,card.name||'LXMF contact','09:42',mine,'shared-contact'),card};
    if(example){
      chat.history=[];
      chat.messages=[
        message('saturday','Are you joining us on Saturday?','09:38',mine),
        message('ride','Yes! I just need a ride to the trailhead.','09:39',!mine),
        message('seats','Eli’s driving from town. He has two seats left.','09:40',mine),
        message('ask','Perfect! Can you share his contact?','09:41',!mine),
        item
      ];
      if(!mine){
        const owner=SavedContacts.create().find(p=>p.id==='maya');
        chat.messages=SavedContacts.receivedCards(owner.addr).map(sample=>{
          const {time,waiting,own,caption,card}=sample;
          if(!waiting&&!own)return {...item,id:'sample-card',time,caption};
          return {...message('sample-'+(own?'self':'pending'),own?SavedContacts.ownAddress:SavedContacts.hiddenPreview,time,false,'shared-contact'),card,waiting,own};
        });
        item.time=chat.messages.at(-1).time;
      }
      chat.extra=[];
      item.id='sample-card';
    }else{
      item.queued=D.peers.disconnected();
      item.pending=true;
      chat.extra.push(item);
    }
    chat.anchor=null;
    chat.lowerOffset=0;
    Object.assign(person,{preview:SavedContacts.preview(card,mine),time:item.time,unread:0});
    state.contact=person.id;
  };
  function contactBubble(m){
    if(m.waiting)return SavedContacts.waiting();
    const C=SavedContacts,known=D.directory.saved(m.card.addr);
    const label=known?'View contact':'Add contact';
    const avatar=D.avatar({name:m.card.name||'?',addr:m.card.addr},45);
    const face=`<div class="dc-public">${avatar}<span><b dir="auto">${esc(m.text)}</b><code dir="ltr">${C.short(m.card)}</code></span></div>`;
    if(m.own)return face;
    return face+(m.caption?'<div class="dc-caption" dir="auto">'+esc(m.caption)+'</div>':'')+
      `<button type="button" data-dt="contact" aria-label="${label}, ${esc(m.text)}, address ending in ${m.card.addr.slice(-4).split('').join(' ')}">${known?'':C.actionIcon('add',19)}${label}</button>`;
  }
  // Keep the original message in the same conversation as the device changes shape.
  D.hasRelayExample=()=>state.contact==='luca'&&conversations.get('luca')?.messages.some(m=>m.sendingToRelay);
  D.openRelayExample=()=>{
    const person=D.people.find(p=>p.id==='luca');
    state.contact=person.id;
    const chat=conversation(person);
    if(!D.hasRelayExample()){
      const file={...message('relay-file','Lake trail.mp4','09:41',true,'file'),size:'16 MB',sendingToRelay:true};
      chat.messages.push(file);
      if(!chat.extra.length)Object.assign(person,{preview:'You: '+file.text,time:file.time});
    }
    person.unread=0;
    chat.anchor=null;
  };

  function header(person) {
    if(D.peers.disconnected())person={...person,live:false};
    const headerBack = D.view().width===669;
    const size = D.view().layout==='open' ? 64 : D.view().layout==='chat' ? 44 : 52;
    const overflow = D.view().width===669 ? control('more','More','more') : '';
    const last = active.messages.at(-1)?.time||'';
    const sub = person.live ? 'Connected' : person.peer?(Number.isFinite(person.peer.heard)?ActivePeers.last(person.peer):'Not heard yet'):last.includes(':') ? 'Active' : last==='Yesterday'?'Last heard yesterday':'Last heard on '+last;
    return '<header class="dt-head"><div class="dt-contact">'+
      (headerBack?control('back','Back to Chats','back',29):'')+
      '<button class="dt-who" data-dt="info" aria-label="'+esc(person.name+', '+sub+'. Contact details')+'">'+
      D.avatar(person,size)+'<span><strong>'+esc(person.name)+'</strong><small>'+sub+'</small></span></button>'+overflow+'</div>'+
      '<div class="dt-find" role="search" hidden><input type="search" aria-label="Search this chat" placeholder="Search this chat" autocomplete="off">'+
      '<span role="status"></span>'+control('next','Next match','down')+control('close-search','Done searching','close')+'</div></header>';
  }

  function voice() {
    return '<div class="dt-audio">'+control('play','Play voice note, 18 seconds','play',24)+
      '<label class="dt-wave"><span aria-hidden="true">'+wave.map(h=>'<i style="height:'+h+'px"></i>').join('')+'</span>'+
      '<input type="range" min="0" max="'+duration+'" step="0.1" value="0" aria-label="Playback position" aria-valuetext="0:00 of 0:18"></label>'+
      '<time>0:18</time><button type="button" data-dt="rate" aria-label="Playback speed, '+speed+' times"><span>'+speed+'×</span></button></div>';
  }

  function bubble(m) {
    if(m.kind==='video')return D.video.bubble(m);
    if(m.sendingToRelay){
      return '<article class="dt-msg dt-file dt-out dt-relay" data-msg="'+m.id+'" aria-label="You">'+
        '<div class="dt-bubble"><span class="dt-file">'+icon('file',24)+
        '<span>'+esc(m.text)+'<small>'+esc(m.size)+'</small></span></span></div>'+
        '<div class="dt-time">'+window.relaySendingReceipt(m.time)+'</div></article>';
    }
    const sender=m.mine?'You':active.person.name;
    const heart = m.heart===undefined?'':'<button type="button" data-dt="reaction" aria-label="Heart reaction" aria-pressed="'+m.heart+'"><span>'+icon('heart',18)+'</span></button>';
    const stamp = m.queued?icon('clock',15)+'Queued':m.mine ? icon(m.pending?'check':'doubleCheck',18) : '';
    const caption = m.kind==='voice'?'':m.kind==='text'?SavedContacts.addressText(m.text,esc):esc(m.text);
    const contents = m.kind==='shared-contact'?contactBubble(m):m.kind==='photo' ?
      '<button type="button" class="dt-photo" data-dt="photo" aria-label="Open photo, '+photoAlt+'"><img src="'+photo+'" alt="'+photoAlt+'"></button>'+
      (caption?'<p>'+caption+'</p>':'')+heart :
      m.kind==='voice'?voice():m.kind==='file'?'<span class="dt-file">'+icon('file',22)+caption+'</span>':caption;
    return '<article class="dt-msg dt-'+m.kind+(m.mine?' dt-out':'')+'" data-msg="'+m.id+'" aria-label="'+esc(sender+', '+m.time+(m.queued?', Queued':m.mine?(m.pending?', Sent':', Delivered'):''))+'">'+
      (m.reply?'<div class="dt-quote">'+esc(m.reply.who)+' · '+esc(m.reply.name)+'</div>':'')+
      (m.mark?'<span class="dt-mark">'+m.mark+'</span>':'')+
      '<div class="dt-bubble">'+contents+'</div><div class="dt-time'+(m.queued?' dp-queued':'')+'">'+esc(m.time)+stamp+'</div></article>';
  }

  // Partition one timeline. Only the newest item moves below the fold,
  // and only while the seated keyboard is closed.
  function timeline() {
    const {history,messages,extra,person}=active;
    const maya=person.id==='maya';
    const recent=D.view().video?[...D.video.messages(),...extra]:[...messages,...extra];
    const latest=lowerReply()?recent.pop():null;
    const day = !maya&&messages[0]&&!messages[0].time.includes(':') ? messages[0].time : 'Today';
    const intro=person.peer&&!person.peer.saved?'<div class="dp-banner"><span>'+esc(ActivePeers.short(person.peer))+'</span><button data-dt="add-peer">Add contact</button></div>':'';
    const dayLabel=recent.length||latest?'<div class="dt-day"><span>'+esc(day)+'</span></div>':'';
    const log=el('#duo-log'),tail=el('.dt-tail');
    log.innerHTML=(history.length?'<div class="dt-history">'+history.map(bubble).join('')+'</div>':'')+
      '<div class="dt-stage'+(maya?' dt-feature':'')+'">'+
      intro+dayLabel+recent.map(bubble).join('')+'</div>';
    if(tail)tail.innerHTML=latest?bubble(latest):'';
    if(seated()&&!D.view().video)for(const row of root.querySelectorAll('[data-msg]')){
      row.tabIndex=0;
      row.setAttribute('aria-haspopup','dialog');
      row.setAttribute('aria-keyshortcuts','Shift+F10');
    }
    restorePosition();
    playback();
    jump?.refresh();
  }

  // Anchor by message ID and position within that message rather than scroll percentage.
  // Read offsets in CSS pixels, independent of the reference viewer's scale or perspective.
  function rememberPosition() {
    const log=el('#duo-log'),tail=el('.dt-tail');
    if (!log?.clientHeight) return;
    if(log.scrollHeight-log.scrollTop-log.clientHeight<3)active.anchor=null;
    else {
      const row=[...log.querySelectorAll('[data-msg]')].find(r=>r.offsetTop+r.offsetHeight>log.scrollTop);
      active.anchor=row?{id:row.dataset.msg,offset:log.scrollTop-row.offsetTop}:null;
    }
    if(tail?.clientHeight)active.lowerOffset=tail.scrollHeight-tail.scrollTop-tail.clientHeight;
  }
  function restorePosition() {
    const log=el('#duo-log'),tail=el('.dt-tail'),a=active.anchor;
    const row=a&&log.querySelector('[data-msg="'+a.id+'"]');
    log.scrollTop=row?row.offsetTop+Math.min(a.offset,row.offsetHeight-1):log.scrollHeight;
    if(tail)tail.scrollTop=tail.scrollHeight-tail.clientHeight-active.lowerOffset;
  }

  function composer() {
    const value=D.video.isDraft()?D.video.caption():state.drafts[active.person.id]||'';
    const quote=active.reply?'<div class="dt-reply"><span>'+esc(active.reply.who)+' · '+esc(active.reply.name)+'</span>'+control('cancel-reply','Cancel reply','close')+'</div>':'';
    return '<div class="dt-entry">'+quote+'<div class="dt-compose">'+control('attach','Add attachment','clip',28)+
      '<textarea id="duo-draft" rows="1" autocomplete="off" placeholder="Message" aria-label="Message '+esc(active.person.name)+'"'+
      (seated()?' inputmode="none"':'')+'>'+esc(value)+'</textarea>'+control('record','Record voice note','mic',25)+'</div></div>';
  }
  function updateDraft() {
    const input=el('#duo-draft'),ready=D.video.isDraft()||Boolean(input.value.trim());
    if(D.video.isDraft())D.video.setCaption(input.value);
    else state.drafts[active.person.id]=input.value;
    const button=el('.dt-compose button:last-child');
    button.dataset.dt=ready?'send':'record';
    const label=ready?'Send message':'Record voice note';
    button.title=label;
    button.setAttribute('aria-label',label);
    button.innerHTML=icon(ready?'send':'mic',25);
    input.style.height='auto';
    input.style.height=Math.min(seated()?82:100,Math.max(input.scrollHeight+3,44))+'px';
  }

  // Update only the original row, preserving composer focus, reading position and later messages.
  D.refreshVideo=(item,notice)=>{
    if(!active||!root||D.view().list)return;
    const origin=el('[data-msg="'+item.id+'"]');
    if(!origin||D.video.resolve(origin)!==item)return;
    rememberPosition();
    const focused=origin.contains(document.activeElement);
    origin.outerHTML=D.video.bubble(item);
    restorePosition();
    if(focused)el('[data-msg="'+item.id+'"]').focus({preventScroll:true});
    if(notice)el('.dt-notice').textContent=notice;
  };
  D.sentVideo=id=>active?.extra.find(item=>item.id===id&&item.kind==='video');
  D.sendMessage=(text,kind='text',clip=null)=>{
    if(!active)return;
    if(kind==='text'&&D.video.isDraft())return D.video.confirm();
    const body=String(text||'').trim();
    if(kind==='text'&&!body)return;
    const label=body||({photo:'Photo',voice:'Voice note',file:'Attachment',video:'Video · 0:18'})[kind]||'';
    const item=message('sent'+active.extra.length,kind==='photo'?body:label,'09:42',true,kind);
    item.pending=true;item.queued=D.peers.disconnected();
    if(active.reply){item.reply=active.reply;active.reply=null;el('.dt-reply')?.remove()}
    if(kind==='video'){item.clip=clip;item.text=body}
    active.extra.push(item);
    Object.assign(active.person,{preview:label,time:item.time,unread:0});
    active.anchor=null;active.lowerOffset=0;
    el('#duo-draft').value='';
    updateDraft();
    stopSearch();
    timeline();
    D.updateList();
    if(kind==='video')return D.video.start(item);
    el('.dt-notice').textContent=item.queued?'Message queued.':'Message sent.';
  };

  function voiceFor(button) {
    const id=button.closest('[data-msg]').dataset.msg;
    if(selectedVoice===id)return;
    sound.pause();sound.currentTime=0;
    selectedVoice=id;
  }
  function playback() {
    if(!root?.isConnected||!active)return;
    for(const node of root.querySelectorAll('.dt-audio')) {
      const selected=node.closest('[data-msg]').dataset.msg===selectedVoice;
      const seconds=selected?Math.min(sound.currentTime||0,duration):0;
      const play=node.querySelector('[data-dt=play]');
      const playing=selected&&!sound.paused;
      const label=playing?'Pause voice note':'Play voice note, 18 seconds';
      if(play.title!==label) {
        play.setAttribute('aria-label',label);play.title=label;
        play.innerHTML=icon(playing?'pause':'play',24);
      }
      const seek=node.querySelector('input');
      seek.value=seconds;
      seek.setAttribute('aria-valuetext',clock(seconds)+' of 0:18');
      node.querySelector('time').textContent=clock(Math.ceil(duration-seconds));
      node.querySelectorAll('.dt-wave i').forEach((bar,i)=>{
        bar.classList.toggle('dt-played',i/wave.length<seconds/duration);
      });
      const rate=node.querySelector('[data-dt=rate]');
      rate.setAttribute('aria-label','Playback speed, '+speed+' times');
      rate.firstElementChild.textContent=speed+'×';
    }
  }
  // The Duo sample is an 18-second excerpt of the shared recording.
  function finishVoice() {
    clearTimeout(stopTimer);
    sound.pause();sound.currentTime=0;
    playback();
  }
  ['playing','pause','timeupdate','seeked','ratechange','ended'].forEach(event=>{
    sound.addEventListener(event,()=>{
      clearTimeout(stopTimer);
      if(sound.ended||sound.currentTime>=duration)return finishVoice();
      if(!sound.paused)stopTimer=setTimeout(finishVoice,1000*(duration-sound.currentTime)/sound.playbackRate);
      playback();
    });
  });
  sound.addEventListener('waiting',()=>clearTimeout(stopTimer));

  // The simulated keys edit the same native field as hardware typing, including selected text.
  function drawKeys(host=el('.dt-keys')) {
    const rows = keyboard==='letters'?['QWERTYUIOP','ASDFGHJKL','ZXCVBNM']:
      keyboard==='numbers'?['1234567890','-/:;()$&@“','.,?!’#+']:
      ['😀😊😌😅😂🥹😍😎😴🤓','🙌👍👏👋👌💪🤝🙏🤞','❤️💙✨🎉🔥🌲🏔'];
    const key=(value,label=value,face=esc(label),role='')=>'<button type="button" data-key="'+esc(value)+'" class="'+role+'" aria-label="'+esc(label)+'">'+face+'</button>';
    const glyphs=new Intl.Segmenter('en',{granularity:'grapheme'});
    const letters=row=>[...glyphs.segment(row)].map(({segment})=>key(segment)).join('');
    host.innerHTML=rows.map((row,i)=>'<div>'+
      (i===2?key('shift',shifted?'Shift on':'Shift',icon('shift',26),'dt-control'+(shifted?' dt-shifted':'')):'')+
      letters(row)+(i===2?key('delete','Delete',icon('delete',27),'dt-control'):'')+'</div>').join('')+
      '<div>'+key(keyboard==='numbers'?'ABC':'123',keyboard==='numbers'?'ABC':'123',keyboard==='numbers'?'ABC':'123','dt-control')+
      key('space','space','space','dt-space')+key('return','return','return','dt-control')+'</div>'+
      '<div>'+key('emoji',keyboard==='emoji'?'Letters':'Emoji',keyboard==='emoji'?'ABC':icon('smile',32))+
      key('hide','Hide keyboard',icon('keyboard',32))+'</div>';
  }
  function hideKeyboard() {
    el('#duo-draft').blur();
    D.show('seated-chat');
  }
  function typeKey(key,field,host,done) {
    if(field&&(key==='hide'||key==='return'))return done();
    if(key==='hide')return hideKeyboard();
    const search=field?null:el('.dt-find'),input=field||(search.hidden?el('#duo-draft'):search.querySelector('input'));
    const start=input.selectionStart,end=input.selectionEnd;
    input.focus({preventScroll:true});
    if(['shift','123','ABC','emoji'].includes(key)){
      if(key==='shift'){
        if(keyboard!=='letters')keyboard='letters';
        else shifted=!shifted;
      }else keyboard=key==='123'?'numbers':key==='emoji'&&keyboard!=='emoji'?'emoji':'letters';
      drawKeys(host);return;
    }
    if(key==='return'&&!search.hidden)return moveResult();
    if(key==='delete'){
      const segments=new Intl.Segmenter('en',{granularity:'grapheme'}).segment(input.value);
      const from=start===end&&start>0?segments.containing(start-1).index:start;
      input.setRangeText('',from,end,'end');
    }else{
      const text=key==='space'?' ':key==='return'?'\n':shifted?key:key.toLowerCase();
      input.setRangeText(text,start,end,'end');
      if(shifted){shifted=false;drawKeys(host)}
    }
    input.dispatchEvent(new Event('input',{bubbles:true}));
  }

  // The peer filter and conversation use the same keyboard and text editing behavior.
  D.keyboard={draw:drawKeys,press:typeKey};
  function moveResult() {
    const field=el('.dt-find');
    root.querySelectorAll('.dt-hit').forEach(n=>n.classList.remove('dt-hit'));
    const term=field.querySelector('input').value.trim().toLowerCase();
    field.querySelector('[role=status]').textContent=term?results.length?(resultIndex+1)+' of '+results.length:'No matches':'';
    field.querySelector('[data-dt=next]').disabled=!results.length;
    const target=results[resultIndex];
    if(!target)return;
    target.classList.add('dt-hit');
    const scroller=target.closest('#duo-log,.dt-tail');
    scroller.scrollTop=target.offsetTop-(scroller.clientHeight-target.offsetHeight)/2;
    resultIndex=(resultIndex+1)%results.length;
  }
  function findMatches(input) {
    const term=input.value.trim().toLowerCase();
    results=term?[...root.querySelectorAll('[data-msg]')].filter(n=>{
      const content=n.classList.contains('dt-voice')?'Voice note':n.querySelector('.dt-bubble').innerText;
      return content.toLowerCase().includes(term);
    }):[];
    resultIndex=0;
    moveResult();
  }
  D.searchThread=()=>{
    if(!root||D.view().list)return;
    el('.dt-contact').hidden=true;
    el('.dt-find').hidden=false;
    const field=el('.dt-find input');
    field.focus({preventScroll:true});field.select();
    findMatches(field);
  };
  function stopSearch() {
    if(el('.dt-find').hidden)return;
    el('.dt-find').hidden=true;
    el('.dt-contact').hidden=false;
    root.querySelectorAll('.dt-hit').forEach(n=>n.classList.remove('dt-hit'));
    results=[];
  }
  function activate(event) {
    const b=event.target.closest('button');
    if(!b)return;
    if(b.dataset.key)return typeKey(b.dataset.key);
    switch(b.dataset.dt) {
      case 'cancel-reply':active.reply=null;el('.dt-reply').remove();el('#duo-draft').focus();return;
      case 'contact':{
        const id=b.closest('[data-msg]').dataset.msg;
        const item=[...active.messages,...active.extra].find(m=>m.id===id);
        if(item)D.directory.openCard(item.card,item.mine?'You':active.person.name);
        return;
      }
      case 'add-peer':return D.peers.fromBanner(active.person.peer);
      case 'back':return D.backToChats();
      case 'more':return D.action('more');
      case 'info':case 'photo':case 'attach':case 'record':return D.action(b.dataset.dt);
      case 'send':return D.sendMessage(el('#duo-draft').value);
      case 'reaction':{
        const m=active.messages.find(row=>row.id==='cabin');
        m.heart=!m.heart;
        b.setAttribute('aria-pressed',String(m.heart));
        el('.dt-notice').textContent=m.heart?'Heart reaction added.':'Heart reaction removed.';
        break;
      }
      case 'play':
        voiceFor(b);
        D.video.pause();
        if(!sound.paused)sound.pause();
        else {
          if(sound.currentTime>=duration)sound.currentTime=0;
          sound.playbackRate=speed;
          sound.play().catch(()=>D.toast('This browser can’t play the sample.'));
        }
        break;
      case 'rate':
        speed=speed===2?1:speed+.5;sound.playbackRate=speed;playback();break;
      case 'next':moveResult();break;
      case 'close-search':stopSearch();el('.dt-who').focus({preventScroll:true});break;
    }
  }
  // Lift a paused, read-only preview into the upper pane. The original
  // stays anchored in the timeline, even when it lives below the hinge.
  const reactions=['❤️','👍','😂','😮','😢','🙏'];
  const action=(id,label,symbol)=>'<button data-message-action="'+id+'">'+label+icon(symbol,20)+'</button>';
  function reactionButtons(set) {
    return set.map(mark=>'<button data-mark="'+mark+'" aria-label="React with '+mark+'">'+mark+'</button>').join('');
  }
  D.messageMenu=row=>{
    if(!row||!row.isConnected)return;
    if(row.matches('.dv-outgoing'))return D.video.menu(row);
    if(!seated())return;
    const m=[...active.history,...active.messages,...active.extra].find(item=>item.id===row.dataset.msg);
    if(!m)return;
    const audio=m.kind==='voice', asset=audio||m.kind==='file'||m.kind==='photo';
    const name=audio?'Voice note · 0:18':m.text||'Photo';
    const preview=audio?icon('play',22)+'<span class="dt-sound-preview">'+wave.map(h=>'<i style="height:'+h+'px"></i>').join('')+'</span>0:18':
      (m.kind==='photo'?'<img src="'+photo+'" alt="">':'')+'<span>'+esc(name)+'</span>';
    const actions=(m.waiting?'':action('reply','Reply','reply'))+
      (m.kind==='text'?action('copy','Copy','copy'):'')+
      (asset?action('save','Save to Files','folder')+action('share','Share…','share'):'')+
      action('info','Message info','info');
    const who=m.mine?'You':active.person.name;
    const contents=(m.waiting?'':'<div class="dt-reactions" role="group" aria-label="Reactions">'+reactionButtons(reactions)+
      '<button data-message-action="more" aria-label="More reactions">'+icon('plus',22)+'</button></div>')+
      '<div aria-hidden="true" class="dt-preview'+(m.mine?' mine':'')+'">'+preview+'</div>'+
      '<div class="dt-actions">'+actions+'</div>';
    D.present(who+', '+m.time+', '+name,contents,row);
    const sheet=document.getElementById('duo-sheet');
    sheet.onclick=async event=>{
      const button=event.target.closest('button');
      if(!button)return;
      if(button.dataset.mark){
        m.mark=m.mark===button.dataset.mark?'':button.dataset.mark;
        row.querySelector('.dt-mark')?.remove();
        if(m.mark)row.insertAdjacentHTML('beforeend','<span class="dt-mark">'+m.mark+'</span>');
        D.dismiss();return;
      }
      switch(button.dataset.messageAction){
        case 'more':
          button.parentElement.innerHTML=reactionButtons(['👏','🎉','🔥','😘','💯','😁','💙']);
          sheet.querySelector('button').focus();break;
        case 'copy':
          D.dismiss();
          try{await navigator.clipboard.writeText(m.text);D.toast('Copied')}
          catch{D.toast('Couldn’t copy the message.')}
          break;
        case 'reply':
          active.reply={who,name};
          D.dismiss(false);D.show('seated');break;
        case 'info':D.present('Message info','<p>'+esc(who)+' · '+esc(m.time)+'</p><p>'+esc(name)+'</p>');break;
        case 'save':case 'share':
          D.present(button.dataset.messageAction==='save'?'Save to Files':'Share…','<p>'+esc(name)+'</p><p>The system picker opens here.</p>');break;
      }
    };
  };
  function bindMessageMenus() {
    let press;
    const cancel=()=>{clearTimeout(press?.timer);press=null};
    const target=e=>e.target.closest('.dv-outgoing')||seated()&&!D.view().video&&e.target.closest('[data-msg]');
    root.addEventListener('pointerdown',e=>{
      cancel();
      const row=target(e);
      if(!row||e.button!==0||e.target.matches('input'))return;
      press={x:e.clientX,y:e.clientY,timer:setTimeout(()=>{cancel();D.messageMenu(row)},480)};
    });
    root.addEventListener('pointermove',e=>{
      if(press&&Math.hypot(e.clientX-press.x,e.clientY-press.y)>8)cancel();
    });
    for(const type of ['pointerup','pointercancel','pointerleave'])root.addEventListener(type,cancel);
    function open(e){
      const row=target(e);
      if(row){e.preventDefault();cancel();D.messageMenu(row)}
    }
    root.addEventListener('contextmenu',open);
    root.addEventListener('keydown',e=>{if(e.key==='ContextMenu'||(e.shiftKey&&e.key==='F10'))open(e)});
  }

  function bind() {
    bindMessageMenus();
    root.addEventListener('click',activate);
    root.addEventListener('focusin',event=>{
      if(event.target.id==='duo-draft'&&lowerReply())D.show('seated');
    });
    root.addEventListener('pointerdown',e=>{if(e.target.closest('[data-key]'))e.preventDefault()});
    root.addEventListener('input',e=>{
      const t=e.target;
      if(t.id==='duo-draft'){updateDraft();restorePosition()}
      if(t.type==='search')findMatches(t);
      if(t.type==='range'&&t.closest('.dt-wave')){voiceFor(t);sound.currentTime=Number(t.value);playback()}
    });
    root.addEventListener('keydown',e=>{
      if(e.isComposing)return;
      if(e.key==='Escape'&&!el('.dt-find').hidden){
        e.stopPropagation();e.preventDefault();stopSearch();el('.dt-who').focus();return;
      }
      if(e.key==='Escape'&&typing()){e.preventDefault();return hideKeyboard()}
      if(e.key!=='Enter'||e.shiftKey)return;
      if(e.target.type==='search'){e.preventDefault();moveResult()}
      else if(e.target.id==='duo-draft'){e.preventDefault();D.sendMessage(e.target.value)}
    });
  }
  D.pauseVoice=()=>sound.pause();
  D.updateThread=()=>{
    const person=D.people.find(p=>p.id===state.contact)||D.people[0];
    const frame=document.getElementById('duo-thread');
    if(!frame||D.view().list)return;
    D.releaseThread();
    if(root!==frame){root=frame;bind()}
    const before=el('#duo-draft');
    const hadFocus=before&&document.activeElement===before;
    if(active&&before&&before.value===state.drafts[active.person.id]){
      active.selection=[before.selectionStart,before.selectionEnd];
    }
    if(active&&active.person.id!==person.id){finishVoice();selectedVoice=null}
    active=conversation(person);
    root.setAttribute('aria-label','Conversation with '+person.name);
    const log='<div id="duo-log" tabindex="0" role="region" aria-label="Messages"></div>';
    const tail=lowerReply()?'<div class="dt-tail" tabindex="0" role="region" aria-label="Latest message"></div>':'';
    const keys='<div class="dt-keys" role="group" aria-label="Onscreen keyboard"></div>';
    root.innerHTML='<div class="duo-upper">'+header(person)+log+(typing()?composer():'')+'</div>'+
      '<div class="duo-lower">'+(typing()?keys:tail+composer())+'</div>'+
      '<span class="dt-notice" role="status"></span>';
    D.video.draft();
    updateDraft();
    if(typing())drawKeys();
    timeline();
    for(const node of root.querySelectorAll('#duo-log,.dt-tail'))node.addEventListener('scroll',rememberPosition,{passive:true});
    const input=el('#duo-draft');
    input.setSelectionRange(...(active.selection||[input.value.length,input.value.length]));
    if(typing()||hadFocus&&!lowerReply())input.focus({preventScroll:true});
    bindJump();
  };
})();
