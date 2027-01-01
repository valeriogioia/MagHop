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
    'band-edge':['Channel crosses the band edge','At 434.790 MHz the 250 kHz channel extends past the band edge. Try 867.200 MHz and 125 kHz for a send-capable example.'],
    'power-warning':['Power warning','Change the frequency or power to compare the two simulated checks. Apply needs no extra confirmation.'],
    ...Object.fromEntries(Object.entries(problems).map(([id,p])=>[id,[p.title,p.help]]))
  };
  // The initial route is independent from the management gallery's two saved servers.
  const firstScenes={
    'first-choice':['Choose a connection','First setup on a device with radio support. Nothing connects until you confirm a route.'],
    'first-radio':['LoRa radio','Continue to the radio methods. No server is saved or contacted.'],
    'first-method':['First radio','Choose Bluetooth LE or Wi-Fi. Back preserves the connection choice and drafts.'],
    'first-connected':['First connection ready','The radio is the only saved route. Open chats finishes first setup. Use the status in Chats to manage connections.'],
    'first-connecting':['Connecting to radio','The saved server did not respond. Open chats to see Connecting, or simulate a successful radio link.'],
    'both-failed':['Server and radio unavailable','Try again retries the server. Reconnect retries the radio. Open chats keeps both saved connections.'],
    'first-both':['Server and radio saved','A working route keeps MagHop connected. Open the saved server or the radio to inspect it.'],
    'first-wifi-failed':['First Wi-Fi attempt failed','Edit address keeps the address, port and radio settings. Keep or correct the values, then continue through review and connect again.'],
    'first-failed':['First radio unavailable','Try again, choose a server instead, or finish setup offline. In Chats, select Disconnected to return to the saved radio.'],
    'first-listen':['First radio · Listen only','You can finish setup while listening. Edit the frequency or add a server to send.'],
    'no-servers':['Radio without servers','Open TCP servers to add the first one. Select the radio to edit or remove it.'],
    'empty-servers':['No servers saved','Add a server without interrupting the radio. An empty list never creates a server automatically.'],
    'remove-last':['Remove last server','A saved radio allows removal of the final server. Compare radio conditions with the sample control.'],
    'only-server':['Only server · No radio','Keep the only saved server when there is no saved radio. You can still disconnect.'],
    'remove-only-radio':['Remove only radio','Removing the only remaining route leaves this device offline. Nothing is added automatically.'],
    'no-routes':['No saved connections','Add a radio or a server, or go back to Chats and stay offline.']
  };
  Object.assign(scenes,firstScenes);
  const primaryServer={name:'Prometheus One',host:'1.maghop.app',port:'4242'};
  const initialServers=[
    {name:'North station',host:'relay.north.example',port:'4242'},
    {name:'Community hub',host:'hub.community.example',port:'4242'}
  ];
  const firstProblem={text:'Couldn’t connect to the radio. Check that it’s on and within range.',action:'retry',label:'Try again'};
  const listenAdvice='You can receive messages, but you can’t send on this frequency.';
  const params=new URLSearchParams(location.search);
  let first,choice,servers,serverDraft,returnToResult,externalSetup,externalName,openedChats,supportsRadio;
  const combinedViews=['first-connecting','both-failed','first-both'];
  const combined=()=>combinedViews.includes(view);
  const combinedResult=()=>connected||radioReady()?'first-both':radioAttempt?'first-connecting':'both-failed';
  let radioAttempt,serverFailed,combinedExample,radioTimer;
  function firstResult(){
    if(servers.length&&saved)return combinedResult();
    if(failure)return failure==='endpoint'?'first-wifi-failed':'first-failed';
    return listenOnly()?'first-listen':'first-connected';
  }
  const iPadSheet=()=>device()==='ipad'&&(combined()||['no-servers','empty-servers','no-routes'].includes(view));
  const emptyRoutes=()=>!servers.length&&!saved;
  const confirming=()=>['remove','remove-last','remove-server','remove-only-radio'].includes(view);
  const choices=()=>['first-choice','first-radio'].includes(view);
  function overviewStatus(compact=false){
    if(connected)return 'Connected';
    if(radioReady())return listenOnly()?'Listen only':'Connected';
    if(radioAttempt==='first')return compact?'Connecting':'Connecting to radio…';
    if(radioAttempt==='reconnect')return compact?'Reconnecting':'Reconnecting to radio…';
    return 'Disconnected';
  }
  const names={wifi:'Wi-Fi',bt:'Bluetooth LE'};
  // Sample controls and simulated reply only. Actual capabilities come from the RNode.
  const demo={host:'192.168.1.50',port:'7633',powerOptions:Array.from({length:23},(_,n)=>n),powerLimit:17};
  // The numbers below are gallery fixtures. In the app, use the driver's results.
  const defaults={frequency:'867.200',bandwidth:125,sf:9,coding:5,tx:14};
  const frequencyErrors={syntax:'Enter a frequency in MHz, for example 867.200.',range:'This radio doesn’t support that frequency. Choose another.'};
  const tuningSamples={'listen-only':'868.650','band-edge':'434.790','power-warning':'867.200','invalid-frequency':'867..2','unsupported-frequency':'86.720'};
  const mhz=raw=>Number(raw.trim().replace(',','.'));
  function checkFrequency(raw){
    if(!/^\d+(?:[.,]\d{1,6})?$/.test(raw.trim()))return frequencyErrors.syntax;
    return mhz(raw)<137||mhz(raw)>3000?frequencyErrors.range:'';
  }
  // Both sample centers stay receive-only at the available widths. Real decisions come from the engine.
  const bandEdge=({frequency})=>mhz(frequency)===mhz(tuningSamples['band-edge']);
  const receiveOnly=config=>mhz(config.frequency)===mhz(tuningSamples['listen-only'])||bandEdge(config);
  const listenOnly=()=>!!saved&&receiveOnly(settings);
  const routeState=()=>listenOnly()?state('Listen only',false):state('Connected');
  let settings,draft,method,reducedFrom,tuning;
  let limited,resumeKnown,failure,retrying;
  let view,saved,host,port,err,connected,timer,announce,endpoint;
  const group=html=>'<div class="group">'+html+'</div>';
  const header=name=>'<h1 tabindex="-1">'+name+'</h1>';
  const radioReady=()=>!!saved&&!failure&&!radioAttempt;
  const linked=()=>connected||radioReady();
  const radioName=()=>saved==='wifi'?endpoint.host:failure==='not-rnode'?'Field device':'RNode Alba';
  const kind=()=>saved?names[saved]+(radioReady()?' · SF'+settings.sf:''):'Bluetooth LE or Wi-Fi';

  function load(scene){
    clearTimeout(timer);clearTimeout(radioTimer);
    combinedExample=combinedViews.includes(scene);
    serverFailed=combinedExample;
    radioAttempt=scene==='first-connecting'?'first':'';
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
    if(failure==='rejected')draft.tx=20;
    reducedFrom=scene==='power'?20:null;
    first=scene.startsWith('first-');
    supportsRadio=scene!=='first-choice'||params.get('radio')!=='0';
    choice=scene==='first-choice'?'default':'radio';
    externalSetup=scene==='first-method'&&params.get('origin')==='setup';
    externalName=scene==='first-choice'&&params.get('origin')==='duo-name'&&history.length>1;
    returnToResult=openedChats=false;
    const solo=combinedExample||['remove-last','only-server'].includes(scene);
    servers=solo?[primaryServer]:Object.hasOwn(firstScenes,scene)?[]:initialServers.slice();
    serverDraft={name:'',host:'',port:'4242'};
    if(combinedExample||['first-connected','first-failed','first-wifi-failed','first-listen','no-servers','empty-servers','remove-last','remove-only-radio'].includes(scene)){
      saved=method='bt';
      if(scene==='both-failed')failure='unresponsive';
      if(scene==='first-wifi-failed'){saved=method='wifi';failure='endpoint'}
      if(scene==='first-failed')failure=Object.hasOwn(problems,params.get('problem'))?params.get('problem'):'initial';
      if(scene==='first-listen')settings.frequency='868.650';
      draft={...settings};
    }
    connected=!!servers.length&&!serverFailed;err='';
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

  function problem(){
    if(failure==='initial'||(first&&failure==='unresponsive'))return firstProblem;
    if(first&&failure==='bt-off')return {text:'Bluetooth is off. Turn it on to find nearby radios.'};
    if(first&&failure==='hardware')return {...problems.hardware,text:'The radio reported a hardware error. Restart it and try again.',label:'Try again'};
    if(first&&failure==='firmware')return {...problems.firmware,text:'MagHop needs newer radio firmware. Update the radio and try again.',label:'Try again'};
    if(failure==='endpoint')return {text:'Can’t reach the radio. Check its address and port.',action:'wifi',label:'Edit address'};
    return problems[failure];
  }
  /** One local explanation and at most one recovery action below the affected row. */
  function radioRow(){
    if(!saved)return row('bt','Add radio',kind(),'','choose');
    const name=escape(radioName());
    if(radioAttempt)return '<div class="radio-progress">'+row(saved,name,kind(),state(radioAttempt==='first'?'Connecting…':'Reconnecting…',false))+'</div>';
    if(!failure)return row(saved,name,kind(),routeState(),'detail')+(listenOnly()?'':limitNote());
    const {text,action,label}=problem();
    const note=mac()?text.replace('In Settings','In System Settings'):text;
    const button=(!first||servers.length)&&action?btn(action,label,'link','aria-describedby="reason"'+(retrying?' disabled':'')):'';
    const progress=failure==='pairing'?'Pairing…':failure==='unconfirmed'?'Checking…':'Connecting…';
    return row(saved,name,kind(),state(retrying?progress:'Disconnected',false),(!first&&(openedChats||!servers.length))||combined()?'detail':'')+
      '<div class="radio-issue">'+icon('info',18)+'<div><p id="reason" role="status">'+note+'</p>'+button+'</div></div>';
  }

  const radioHint='Large files may not send. Offline delivery needs a server.';
  const globe='<svg aria-hidden="true" width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.55"><circle cx="12" cy="12" r="10"/><ellipse cx="12" cy="12" rx="4" ry="10"/><path d="M2 12h20"/></svg>';
  function connectionChoice(){
    const options=[
      ['default','Prometheus One','1.maghop.app:4242'],
      ['custom','Custom server','Use your own address and port.'],
      ['radio','LoRa radio','Use an RNode over Bluetooth or Wi-Fi.']
    ];
    const rows=options.filter(([id])=>supportsRadio||id!=='radio').map(([id,label,desc])=>
      '<label class="route-option"><input type="radio" name="route" value="'+id+'" '+(choice===id?'checked':'')+'>'+
      '<span>'+label+'<small>'+desc+'</small></span><i>'+icon('check',16)+'</i></label>');
    return '<p class="lead" id="route-hint">If you’re not sure, use Prometheus One.</p>'+
      '<div class="route-options" role="radiogroup" aria-label="'+(supportsRadio?'Choose a connection':'Choose a server')+'" aria-describedby="route-hint">'+rows.join('')+'</div>'+
      '<p class="note" role="status" id="radio-hint">'+(choice==='radio'?radioHint:'')+'</p>'+
      '<div class="route-footer">'+(wide()?btn('back','Back','secondary'):'')+
      btn('advance',choice==='default'?'Connect':'Continue','primary')+'</div>';
  }

  function firstOutcome(){
    const server=connected?group(serverLine(servers[0])):'';
    if(connected||(!failure&&!listenOnly())){
      return server+(saved?group(radioRow()):'')+
        (servers.length?'':'<p class="note">You’re using your radio. You can add a TCP server later in Connection.</p>')+
        btn('openChats','Open chats','primary');
    }
    const problemInfo=failure?problem():{action:'editRadio',label:'Edit radio settings'};
    const {action,label}=problemInfo;
    const title=retrying?'Connecting…':label;
    const recovery=action?btn(action,title,'primary',retrying?'disabled':''):'';
    const explanation=failure?'':'<p class="radio-issue" role="status">'+icon('info',18)+'<span>'+listenAdvice+'</span></p>';
    return group(radioRow()+explanation)+recovery+btn('useServer','Choose a server',action?'link recovery':'primary')+
      btn('openChats','Open chats','link recovery quiet');
  }
  function chats(){
    const statusText=overviewStatus(true);
    const statusButton=btn('manage',state(statusText,statusText==='Connected')+icon('right',13),'manage'+(radioAttempt&&!connected?' in-progress':''));
    const helper=statusText==='Disconnected'?'Open Connection to manage your radio and servers.':
      statusText==='Listen only'?listenAdvice:'Start a conversation to see it here.';
    return statusButton+'<div class="empty-state">'+icon('chat',32)+'<h2>No chats yet</h2><p class="note">'+helper+'</p></div>';
  }
  function emptyServers(){
    return '<div class="empty-state">'+icon('server',34)+'<h2>No servers saved</h2>'+
      '<p class="note">Add a TCP server to connect over the internet or a local network.</p></div>'+btn('addServer','Add server','primary');
  }
  function serverForm(){
    return '<form id="server-form">'+group(field('host','Server address',serverDraft.host,'node.example')+
      field('port','Port',serverDraft.port,'4242')+field('name','Name (optional)',serverDraft.name,'For example, Home'))+
      '<div role="status" id="issue"></div><button class="primary" type="submit">'+(first||view==='editServer'?'Connect':'Add server')+'</button></form>';
  }
  const serverLine=(server,action='')=>row('server',escape(server.name),escape(server.host)+':'+escape(server.port),state(connected?'Connected':'Disconnected',connected),action);
  function serverIssue(){
    const glyph='<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M10.3 4a2 2 0 0 1 3.4 0L22 18a2 2 0 0 1-1.7 3H3.7A2 2 0 0 1 2 18zM12 9v4m0 4h.01"/></svg>';
    return '<div class="radio-issue server-issue">'+glyph+'<div role="status">The server did not respond. Check the address and port, and make sure the server is running.</div></div>';
  }
  function serverDetail(){
    const guard=servers.length===1&&!saved;
    return group(serverLine(servers[0])+(serverFailed?serverIssue():''))+btn('tcpToggle',connected?'Disconnect':'Connect','primary')+
      (serverFailed?btn('editServer','Edit server','link recovery'):'')+
      (guard?'<p class="note">This is your only server. You can disconnect it, but you can’t remove it.</p>':
        btn('removeServer','Remove server…','link recovery destructive'));
  }
  function noRoutes(){
    return '<div class="summary">'+state('Disconnected',false)+'</div>'+group(
      row('bt','Add radio','Bluetooth LE or Wi-Fi','','choose')+row('server','Add server','Host or IP address and port','','addServer'))+
      '<p class="note">Add a radio or a server to send and receive messages.</p>';
  }
  const canAnnounce=()=>connected||(radioReady()&&!limited&&!listenOnly());
  function sheetActions(){
    const detail=canAnnounce()?'Broadcast your address and public name.':'Connect to announce.';
    const command=btn('announce',icon('radio',21)+'<span>Announce now<small>'+detail+'</small></span>','line',canAnnounce()?'':'disabled');
    return '<details class="sheet-actions"><summary aria-label="More connection actions"><svg aria-hidden="true" width="23" height="6" fill="currentColor"><circle cx="3" cy="3" r="2.4"/><circle cx="11.5" cy="3" r="2.4"/><circle cx="20" cy="3" r="2.4"/></svg></summary>'+command+'</details>';
  }
  function overview(){
    const tcp=servers.length?row('server','TCP servers',servers.length+' saved',state(connected?'1 connected':'Disconnected',connected),'servers'):
      row('server','TCP servers','None saved','','empty-servers');
    const radio=supportsRadio?radioRow():'';
    const issue=serverFailed&&!radioReady()?serverIssue():'';
    const radioOnly=combined()&&radioReady()&&!connected?'Radio only · ':'';
    const details=btn('announce','Announce now','outline',canAnnounce()?'':'disabled');
    const statusText=overviewStatus();
    const summary=wide()&&!iPadSheet()?`<div class="summary"><i>${icon('network',24)}</i><div><h2>${statusText}</h2><small>${mac()&&servers.length?radioOnly+(connected?'1':'0')+' of '+servers.length+(servers.length===1?' TCP server connected':' TCP servers connected'):servers.length?'Last announce · '+announce:'Radio only'}</small></div>${details}</div>`:
      '<div class="summary">'+state(statusText,statusText==='Connected')+'</div>';
    const routes=mac()&&servers.length?caption('TCP servers')+serverRows(issue)+(radio?caption('Radio')+group(radio):''):group(tcp+issue+radio);
    const relay=combined()&&!connected?row('chat','Offline delivery','Automatic · No relay available'):row('chat','Offline delivery','', '<small>Automatic</small>');
    const messaging=(mac()?'':caption('Messaging'))+group(relay);
    if(combined()&&!linked()){
      const idle=caption('Active peers · 0','Last 30 min')+group(row('network','No recent peers','Peers appear here after they announce.'))+
        caption('Last announce')+group(row('clock','Last announce received','None yet'));
      return summary+routes+messaging+(radioAttempt?idle:'');
    }
    const peers=`<label class="mh-field">${icon('search',16)}<input type="search" aria-label="Search active peers" placeholder="Name or address"></label>
      ${caption('Active peers · '+(connected?3:radioReady()?1:0),'Last 30 min')}<div class="group peers"></div>`;
    if(iPadSheet()||(combined()&&!mac())){
      // The newest peer in this fixture was heard in an announce. Sending one never changes that time.
      const last=linked()?ActivePeers.samples[0].heard+' min ago':'None yet';
      return summary+routes+messaging+peers+
        caption('Last announce')+group(row('clock','Last announce received',last));
    }
    return summary+routes+(mac()?'':group(relay))+peers+(wide()?group((mac()?relay:'')+row('clock','Activity log','2 warnings in the last hour')):'');
  }

  function serverRows(issue=''){
    const extra=servers.length>1?row('server','Community hub','hub.community.example:4242',state('Waiting to retry',false)):'';
    return group(serverLine(servers[0],'tcp')+issue+extra);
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
    return `<label>${label}<input name="${key}" value="${escape(value)}" placeholder="${hint}" autocomplete="off" autocapitalize="off" spellcheck="false" ${key==='port'?'inputmode="numeric"':key==='name'?'':'inputmode="url"'}></label>`;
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
  // Editing modem values cannot fix a missing link, a denied permission or a bad endpoint.
  const requiresRecovery=()=>!!failure&&failure!=='rejected';
  function detail(){
    const summary=failure?group(row(saved,escape(radioName()),kind(),state('Disconnected',false)))+
        '<p class="note">'+escape(problem().text)+'</p>':
        group(row(saved,escape(radioName()),kind()+(listenOnly()?'':' · '+settings.tx+' dBm'),routeState()));
    const {action,label}=problem()||{};
    const controls=requiresRecovery()?
      (action?btn(action,retrying?'Connecting…':label,'primary',retrying?'disabled':''):''):modemSettings();
    return summary+(saved==='wifi'&&!first&&failure!=='endpoint'?group(row('wifi','Wi-Fi address',escape(endpoint.host)+' · Port '+escape(endpoint.port),'','wifi')):'')+
      controls+(first?'':'<div class="radio-actions">'+btn('choose','Change connection method','link')+btn('remove','Remove radio…','link')+'</div>');
  }
  function removal(){
    let title='Remove radio?',message;
    if(view==='remove-last'){
      title='Remove last server?';
      const effect=!radioReady()?'Your radio is disconnected. You’ll be offline until it reconnects or you add a server.':
        listenOnly()?'Your radio is set to listen only. You won’t be able to send messages.':'If it disconnects, you’ll be offline.';
      message='Without '+servers[0].name+', MagHop will rely on your radio. '+effect;
    }else if(view==='remove-server'){
      title='Remove server?';
      message='MagHop will stop using '+servers[0].name+'. Your chats and contacts stay on this device.';
    }else if(view==='remove-only-radio'){
      message='MagHop will have no connection until you add a radio or a server. Your chats and contacts stay on this device.';
    }else message='MagHop will stop using '+radioName()+'. Your chats and contacts stay on this device.';
    return '<div class="backdrop"><section class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="remove-title" aria-describedby="remove-body">'+
      '<h2 id="remove-title">'+title+'</h2><p id="remove-body">'+escape(message)+'</p>'+
      '<div>'+btn('cancel','Cancel')+btn('forget','Remove')+'</div></section></div>';
  }
  function body(){
    switch(view){
      case 'first-choice':case 'first-radio':return connectionChoice();
      case 'first-connected':case 'first-failed':case 'first-wifi-failed':case 'first-listen':return firstOutcome();
      case 'first-connecting':case 'both-failed':case 'first-both':return overview();
      case 'empty-servers':return emptyServers();
      case 'no-routes':return noRoutes();
      case 'chats':return chats();
      case 'editServer':case 'addServer':return serverForm();
      case 'first-method':
      case 'choose':return '<p class="lead">How does this device connect to your RNode?</p>'+
        group(row('bt','Bluetooth LE','Find a nearby radio.','','search')+row('wifi','Wi-Fi','Enter the radio’s address and port.','','wifi'))+
        '<p class="note">'+(view==='first-method'&&device()==='iphone'?radioHint:'Both options use LoRa to send and receive messages.')+'</p>';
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
      case 'detail':case 'remove':case 'remove-only-radio':return detail();
      case 'servers':return serverRows()+'<p class="note">Changing a server keeps the radio connection in place.</p>';
      case 'tcp':case 'only-server':case 'remove-last':case 'remove-server':return serverDetail();
      default:return overview();
    }
  }

  function detailExample(){
    const invalid=checkFrequency(draft.frequency);
    if(invalid)return invalid===frequencyErrors.syntax?'invalid-frequency':'unsupported-frequency';
    if(receiveOnly(draft))return bandEdge(draft)?'band-edge':'listen-only';
    if(draft.tx>=20&&mhz(draft.frequency)===867.2)return 'power-warning';
    return reducedFrom?'power':null;
  }
  function updateGallery(){
    const editSample=view==='detail'?detailExample():null;
    gallery.sync(editSample||(view==='detail'?home():view));
    const recoveryLabel=['no-servers','detail'].includes(view)&&(failure==='bt-off'?'Bluetooth on':failure==='bt-denied'?'Allow access':null);
    const sampleLabel=recoveryLabel||{
      'remove-last':failure?'Radio online':listenOnly()?'Radio offline':'Listen only',
      'first-connecting':radioAttempt==='first'?'Radio connected':null,
      'first-both':radioAttempt==='first'?'Radio connected':null,
      chats:radioAttempt==='first'?'Radio connected':null,
      'first-failed':failure==='bt-off'?'Bluetooth on':failure==='bt-denied'?'Allow access':null,
      review:first?'Simulate failure':null,
      'bt-off':'Bluetooth on','bt-first-off':'Bluetooth on','bt-denied':'Allow access','wifi-denied':'Allow access',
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
    const head={
      'first-choice':supportsRadio?'Choose a connection':'Choose a server','first-radio':'Choose a connection','first-method':'Add radio',
      'first-connecting':'Connection','both-failed':'Connection',editServer:'Edit server',
      'first-connected':'Connection','first-both':'Connection','first-failed':'Connection','first-wifi-failed':'Connection','first-listen':'Connection',
      'empty-servers':'TCP servers','remove-only-radio':'Radio settings','only-server':'Server details',
      'remove-last':'Server details','remove-server':'Server details','no-servers':'Connection','no-routes':'Connection',
      addServer:first?'Connect to a server':'Add server',chats:'Chats',choose:'Add radio',wifi:'Connect over Wi-Fi',error:'Connect over Wi-Fi',busy:'Review your radio','wifi-denied':'Review your radio',
      scan:'Bluetooth LE',search:'Bluetooth LE','bt-first-off':'Bluetooth LE',setup:'Radio settings',review:'Review your radio',detail:'Radio settings',
      remove:'Radio settings',servers:'TCP servers',tcp:'Server details'}[view];
    const firstResultPage=first&&view===firstResult();
    const sheet=iPadSheet();
    const finish=combined()||(sheet&&view!=='empty-servers');
    const actions=finish&&!mac();
    const recovery=view==='both-failed';
    const footer=recovery?
      btn('retryServer','Try again','primary','aria-label="Try again, server"')+btn('editServer','Edit server','link')+btn('openChats','Open chats','link'):
      btn('openChats','Open chats','primary');
    const navBack=choices()?!wide():view!=='chats'&&!firstResultPage&&!finish;
    const nav=navBack&&(head||openedChats)?
      btn('back',icon('back',choices()?22:18)+(choices()?'':'Back'),'link','aria-label="Back"'):(mac()&&(!first||finish)?traffic():'');
    const onboarding=first&&!finish&&wide();
    const symbol=view==='first-method'?'radio':firstResultPage?(failure?'info':'network'):null;
    const heading=header(head||'Connection');
    const close='<a class="link" aria-label="Open full Connection reference" href="'+{mac:'../MagHop-macOS.html?screen=connection-radio',ipad:'../MagHop-iPadOS.html?screen=connection-radio',iphone:'../MagHop-iOS.html?screen=mvp-rnBoth#library',duo:'../MagHop-iPhone-Duo.html?screen=connection-radio'}[device()]+'">'+icon('close',18)+'</a>';
    const newStyle=first||Object.hasOwn(firstScenes,view)||view==='chats'||view==='addServer';
    const titleIcon=choices()?'<div class="intro-icon">'+globe+'</div>':onboarding&&symbol?'<div class="intro-icon">'+icon(symbol,30)+'</div>':'';
    const barHeading=wide()&&!onboarding&&!sheet;
    const closeLink=!head&&!mac()&&device()!=='duo'&&!openedChats?close:'';
    el.innerHTML=status()+(onboarding&&mac()?'<div class="intro-traffic">'+traffic()+'</div>':'')+
      '<section class="setup '+(head?'subpage ':'')+(first&&!finish?'initial ':'')+(sheet||actions?'connection-sheet ':'')+
      (combined()?'combined ':'')+(radioAttempt&&!connected?'in-progress ':'')+(newStyle?'route-view ':'')+(choices()?'route-choice':'')+'">'+
      '<header>'+nav+(barHeading?heading:'')+closeLink+'</header>'+
      (actions?sheetActions():'')+
      '<div class="screen-body">'+titleIcon+(barHeading?'':heading)+body()+'</div>'+
      (finish?'<footer class="'+(recovery?'server-recovery':'')+'">'+footer+'</footer>':'')+
      '<div class="announce" role="status"></div></section>';
    if($('#frequency'))refreshFields();
    if(confirming()){
      $('.setup').inert=true;
      el.insertAdjacentHTML('beforeend',removal());
      if(!document.documentElement.hasAttribute('data-board'))focus='cancel';
    }
    if($('.peers'))$('.peers').innerHTML=peerRows();
    if(focus)($('[name="'+focus+'"]')||$('[data-act="'+focus+'"]')||el.querySelector('h1'))?.focus({preventScroll:true});
  }
  function home(){
    if(combinedExample&&servers.length&&saved)return combinedResult();
    if(first)return firstResult();
    if(emptyRoutes())return 'no-routes';
    if(!servers.length)return 'no-servers';
    if(failure&&Object.hasOwn(problems,failure))return failure;
    return limited?'limit':saved==='bt'?'bluetooth':saved?'connected':'connection';
  }
  function go(key,focus='title'){
    clearTimeout(timer);
    retrying=false;
    if(key==='choose'||(key==='detail'&&!confirming()&&!failure)){
      reducedFrom=null;draft={...settings};
    }
    view=key;err=key==='error'?'Can’t reach the radio. Check its address and port.':'';
    paint(focus);
  }
  function back(){
    if(view==='remove-last'||view==='remove-server')return go('tcp','removeServer');
    if(confirming())return go('detail','remove');
    if(view==='first-method'){
      if(externalSetup&&history.length>1)return history.back();
      // The iPhone onboarding preview opens the radio method in a fresh tab.
      if(externalSetup&&device()==='iphone'){
        const {theme,mode}=document.documentElement.dataset;
        const target=new URLSearchParams({sheet:'connection',theme,mode});
        return location.assign('../onboarding/index.html?'+target);
      }
      return go('first-radio','advance');
    }
    if(choices()){
      if(returnToResult)return go(firstResult(),'useServer');
      if(externalName)return history.back();
      const [page,screen]={iphone:['iOS','mvp-name'],ipad:['iPadOS','onboarding'],mac:['macOS','onboarding'],duo:['iPhone-Duo','status-setup']}[device()];
      const {theme,mode}=document.documentElement.dataset;
      const target=new URLSearchParams({screen,theme,scheme:mode});
      if(!supportsRadio)target.set('radio','0');
      location.assign('../MagHop-'+page+'.html?'+target+(device()==='iphone'?'#library':''));
      return;
    }
    if(view==='chats'||(first&&view===firstResult()))return;
    if(view==='editServer')return go(editOrigin,'editServer');
    if(view==='addServer')return first?go('first-choice','advance'):go(saved?'empty-servers':'no-routes','addServer');
    if(view==='busy')return go('review','connect');
    if(view==='review'||view==='wifi-denied')return go('setup','review');
    if(view==='setup')return method==='wifi'?go('wifi','host'):go('scan','pair');
    if(view==='wifi'&&first&&failure==='endpoint')return go(firstResult(),'wifi');
    if(['wifi','error','scan','search','bt-first-off'].includes(view))
      return go(first?'first-method':'choose',method==='wifi'?'wifi':'search');
    if((view==='tcp'||view==='only-server')&&!mac())return go('servers','tcp');
    if(view==='empty-servers')return go(home(),'empty-servers');
    if(view===home())return go('chats','manage');
    go(home(),failure?problem().action||'title':saved?'detail':'choose');
  }
  let editOrigin;
  function saveServer(server){
    servers=[server];connected=true;serverFailed=false;
    go(home(),first?'openChats':mac()?'tcp':'servers');
  }
  function failSetup(reason){
    saved=method;failure=reason;
    if(method==='wifi')endpoint={host,port};
    go(firstResult());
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
        if(host.endsWith('.invalid'))return first?failSetup('endpoint'):go('error','host');
        endpoint={host,port};
      }
      confirmSettings();
      ready(method);
    },450);
  }
  /** Only a successful simulated handshake clears the fault and activates this route. */
  function ready(method){
    saved=method;failure=null;limited=false;
    go(home(),first?'title':'detail');
    if(!first)$('.announce').textContent=radioName()+' connected.';
  }
  /** Simulate a successful retry after the external cause has been resolved. */
  function completeRadio(){
    clearTimeout(radioTimer);
    radioAttempt='';failure=null;
    if(combined())go(home());
    else if(view==='chats')paint('manage');
    else if(view==='detail')paint('title');
  }
  function retry(){
    if(combinedExample&&failure==='unresponsive'){
      radioAttempt='reconnect';failure=null;
      go(home());
      radioTimer=setTimeout(completeRadio,1800);
      return;
    }
    retrying=true;
    paint();
    timer=setTimeout(()=>{if(failure==='initial')confirmSettings();ready(saved)},650);
  }
  el.addEventListener('keydown',e=>{
    if(e.key==='Escape'){
      const menu=$('.sheet-actions[open]');
      if(menu){menu.open=false;menu.querySelector('summary').focus();return}
      back();
    }
    if(confirming()&&e.key==='Tab'){
      e.preventDefault();
      $(e.target.dataset.act==='cancel'?'[data-act="forget"]':'[data-act="cancel"]').focus();
    }
  });
  document.addEventListener('click',e=>{
    const menu=$('.sheet-actions[open]');
    if(menu&&!menu.contains(e.target))menu.open=false;
  });
  el.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'back':return back();
      case 'advance':
        if(choice==='default')return saveServer(primaryServer);
        if(choice==='custom')return go('addServer');
        return go('first-method');
      case 'useServer':
        choice='default';returnToResult=true;externalSetup=false;
        return go('first-choice');
      case 'retryServer':return saveServer(servers[0]);
      case 'editServer':
        editOrigin=view;
        serverDraft={...servers[0]};
        return go('editServer','host');
      case 'openChats':
        first=returnToResult=externalSetup=externalName=false;openedChats=true;
        return go('chats','manage');
      case 'manage':openedChats=true;return go(home());
      case 'editRadio':return go('detail');
      case 'choose':return go(first?'first-method':'choose');
      case 'remove':if(first)return;return go(servers.length?'remove':'remove-only-radio');
      case 'removeServer':
        if(servers.length===1&&!saved)return;
        return go(servers.length===1?'remove-last':'remove-server');
      case 'tcp':return go(servers.length===1&&!saved?'only-server':'tcp');
      case 'settings':
        $('.announce').textContent=mac()?'Preview only · System Settings':'Preview only · Settings';
        return;
      case 'retry':return retry();
      case 'review':return go(view==='setup'?'review':'detail');
      case 'connect':return connect();
      case 'cancel':return back();
      case 'forget':
        if(view==='remove-last'||view==='remove-server'){
          servers.shift();connected=false;serverFailed=false;
          go(home(),servers.length?'servers':'empty-servers');$('.announce').textContent='Server removed.';return;
        }
        clearTimeout(radioTimer);radioAttempt='';saved=failure=null;host='';port=demo.port;endpoint={...demo};limited=tuning=false;
        settings={...defaults};draft={...settings};
        go(home(),'choose');$('.announce').textContent='Radio removed.';return;
      case 'apply':
        if(requiresRecovery())return;
        confirmSettings();
        if(first)return go(firstResult());
        paint();
        $(listenOnly()?'#frequency':'#tx').focus();return;
      case 'announce':
        if($('.sheet-actions')){
          const menu=$('.sheet-actions');
          menu.open=false;menu.querySelector('summary').focus();
          const receipt=$('.announce');
          receipt.textContent='Announce requested.';
          clearTimeout(timer);
          timer=setTimeout(()=>{receipt.textContent=''},3000);
          return;
        }
        announce='09:42';paint(action);$('.announce').textContent=listenOnly()?'Announce sent via TCP':'Announce sent';return;
      case 'tcpToggle':connected=!connected;serverFailed=false;return go(home(),mac()?'tcp':'servers');
      case 'wifi':method='wifi';if(view==='detail'){host=endpoint.host;port=endpoint.port}return go('wifi');
      case 'search':
        method='bt';go('search');
        if(first)timer=setTimeout(()=>go('scan'),1500);
        return;
      case 'pair':return go('setup');
      default:go(action);
    }
  });
  el.addEventListener('input',e=>{
    if(e.target.form?.id==='server-form'){
      serverDraft[e.target.name]=e.target.value;
      $('#issue').textContent='';
      return;
    }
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
    if(e.target.name==='route'){
      choice=value;view=choice==='radio'?'first-radio':'first-choice';
      updateGallery();
      $('#radio-hint').textContent=choice==='radio'?radioHint:'';
      $('[data-act=advance]').textContent=choice==='default'?'Connect':'Continue';
      return;
    }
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
    const adding=view==='addServer'||view==='editServer';
    let address=adding?serverDraft.host:host,number=adding?serverDraft.port:port;
    address=address.trim().replace(/^tcp:\/\//i,'');number=number.trim()||(adding?'4242':demo.port);
    const target=address.match(/^(\[[\da-f:]+\]|[^:]+):(\d+)$/i);
    if(target){address=target[1];number=target[2]}
    const field=$('[name=host]');
    field.value=address;
    $('[name=port]').value=number;
    let valid=false;
    try{
      const normalized=address.includes(':')&&!address.startsWith('[')?'['+address+']':address;
      valid=!!new URL('http://'+normalized).hostname&&!/[\s/?#@\\]/.test(address);
    }catch{}

    const bad=!valid?'host':!/^\d{1,5}$/.test(number)||+number<1||+number>65535?'port':'';
    if(bad){
      $('#issue').textContent=bad==='host'?'Enter a local name or IP address.':'Enter a port from 1 to 65535.';
      $('[name="'+bad+'"]').focus();return;
    }
    if(adding){
      serverDraft={name:serverDraft.name.trim()||address,host:address,port:number};
      return saveServer({...serverDraft});
    }
    host=address;port=number;
    if(view==='error')return connect();
    go('setup');
  });
  function sample(){
    if((combined()||view==='chats')&&radioAttempt==='first')return completeRadio();
    if(view==='review'&&first)return failSetup(method==='wifi'?'endpoint':'initial');
    if(view==='first-failed'||(['detail','no-servers'].includes(view)&&['bt-off','bt-denied'].includes(failure)))return retry();
    if(view==='remove-last'){
      if(failure){failure=null;settings.frequency=defaults.frequency}
      else if(listenOnly())failure='unresponsive';
      else settings.frequency='868.650';
      draft={...settings};paint();return;
    }
    if(view==='bt-first-off')return go('search');
    if(view==='search')return go('scan');
    if(view==='wifi-denied')return connect();
    if(view==='detail'){
      const edge=bandEdge(draft);
      draft.frequency=tuningSamples[edge?'listen-only':'band-edge'];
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
