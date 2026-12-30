/* MH-012. One pending message in a local demonstration. No network or file access. */
(() => {
  'use strict';
  const {start,$,el,device,mac,wide,icon,escape,btn,traffic,status}=RadioReference;
  const scenes={
    draft:['Attachment draft','Send opens a route choice when the only eligible path uses a radio.'],
    warning:['Send by radio?','Wait for server is the default. Cancel returns to the intact draft.'],
    waiting:['Waiting for server','Choose Server available below to simulate a usable server path. Inspect the receipt for details.'],
    info:['Message info','The deadline stays fixed. Stop sending keeps the message and its attachment.'],
    sending:['Sending by radio','Only confirmed bytes move progress. Show no estimate or completion promise.'],
    expired:['Window expired','Try again offers a new route choice. Delete removes only this local message after confirmation.']
  };
  const assets={
    file:{name:'Trail map.pdf',size:'680 KB',part:'48 KB'},
    photo:{name:'Photo',size:'480 KB',part:'36 KB'},
    video:{name:'Video',size:'3.8 MB',part:'284 KB'}
  };
  const contacts=[
    ['Maya Chen','ee1475a82264881531d6b3ecfe264670','Did you save it?','09:31'],
    ['Luca Rossi','755fdabc7a4c21defceecdf3acbb63a8','See you by the lake.','09:26'],
    ['Noor Ali','95e368c2b85653cf7eb787bf8cddf00e','I’ll take that one.','09:17'],
    ['Eli Brooks','21c45d3883d3cc96d2102278c1ffa8dc','Trail map.pdf','08:54'],
    ['Sofia García','b8d5c660c870a602d49651f68540c62b','Have a good trip!','Yesterday'],
    ['Ada Wilson','4aed60d8955a6bf470424240b6f4f641','Back in range now.','Monday']
  ];
  let phase,modal,kind,caption,origin,retry;
  const item=()=>assets[kind];
  const failed=()=>['expired','stopped'].includes(phase);
  const title=text=>'<h2 id="prompt-title">'+text+'</h2>';
  const pic=(i=0)=>`<span class="av" aria-hidden="true" ${i?AvatarTone.attrs(contacts[i][1]):''}>${i?contacts[i][0].split(' ').map(w=>w[0]).join(''):'<img src="../ipad/shared/portrait.jpg" alt="">'}</span>`;
  const chat=()=>phase==='draft'||phase==='removed';
  const receipt=()=>({
    waiting:'Waiting for server',
    sending:'Sending by radio · '+item().part+' of '+item().size,
    server:'Sending · '+item().part+' of '+item().size,
    stopped:'Not delivered: Sending stopped.',
    expired:'Not delivered: No server route within 24 hours.'
  })[phase];

  function load(scene){
    phase=scene==='warning'?'draft':scene==='info'?'waiting':scene;
    modal=['warning','info'].includes(scene)?scene:'';
    kind=scene==='draft'?'video':scene==='sending'?'photo':'file';
    caption='Here it is.';origin=phase;retry=false;
    paint();
  }

  /** Keep the presentation in the conversation. The account and drafts stay in the sidebar. */
  function sidebar(){
    const rows=contacts.map(([name,,text,time],i)=>
      `<div class="mh-row ${i?'':'active'}">${pic(i)}<span class="item-copy"><span class="item-top"><strong>${name}</strong><time>${!i&&!chat()?'09:36':time}</time></span>
       <span class="snippet"><span class="clip">${!i&&!chat()?'You · '+item().name:text}</span></span></span></div>`).join('');
    return `<aside aria-label="Chats">${mac()?'<div class="mh-top">'+traffic()+icon('sidebar',17)+'</div>':''}
      <div class="mh-current"><div><h1>Chats</h1><span class="byline"><i></i>Connected</span></div>
      <span class="mh-icon mh-plus">${icon('plus',23)}</span></div>
      <div class="mh-field">${icon('search',15)}Search chats</div>
      <div class="filters"><b>All</b><span>Unread</span></div><div class="mh-list">${rows}</div>
    </aside>`;
  }

  function media(){
    return kind==='file'?'<i>'+icon('file',24)+'</i>':
      '<i class="thumb"><img src="../shared/chat/cabin.jpg" alt="">'+(kind==='video'?'<em>0:18</em>':'')+'</i>';
  }
  function file(){
    return `<div class="file">${media()}<div><b>${item().name}</b><small>${item().size}</small></div></div>`;
  }

  function composer(){
    return `<footer class="draft">${phase==='draft'?file():''}
      <div class="compose">${icon('clip',22)}
        <input aria-label="Message" value="${phase==='draft'?escape(caption):''}" placeholder="Message" ${phase==='draft'?'':'readonly'}>
        ${phase==='draft'?btn('send',icon('send',24),'send','aria-label="Send"'):'<span class="muted">'+icon('send',21)+'</span>'}
      </div></footer>`;
  }

  function outgoing(){
    const meter=['sending','server'].includes(phase)?'<progress aria-label="Transfer progress" value="7" max="100"></progress>':'';
    const reason=phase==='expired'?'failure':'';
    const actions=failed()?btn('retry','Try again','link')+btn('delete',icon('trash',19),'danger','aria-label="Delete message"'):'';
    const glyph=phase==='expired'?'<svg aria-hidden="true" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" viewBox="0 0 24 24"><path d="M10 4q2-3 4 0l8 14q1 3-2 3H4q-3 0-2-3zM12 9v5M12 17v.2"/></svg>':icon(phase==='stopped'?'stop':'clock',14);
    return `<div class="outbox">
      ${btn('info',file()+meter+(caption?'<p>'+escape(caption)+'</p>':''),'bubble mine','aria-label="Message info, '+item().name+'"')}
      ${btn('info','09:36 · '+glyph+' '+receipt(),'receipt '+reason)}
      <div class="retry">${actions}</div></div>`;
  }
  function thread(){
    return `<section class="conversation" aria-label="Conversation with Maya Chen">
      <header>${wide()?icon('sidebar'):icon('back')}${pic()}<div>Maya Chen<small>Last heard 11 min ago</small></div>${icon('info')}</header>
      <div class="history"><div class="day">${phase==='expired'?'Yesterday':'Today'}</div>
        <div class="bubble">Did you find the route to the cabin?</div><small>09:28</small>
        <div class="bubble mine">Yes! The north trail is clear.</div><small class="right">09:30 · Delivered</small>
        <div class="bubble">Did you save it?</div><small>09:31</small>
        ${chat()?'':outgoing()}
      </div>${composer()}</section>`;
  }

  /** No silent transfer while this choice is open. */
  function prompt(){
    const cancel=btn('cancel','Cancel','link cancel');
    if(modal==='warning'){
      return '<div class="symbol">'+icon('radio',27)+'</div>'+title('Send by radio?')+
        '<p>Only a radio route is available. Sending '+item().size+' may take minutes or hours.</p>'+
        '<p>You can wait up to 24 hours for a server instead.</p>'+
        '<div class="choices">'+btn('wait','Wait for server','primary')+btn('radio','Send by radio','link')+cancel+'</div>';
    }
    if(modal==='delete')return title('Delete this message?')+'<p>This removes the message from this device.</p>'+btn('remove','Delete for me','danger')+cancel;
    const route={waiting:'Waiting for server',sending:'Radio · RNode Alba',server:'TCP server',expired:'No server route',stopped:'Stopped'}[phase];
    return title('Message info')+file()+
      '<dl><dt>Send time</dt><dd>09:36</dd><dt>Route</dt><dd>'+route+'</dd>'+
      (failed()?'':'<dt>Trying until</dt><dd>Tomorrow at '+(retry?'09:42':'09:36')+'</dd>')+
      '<dt>Last attempt</dt><dd>'+(['waiting','expired'].includes(phase)?'No attempts yet':'09:37')+'</dd></dl>'+
      (failed()?'<p>'+receipt()+'</p>':'<p>MagHop retries while the app is open.</p>')+
      (failed()?btn('retry','Try again','link')+btn('delete','Delete message','danger'):btn('stop',icon('stop',17)+'Stop sending','stop'))+
      btn('cancel','Done','link');
  }

  function paint(focus){
    gallery.sync(modal==='warning'?'warning':modal==='info'?'info':phase==='server'?'sending':phase==='stopped'?'expired':phase);
    $('#attachment').value=kind;
    $('#sample').disabled=phase!=='waiting'||!!modal;
    el.innerHTML=status()+`<div class="columns" ${modal?'inert':''}>${wide()?sidebar():''}${thread()}</div>
      ${modal?'<div class="veil"><section class="prompt" role="dialog" aria-modal="true" aria-labelledby="prompt-title">'+prompt()+'</section></div>':''}`;
    const history=el.querySelector('.history');history.scrollTop=history.scrollHeight;
    if(!focus&&modal&&!document.documentElement.hasAttribute('data-board'))focus=modal==='warning'?'wait':'cancel';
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
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'send':case 'retry':origin=phase;modal='warning';return paint('wait');
      case 'cancel':modal='';return paint(chat()?'send':'info');
      case 'wait':case 'radio':retry=origin!=='draft';phase=action==='wait'?'waiting':'sending';break;
      case 'stop':phase='stopped';break;
      case 'delete':modal='delete';return paint('cancel');
      case 'remove':phase='removed';break;
      case 'info':modal='info';return paint('cancel');
    }
    modal='';paint(failed()?'retry':'info');
  });
  $('#attachment').onchange=e=>{kind=e.target.value;paint()};
  const gallery=start({scenes,initial:'warning',load,paint,desktop:[1240,756],sample(){phase='server';paint('info')}});
  load(gallery.scene);
})();
