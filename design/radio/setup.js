/* Connection examples. The radio, permission, and transfer states are all simulated. */
(() => {
  'use strict';
  const {start,$,el,device,mac,wide,icon,escape,btn,traffic,status}=RadioReference;
  // Each problem belongs to a single radio. The gallery simulates external recovery steps.
  const problems={
    'bt-off':{
      title:'Bluetooth off', text:'Bluetooth is off. Turn it on to reconnect.',
      help:'Use Bluetooth on below to simulate turning Bluetooth back on in system settings.'
    },
    'bt-denied':{
      title:'Bluetooth access denied', text:'Allow MagHop to use Bluetooth to connect to this radio.',
      action:'settings', label:'Open Settings',
      help:'Open Settings is simulated. Choose Allow access below to return with permission granted.'
    },
    pairing:{
      title:'Pairing failed', text:'Couldn’t pair with the radio. Check the code and try again.',
      action:'retry', label:'Try again',
      help:'Try again starts system pairing for this radio. The sample simulates a successful second attempt.'
    },
    forgotten:{
      title:'Pairing forgotten', text:'The radio forgot this device. In Settings → Bluetooth, forget this radio. Then add it again in MagHop.',
      action:'choose', label:'Add radio',
      help:'First remove the old pairing in Bluetooth settings. Add radio returns to setup without touching TCP servers.'
    },
    'not-rnode':{
      title:'Incompatible device', text:'This device isn’t an RNode. Choose a different radio.',
      action:'choose', label:'Choose radio',
      help:'Choose a compatible device. A timeout alone cannot identify an incompatible device.'
    },
    firmware:{
      title:'Firmware too old', text:'MagHop needs newer radio firmware. Update the radio, then reconnect.',
      action:'retry', label:'Reconnect',
      help:'Update the firmware outside MagHop before reconnecting. This example assumes the update has finished.'
    },
    rejected:{
      title:'Settings rejected', text:'The radio rejected these settings. Review them and try again.',
      action:'review', label:'Review settings',
      help:'Review the draft. Change the radio settings and apply it again. Only a confirmed response changes the saved settings.'
    },
    unconfirmed:{
      title:'No confirmation', text:'The radio didn’t confirm the settings.',
      action:'retry', label:'Try again',
      help:'Check the settings with this radio again. Keep the last confirmed values until it replies.'
    },
    hardware:{
      title:'Hardware error', text:'The radio reported a hardware error. Restart it before reconnecting.',
      action:'retry', label:'Reconnect',
      help:'Reconnect checks the radio after a restart. If the error persists, keep the radio unavailable.'
    },
    unresponsive:{
      title:'Radio stopped responding', text:'The radio stopped responding. Check that it’s on and within range.',
      action:'retry', label:'Reconnect',
      help:'The cause is unknown. Reconnect retries only this radio and leaves TCP traffic in place.'
    }
  };
  const scenes={
    connection:['Connection','Open Add radio. TCP connections stay active throughout setup.'],
    choose:['Add radio','Choose how this device reaches the RNode. LoRa carries messages in both cases.'],
    wifi:['Wi-Fi details','Use the address and port shown by your radio. Use example fills sample values locally.'],
    search:['Searching for radios','Discovery only looks for nearby Bluetooth radios. Use Show radio to simulate a result.'],
    'bt-first-off':['Bluetooth off during setup','Turn on Bluetooth to resume discovery. No reconnection is needed.'],
    scan:['Nearby radios','Choose a radio and use the settings shared by your group.'],
    setup:['Radio settings','Set the LoRa parameters directly. Continue opens a review before the radio connects.'],
    review:['Review your radio','Check the connection and settings. Back preserves your changes. Connect tries this radio only.'],
    'wifi-denied':['Local network access denied','Open Settings is simulated. Choose Allow access below to return with access granted.'],
    remove:['Remove radio','Remove the saved radio from MagHop on this device. System pairing and TCP servers are unchanged.'],
    connected:['Connected via Wi-Fi','This radio has no name. Its saved address identifies it. Open the radio to inspect its port and LoRa settings.'],
    error:['Radio unavailable','Retry just the radio or edit its address. No TCP server is disconnected.'],
    bluetooth:['Connected via Bluetooth LE','Bluetooth remains a separate choice. The SF value reflects the confirmed spreading factor.'],
    limit:['Radio send limit','The radio can still receive. TCP remains available. The time indicates when the radio can next transmit.'],
    power:['Transmit power adjusted','This example radio accepted 17 dBm when asked for 20 dBm. Change the power and choose Apply to simulate another confirmation.'],
    'invalid-frequency':['Invalid frequency','Enter a number in MHz. The radio keeps its confirmed settings while you edit.'],
    'unsupported-frequency':['Unsupported frequency','The radio cannot use this value. Try 867.200 MHz.'],
    'listen-only':['Listen only','The same note covers a restricted frequency and a channel that crosses a band edge. Use Band edge to compare. Apply keeps reception on.'],
    'band-edge':['Channel crosses the band edge','The center frequency alone is insufficient. Change Bandwidth to 125 kHz to see the sample restriction clear.'],
    'power-warning':['Power warning','Change the frequency or power to compare the two simulated checks. Apply needs no extra confirmation.'],
    ...Object.fromEntries(Object.entries(problems).map(([id,p])=>[id,[p.title,p.help]]))
  };
  const names={wifi:'Wi-Fi',bt:'Bluetooth LE'};
  // Sample controls and simulated reply only. Actual capabilities come from the RNode.
  const demo={host:'192.168.1.50',port:'7633',powerOptions:Array.from({length:23},(_,n)=>n),powerLimit:17};
  // The numbers below are gallery fixtures. In the app, use the driver's results.
  const defaults={frequency:'867.200',bandwidth:125,sf:9,coding:5,tx:14};
  const frequencyErrors={syntax:'Enter a frequency in MHz, for example 867.200.',range:'This radio doesn’t support that frequency. Choose another.'};
  const tuningSamples={'listen-only':'868.650','band-edge':'869.900','power-warning':'867.200','invalid-frequency':'867..2','unsupported-frequency':'86.720'};
  const mhz=raw=>Number(raw.trim().replace(',','.'));
  function checkFrequency(raw){
    if(!/^\d+(?:[.,]\d{1,6})?$/.test(raw.trim()))return frequencyErrors.syntax;
    return mhz(raw)<137||mhz(raw)>3000?frequencyErrors.range:'';
  }
  const receiveOnly=({frequency,bandwidth})=>mhz(frequency)===868.65||(mhz(frequency)===869.9&&bandwidth>=250);
  const listenOnly=()=>!!saved&&receiveOnly(settings);
  const routeState=()=>listenOnly()?state('Listen only',false):state('Connected');
  let settings,draft,method,reducedFrom,tuning;
  let limited,resumeKnown,failure,retrying;
  let view,saved,host,port,err,connected,timer,announce,endpoint;
  const group=html=>'<div class="group">'+html+'</div>';
  const header=name=>'<h1 tabindex="-1">'+name+'</h1>';
  const radioReady=()=>!!saved&&!failure;
  const linked=()=>connected||radioReady();
  const radioName=()=>saved==='wifi'?endpoint.host:failure==='not-rnode'?'Field device':'RNode Alba';
  const kind=()=>saved?names[saved]+(radioReady()?' · SF'+settings.sf:''):'Bluetooth LE or Wi-Fi';

  function load(scene){
    clearTimeout(timer);
    failure=Object.hasOwn(problems,scene)?scene:null;
    retrying=false;
    limited=scene==='limit';
    resumeKnown=new URLSearchParams(location.search).get('resume')!=='unknown';
    tuning=Object.hasOwn(tuningSamples,scene);
    saved=scene==='connected'?'wifi':failure||tuning||['bluetooth','power','limit','remove'].includes(scene)?'bt':null;
    method=saved||(['scan','search','bt-first-off'].includes(scene)?'bt':'wifi');
    settings={...defaults,tx:saved&&!tuning?demo.powerLimit:defaults.tx};
    draft={...settings,frequency:tuning?tuningSamples[scene]:settings.frequency,tx:scene==='power-warning'?20:settings.tx};
    if(scene==='band-edge')draft.bandwidth=250;
    reducedFrom=scene==='power'?20:null;
    connected=true;err='';
    host=['error','setup','review','wifi-denied'].includes(scene)||saved==='wifi'?demo.host:'';
    port=demo.port;endpoint={...demo};
    if(scene==='error')err='Can’t reach the radio. Check its address and port.';
    announce='09:39';view=tuning||scene==='power'?'detail':scene;
    paint();
  }

  /** Passive context stays readable around the interactive route rows. */
  function row(glyph,title,sub='',right='',action=''){
    const label=icon(glyph,mac()?17:21)+'<span>'+title+(sub?'<small>'+sub+'</small>':'')+'</span>'+right+(action?icon('right',14):'');
    return action?btn(action,label,'line'):'<div class="line">'+label+'</div>';
  }
  const state=(text,ok=true)=>'<small class="state '+(ok?'good':'')+'">'+text+'</small>';
  const caption=(title,extra='')=>'<h3>'+title+'<span>'+extra+'</span></h3>';

  /** One local transmission pause applies to all queued messages on this radio. */
  function limitNote(){
    if(!limited)return '';
    const when=resumeKnown?' at <time>10:15</time>':'';
    return '<p class="airtime-note" role="status">'+icon('clock',18)+
      '<span>Radio send limit reached. Sending resumes automatically'+when+'.</span></p>';
  }

  /** One local explanation and at most one recovery action below the affected row. */
  function radioRow(){
    if(!saved)return row('bt','Add radio',kind(),'','choose');
    const name=escape(radioName());
    if(!failure)return row(saved,name,kind(),routeState(),'detail')+(listenOnly()?'':limitNote());
    const {text,action,label}=problems[failure];
    const note=mac()?text.replace('In Settings','In System Settings'):text;
    const button=action?btn(action,label,'link','aria-describedby="reason"'+(retrying?' disabled':'')):'';
    const progress=failure==='pairing'?'Pairing…':failure==='unconfirmed'?'Checking…':'Connecting…';
    return row(saved,name,kind(),state(retrying?progress:'Disconnected',false))+
      '<div class="radio-issue">'+icon('info',18)+'<div><p id="reason" role="status">'+note+'</p>'+button+'</div></div>';
  }

  function overview(){
    const servers=row('server','TCP servers','2 saved',state(connected?'1 connected':'Disconnected',connected),'servers');
    const radio=radioRow();
    const details=btn('announce','Announce now','outline',connected||(radioReady()&&!limited&&!listenOnly())?'':'disabled');
    const statusText=!connected&&listenOnly()?'Listen only':linked()?'Connected':'Disconnected';
    const summary=wide()?`<div class="summary"><i>${icon('network',24)}</i><div><h2>${statusText}</h2><small>${mac()?(connected?'1':'0')+' of 2 TCP servers connected':'Last announce · '+announce}</small></div>${details}</div>`:
      '<div class="summary">'+state(statusText,statusText==='Connected')+'</div>';
    const routes=mac()?caption('TCP servers')+serverRows()+caption('Radio')+group(radio):group(servers+radio);
    const relay=row('chat','Offline delivery','', '<small>Automatic</small>');
    const peers=`<label class="mh-field">${icon('search',16)}<input type="search" aria-label="Search active peers" placeholder="Name or address"></label>
      ${caption('Active peers · '+(connected?3:radioReady()?1:0),'Last 30 min')}<div class="group peers"></div>`;
    return summary+routes+(mac()?'':group(relay))+peers+(wide()?group((mac()?relay:'')+row('clock','Activity log','2 warnings in the last hour')):'');
  }

  function serverRows(){
    return group(row('server','North station','relay.north.example:4242',state(connected?'Connected':'Disconnected',connected),'tcp')+
      row('server','Community hub','hub.community.example:4242',state('Waiting to retry',false)));
  }

  /** Use the same address-based note and search rules as the full Connection list. */
  function peerRows(term=''){
    const people=[...ActivePeers.samples.slice(0,2),{name:'Kai Nakamura',addr:'b21600c2380982ae61f18882d54f3b26',heard:18}].slice(0,connected?3:radioReady()?1:0);
    return PeerSearch.match(people,term).map(p=>{
      const note=ActivePeers.personal(p);
      const status=note?`<small class="personal"><bdi dir="auto">${escape(note.text)}</bdi></small>`:'';
      const spoken=[p.name,note?.spoken,ActivePeers.last(p)].filter(Boolean).join(', ');
      const portrait=p.id==='saved'?'<img src="../ipad/shared/portrait.jpg" alt="">':escape(p.name.split(' ').map(w=>w[0]).join(''));
      return `<div class="line" role="group" aria-label="${escape(spoken)}"><i class="av" aria-hidden="true" ${AvatarTone.attrs(p.addr)}>${portrait}</i><span>${escape(p.name)}${status}</span><small>${p.heard} min ago</small></div>`;
    }).join('')||'<p class="note">'+(term?'No results':'No recent peers')+'</p>';
  }

  function field(key,label,value,hint){
    return `<label>${label}<input name="${key}" value="${escape(value)}" placeholder="${hint}" autocomplete="off" autocapitalize="off" spellcheck="false" ${key==='port'?'inputmode="numeric"':'inputmode="url"'}></label>`;
  }
  const controls=[
    ['bandwidth','Bandwidth',[62.5,125,250,500],n=>n+' kHz'],
    ['sf','Spreading factor',[5,6,7,8,9,10,11,12],n=>'SF'+n],
    ['coding','Coding rate',[5,6,7,8],n=>'4/'+n],
    ['tx','TX power',demo.powerOptions,n=>n+' dBm']
  ];
  function setting([key,title,values,format]){
    const options=values.map(n=>'<option value="'+n+'" '+(n===draft[key]?'selected':'')+'>'+format(n)+'</option>');
    return '<label>'+title+'<select id="'+key+'" '+(key==='tx'?'aria-label="Transmit power"':'')+'>'+options.join('')+'</select></label>';
  }
  function guidance(id){
    return '<div class="power-note" id="'+id+'" role="status" hidden>'+icon('info',18)+'<span></span></div>';
  }
  /** Update in place. Keep the insertion point and only announce changed guidance. */
  function refreshFields(){
    const frequency=$('#frequency');
    const invalid=checkFrequency(draft.frequency);
    const restricted=!invalid&&receiveOnly(draft);
    const changed=Object.keys(settings).some(key=>draft[key]!==settings[key]);
    const warning=!invalid&&!restricted&&draft.tx>=20&&mhz(draft.frequency)===867.2;
    const message=invalid||(restricted?'Listen only. MagHop won’t transmit on this frequency.':'');
    const advice=warning?'This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain.':
      reducedFrom===null||restricted||invalid?'':'The radio reduced transmit power from '+reducedFrom+' to '+settings.tx+' dBm.';
    function guide(id,text,style){
      const box=$('#'+id),span=box.querySelector('span');
      box.hidden=!text;
      box.className='power-note '+style;
      if(span.textContent!==text)span.textContent=text;
    }
    guide('frequency-note',message,invalid?'invalid':'');
    guide('power-note',advice,warning?'caution':'');
    frequency.setAttribute('aria-invalid',String(!!invalid));
    if(message)frequency.setAttribute('aria-describedby','frequency-note');
    else frequency.removeAttribute('aria-describedby');
    $('#tx').disabled=restricted;
    if(restricted||advice)$('#tx').setAttribute('aria-describedby',restricted?'frequency-note':'power-note');
    else $('#tx').removeAttribute('aria-describedby');
    const action=$('.modem .primary');
    action.disabled=!!invalid;
    action.hidden=view!=='setup'&&!changed&&!failure;
  }
  function modemSettings(first=false){
    const freq='<label>Frequency<input id="frequency" aria-label="Frequency in MHz" inputmode="decimal" autocomplete="off" spellcheck="false" value="'+escape(draft.frequency)+'"><span class="unit">MHz</span></label>';
    return '<div class="modem">'+group(freq+guidance('frequency-note')+controls.map(setting).join('')+guidance('power-note'))+
      (first?btn('review','Continue','primary'):btn('apply','Apply','primary'))+'</div>';
  }
  function targetRadio(){
    return row(method,method==='wifi'?escape(host):'RNode Alba',names[method]+(method==='wifi'?' · Port '+escape(port):''));
  }
  function review(){
    const settingsRows=controls.filter(([key])=>key!=='tx'||!receiveOnly(draft)).map(([key,title,,format])=>
      '<div class="line"><span>'+title+'</span><b>'+format(draft[key])+'</b></div>');
    const frequency='<div class="line"><span>Frequency</span><b>'+escape(draft.frequency)+' MHz</b></div>';
    const mode=receiveOnly(draft)?'<p class="power-note">'+icon('info',18)+'<span>Listen only. MagHop won’t transmit on this frequency.</span></p>':'';
    const denied=view==='wifi-denied';
    const issue=denied?'<div class="radio-issue">'+icon('info',18)+'<div><p role="status">Allow MagHop to use the local network to connect to this radio.</p>'+btn('settings','Open Settings','link')+'</div></div>':'';
    const action=denied?'':btn('connect',view==='busy'?'Connecting…':'Connect','primary',view==='busy'?'disabled':'');
    return group(targetRadio()+issue)+'<div class="review">'+group(frequency+mode+settingsRows.join(''))+'</div>'+action;
  }
  function detail(){
    const summary=failure?group(row(saved,escape(radioName()),kind(),state('Disconnected',false)))+
        '<p class="note">The radio rejected these settings. Check the values and try again.</p>':
        group(row(saved,escape(radioName()),kind()+(listenOnly()?'':' · '+settings.tx+' dBm'),routeState()));
    return summary+(saved==='wifi'?group(row('wifi','Wi-Fi address',escape(endpoint.host)+' · Port '+escape(endpoint.port),'','wifi')):'')+
      modemSettings()+'<div class="radio-actions">'+btn('choose','Change connection method','link')+btn('remove','Remove radio…','link')+'</div>';
  }
  function removal(){
    return '<div class="backdrop"><section class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="remove-title" aria-describedby="remove-body">'+
      '<h2 id="remove-title">Remove radio?</h2><p id="remove-body">MagHop will stop using '+escape(radioName())+'. Your chats and contacts stay on this device.</p>'+
      '<div>'+btn('cancel','Cancel')+btn('forget','Remove')+'</div></section></div>';
  }
  function body(){
    switch(view){
      case 'choose':return '<p class="lead">How does this device connect to your RNode?</p>'+
        group(row('bt','Bluetooth LE','Find a nearby radio.','','search')+row('wifi','Wi-Fi','Enter the radio’s address and port.','','wifi'))+
        '<p class="note">Both options use LoRa to send and receive messages.</p>';
      case 'search':return group('<div class="line" role="status"><i class="spinner" aria-hidden="true"></i>Searching for radios…</div>')+
        '<p class="note">Keep your radio on and nearby.</p>';
      case 'bt-first-off':return group('<div class="line" role="status">'+icon('bt')+'<span>Bluetooth is off. Turn it on to find nearby radios.</span></div>');
      case 'scan':return '<p class="lead">Select a nearby RNode.</p>'+group(row('bt','RNode Alba','Bluetooth LE','','pair'));
      case 'setup':return group(targetRadio())+modemSettings(true);
      case 'review':case 'busy':case 'wifi-denied':return review();
      case 'wifi':case 'error':return `<p class="lead">Enter the local name or address of your RNode or Wi-Fi bridge.</p>
         <form>${group(field('host','Host or IP address',host,'alba.local')+field('port','Port',port,demo.port))}
         <p class="note">The default port is 7633. Messages travel over LoRa once they reach the radio.</p>
         <div role="status" id="issue">${escape(err)}</div>
         <button class="primary" type="submit">${view==='error'?'Try again':'Continue'}</button></form>`;
      case 'detail':case 'remove':return detail();
      case 'servers':return serverRows()+'<p class="note">Changing a server keeps the radio connection in place.</p>';
      case 'tcp':return group(row('server','North station','relay.north.example:4242',state(connected?'Connected':'Disconnected',connected)))+btn('tcpToggle',connected?'Disconnect':'Connect','primary');
      default:return overview();
    }
  }

  function detailExample(){
    const invalid=checkFrequency(draft.frequency);
    if(invalid)return invalid===frequencyErrors.syntax?'invalid-frequency':'unsupported-frequency';
    if(receiveOnly(draft))return mhz(draft.frequency)===869.9?'band-edge':'listen-only';
    if(draft.tx>=20&&mhz(draft.frequency)===867.2)return 'power-warning';
    return reducedFrom?'power':null;
  }
  function updateGallery(){
    const editSample=view==='detail'?detailExample():null;
    gallery.sync(editSample||(view==='detail'?home():view));
    const sampleLabel={'bt-off':'Bluetooth on','bt-first-off':'Bluetooth on','bt-denied':'Allow access','wifi-denied':'Allow access',
      search:'Show radio',detail:editSample==='listen-only'?'Band edge':editSample==='band-edge'?'Restricted frequency':null,limit:resumeKnown?'Hide time':'Show time'}[view];
    $('#sample').disabled=retrying||(!sampleLabel&&!['wifi','error'].includes(view));
    $('#sample').textContent=sampleLabel||'Use example';
    $('#board').textContent=(view==='limit'&&!resumeKnown)||(view==='detail'&&!editSample)?'Sample PNG ↗':'View PNG ↗';
    $('#limit-chat').hidden=view!=='limit';
    if(view==='limit'){
      const {theme,mode}=document.documentElement.dataset;
      const params=new URLSearchParams({device:device(),theme,scheme:mode,screen:'limit'});
      if(!resumeKnown)params.set('resume','unknown');
      $('#limit-chat').href='../radio-send/index.html?'+params;
      const link=new URL(location.href);
      if(resumeKnown)link.searchParams.delete('resume');
      else link.searchParams.set('resume','unknown');
      try{history.replaceState(null,'',link.href)}catch{}
    }
  }
  /** Opening a form or cancelling a probe keeps the previous route intact. */
  function paint(focus){
    updateGallery();
    const head={choose:'Add radio',wifi:'Connect over Wi-Fi',error:'Connect over Wi-Fi',busy:'Review your radio','wifi-denied':'Review your radio',
      scan:'Bluetooth LE',search:'Bluetooth LE','bt-first-off':'Bluetooth LE',setup:'Radio settings',review:'Review your radio',detail:'Radio settings',
      remove:'Radio settings',servers:'TCP servers',tcp:'North station'}[view];
    const nav=head?btn('back',icon('back',18)+'Back','link'):(mac()?traffic():'');
    const heading=header(head||'Connection');
    const close='<a class="link" aria-label="Open full Connection reference" href="'+{mac:'../MagHop-macOS.html?screen=connection-radio',ipad:'../MagHop-iPadOS.html?screen=connection-radio',iphone:'../MagHop-iOS.html?screen=mvp-rnBoth#library',duo:'../MagHop-iPhone-Duo.html?screen=connection-radio'}[device()]+'">'+icon('close',18)+'</a>';
    el.innerHTML=status()+`<section class="setup ${head?'subpage':''}"><header>${nav}${wide()?heading:''}${!head&&!mac()&&device()!=='duo'?close:''}</header>
      <div class="screen-body">${wide()?'':heading}${body()}</div><div class="announce" role="status"></div></section>`;
    if($('#frequency'))refreshFields();
    if(view==='remove'){
      $('.setup').inert=true;
      el.insertAdjacentHTML('beforeend',removal());
      if(!document.documentElement.hasAttribute('data-board'))focus='cancel';
    }
    if($('.peers'))$('.peers').innerHTML=peerRows();
    if(focus)($('[name="'+focus+'"]')||$('[data-act="'+focus+'"]')||el.querySelector('h1'))?.focus({preventScroll:true});
  }
  const home=()=>failure||(limited?'limit':saved==='bt'?'bluetooth':saved?'connected':'connection');
  function go(key,focus='title'){
    clearTimeout(timer);
    retrying=false;
    if(key==='choose'||(key==='detail'&&view!=='remove')){
      reducedFrom=null;draft={...settings};
      if(failure==='rejected')draft.tx=20;
    }
    view=key;err=key==='error'?'Can’t reach the radio. Check its address and port.':'';
    paint(focus);
  }
  function back(){
    if(view==='remove')return go('detail','remove');
    if(view==='busy')return go('review','connect');
    if(view==='review'||view==='wifi-denied')return go('setup','review');
    if(view==='setup')return method==='wifi'?go('wifi','host'):go('scan','pair');
    if(view==='wifi'||view==='error')return go('choose','wifi');
    if(['scan','search','bt-first-off'].includes(view))return go('choose','search');
    if(view==='tcp'&&!mac())return go('servers','tcp');
    go(home(),failure?problems[failure].action||'title':saved?'detail':'choose');
  }
  function confirmSettings(){
    // The tuning sample confirms as entered. The power sample simulates a hardware adjustment.
    const confirmed=tuning||receiveOnly(draft)?draft.tx:Math.min(draft.tx,demo.powerLimit);
    reducedFrom=confirmed<draft.tx?draft.tx:null;
    settings={...draft,tx:confirmed};
    draft={...settings};
    failure=null;
  }
  function connect(){
    go('busy');
    timer=setTimeout(()=>{
      if(method==='wifi'){
        if(host.endsWith('.invalid'))return go('error','host');
        endpoint={host,port};
      }
      confirmSettings();
      ready(method);
    },450);
  }
  /** Only a successful simulated handshake clears the fault and activates this route. */
  function ready(method){
    saved=method;failure=null;limited=false;
    go(home(),'detail');
    $('.announce').textContent=radioName()+' connected.';
  }
  /** Simulate a successful retry after the external cause has been resolved. */
  function retry(){
    retrying=true;
    paint();
    timer=setTimeout(()=>ready(saved),650);
  }
  el.addEventListener('keydown',e=>{
    if(e.key==='Escape')back();
    if(view==='remove'&&e.key==='Tab'){
      e.preventDefault();
      $(e.target.dataset.act==='cancel'?'[data-act="forget"]':'[data-act="cancel"]').focus();
    }
  });
  el.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'back':return back();
      case 'settings':
        $('.announce').textContent=mac()?'Preview only · System Settings':'Preview only · Settings';
        return;
      case 'retry':return retry();
      case 'review':return go(view==='setup'?'review':'detail');
      case 'connect':return connect();
      case 'cancel':return back();
      case 'forget':
        saved=failure=null;host='';port=demo.port;endpoint={...demo};limited=tuning=false;
        settings={...defaults};draft={...settings};
        go('connection','choose');$('.announce').textContent='Radio removed.';return;
      case 'apply':
        confirmSettings();
        paint();
        $(listenOnly()?'#frequency':'#tx').focus();return;
      case 'announce':announce='09:42';paint(action);$('.announce').textContent=listenOnly()?'Announce sent via TCP':'Announce sent';return;
      case 'tcpToggle':connected=!connected;return go(home(),mac()?'tcp':'servers');
      case 'wifi':method='wifi';if(view==='detail'){host=endpoint.host;port=endpoint.port}return go('wifi');
      case 'search':method='bt';return go('search');
      case 'pair':return go('setup');
      default:go(action);
    }
  });
  el.addEventListener('input',e=>{
    if(e.target.type==='search'){$('.peers').innerHTML=peerRows(e.target.value);return}
    if(e.target.id==='frequency'){
      reducedFrom=null;
      draft.frequency=e.target.value;
      refreshFields();
      if(view==='detail')updateGallery();
      return;
    }
    if(e.target.name==='host')host=e.target.value;
    if(e.target.name==='port')port=e.target.value;
    if($('#issue'))$('#issue').textContent='';
    if(view==='error'){
      err='';view='wifi';updateGallery();
      $('form button').textContent='Continue';
    }
  });
  el.addEventListener('change',e=>{
    const {id,value}=e.target;
    if(controls.some(([key])=>key===id)){
      reducedFrom=null;
      draft[id]=Number(value);
      refreshFields();
      if(view==='detail')updateGallery();
    }
  });
  el.addEventListener('submit',e=>{
    e.preventDefault();
    if(view==='busy')return;
    host=host.trim().replace(/^tcp:\/\//i,'');port=port.trim()||demo.port;
    const target=host.match(/^(\[[\da-f:]+\]|[^:]+):(\d+)$/i);
    if(target){host=target[1];port=target[2]}
    const field=$('[name=host]');
    field.value=host;
    $('[name=port]').value=port;
    let valid=false;
    try{
      const normalized=host.includes(':')&&!host.startsWith('[')?'['+host+']':host;
      valid=!!new URL('http://'+normalized).hostname&&!/[\s/?#@\\]/.test(host);
    }catch{}

    const bad=!valid?'host':!/^\d{1,5}$/.test(port)||+port<1||+port>65535?'port':'';
    if(bad){
      $('#issue').textContent=bad==='host'?'Enter a local name or IP address.':'Enter a port from 1 to 65535.';
      $('[name="'+bad+'"]').focus();return;
    }
    if(view==='error')return connect();
    go('setup');
  });
  function sample(){
    if(view==='bt-first-off')return go('search');
    if(view==='search')return go('scan');
    if(view==='wifi-denied')return connect();
    if(view==='detail'){
      const edge=mhz(draft.frequency)===869.9;
      draft.frequency=edge?'868.650':'869.900';
      draft.bandwidth=edge?125:250;
      return paint('title');
    }
    if(view==='bt-off'||view==='bt-denied')return retry();
    if(view==='limit'){resumeKnown=!resumeKnown;paint();return}
    host=demo.host;port=demo.port;go('wifi','host');
  }
  const gallery=start({scenes,initial:'connection',load,paint,sample});
  load(gallery.scene);
})();
