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
      help:'Review the draft. Change the profile or power and apply it again. Only a confirmed response changes the saved settings.'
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
    connected:['Connected via Wi-Fi','This radio has no name. Its saved address identifies it. Open the radio to inspect its port and LoRa profile.'],
    error:['Radio unavailable','Retry just the radio or edit its address. No TCP server is disconnected.'],
    bluetooth:['Connected via Bluetooth LE','Bluetooth remains a separate choice. The SF value follows the active profile.'],
    limit:['Radio send limit','The radio can still receive. TCP remains available. The time indicates when the radio can next transmit.'],
    power:['Transmit power adjusted','This example radio accepted 17 dBm when asked for 20 dBm. Change the power and choose Apply to simulate another confirmation.'],
    'listen-only':['Listen only','Apply keeps reception on. Go back to Connection to see the radio in listen-only mode. TCP stays available.'],
    'power-warning':['Power warning','Change the frequency or power to compare the two simulated checks. Apply needs no extra confirmation.'],
    ...Object.fromEntries(Object.entries(problems).map(([id,p])=>[id,[p.title,p.help]]))
  };
  const names={wifi:'Wi-Fi',bt:'Bluetooth LE'};
  // Sample controls and simulated reply only. Actual capabilities come from the RNode.
  const demo={host:'192.168.1.50',port:'7633',powerOptions:Array.from({length:23},(_,n)=>n),powerLimit:17};
  // Two simulated engine responses for the settings gallery. No regulatory calculations.
  const channels={
    regular:{label:'867.200 MHz',listenOnly:false},
    alarm:{label:'868.650 MHz',listenOnly:true}
  };
  const levels=[{value:14,warning:false},{value:20,warning:true}];
  let frequency, draftFrequency, draftProfile;
  const listenOnly=()=>channels[frequency]?.listenOnly===true;
  const routeState=()=>listenOnly()?state('Listen only',false):state('Connected');
  let power, draftPower, reducedFrom;
  let limited, resumeKnown, failure, retrying;
  let view, saved, host, port, err, profile, connected, timer, announce, endpoint;
  const group=html=>'<div class="group">'+html+'</div>';
  const header=name=>'<h1 tabindex="-1">'+name+'</h1>';
  const profiles=ConnectionRadio.profiles;
  const radioReady=()=>!!saved&&!failure;
  const linked=()=>connected||radioReady();
  const radioName=()=>saved==='wifi'?endpoint.host:failure==='not-rnode'?'Field device':'RNode Alba';
  const sf=()=>profiles[profile];
  const kind=()=>saved?names[saved]+(radioReady()?' · SF'+sf():''):'Bluetooth LE or Wi-Fi';

  function load(scene){
    clearTimeout(timer);
    failure=Object.hasOwn(problems,scene)?scene:null;
    retrying=false;
    limited=scene==='limit';
    resumeKnown=new URLSearchParams(location.search).get('resume')!=='unknown';
    const tuning=['listen-only','power-warning'].includes(scene);
    frequency=tuning?'regular':null;
    draftFrequency=scene==='listen-only'?'alarm':frequency;
    saved=scene==='connected'?'wifi':failure||tuning||['bluetooth','power','limit'].includes(scene)?'bt':null;
    power=tuning?14:demo.powerLimit;
    draftPower=scene==='power-warning'?20:power;
    reducedFrom=scene==='power'?20:null;
    connected=true;err='';profile=draftProfile=tuning?'Short Slow':'Medium Fast';
    host=scene==='error'||saved==='wifi'?demo.host:'';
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
  /** Show the restriction at the setting that caused it, ahead of any power advice. */
  function frequencyField(){
    if(!frequency)return '';
    const options=Object.entries(channels).map(([id,ch])=>'<option value="'+id+'" '+(draftFrequency===id?'selected':'')+'>'+ch.label+'</option>');
    const restricted=channels[draftFrequency].listenOnly;
    return '<label>Frequency<select id="frequency" '+(restricted?'aria-describedby="listen-note"':'')+'>'+options.join('')+'</select></label>'+
      (restricted?'<p class="power-note" id="listen-note" role="status">'+icon('info',18)+
        '<span><strong>Listen only.</strong> MagHop won’t transmit on this alarm frequency.</span></p>':'');
  }
  /** The radio summary reflects only confirmed values, even during an edit. */
  function modemSettings(){
    const choices=frequency?levels.map(level=>level.value):demo.powerOptions;
    const options=choices.map(n=>'<option value="'+n+'" '+(n===draftPower?'selected':'')+'>'+n+' dBm</option>');
    const restricted=channels[draftFrequency]?.listenOnly;
    const warning=frequency&&!restricted&&levels.find(level=>level.value===draftPower)?.warning;
    const note=warning?'<p class="power-note caution" id="power-note" role="status">'+icon('info',18)+
      '<span>This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain.</span></p>':
      reducedFrom===null?'':'<p class="power-note" id="power-note">'+icon('info',18)+
      '<span>The radio reduced transmit power from '+reducedFrom+' to '+power+' dBm.</span></p>';
    const dirty=power!==draftPower||frequency!==draftFrequency||profile!==draftProfile;
    return group('<label>LoRa profile<select id="profile">'+Object.keys(profiles).map(p=>'<option value="'+p+'" '+(draftProfile===p?'selected':'')+'>'+ConnectionRadio.profileLabel(p)+'</option>').join('')+'</select></label>'+
      frequencyField()+'<label>TX power<select id="tx" aria-label="Transmit power" '+(restricted?'disabled aria-describedby="listen-note"':note?'aria-describedby="power-note"':'')+'>'+options.join('')+'</select></label>'+note)+
      (dirty||failure?btn('apply','Apply','primary'):'');
  }
  function body(){
    switch(view){
      case 'choose':return '<p class="lead">How does this device connect to your RNode?</p>'+
        group(row('bt','Bluetooth LE','Find a nearby radio.','','scan')+row('wifi','Wi-Fi','Enter the radio’s address and port.','','wifi'))+
        '<p class="note">Both options use LoRa to send and receive messages.</p>';
      case 'scan':return '<p class="lead">Select a nearby RNode.</p>'+group(row('bt','RNode Alba','Bluetooth LE','','pair'));
      case 'wifi': case 'error':case 'busy':return `<p class="lead">Enter the local name or address of your RNode or Wi-Fi bridge.</p>
         <form>${group(field('host','Host or IP address',host,'alba.local')+field('port','Port',port,demo.port))}
         <p class="note">The default port is 7633. Messages travel over LoRa once they reach the radio.</p>
         <div role="status" id="issue">${escape(err)}</div>
         <button class="primary" type="submit" ${view==='busy'?'disabled':''}>${view==='busy'?'Connecting…':view==='error'?'Try again':'Connect'}</button></form>`;
      case 'detail':return (failure?group(row(saved,escape(radioName()),kind(),state('Disconnected',false)))+
        '<p class="note">The radio rejected these settings. Check the profile and transmit power before applying them again.</p>':
        group(row(saved,escape(radioName()),kind()+(listenOnly()?'':' · '+power+' dBm'),routeState())))+
        (saved==='wifi'?group(row('wifi','Wi-Fi address',escape(endpoint.host)+' · Port '+escape(endpoint.port),'','wifi')):'')+
        modemSettings()+
        '<a class="link" href="../MagHop-iOS.html?screen=settings&theme='+document.documentElement.dataset.theme+'&scheme='+document.documentElement.dataset.mode+'#library">All radio settings ↗</a>'+btn('choose','Change connection method','link');
      case 'servers':return serverRows()+'<p class="note">Changing a server keeps the radio connection in place.</p>';
      case 'tcp':return group(row('server','North station','relay.north.example:4242',state(connected?'Connected':'Disconnected',connected)))+btn('tcpToggle',connected?'Disconnect':'Connect','primary');
      default:return overview();
    }
  }

  /** Opening a form or cancelling a probe keeps the previous route intact. */
  function paint(focus){
    gallery.sync(view);
    const head={choose:'Add radio',wifi:'Connect over Wi-Fi',error:'Connect over Wi-Fi',busy:'Connect over Wi-Fi',scan:'Bluetooth LE',detail:'Radio settings',servers:'TCP servers',tcp:'North station'}[view];
    const nav=head?btn('back',icon('back',18)+'Back','link'):(mac()?traffic():'');
    const heading=header(head||'Connection');
    const close='<a class="link" aria-label="Open full Connection reference" href="'+{mac:'../MagHop-macOS.html?screen=connection-radio',ipad:'../MagHop-iPadOS.html?screen=connection-radio',iphone:'../MagHop-iOS.html?screen=mvp-rnBoth#library',duo:'../MagHop-iPhone-Duo.html?screen=connection-radio'}[device()]+'">'+icon('close',18)+'</a>';
    el.innerHTML=status()+`<section class="setup ${head?'subpage':''}"><header>${nav}${wide()?heading:''}${!head&&!mac()&&device()!=='duo'?close:''}</header>
      <div class="screen-body">${wide()?'':heading}${body()}</div><div class="announce" role="status"></div></section>`;
    if($('.peers'))$('.peers').innerHTML=peerRows();
    const sampleLabel={'bt-off':'Bluetooth on','bt-denied':'Allow access',limit:resumeKnown?'Hide time':'Show time'}[view];
    $('#sample').disabled=retrying||(!sampleLabel&&!['wifi','error'].includes(view));
    $('#sample').textContent=sampleLabel||'Use example';
    $('#board').textContent=(view==='limit'&&!resumeKnown)||(frequency&&view!=='detail')?'Sample PNG ↗':'View PNG ↗';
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
    if(focus)($('[name="'+focus+'"]')||$('[data-act="'+focus+'"]')||el.querySelector('h1'))?.focus({preventScroll:true});
  }
  const home=()=>failure||(frequency?'overview':limited?'limit':saved==='bt'?'bluetooth':saved?'connected':'connection');
  function go(key,focus='title'){
    clearTimeout(timer);
    retrying=false;
    if(view==='detail'){reducedFrom=null;draftPower=power;draftFrequency=frequency;draftProfile=profile}
    view=key;err=key==='error'?'Can’t reach the radio. Check its address and port.':'';
    paint(focus);
  }
  function back(){
    if(view==='wifi'||view==='busy'||view==='error'||view==='scan')return go('choose',view==='scan'?'scan':'wifi');
    if(view==='tcp'&&!mac())return go('servers','tcp');
    go(home(),failure?problems[failure].action||'title':saved?'detail':'choose');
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
  el.addEventListener('keydown',e=>{if(e.key==='Escape')back()});
  el.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'back':return back();
      case 'settings':
        $('.announce').textContent=mac()?'Preview only · System Settings':'Preview only · Settings';
        return;
      case 'retry':return retry();
      case 'review':draftPower=20;return go('detail');
      case 'apply':{
        // Simulate an explicit successful response from this example RNode only.
        const confirmed=frequency?draftPower:Math.min(draftPower,demo.powerLimit);
        reducedFrom=confirmed<draftPower?draftPower:null;
        power=draftPower=confirmed;
        frequency=draftFrequency;
        profile=draftProfile;
        failure=null;
        paint();
        $(listenOnly()?'#frequency':'#tx').focus();
        return;
      }
      case 'announce':announce='09:42';paint(action);$('.announce').textContent=listenOnly()?'Announce sent via TCP':'Announce sent';return;
      case 'tcpToggle':connected=!connected;return go(home(),mac()?'tcp':'servers');
      case 'wifi':if(view==='detail'){host=endpoint.host;port=endpoint.port}return go('wifi');
      case 'pair':return ready('bt');
      default:go(action);
    }
  });
  el.addEventListener('input',e=>{
    if(e.target.type==='search'){$('.peers').innerHTML=peerRows(e.target.value);return}
    if(e.target.name==='host')host=e.target.value;
    if(e.target.name==='port')port=e.target.value;
    if($('#issue'))$('#issue').textContent='';
  });
  el.addEventListener('change',e=>{
    if(['profile','frequency','tx'].includes(e.target.id)){
      const {id,value}=e.target;
      reducedFrom=null;
      if(id==='tx')draftPower=Number(value);
      else if(id==='frequency')draftFrequency=value;
      else draftProfile=value;
      paint();
      $('#'+id).focus();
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
    go('busy');
    timer=setTimeout(()=>{if(host.endsWith('.invalid'))return go('error','host');endpoint={host,port};ready('wifi')},450);
  });
  function sample(){
    if(view==='bt-off'||view==='bt-denied')return retry();
    if(view==='limit'){resumeKnown=!resumeKnown;paint();return}
    host=demo.host;port=demo.port;go('wifi','host');
  }
  const gallery=start({scenes,initial:'connection',load,paint,sample});
  load(gallery.scene);
})();
