/* MH-012. One pending message in a local demonstration. No network or file access. */
(() => {
  'use strict';
  const {start,$,el,device,mac,wide,icon,escape,btn,traffic,status}=RadioReference;
  const scenes={
    draft:['Attachment draft','The draft shows the size and estimated time to send by radio. Try another sample or change the server setup.'],
    quick:['Short transfer','Send starts the transfer immediately when the upper estimate is 30 seconds or less.'],
    warning:['Send by radio?','Over 30 seconds, ask first. Wait for server is available because a TCP server is configured.'],
    'radio-only':['No TCP servers','Without a configured server, send by radio or cancel to keep the draft.'],
    unknown:['Time unavailable','Ask before sending if the radio transfer time is uncertain.'],
    'too-large':['Too large · Server saved','Radio cannot finish this transfer. Only Wait for server queues the message. Cancel preserves the draft.'],
    'too-large-radio-only':['Too large · No server','Nothing is queued. Return to the draft to choose a smaller file or connect to a server.'],
    review:['Review · Server lost','The server dropped after Send. Review the radio estimate or simulate the original server returning.'],
    'review-options':['Review · Send by radio?','Decide later keeps the same message in place. A returning server can carry it before the deadline.'],
    'review-too-large':['Review · Too large','Preparation finished after Send. Review why the file cannot go by radio.'],
    'review-too-large-options':['Review · File too large','Only the remaining server window is available. Decide later keeps the original message.'],
    waiting:['Waiting for server','Choose Server available below to simulate a usable server path. Inspect the receipt for details.'],
    limit:['Radio limit reached','The message stays queued. Open its receipt for details. Airtime available simulates the radio resuming.'],
    info:['Message info','The deadline stays fixed. Stop sending keeps the message and its attachment.'],
    sending:['Sending by radio','Progress counts confirmed bytes. The preview estimate covers local radio use only.'],
    expired:['Window expired','Try again checks the route and estimate again. Delete removes only this local message after confirmation.'],
    'text-waiting':['Text · No answer by radio','With no saved server, a new signal from the contact can allow another radio attempt. Open Message info to see the deadline or stop sending.'],
    'text-listening':['Text · Listen only','This radio can receive, but the current frequency prevents sending. Simulate switching to a frequency that allows sending.'],
    'text-away':['Text · Radio disconnected','The radio disconnected after sending without confirmation. Reconnecting does not reset the deadline.'],
    'text-removed':['Text · No radio or server','The text has never left this device. Simulate adding a working server or reaching the original deadline.'],
    'text-server':['Text · Server unavailable','A server is saved. The text can go by server if it connects, or by radio after a fresh signal from the contact.'],
    'text-expired':['Text · Radio window ended','No confirmation arrived within 24 hours. Try again opens a fresh window for this text.'],
    'text-unsent':['Text · Never sent','The window ended without a single transmission. Try again starts a new window, even if a route is still missing.']
  };
  // The current obstacle and the record of an earlier transmission are independent.
  const textWaits={
    'text-waiting':{
      receipt:'No answer by radio. Waiting for a signal from your contact.',
      route:'Radio · RNode Alba',sample:'Contact heard',
      hint:'MagHop can try again if it hears your contact on the radio before the deadline. They don’t need to reply.'
    },
    'text-listening':{
      receipt:'Waiting to send. This radio can only receive.',
      route:'Pending',sample:'Sending enabled',
      hint:'Your radio can’t send on this frequency. Change it in Connection, or add a server there, before the deadline.'
    },
    'text-away':{
      receipt:'Waiting for the radio to reconnect.',
      route:'Radio · RNode Alba',sample:'Radio reconnected',
      hint:'Reconnect your radio or add a server in Connection before the deadline.'
    },
    'text-removed':{
      receipt:'Waiting to send. Add a radio or server.',
      route:'Pending',sample:'Server added',
      hint:'Add a radio or a server in Connection before the deadline to send this message.'
    },
    'text-server':{
      receipt:'Waiting for a connection.',
      route:'Pending',sample:'Server available',
      hint:'MagHop can retry before the deadline if a server connects or your radio hears from your contact.'
    }
  };
  // Simulated local transfer bounds in seconds, including radio overhead and pauses.
  const threshold=30;
  const assets={
    text:{name:'Yes, I saved it.'},
    file:{name:'Trail map.pdf',size:'680 KB',part:'48 KB',range:[1800,2700]},
    photo:{name:'Photo',size:'480 KB',part:'36 KB',range:[1200,1800]},
    video:{name:'Video',size:'3.8 MB',part:'284 KB',range:[10800,14400]},
    short:{name:'Notes.txt',size:'4 KB',part:'300 B',range:[10,15]},
    quick:{name:'Waypoints.gpx',size:'8 KB',part:'600 B',range:[20,30]},
    edge:{name:'Trail.gpx',size:'8.5 KB',part:'620 B',range:[25,31]},
    unknown:{name:'Trail map.pdf',size:'680 KB',part:'48 KB',range:null},
    // Same file, different radio conditions. Only a confirmed result rules out this transfer.
    oversize:{name:'Trail map.pdf',size:'680 KB',part:'48 KB',cannotFinish:true}
  };
  const contacts=[
    ['Maya Chen','ee1475a82264881531d6b3ecfe264670','Did you save it?','09:31'],
    ['Luca Rossi','755fdabc7a4c21defceecdf3acbb63a8','See you by the lake.','09:26'],
    ['Noor Ali','95e368c2b85653cf7eb787bf8cddf00e','I’ll take that one.','09:17'],
    ['Eli Brooks','21c45d3883d3cc96d2102278c1ffa8dc','Trail map.pdf','08:54'],
    ['Sofia García','b8d5c660c870a602d49651f68540c62b','Have a good trip!','Yesterday'],
    ['Ada Wilson','4aed60d8955a6bf470424240b6f4f641','Back in range now.','Monday']
  ];
  const query=new URLSearchParams(location.search);
  let phase,modal,kind,caption,retry,server,limited,resumeKnown,serverOnly,missedDecision,lastAttempt;
  let blockedBy='',shownText='',originalDay='';
  const reviewing=()=>phase==='review'||phase==='review-too-large';
  const deadline=()=>retry?'09:42':'09:36';
  const item=()=>assets[kind];
  const hasServer=()=>server!=='none';
  /** Check feasibility before asking about duration. A usable TCP route bypasses both. */
  function sendPrompt(){
    if(server==='ready'||kind==='text')return '';
    if(item().cannotFinish)return 'oversize';
    return !item().range||item().range[1]>threshold?'warning':'';
  }
  const deciding=()=>modal==='warning'||modal==='oversize';
  /** Format only for display. The decision always uses the unrounded upper bound. */
  function duration(full=false){
    const [low,high]=item().range;
    const [scale,unit,expanded]=low>=3600?[3600,'hr','hours']:low>=60?[60,'min','minutes']:[1,'sec','seconds'];
    return Math.floor(low/scale)+'–'+Math.ceil(high/scale)+' '+(full?expanded:unit);
  }
  const failed=()=>['expired','stopped'].includes(phase);
  const textWaiting=()=>Object.hasOwn(textWaits,phase);
  const textExpired=()=>phase==='expired'&&kind==='text';
  const title=text=>'<h2 id="prompt-title">'+text+'</h2>';
  const pic=(i=0)=>`<span class="av" aria-hidden="true" ${i?AvatarTone.attrs(contacts[i][1]):''}>${i?contacts[i][0].split(' ').map(w=>w[0]).join(''):'<img src="../ipad/shared/portrait.jpg" alt="">'}</span>`;
  const chat=()=>phase==='draft'||phase==='removed';
  const receipt=()=>textWaits[phase]?.receipt||({
    review:'Send by radio?',
    'review-too-large':'Too large for radio',
    waiting:hasServer()?'Waiting for server':'Waiting for server · Add a server in Connection',
    limit:'Radio limit reached · '+(resumeKnown?'Next try at 10:15':'Will retry automatically'),
    sending:kind==='text'?'Sending by radio':'Sending by radio · '+item().part+' of '+item().size,
    server:kind==='text'?'Sending':'Sending · '+item().part+' of '+item().size,
    stopped:'Not delivered: Sending stopped.',
    expired:textExpired()&&!hasServer()?
      (lastAttempt?'Not delivered by radio within 24 hours.':'Not delivered: No radio or server could send it within 24 hours.'):
      missedDecision?'Not delivered: No delivery option chosen within 24 hours.':'Not delivered: No server route within 24 hours.'
  })[phase];

  const presetAttachment=scene=>scene.startsWith('text-')?'text':scene.startsWith('review-too-large')?'oversize':({draft:'video',quick:'quick',unknown:'unknown','radio-only':'photo',sending:'photo','too-large':'oversize','too-large-radio-only':'oversize'})[scene]||'file';
  /** Each gallery preset is independent. Changing device or appearance retains the current draft. */
  function load(scene){
    const decision=['warning','radio-only','unknown','too-large','too-large-radio-only'].includes(scene);
    phase=decision||scene==='quick'?'draft':scene==='info'?'waiting':scene.replace(/-options$/,'');
    if(['text-expired','text-unsent'].includes(scene))phase='expired';
    originalDay=phase==='expired'?'Yesterday':'Today';
    blockedBy=scene==='text-unsent'?'text-removed':['text-listening','text-away','text-removed'].includes(scene)?scene:'';
    serverOnly=['waiting','expired'].includes(scene)||scene==='info';
    missedDecision=false;
    lastAttempt=['text-waiting','text-away','text-server','text-expired'].includes(scene)?'09:39':['review','sending'].includes(phase)?'09:37':null;
    limited=scene==='limit';
    resumeKnown=query.get('resume')!=='unknown';
    kind=limited&&query.get('message')==='text'?'text':presetAttachment(scene);
    server=(scene.startsWith('text-')&&scene!=='text-server')||scene.endsWith('radio-only')||((reviewing()||phase==='waiting')&&query.get('servers')==='none')?'none':'saved';
    modal=decision||scene.endsWith('-options')?sendPrompt():scene==='info'?'info':'';
    caption=kind==='text'?'':'Here it is.';retry=false;
    paint();
  }

  /** Keep the presentation in the conversation. The account and drafts stay in the sidebar. */
  function sidebar(){
    const connection=blockedBy==='text-listening'?'Listen only':blockedBy?'Disconnected':'Connected';
    const rows=contacts.map(([name,,text,time],i)=>
      `<div class="mh-row ${i?'':'active'}">${pic(i)}<span class="item-copy"><span class="item-top"><strong>${name}</strong><time>${!i&&!chat()?'09:36':time}</time></span>
       <span class="snippet"><span class="clip">${!i&&!chat()?'You · '+item().name:text}</span></span></span></div>`).join('');
    return `<aside aria-label="Chats">${mac()?'<div class="mh-top">'+traffic()+icon('sidebar',17)+'</div>':''}
      <div class="mh-current"><div><h1>Chats</h1><span class="byline${blockedBy?' off':''}"><i></i>${connection}</span></div>
      <span class="mh-icon mh-plus">${icon('plus',23)}</span></div>
      <div class="mh-field">${icon('search',15)}Search chats</div>
      <div class="filters"><b>All</b><span>Unread</span></div><div class="mh-list">${rows}</div>
    </aside>`;
  }

  function media(){
    return !['photo','video'].includes(kind)?'<i>'+icon('file',24)+'</i>':
      '<i class="thumb"><img src="../shared/chat/cabin.jpg" alt="">'+(kind==='video'?'<em>0:18</em>':'')+'</i>';
  }
  /** Only the draft shows an estimate. Receipts show confirmed progress. */
  function file(preview=false){
    if(kind==='text')return '<span>'+item().name+'</span>';
    const estimate=preview&&server!=='ready'?'<span class="estimate">'+icon('radio',16)+
      (item().cannotFinish?'Too large for radio':item().range?duration()+' by radio':'Radio time unavailable')+'</span>':'';
    return `<div class="file">${media()}<div><b>${item().name}</b><small${preview?' id="estimate"':''}>${item().size}${estimate}</small></div></div>`;
  }

  function composer(){
    return `<footer class="draft">${phase==='draft'?file(true):''}
      <div class="compose">${icon('clip',22)}
        <input aria-label="Message" value="${phase==='draft'?escape(caption):''}" placeholder="Message" ${phase==='draft'?'':'readonly'}>
        ${phase==='draft'?btn('send',icon('send',24),'send','aria-label="Send" aria-describedby="estimate"'):'<span class="muted">'+icon('send',21)+'</span>'}
      </div></footer>`;
  }

  function outgoing(){
    const meter=kind!=='text'&&['sending','server'].includes(phase)?'<progress aria-label="Transfer progress" value="7" max="100"></progress>':'';
    const reason=phase==='expired'?'failure':'';
    const actions=failed()?btn('retry','Try again','link')+btn('delete',icon('trash',19),'danger','aria-label="Delete message"'):'';
    const glyph=phase==='expired'?'<svg aria-hidden="true" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" viewBox="0 0 24 24"><path d="M10 4q2-3 4 0l8 14q1 3-2 3H4q-3 0-2-3zM12 9v5M12 17v.2"/></svg>':icon(phase==='stopped'?'stop':'clock',14);
    // The icon indicates a choice, not a transfer error. Keep both controls on one baseline.
    const textLine=textWaiting()?receipt().replace('. ', '.</span> <span>'):receipt();
    const statusLine=textWaiting()||textExpired()?
      btn('info','<span>09:36 · '+glyph+' '+textLine+'</span>','receipt text-radio '+reason,'aria-label="09:36. '+receipt()+' Message info"'):
      reviewing()?
      '<div class="decision">'+btn('info','09:36 · '+icon('radio',15)+' '+receipt(),'receipt','aria-label="09:36. '+receipt()+' Message info"')+
      btn('review','Review','link','aria-label="Review delivery options for '+item().name+'"')+'</div>':
      btn('info','09:36 · '+glyph+' '+receipt(),'receipt '+(phase==='limit'?'limit':reason),phase==='limit'?'aria-label="09:36. '+receipt()+'. Message info"':'');
    return `<div class="outbox">
      ${btn('info',file()+meter+(caption?'<p>'+escape(caption)+'</p>':''),'bubble mine'+(kind==='text'?' text-only':''),'aria-label="Message info, '+item().name+'"')}
      ${statusLine}
      <div class="retry">${actions}</div></div>`;
  }
  function thread(){
    const day=kind==='text'?originalDay:phase==='expired'?'Yesterday':'Today';
    return `<section class="conversation" aria-label="Conversation with Maya Chen">
      <header>${wide()?icon('sidebar'):icon('back')}${pic()}<div>Maya Chen<small>Last heard ${day==='Yesterday'&&blockedBy==='text-removed'?'1 day':'11 min'} ago</small></div>${icon('info')}</header>
      <div class="history"><div class="day">${day}</div>
        <div class="bubble">Did you find the route to the cabin?</div><small>09:28</small>
        <div class="bubble mine">Yes! The north trail is clear.</div><small class="right">09:30 · Delivered</small>
        <div class="bubble">Did you save it?</div><small>09:31</small>
        ${chat()?'':outgoing()}
      </div>${composer()}</section>`;
  }

  /** The text detail follows the app's Timing and Delivery groups. */
  function textMessageInfo(){
    const state=textWaits[phase];
    const route=state?.route||(!lastAttempt||hasServer()?'Not recorded':'Radio · RNode Alba');
    const symbol=path=>'<svg width="20" height="20" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="'+path+'"/></svg>';
    const retryIcon=symbol('m7 4-5 5 5 5M3 9h10a6 6 0 0 1 0 12h-2');
    const copyIcon=symbol('M15 8H5a1 1 0 0 0-1 1v12a1 1 0 0 0 1 1h9a1 1 0 0 0 1-1zM9 8V3a1 1 0 0 1 1-1h6l4 4v10a1 1 0 0 1-1 1h-4M15 2v5h5');
    const statusIcon=state?icon('clock'):symbol('M10 4q2-3 4 0l8 14q1 3-2 3H4q-3 0-2-3zM12 9v5M12 17v.2');
    const row=(glyph,key,value)=>'<div><dt>'+glyph+key+'</dt><dd>'+value+'</dd></div>';
    const back=btn('cancel',wide()?'Done':icon('back',24),'back',wide()?'':'aria-label="Back"');
    return '<header>'+back+title('Message info')+'</header>'+
      '<div class="summary"><strong>You</strong><span>'+escape(item().name)+'</span></div>'+
      '<h3>Timing</h3><dl>'+row(icon('clock'),'Original send time',originalDay+' at 09:36')+'</dl>'+
      '<h3>Delivery</h3><dl class="'+(state?'':'ended')+'">'+
      row(statusIcon,'Status',receipt())+row(icon('network'),'Route',route)+
      (state?row(icon('clock'),'Trying until','Tomorrow at '+deadline())+
        row(retryIcon,'Last attempt',lastAttempt?'Today at '+lastAttempt:'No attempts yet'):
        row(icon('clock'),'Retry window ended','Today at '+deadline()))+'</dl>'+
      (state?'<p>'+state.hint+'</p>':'')+
      '<div class="text-actions">'+btn('copy','<span role="status">Copy</span>'+copyIcon)+
      (state?btn('stop','Stop sending'+icon('stop')):btn('retry','Try again'+retryIcon)+btn('delete','Delete message'+icon('trash'),'danger'))+'</div>';
  }

  /** No silent transfer while this choice is open. */
  function prompt(){
    const cancel=btn('cancel',reviewing()?'Decide later':'Cancel','link cancel');
    const remaining='MagHop will use a server if one connects before '+deadline()+' tomorrow.';
    if(modal==='oversize'){
      const help=reviewing()?(hasServer()?remaining:'Add a server in Connection to send this file.'):hasServer()?'MagHop can wait up to 24 hours for a server.':
        failed()?'Choose a smaller file in a new message or add a server in Connection.':
        'Choose a smaller file or add a server in Connection. Your draft is saved.';
      const actions=hasServer()?btn('wait','Wait for server','primary')+cancel:
        btn('cancel',reviewing()?'Decide later':failed()?'Back to chat':'Back to draft','primary');
      return '<div class="symbol">'+icon('radio',27)+'</div>'+title('File too large for radio')+
        '<div id="warning-copy"><p>The transfer would time out while the radio is paused.</p><p>'+help+'</p></div>'+
        '<div class="choices oversize">'+actions+'</div>';
    }
    if(modal==='warning'){
      const type=['photo','video'].includes(kind)?kind:'file';
      const description='this '+type+' ('+item().size+')';
      const timing=item().range?'Sending '+description+' could take <strong>'+duration(true)+'</strong>.':
        'MagHop can’t estimate how long it will take to send '+description+'.';
      const context=reviewing()&&hasServer()?remaining:hasServer()?'You can wait up to 24 hours for a server instead.':'Your radio may be busy during the transfer.';
      const wait=hasServer()?btn('wait','Wait for server','primary'):'';
      return '<div class="symbol">'+icon('radio',27)+'</div>'+title('Send by radio?')+
        '<div id="warning-copy"><p>'+timing+'</p><p>'+context+'</p></div>'+
        '<div class="choices">'+wait+btn('radio','Send by radio',hasServer()?'link':'primary')+cancel+'</div>';
    }
    if(modal==='delete')return title('Delete this message?')+'<p>This removes the message from this device.</p>'+btn('remove','Delete for me','danger')+cancel;
    if(textWaiting()||textExpired())return textMessageInfo();
    const route=reviewing()?'Needs review':{waiting:'Waiting for server',limit:'Radio · RNode Alba',sending:'Radio · RNode Alba',server:'TCP server',expired:'No server route',stopped:'Stopped'}[phase];
    const paused=phase==='limit';
    const help=phase==='waiting'&&!hasServer()?'Add a server in Connection. MagHop won’t send this message by radio.':
      reviewing()&&!hasServer()?'Choose Review in the chat to see your options. You can also add a server in Connection.':
      reviewing()?'MagHop will use a server if one connects before the deadline. Choose Review in the chat to see your options.':paused?'Radio limit reached. MagHop will try again automatically when airtime is available and the app is open.':'MagHop retries while the app is open.';
    return title('Message info')+file()+
      '<dl><dt>Send time</dt><dd>'+(kind==='text'?originalDay+' at ':'')+'09:36</dd><dt>Route</dt><dd>'+route+'</dd>'+
      (paused&&resumeKnown?'<dt>Next try</dt><dd>10:15</dd>':'')+
      (failed()?'':'<dt>Trying until</dt><dd>Tomorrow at '+deadline()+'</dd>')+
      '<dt>Last attempt</dt><dd>'+(lastAttempt||'No attempts yet')+'</dd></dl>'+
      '<p>'+(failed()?receipt():help)+'</p>'+
      (failed()?btn('retry','Try again','link')+btn('delete','Delete message','danger'):btn('stop',icon('stop',17)+'Stop sending','stop'))+
      btn('cancel','Done','link');
  }

  /** Map interactive variants to the nearest canonical board and label sample images accordingly. */
  function syncControls(){
    let scene=phase;
    if(reviewing()&&deciding())scene=phase+'-options';
    else if(phase==='limit')scene='limit';
    else if(modal==='oversize')scene=hasServer()?'too-large':'too-large-radio-only';
    else if(modal==='warning')scene=!hasServer()?'radio-only':item().range?'warning':'unknown';
    else if(textExpired())scene=hasServer()?'expired':lastAttempt?'text-expired':'text-unsent';
    else if(modal==='info'&&!textWaiting())scene='info';
    else if(phase==='draft')scene=sendPrompt()||server==='ready'?'draft':'quick';
    else if(phase==='server')scene='sending';
    else if(phase==='stopped')scene='expired';
    else if(phase==='removed')scene='draft';
    gallery.sync(scene);
    const paused=phase==='limit';
    $('#limit-example').hidden=$('#limit-connection').hidden=!paused;
    $('#attachment').hidden=$('#servers').hidden=paused||kind==='text';
    if(paused){
      $('#limit-example').value=kind+(resumeKnown?'':'-unknown');
      const {theme,mode}=document.documentElement.dataset;
      const options=new URLSearchParams({device:device(),theme,scheme:mode,screen:'limit'});
      if(!resumeKnown)options.set('resume','unknown');
      $('#limit-connection').href='../radio/index.html?'+options;
    }
    $('#attachment').value=kind;
    $('#attachment').disabled=phase!=='draft';
    $('#servers').value=server;
    $('#servers').disabled=phase!=='draft'&&!failed()&&!reviewing()&&phase!=='waiting';
    $('#sample').hidden=!textWaiting()&&!paused&&(!hasServer()||kind==='text'||(server==='ready'&&phase!=='server'));
    $('#sample').textContent=textWaiting()?textWaits[phase].sample:paused?'Airtime available':phase==='server'?'Server unavailable':'Server available';
    $('#sample').disabled=!(textWaiting()||(phase==='draft'&&deciding())||reviewing()||paused||['server','waiting'].includes(phase))||!!modal&&!deciding();
    $('#expire').hidden=!reviewing()&&!textWaiting()&&phase!=='waiting';
    $('#expire').disabled=!!modal&&!deciding();
    const sample=(!hasServer()&&(reviewing()||phase==='waiting'))||(retry&&(deciding()||textWaiting()))||missedDecision||phase==='server'||phase==='removed'||phase==='stopped'||modal==='delete'||server==='ready'||(failed()&&deciding())||
      (modal==='info'&&phase!=='waiting')||kind!==presetAttachment(scene)||(paused&&!resumeKnown);
    $('#board').textContent=sample?'Sample PNG ↗':'View PNG ↗';
    if(!hasServer()&&phase==='waiting')$('#caption').textContent='The original server-only choice still applies. Select TCP available to simulate adding a working server.';
    else if(textExpired()&&hasServer())$('#caption').textContent='A saved server remained unavailable. The receipt keeps the server failure reported by the engine.';
    else if(textWaiting()&&retry)$('#caption').textContent='The new window has started. The text still needs a route. Open Message info to see the new deadline.';
    else if(!hasServer()&&reviewing())$('#caption').textContent='No server is saved. Review keeps this message and its deadline, even when the file cannot go by radio.';
    else if(kind==='text'&&['sending','server'].includes(phase))$('#caption').textContent=retry?'Try again starts a fresh 24-hour window for the same text.':'This attempt keeps the original deadline. Open Message info to see it.';
    else if(phase==='server')$('#caption').textContent='Try losing the server during the transfer. A server-only choice still applies.';
    else if(deciding()&&failed())$('#caption').textContent='Only an explicit retry starts a new window. Dismiss this choice to keep the previous failure.';
    else if(phase==='draft'&&!modal&&server==='ready')$('#caption').textContent='An available TCP route skips both radio checks. Select Send to use it.';
    else if(phase==='draft'&&!modal&&item().cannotFinish)$('#caption').textContent='Send explains why this file cannot go by radio. Choose another file or change the server setup.';
    else if(phase==='removed')$('#caption').textContent='Message deleted on this device. Choose Reset to start again.';
    else if(phase==='stopped'&&!modal)$('#caption').textContent='Sending stopped. Try again checks the route before starting a new 24-hour window.';
  }

  function paint(focus){
    // Keep one live region across renders. Reopening details or changing the theme is silent.
    const nextText=kind==='text'&&!chat()?receipt():'';
    if(!nextText||nextText!==shownText)$('#draft-update').textContent=nextText;
    shownText=nextText;
    if(['sending','server'].includes(phase))lastAttempt=retry||kind==='text'?'09:42':'09:37';
    syncControls();
    const description=deciding()?' aria-describedby="warning-copy"':'';
    const style=deciding()?' radio-sheet':modal==='info'&&(textWaiting()||textExpired())?' text-detail':'';
    el.innerHTML=status()+`<div class="columns" ${modal?'inert':''}>${wide()?sidebar():''}${thread()}</div>
      ${modal?'<div class="veil'+style+'"><section class="prompt" role="dialog" aria-modal="true" aria-labelledby="prompt-title"'+description+'>'+prompt()+'</section></div>':''}`;
    const history=el.querySelector('.history');history.scrollTop=history.scrollHeight;
    if(!focus&&modal&&!document.documentElement.hasAttribute('data-board'))focus=deciding()&&hasServer()?'wait':'cancel';
    if(focus)el.querySelector('[data-act="'+focus+'"]')?.focus({preventScroll:true});
  }
  el.addEventListener('input',e=>{if(e.target.matches('.compose input'))caption=e.target.value});
  el.addEventListener('keydown',e=>{
    if(!modal)return;
    if(e.key==='Escape'){e.preventDefault();$('.prompt [data-act="cancel"]').click()}
    if(e.key==='Tab'){
      const items=Array.from(el.querySelectorAll('.prompt button')),i=items.indexOf(document.activeElement);
      if(e.shiftKey&&i===0){e.preventDefault();items.at(-1).focus()}
      else if(!e.shiftKey&&i===items.length-1){e.preventDefault();items[0].focus()}
    }
  });
  el.addEventListener('click',e=>{
    if(deciding()&&!mac()&&e.target.classList.contains('veil'))return $('.prompt [data-act="cancel"]').click();
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'copy':{
        const label=$('.prompt [data-act="copy"] span');
        const show=message=>{label.textContent=message;setTimeout(()=>label.textContent='Copy',2000)};
        if(!navigator.clipboard?.writeText)return show('Copy unavailable');
        return navigator.clipboard.writeText(item().name).then(()=>show('Copied'),()=>show('Copy unavailable'));
      }
      case 'review':
        if(!reviewing()||serverOnly)return;
        modal=sendPrompt();return paint();
      case 'send':case 'retry':
        modal=sendPrompt();
        if(modal)return paint();
        retry=failed();serverOnly=missedDecision=false;
        if(retry&&blockedBy){phase=blockedBy;lastAttempt=null;break}
        phase=server==='ready'?'server':limited?'limit':'sending';break;
      case 'cancel':
        modal='';return paint(chat()?'send':reviewing()?'review':failed()?'retry':'info');
      case 'wait':case 'radio':
        if(!deciding()||(action==='wait'&&!hasServer())||(action==='radio'&&modal!=='warning'))return;
        if(!reviewing()){retry=failed();lastAttempt=null}
        missedDecision=false;serverOnly=action==='wait';
        phase=serverOnly?'waiting':limited?'limit':'sending';break;
      case 'stop':phase='stopped';break;
      case 'delete':modal='delete';return paint('cancel');
      case 'remove':phase='removed';break;
      case 'info':modal='info';return paint('cancel');
    }
    modal='';paint(failed()?'retry':'info');
  });
  $('#attachment').onchange=e=>{
    kind=e.target.value;
    // Choosing a fast sample is not consent to send it. Return to the draft for an explicit tap.
    if(deciding())modal=sendPrompt();
    paint();
  };
  /** Only a message already in the outbox has consent to proceed on a returning server. */
  function changeServer(next){
    server=next;
    if(server==='ready'&&deciding()&&phase==='draft'){
      modal='';
      paint('send');
      $('#draft-update').textContent='Server available. Your draft is ready to send.';
      return;
    }
    // Removing the final server never grants radio permission for a pending item.
    if(server==='ready'&&(reviewing()||phase==='waiting')){
      phase='server';modal='';return paint('info');
    }
    if(deciding())modal=sendPrompt();
    paint();
  }
  $('#servers').onchange=e=>changeServer(e.target.value);
  $('#limit-example').onchange=e=>{
    const url=new URL(location.href);
    if(e.target.value.startsWith('text'))url.searchParams.set('message','text');
    else url.searchParams.delete('message');
    if(e.target.value.endsWith('unknown'))url.searchParams.set('resume','unknown');
    else url.searchParams.delete('resume');
    location.replace(url.href);
  };
  $('#expire').onclick=()=>{
    if(!reviewing()&&!textWaiting()&&phase!=='waiting')return;
    if(textWaiting())originalDay='Yesterday';
    missedDecision=reviewing();phase='expired';modal='';paint('retry');
  };
  const gallery=start({scenes,initial:'warning',load,paint,desktop:[1240,756],sample(){
    if(phase==='draft'&&deciding())return changeServer('ready');
    if(textWaiting()){
      if(phase==='text-server'||phase==='text-removed'){server='ready';phase='server'}
      else if(phase==='text-away'&&lastAttempt)phase='text-waiting';
      else phase='sending';
      blockedBy='';
    }
    else if(phase==='limit'){limited=false;phase='sending'}
    else if(phase==='waiting'||reviewing()){
      // The original Send still permits TCP. Close a stale sheet if the route returns.
      server='ready';phase='server';modal='';
    }else if(phase==='server'){
      server='saved';
      const next=sendPrompt();
      phase=serverOnly?'waiting':next==='oversize'?'review-too-large':next?'review':'sending';
    }
    paint(reviewing()?'review':'info');
  }});
  load(gallery.scene);
})();
