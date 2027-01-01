/* iPad design fixtures only. No real identities, servers or system dialogs. */
(() => {
  const N = {
    page:'', sub:'', name:'', serverChoice:'prometheus', host:'', port:'4242', serverName:'', nameStep:'onboarding',
    servers:[
      {label:'North station',host:'relay.north.example',port:'4242',peers:4,status:'Connected'},
      {label:'Community hub',host:'hub.community.example',port:'4242',peers:4,status:'Waiting to retry'}
    ],
    selected:0, waiting:false, manual:'', relay:null, relayOff:false, preferMagHop:true, next:null, previous:null,
    log:[], query:'', category:'All categories', problems:false, contacts:false, anon:true, copy:false, event:0, offset:0
  };
  // Onboarding and the optional review in Notifications use the same preset.
  const prometheus={label:'Prometheus One',host:'1.maghop.app',port:'4242'};
  const names=new Intl.Segmenter(undefined,{granularity:'grapheme'});
  const address='c172b5de78f3106f96660c0f330900af';
  const magHopInbox={name:'MagHop inbox',checked:'09:36',deposit:'09:31',id:'68adfe8c7327a97e2db941af5e0a128c'};
  const relays=[
    {name:'North relay',id:'4b1f251f830e83f712cf1c2a0454c5e2',checked:'09:40',heard:'2 min ago',route:'2 hops',limit:'256 KB',cost:'23',deposit:'09:32'},
    {name:'Hilltop',id:'9a0c224208fa8b1a911e94a391f3d171',heard:'13 min ago',route:'1 hop',limit:'512 KB',cost:'18',deposit:'None yet'}
  ];
  const maya='ee1475a82264881531d6b3ecfe264670';
  const events=[
    ['09:42:11','Messages','Info','Delivered to Maya Chen','DELIVERED Maya Chen '+maya,'contact','',true],
    ['09:41:58','Paths','Info','Path to Maya Chen found','PATH Maya Chen '+maya+' 2 hops','contact','',true],
    ['09:40:51','Connection','Warning','Server closed 3 connections quickly','SHORT SESSION 3 on hub.community.example','retry','Retries paused briefly.'],
    ['09:39:47','Announces','Info','Announced on 1 server','ANNOUNCE > sent on 1 server','connection'],
    ['09:36:27','Inbox/relays','Error','No relay answered','INBOX failed, no propagation node answered. Next check at 09:44.','relay','Direct chats still work.'],
    ['09:36:15','Inbox/relays','Warning','North relay timed out','INBOX North relay '+relays[0].id+' unreachable, link timed out','relay'],
    ['09:36:03','Links','Info','Link opened with Maya Chen','LINK Maya Chen '+maya+' opened','contact','',true],
    ['09:36:00','Connection','Info','Connected to relay.north.example','Connected to relay.north.example:4242','connection'],
    ['21:16:07','Background','Info','Device went to sleep','SYSTEM sleep','','',false,'Yesterday']
  ];
  N.log=events.slice();
  const i=(s,z=17)=>M.icon(s,z), e=t=>M.esc(String(t));
  const b=(a,label,c='link',opts='')=>'<button type="button" class="net-'+c+'" data-act="'+(a.startsWith('screen:')||a==='close'?a:'net:'+a)+'" '+opts+'>'+label+'</button>';
  const stack=items=>'<div class="net-stack">'+items+'</div>';
  const head=s=>'<div class="net-label">'+s+'</div>';
  const hint=s=>'<p class="net-muted net-retention">'+s+'</p>';
  const foot=s=>'<div class="net-footer">'+s+'</div>';
  const face=(symbol,title,sub,extra='')=>'<div class="net-face"><div class="net-badge">'+i(symbol,24)+'</div><div class="net-meta"><strong>'+title+'</strong><small>'+sub+'</small></div>'+extra+'</div>';
  const note=(s,w=false,cls='')=>'<div class="net-notice'+(w?' net-noteWarn':'')+(cls?' '+cls:'')+'">'+i(w?'alert':'info')+'<span>'+s+'</span></div>';
  const check=(id,title,checked)=>'<label class="net-check"><input type="checkbox" data-net="'+id+'" '+(checked?'checked':'')+'>'+title+'</label>';
  const input=(key,title,value,placeholder='',attrs='')=>'<label class="net-field">'+title+'<input autocomplete="off" spellcheck="false" data-net="'+key+'" value="'+e(value)+'" placeholder="'+e(placeholder)+'" '+attrs+'></label>';
  const feedback='<div class="net-feedback" role="alert"></div>';
  const row=(action,symbol,title,sub='',aside='',attrs='')=>{
    const bits=(symbol?'<span class="net-leading">'+(symbol==='bluetooth'?R.icon:i(symbol,18))+'</span>':'')+'<span class="net-meta"><strong>'+title+'</strong>'+(sub?'<small>'+sub+'</small>':'')+'</span>'+(aside?'<span class="net-aside">'+aside+'</span>':'');
    return action?b(action,bits+'<span class="net-tip">'+i('chevron',13)+'</span>','row',attrs):'<div class="net-row">'+bits+'</div>';
  };
  const closeControl='<button class="pad-dismiss" aria-label="Close" data-act="close">×</button>';
  const win=(title,body,tools='',cls='',leading=closeControl,footer='')=>'<section role="dialog" aria-modal="true" aria-label="'+e(title||'MagHop')+'" class="net-window '+cls+'"><div class="net-header"><div class="net-controls">'+leading+'</div><h2>'+title+'</h2><div class="net-tools">'+tools+'</div></div><div class="net-body">'+body+'</div>'+footer+'</section>';
  const intro=(sym,title,copy,inner)=>win('',(sym?'<div class="net-symbol">'+i(sym,29)+'</div>':'<img class="net-brand" src="mockups/mvp-app-icon.png" alt="MagHop">')+'<h3>'+title+'</h3><p class="net-description">'+copy+'</p>'+inner,'','net-intro');
  const back=(a='back')=>b(a,'Back','quiet');
  const action=(a,s)=>b(a,s,'btn','data-net-default'+(['setup','saveHost'].includes(a)&&serverError()?' disabled':''));
  const pair=(a,s,c='back')=>foot(back(c)+action(a,s));
  const current=()=>N.servers[N.selected];
  const endpoint=s=>e(s.host.includes(':')?'['+s.host+']':s.host)+':'+e(s.port);
  const pretty=id=>'<div class="net-raw net-addr">'+e(id.slice(0,16))+'<wbr> '+e(id.slice(16))+'</div>';
  const short=id=>id.slice(0,4)+'…'+id.slice(-2);
  const hostFields=()=>'<div class="net-fields">'+
    input('host','Server address',N.host,'node.example','autocapitalize="off"')+
    input('port','Port',N.port,'4242','inputmode="numeric" maxlength="5"')+
    input('serverName','Name (optional)',N.serverName,'For example, Home','dir="auto"')+
    '</div>'+feedback+'<p class="net-muted net-local"'+(privateIP(N.host.trim())?'':' hidden')+'>For this local server, join the same network.</p>';
  const ready=()=>M.state.connected!==false;
  const radioAttempt=(detail=false)=>ready()?'':ConnectionRadio.attempt(N.radio,detail);
  const params=new URLSearchParams(location.search);
  const supportsRadio=params.get('radio')!=='0';
  const canChooseRadio=()=>supportsRadio&&N.issue!=='setup-denied';
  const choiceAction=()=>N.serverChoice==='prometheus'?'Connect':'Continue';
  const hasSavedRadio=()=>supportsRadio&&!!N.radio&&['ready','disconnected'].includes(N.radio.status);
  const keepRoutes=()=>{N.retained=N.servers.length>0||hasSavedRadio()};
  // The shared radio gallery returns to this exact history entry. Keep only the setup draft.
  let returnedDraft=history.state?.connectionDraft;
  function retainedConnection(){
    if(!N.retained)return M.go('server-choice');
    if(hasSavedRadio()&&!N.servers.length){
      const {theme,mode}=document.documentElement.dataset;
      const screen=N.radio.status==='disconnected'?'first-failed':N.radio.listenOnly?'first-listen':'first-connected';
      location.assign('radio/index.html?'+new URLSearchParams({device:'ipad',screen,theme,scheme:mode}));
      return;
    }
    M.go(hasSavedRadio()?'connection-radio':'connection');
  }
  function chooseRadio(){
    if(!canChooseRadio())return;
    const {host,port,serverName,nameStep,name}=N;
    history.replaceState({connectionDraft:{host,port,serverName,nameStep,name}},'');
    const {theme,mode}=document.documentElement.dataset;
    const query=new URLSearchParams({device:'ipad',screen:'first-method',theme,scheme:mode,origin:'setup'});
    location.assign('radio/index.html?'+query);
  }
  function chooseConnection(){
    const available=canChooseRadio(),title=available?'Choose a connection':'Choose a server';
    return intro('globe',title,'<span id="net-server-hint">If you’re not sure, use Prometheus One.</span>',
      '<div class="net-server-options" role="radiogroup" aria-label="'+title+'" aria-describedby="net-server-hint">'+
      serverOption('prometheus',prometheus.label,endpoint(prometheus))+
      serverOption('custom','Custom server','Use your own address and port.')+
      (available?serverOption('radio','LoRa radio','Use an RNode over Bluetooth or Wi-Fi.'):'')+'</div>'+
      (available?'<div role="status" id="net-radio-hint" class="net-radio-hint"'+(N.serverChoice==='radio'?'':' hidden')+'>Large files may not send. Offline delivery needs a server.</div>':'')+
      pair('chooseServer',choiceAction(),'screen:'+(N.issue==='setup-denied'?N.issue:N.nameStep)));
  }
  /** Keep each label and its subtitle inside the native radio target. */
  function serverOption(value,title,subtitle){
    return '<label class="net-server-option">'+
      '<input type="radio" name="first-server" data-net="serverChoice" value="'+value+'"'+(N.serverChoice===value?' checked':'')+(value==='radio'?' aria-describedby="net-radio-hint"':'')+'>'+
      '<span class="net-meta"><strong>'+title+'</strong><small>'+subtitle+'</small></span>'+
      '<span class="net-server-tick" aria-hidden="true">'+i('check',15)+'</span></label>';
  }
  // Keep the first-run exit separate from the failure itself. Reopening Connection uses the same server.
  const setupFailures=['setup-unreachable','setup-denied'];
  function previewSetup(id){
    // Retained connections belong to this device. A backup or imported key supplies none.
    N.retained=false;
    const kept=params.get('retained');
    if((WideStatus.nameStep(id)||['import','restore','deleteIdentity'].includes(id))&&['server','radio','both','none'].includes(kept)){
      const radio=supportsRadio&&(kept==='radio'||kept==='both');
      N.servers=['server','both'].includes(kept)?[{...prometheus,status:'Connected',peers:0}]:[];
      N.radio=ConnectionRadio.create(radio?'connection-radio':'radio-add');
      keepRoutes();M.state.connected=N.retained;
    }
    if(N.issue)M.state.connected=true;
    N.issue=setupFailures.includes(id)?id:'';
    N.inChats=false;
    if(N.issue){
      M.state.connected=false;
      N.page='';N.serverChoice='custom';
      N.host=id==='setup-denied'?'node.local':'192.0.2.10';
      N.serverName=id==='setup-denied'?'Home':'Demo Server';N.port='4242';
      N.issueServer={label:N.serverName,host:N.host,port:N.port};
    }
  }
  function setupFailure(page){
    const denied=page==='setup-denied',server=N.issueServer;
    const reason=denied?'Local access off':'Server unreachable';
    const copy=denied?'Allow Local Network access in iPadOS Settings to reach this server, or choose another server.':'The server did not respond. Check the address and port, and make sure the server is running.';
    const primary=denied?action('localSettings','Open Settings'):action('retrySetup','Try again');
    const secondary=denied?b('screen:server-choice','Choose another server','quiet'):b('editSetup','Edit server','quiet');
    const notice=N.sub==='settings'?'<div role="status">'+note('In iPadOS Settings, turn on Local Network for MagHop.')+'</div>':'';
    const recovery=foot(primary+secondary);
    return win('Connection','<div class="net-symbol">'+i(denied?'lock':'server',29)+'</div><h3>'+reason+'</h3>'+
      '<p class="net-description">'+copy+'</p>'+stack(row('','server',e(server.label),endpoint(server),denied?'':'Retrying in 10 min'))+notice+
      recovery+(N.inChats?'':'<div class="net-setup-exit">'+b('openDisconnected','Open chats')+'</div>'),'','net-intro net-recovery',N.inChats?closeControl:'');
  }
  function onboarding(page){
    if(setupFailures.includes(page))return setupFailure(page);
    const step=WideStatus.nameStep(page);
    if(step)return intro('','Choose your name','<span class="ws-disclosure">'+step.note+'</span>',
      (step.title?note(step.title):'')+input('name','Public name',N.name,'Your name','maxlength="64"')+feedback+'<div class="net-continue">'+action('name','Continue')+'</div>'+
      (step.title?'':'<div class="net-options">'+b('screen:restore',i('download',15)+'Restore from backup')+b('screen:import',i('key',15)+'Import identity')+'</div>'));
    if(page==='server-choice')return chooseConnection();
    if(page==='setup')return intro('server','Connect to a server','Enter the address of a Reticulum server you trust. Ask your community for one or use your own.',hostFields()+pair('setup','Connect','screen:'+(N.issue==='setup-unreachable'?N.issue:'server-choice')));
    const restore=page==='restore', replace=M.state.replaceIdentity, cancel=replace?'cancelReplace':'screen:onboarding';
    if(N.sub==='pass')return intro('lock','Backup password','Use the password you set when you created this backup.',stack(row('','key','MagHop identity.reticulumbackup','Encrypted identity'))+note('The preview uses a sample password. No file or password is read.')+pair('review','Unlock sample'));
    if(N.sub==='replace')return intro('alert','Replace this identity?','Replace …83ecabeb with …330900af. Your current chats, contacts and pending sends will be removed from this device.'+PadAlerts.linkNote(),
      note('Without a backup, you won’t be able to recover the current identity.',true)+foot(b('cancelReplace','Cancel','quiet')+b('accept','Replace identity','btn net-delete')));
    if(N.sub==='review'){
      if(restore)return intro('key','Restore this identity?','This backup includes your identity and 3 blocked contacts. Your chats and public name are separate.',
        stack(row('','user','LXMF address','','…330900af')+row('','clock','Backup date','','Dec 12, 2026 at 11:09'))+foot(b('screen:onboarding','Cancel','quiet')+action('accept','Restore identity')));
      if(replace)return win('Replace identity',head('Current LXMF address')+pretty('beee2e9c5c91c097b3d2a9e283ecabeb')+head('Incoming LXMF address')+pretty(address)+note('Replacing your identity removes your local chats, contacts and pending sends. Back up your identity first if you need it again.',true)+foot(b('backup','Back up first')+b('cancelReplace','Cancel','quiet')+b('replace','Replace identity…','quiet net-danger')));
      return intro('key','Use this identity?','Check that this LXMF address matches the one in your other app. Only the identity will be copied to this device.',pretty(address)+pair('accept','Import identity'));
    }
    if(restore)return intro('download','Restore from backup','Open an encrypted MagHop identity backup. You’ll need the password you set when you saved it.',stack(row('pass','folder','Choose file…','MagHop identity · .reticulumbackup'))+hint('This preview uses a sample backup.')+foot(back(cancel)));
    return intro('key','Import identity','Use an existing identity from another app on the Reticulum network.',stack(row('review','folder','Choose key file','Another Reticulum app or Python RNS')+row('review','copy','Paste private key'))+note('This key isn’t encrypted. Anyone with a copy can use your identity. Only import a key you control.',true)+hint('This preview uses a sample key and never reads your clipboard.')+foot(back(cancel)));
  }
  function status(s){
    const val=ready()?s.status:'Disconnected';
    return '<span class="'+(val==='Connected'?'net-success':val==='Waiting to retry'?'net-warn':'net-muted')+'"><span class="net-dot"></span>'+val+'</span>';
  }
  const canRemoveServer=()=>N.servers.length>1||N.servers.length===1&&hasSavedRadio();
  function confirmRemoval(radio){
    const last=N.servers.length===1;
    const title=radio?'Remove radio?':last?'Remove last server?':'Remove server?';
    let body;
    if(radio){
      body=N.servers.length?'MagHop will stop using '+e(N.radio.name)+'. Your chats and contacts stay on this device.':
        'MagHop will have no connection until you add a radio or a server. Your chats and contacts stay on this device.';
    }else{
      const name=e(current().label||current().host);
      const effect=N.radio?.status!=='ready'?'Your radio is disconnected. You’ll be offline until it reconnects or you add a server.':
        N.radio.listenOnly?'Your radio is set to listen only. You won’t be able to send messages.':'If it disconnects, you’ll be offline.';
      body=last?'Without '+name+', MagHop will rely on your radio. '+effect:
        'MagHop will stop using '+name+'. Your chats and contacts stay on this device.';
    }
    return win(title,'<p class="net-removal-copy">'+body+'</p>'+
      foot(b('cancelRemoval','Cancel','quiet')+b(radio?'confirmRadio':'confirmRemove','Remove','btn net-delete')),
      '','net-removal');
  }
  function serverDetail(){
    const s=current(),retry=ready()&&s.status==='Waiting to retry',on=ready()&&s.status==='Connected';
    return win('Server details',face('server',e(s.label),endpoint(s),status(s))+
      (retry?note('<b>The server keeps closing the connection.</b><br>Next attempt at 09:49.',true):'')+
      head('Network')+stack((retry?row('','contacts','Active peers','','—'):'')+row('','clock','Last announce received','',on&&WidePeers.size(s.peers)?'09:41':'None yet'))+
      (retry?'':WidePeers.rows(s.host+':'+s.port,on,!!s.peers))+
      (canRemoveServer()?'':hint('This is your only server. You can disconnect it, but you can’t remove it.'))+
      foot((canRemoveServer()?b('remove','Remove server…','link net-danger'):'')+b('edit','Edit server','quiet')+
      (on?b('toggle','Disconnect','quiet'):b('toggle',N.waiting?'Connecting…':retry?'Retry now':'Connect','btn',N.waiting?'disabled':''))),b('overview','All servers'));
  }
  /** Preserve selection and live per-server timers by moving the same objects. */
  document.addEventListener('server-move',({detail:{from,to}})=>{
    const selected=current();
    N.servers.splice(to,0,...N.servers.splice(from,1));
    N.selected=N.servers.indexOf(selected);
    M.render();
  });
  /** Keep drag targets on the rows that already open details. */
  function serverList(online){
    if(!N.servers.length)return '<div class="net-empty-servers"><strong>No servers saved</strong>'+
      hint('Add a TCP server to connect over the internet or a local network.')+b('add','Add server','btn')+'</div>';
    const attrs=k=>N.servers.length>1?ServerOrder.attrs(k):'';
    const rows=N.servers.map((s,k)=>row('server-'+k,'server',e(s.label),
      endpoint(s)+(online&&s.status==='Connected'?' · '+WidePeers.size(s.peers)+' active peers':''),status(s),attrs(k))).join('');
    const demo=N.page==='server-order'&&N.servers.length>1?' sort-demo':'';
    return '<div class="net-stack'+demo+'">'+rows+row('add','plus','Add server')+'</div>'+ServerOrder.live;
  }
  // Combined Connection keeps radio readiness separate from individual TCP sessions.
  const R=window.ConnectionRadio;
  const combined=()=>R.screens.includes(N.page);
  const tcpOnline=()=>N.servers.some(s=>s.status==='Connected');
  const updateRoutes=()=>{M.state.connected=tcpOnline()||N.radio?.status==='ready'};
  const demoServers=N.servers.map(s=>({...s}));
  function previewRadio(id){
    if(R.screens.includes(id)){
      N.radio=R.create(id);
      N.servers=demoServers.map(s=>N.radio.radioOnly?{...s,status:'Disconnected'}:{...s});
      N.page='';N.selected=0;
      updateRoutes();
    }else if(N.radio&&(['connection','server-order','retry'].includes(id)||WidePeers.isSample(id))){
      // Dedicated TCP boards keep their original servers, filters and availability.
      N.radio=null;N.servers=demoServers.map(s=>({...s}));N.selected=0;
    }
  }
  function connectionPage(){
    if(N.issue&&N.inChats)return N.issue;
    if(!supportsRadio)return 'connection';
    N.radio??=R.create(ready()?'connection-radio':'radio-add');
    if(N.radio.status==='none')return 'radio-add';
    if(N.radio.status==='disconnected')return 'radio-down';
    return tcpOnline()?'connection-radio':'radio-only';
  }
  function radioRow(){
    const r=N.radio,add=r.status==='none',down=r.status==='disconnected',busy=r.status==='connecting';
    const title=add?'Add radio':r.name;
    const sub=add?'RNode via Bluetooth LE':down?'Bluetooth LE · Disconnected':'Bluetooth LE · SF'+r.sf;
    const value=add?'':down?'<span class="net-reconnect">Reconnect</span>':busy?R.attempt(r)+'…':status({status:R.label(r.status)});
    const end=down||busy?'':'<span class="net-tip">'+i('chevron',13)+'</span>';
    return b(down?'reconnectRadio':'radio',
      '<span class="net-leading">'+R.icon+'</span><span class="net-meta"><strong>'+title+'</strong><small>'+sub+'</small></span>'+
      '<span class="net-aside" aria-live="polite">'+value+'</span>'+end,'row',busy?'disabled aria-busy="true"':'');
  }
  function radioSettings(){
    const add=N.radio.status==='none',draft=N.radioDraft;
    const profiles=Object.keys(R.profiles).concat('Custom');
    const option=(key,label,value)=>'<option value="'+key+'"'+(key===value?' selected':'')+'>'+label+'</option>';
    const profile=profiles.map(name=>option(name,R.profileLabel(name,draft.sf),draft.profile)).join('');
    const factors=[5,6,7,8,9,10,11,12].map(k=>option(k,'SF'+k,draft.sf)).join('');
    return win(add?'Add radio':'Radio settings',
      head(add?'Nearby radio':'Radio')+stack(row('','bluetooth',N.radio.name,'Bluetooth LE',add?'Nearby':status({status:'Connected'})))+
      '<label class="net-field">LoRa profile<select data-net="radioProfile">'+profile+'</select></label>'+
      '<label class="net-field"'+(draft.profile==='Custom'?'':' hidden')+'>Spreading factor<select data-net="radioSF">'+factors+'</select></label>'+
      hint('Use the same LoRa settings as the people you want to reach.')+
      (add?'':b('removeRadio','Remove radio…','link net-danger'))+
      foot((add?'':b('dropRadio','Disconnect radio','quiet'))+action('saveRadio',add?'Connect':'Save')),
      '','net-radio-settings',b('back','Cancel'));
  }
  function reconnectRadio(){
    const radio=N.radio;
    radio.status='connecting';show('');
    setTimeout(()=>{
      if(N.radio!==radio)return;
      radio.status='ready';radio.dropped=false;updateRoutes();M.render();M.toast('Radio connected.');
    },900);
  }
  const canAnnounce=()=>ready()&&(!combined()||tcpOnline()||N.radio.status==='ready'&&!N.radio.listenOnly);
  function connectionActions(){
    const detail=canAnnounce()?'Broadcast your address and public name.':'Connect to announce.';
    const command=b('announce',R.icon+'<span class="net-meta"><strong>Announce now</strong><small>'+detail+'</small></span>',
      'row',!canAnnounce()||N.announcing?'disabled':'');
    return '<details class="net-connection-actions"><summary aria-label="More connection actions">'+i('more',24)+'</summary>'+command+'</details>';
  }
  document.addEventListener('pointerdown',event=>{
    const menu=document.querySelector('.net-connection-actions[open]');
    if(menu&&!menu.contains(event.target))menu.open=false;
  });
  function radioOverview(){
    if(N.sub==='radio')return radioSettings();
    const noServers=!N.servers.length;
    if(N.sub==='servers')return win('TCP servers',serverList(tcpOnline())+
      (N.servers.length?foot(b('all',tcpOnline()?'Disconnect all servers':'Connect all servers','quiet')):''),
      '',noServers?'net-no-servers':'',b('back','Back','link','aria-label="Back to Connection"'));
    const online=ready(),servers=N.servers.filter(s=>s.status==='Connected');
    const hasTCPPeers=servers.some(s=>s.peers);
    const count=servers.length?'<span class="net-success"><span class="net-dot"></span>'+servers.length+' connected</span>':status({status:'Disconnected'});
    const title=online?'Connected':radioAttempt(true)||'Disconnected';
    const summary=noServers?(radioAttempt()?'<span class="net-warn"><span class="net-dot"></span>'+title+'</span>':status({status:title})):
      face('network',title,online?'Last announce · 09:39':'Connect to announce.',
      b('announce',N.announcing?'Announce requested.':'Announce now','quiet',!online||N.announcing?'disabled':''));
    // The sample RNode peer announced on this radio. Sending an announce leaves the received time alone.
    const peer=noServers&&N.radio.status==='ready'&&ActivePeers.samples.find(person=>person.addr===R.peer);
    const last=noServers?head('Last announce')+stack(row('','clock','Last announce received',peer?peer.heard+' min ago':'None yet')):'';
    return win('Connection',summary+
      stack((!N.servers.length&&!hasSavedRadio()?row('add','plus','Add server'):
        row('servers','server','TCP servers',N.servers.length?N.servers.length+' saved':'None saved',N.servers.length?count:''))+radioRow())+
      stack(row('screen:'+relayPage(),'message','Offline delivery','',relayMode()))+
      WidePeers.rows('connection',online,hasTCPPeers,N.radio.status==='ready')+last+
      stack(row('screen:activity','log','Activity log',N.log.length?'2 warnings in the last hour':'')),
      noServers?connectionActions():'',noServers?'net-routes net-no-servers':hasTCPPeers?'net-routes':'net-routes net-short',
      noServers?'':closeControl,noServers?foot(b('close','Open chats','btn')):'');
  }
  function radioBack(){
    const menu=document.querySelector('.net-connection-actions[open]');
    if(menu){menu.open=false;menu.querySelector('summary').focus();return true}
    if(!combined()||!N.sub)return false;
    show(({edit:'detail',remove:'detail',detail:'servers',add:'servers'})[N.sub]||'');
    return true;
  }

  function connection(){
    if(N.sub==='remove'||N.sub==='removeRadio')return confirmRemoval(N.sub==='removeRadio');
    if(['edit','add'].includes(N.sub))return win(N.sub==='edit'?'Edit server':'Add server',hostFields()+foot(b(N.sub==='edit'?'detail':'overview','Cancel','quiet')+action('saveHost',N.sub==='edit'?'Save':'Add server')));
    if(N.sub==='detail'||(N.page==='retry'&&!N.sub))return serverDetail();
    if(combined())return radioOverview();
    const online=ready(), servers=N.servers.filter(s=>online&&s.status==='Connected');
    const info=servers.length?(N.servers.length===1?'1 server connected':servers.length+' of '+N.servers.length+' servers connected'):'Connect to announce.';
    return win('Connection',face('network',online?'Connected':'Disconnected',info,b('announce',N.announcing?'Announce requested.':'Announce now','quiet',!online||N.announcing?'disabled':''))+
      head('Servers')+serverList(online)+
      WidePeers.rows('connection',online,servers.some(s=>s.peers))+
      head('Delivery and diagnostics')+stack(row('screen:'+relayPage(),'message','Offline delivery','',relayMode())+row('screen:activity','log','Activity log',N.log.length?'2 warnings in the last hour':''))+
      foot(b('all',online?(N.servers.length>1?'Disconnect all':'Disconnect'):'Connect','quiet')+b('close','Done','btn')));
  }
  const relayMode=()=>N.relayOff?'Off':N.relay?'Manual':'Automatic';
  const relayPage=()=>N.relayOff?'relay-off':'relay';
  // The fixture can model unavailability without changing the saved preference.
  const preferredAvailable=()=>!N.fallback&&M.state.magHopInboxAvailable!==false;
  /** Reset the example on gallery navigation only. In-app navigation keeps user choices. */
  function previewRelay(id){
    N.fallback=id==='relay-fallback';
    if(N.fallback||id==='relay'){
      N.relayOff=false;
      N.preferMagHop=true;
      N.relay=N.previous=N.next=null;
    }
  }
  const automaticRelay=()=>N.preferMagHop&&preferredAvailable()?magHopInbox:relays[0];
  const currentRelay=()=>N.relayOff?null:N.relay||automaticRelay();
  /** Disclose the exact propagation address without losing the selection controls. */
  function relaySummary(r){
    const route=ready()?r.route:'Disconnected';
    const summary=r.id.slice(0,4)+'…'+r.id.slice(-4)+(route?' · '+route:'');
    return '<details class="net-current-relay"><summary class="net-face">'+
      '<span class="net-badge">'+i('message',24)+'</span><span class="net-meta"><strong>'+e(r.name)+'</strong><small>'+summary+'</small></span>'+
      '<span class="net-disclosure">Details '+i('chevron',13)+'</span></summary>'+
      head('Propagation address')+'<code class="net-raw net-addr" dir="ltr">'+e(r.id)+'</code>'+b('copyRelay','Copy address')+
      stack(row('','clock','Last successful check','',r.checked||'None yet')+row('','message','Last deposit','',r.deposit||'None yet'))+'</details>';
  }
  /** Mark the saved delivery mode separately from any unconfirmed relay. */
  function relayOption(a,title,detail){
    const selected=relayMode()===title;
    return b(a,'<span class="net-mode-check">'+(selected?i('check',18):'')+'</span>'+
      '<span class="net-meta"><strong>'+title+'</strong><small>'+detail+'</small></span>'+
      (title==='Manual'?'<span class="net-tip">'+i('chevron',13)+'</span>':''),'row','aria-pressed="'+selected+'"');
  }
  /** Show the preferred-inbox switch only while Automatic is selected. */
  function inboxPreference(){
    const help=!N.preferMagHop?'MagHop can use any compatible relay.':preferredAvailable()?
      'Try MagHop inboxes first. If none are available, use another compatible relay.':
      'MagHop is using another relay for now. It will switch to the MagHop inbox when it’s available.';
    return stack(b('preferMagHop','<span class="net-meta"><strong>Prefer MagHop inboxes</strong><small id="net-inbox-hint">'+help+'</small></span>'+
      '<span class="net-inbox-switch" aria-hidden="true"></span>','row',
      'role="switch" aria-label="Prefer MagHop inboxes" aria-describedby="net-inbox-hint" aria-checked="'+N.preferMagHop+'"'));
  }
  function relay(){
    const r=currentRelay();
    if(['review','addressReview','auto'].includes(N.sub)){
      const d=N.next,auto=N.sub==='auto';
      const previous=!r||(auto?automaticRelay():d).id===r.id?'':head('Messages already stored here won’t move')+check('keep','Keep checking '+e(r.name)+' for 24 hours',N.keep)+hint('The previous operator can still see these checks.');
      return win('Offline delivery',face('message',auto?'Use Automatic?':e(d.name),auto?'MagHop will choose a relay and try alternatives.':'Check the complete propagation address.')+
        (auto?'':pretty(d.id)+stack(row('','clock','Last heard','',d.heard||'Not heard yet')+row('','network','Path','',d.route||'Unknown')+row('','message','Last deposit','',d.deposit||'None yet')+row('','info','Limit and stamp cost','',d.limit?d.limit+' · '+d.cost:'Unknown')))+
        previous+note('Relay operators can see when you check for messages and the timing and size of stored messages. Messages stay end-to-end encrypted.')+
        foot(b('relayBack','Cancel','quiet')+action('saveRelay',auto?'Use Automatic':'Use this relay')));
    }
    if(N.sub==='manual')return win('Enter relay address',input('manual','Propagation address',N.manual,'32 hexadecimal digits')+feedback+hint('Use a relay address, separate from a contact’s LXMF address.')+pair('manualReview','Review','relayBack'));
    if(N.page==='relay-manual')return win('Choose a relay',head('Heard on the network')+stack(relays.map((s,k)=>row('relay-'+k,'message',s.name+' · '+short(s.id),s.heard+' · '+s.route+' · '+s.limit+' · Stamp cost '+s.cost,s.id===r?.id?'Current':'')).join('')+row('manual','edit','Enter relay address'))+hint('Review the full address before choosing a relay.')+foot(back('relayBack')));
    const summary=r?relaySummary(r)+
      '<p class="net-paragraph">MagHop tries direct delivery first. A relay can hold encrypted messages while you or a contact are away.</p>':
      face('message','Direct delivery only','Direct messages still work. MagHop won’t check relays or store new messages on them.');
    return win('Offline delivery',summary+
      head('Relay selection')+'<div role="group" aria-label="Relay selection">'+stack(
        relayOption('off','Off','Use direct delivery only.')+
        relayOption('automatic','Automatic','Let MagHop choose a relay.')+
        relayOption('screen:relay-manual','Manual','Use only the relay you choose.'))+'</div>'+
      (relayMode()==='Automatic'?'<div class="net-inbox-preference">'+inboxPreference()+'</div>':'')+
      (N.previous&&N.previous.id!==r?.id?head('Previous relay')+stack(row('stopPrevious','clock',e(N.previous.name),'Checking until tomorrow at 09:42','Stop checking')):'')+
      note(r?'The operator can see when you check and the timing and size of stored messages. Your choice applies to this device.':'Messages already stored on relays stay there. This setting applies to this device.',false,'net-relay-info')+
      foot(b('screen:connection','Back to Connection','quiet')+b('close','Done','btn')));
  }
  /** Apply the same filters to arriving events and the retained log. */
  function matches(row){
    const term=N.query.trim().toLowerCase();
    const category=N.category==='All categories'||row[1]===N.category||(N.category==='Errors'&&row[2]==='Error');
    const text=[...row.slice(0,5),...row[4].matchAll(/[0-9a-f]{32}/g)].map(String);
    return category&&(!N.problems||row[2]!=='Info')&&(!N.contacts||row[7])&&text.some(v=>v.toLowerCase().includes(term)||(v.length===32&&short(v).includes(term)));
  }
  const reader=new WideActivityReader(N.log,matches,events);
  function logTable(){
    const rows=reader.rows;
    if(!rows.length)return '<div class="net-none">'+i('log',26)+(N.log.length?'No matching events'+b('reset','Clear filters'):'No events yet')+'</div>';
    let day='';
    return rows.map((ev,index)=>{
      const [time,category,level,summary,,,,,label='Today']=ev;
      const title=day===label?'':'<h3>'+label+'</h3>';
      day=label;
      const severity=level==='Info'?'net-muted':level==='Error'?'net-danger':'net-warn';
      return title+b('event-'+index,'<time>'+time+'</time><span>'+category+'</span><span class="'+severity+'">'+level+'</span><span>'+summary+(ev[6]?'<small>'+ev[6]+'</small>':'')+'</span>'+i('chevron',13),'logline','aria-label="'+[time,category,level,summary].join(', ')+'"');
    }).join('');
  }
  const dated=ev=>(ev[8]?'2026-12-17':'2026-12-18')+' '+ev[0];
  const raw=ev=>dated(ev)+'  '+ev[4];
  function safe(ev){
    return raw(ev).replaceAll('Maya Chen','Contact 1').replaceAll(maya,'[destination 1]').replaceAll('North relay','Relay 1').replaceAll(relays[0].id,'[destination 2]');
  }
  function share(){
    const first=N.log.at(-1),last=N.log[0];
    if(!last)return win('Activity log',face('log','No events yet','New activity will appear here.')+foot(b('screen:connection','Connection','quiet')));
    const date=dated(first)+' – '+dated(last)+' (UTC+01:00)';
    const review=N.log.find(ev=>ev[7])||N.log[0];
    return win(N.copy?'Copy all':'Share log',face(N.copy?'copy':'share',N.copy?'Copy all events':'MagHop-activity.txt',N.log.length+' events · '+date)+
      '<p class="net-paragraph">The log can include server addresses, contact and relay names, and network addresses. It never includes message text or keys.</p>'+
      (!N.log.every(matches)?note('Includes events hidden by your filters.',true):'')+
      head('Privacy')+stack(row('anon','shield','Anonymize','Replace names and network addresses. Server hosts, ports and times stay visible.',N.anon?'On '+i('check',13):'Off'))+
      head('Preview')+'<div class="net-raw">'+e((N.anon?safe:raw)(review))+'</div>'+hint('This preview exports a local sample. No data leaves this window automatically.')+
      foot(b('cancelShare','Cancel','quiet')+action('export',N.copy?'Copy all':'Save sample…')));
  }
  function activity(){
    if(N.page==='diagnostics'||N.sub==='share')return share();
    if(N.sub==='event'){
      const ev=reader.rows[N.event];
      const extra=ev[1]==='Connection'?'MagHop waits before retrying to avoid another quick disconnect. Next attempt at 09:49.':'MagHop couldn’t check for stored messages. Next check at 09:44.';
      const related={connection:'Connection',retry:'Server details',relay:'Offline delivery',contact:'Contact details'};
      return win('Event details',face('log',ev[3],dated(ev)+' · UTC+01:00')+
        stack(row('','','Category','',ev[1])+row('','','Severity','',ev[2]))+
        head('Original line')+'<div class="net-raw">'+e(raw(ev))+'</div>'+
        (ev[6]?note('<b>'+ev[6]+'</b> '+extra):'')+
        (ev[5]?head('Related item')+stack(row('screen:'+ev[5],ev[7]?'user':'network',related[ev[5]])):'')+
        foot(back()+action('copyOne','Copy')));
    }
    if(N.sub==='clear')return win('Clear activity log?',note('This will remove all events on this device, including events hidden by your filters. Your chats, contacts and server settings won’t change.',true)+foot(b('back','Cancel','quiet')+b('wipe','Clear log','btn net-delete')));
    const opts=['All categories','Connection','Announces','Paths','Messages','Inbox/relays','Links','Background','Errors'].map(k=>'<option '+(N.category===k?'selected':'')+'>'+k+'</option>').join('');
    const disabled=N.log.length?'':'disabled';
    return win('Activity log',
      '<div class="net-filters"><label class="net-find">'+i('search',15)+'<input type="search" aria-label="Search activity" data-net="query" placeholder="Search events" value="'+e(N.query)+'"></label>'+
      '<select aria-label="Category" data-net="category">'+opts+'</select>'+check('problems','Problems only',N.problems)+check('contacts','Contacts only',N.contacts)+'</div>'+
      reader.table(logTable)+
      hint('Only on this device. Keeps up to 5,000 events from the last 7 days. Older events are removed first.')+
      foot(b('clear','Clear log…','link net-danger',disabled)+b('copy','Copy all','quiet',disabled)+b('share',i('share',15)+'Share log…','btn',disabled)),b('screen:connection','Connection'),'net-wide');
  }
  function reset(){
    Object.assign(N,{query:'',category:'All categories',problems:false,contacts:false,offset:0,event:-1});
    reader.refresh();
  }
  function html(page){
    if(N.page!==page){
      const last=N.page;
      N.sub='';N.page=page;
      if(page==='relay-off'){
        N.relayOff=true;
        N.relay=N.previous=N.next=null;
      }
      if(WidePeers.isSample(page)){N.selected=0;N.sub=WidePeers.isServer(page)?'detail':''}
      if(page==='retry'){N.selected=Math.max(0,N.servers.findIndex(row=>row.status==='Waiting to retry'))}
      if(page!=='import')M.state.replaceIdentity=false;
      if(page==='diagnostics'){N.anon=true;N.copy=false}
      // Back keeps the choice and any typed custom address for this setup flow only.
      const setupSteps=[...setupFailures,'onboarding','onboarding-restored','onboarding-imported','server-choice','setup'];
      if(WideStatus.nameStep(page))N.nameStep=page;
      if(setupSteps.includes(page)&&!setupSteps.includes(last)){
        N.serverChoice='prometheus';N.host='';N.port='4242';N.serverName='';
      }
      if(page==='server-choice'&&returnedDraft&&canChooseRadio()){
        Object.assign(N,returnedDraft,{serverChoice:'radio'});returnedDraft=null;
      }
      if(page==='setup')N.serverChoice='custom';
    }
    if(WidePeers.isSample(page)||combined())return connection();
    switch(page){
      case 'server-order':
      case 'connection':case 'retry':return connection();
      case 'activity':case 'diagnostics':return activity();
      case 'relay':case 'relay-fallback':case 'relay-off':case 'relay-manual':return relay();
      default:return onboarding(page);
    }
  }
  function read(el){
    const key=el.dataset.net;
    if(key==='radioProfile'||key==='radioSF'){
      const d=N.radioDraft;
      if(key==='radioProfile'){d.profile=el.value;d.sf=R.profiles[d.profile]??d.sf}
      else d.sf=Number(el.value);
      el.closest('.net-window').querySelector('[data-net="radioSF"]').closest('label').hidden=d.profile!=='Custom';
      el.closest('.net-window').querySelector('[data-net="radioSF"]').value=d.sf;
      el.closest('.net-window').querySelector('option[value="Custom"]').textContent=R.profileLabel('Custom',d.sf);
      return;
    }
    if(key==='serverChoice'){
      if(el.checked){
        N.serverChoice=el.value;
        const panel=el.closest('.net-window'),guidance=panel.querySelector('#net-radio-hint');
        panel.querySelector('[data-net-default]').textContent=choiceAction();
        if(guidance)guidance.hidden=N.serverChoice!=='radio';
      }
      return;
    }
    if(!key||!['host','port','serverName','name','manual','query','category','problems','contacts','keep'].includes(key))return;
    N[key]=el.type==='checkbox'?el.checked:el.value;
    if(el.getAttribute('aria-invalid')){
      el.removeAttribute('aria-invalid');
      const feedback=document.querySelector('.net-feedback');
      if(feedback)feedback.textContent='';
    }
    if(['host','port','serverName'].includes(key)){
      const issue=serverError();
      const form=el.closest('.net-window');
      form.querySelector('[data-net-default]').disabled=!!issue;
      form.querySelector('.net-local').hidden=!privateIP(N.host.trim());
      form.querySelector('.net-feedback').textContent=issue&&(N.host.trim()||key===issue.key)?issue.text:'';
      form.querySelectorAll('.net-fields input').forEach(field=>field.setAttribute('aria-invalid',String(issue?.key===field.dataset.net && !!field.value.trim())));
    }
    const table=document.querySelector('.net-events');
    if(table){
      refreshLog(table);
    }
  }
  /** A search or a deliberate jump starts from the newest retained match. */
  function refreshLog(table){
    N.offset=0;N.event=-1;
    reader.refresh();
    table.innerHTML=logTable();
    table.nextElementSibling.replaceChildren();
    table.scrollTop=0;
  }
  function discard(){
    M.state.replaceIdentity=false;
    N.sub='';
    N.page='';
  }
  function show(sub){
    const previous=N.sub;
    N.sub=sub;
    M.render();
    if(combined()&&!sub&&previous){
      const target=previous==='servers'?'servers':N.radio.status==='disconnected'?'reconnectRadio':'radio';
      document.querySelector('[data-act="net:'+target+'"]')?.focus({preventScroll:true});
    }
    if(!sub&&N.page==='activity'){
      const feed=document.querySelector('.net-events');
      if(feed)feed.scrollTop=N.offset;
      if(N.event>=0)document.querySelector('[data-act="net:event-'+N.event+'"]')?.focus({preventScroll:true});
    }
  }
  function err(text,key){
    const target=document.querySelector('.net-feedback');
    if(target)target.textContent=text;
    const el=document.querySelector('[data-net="'+key+'"]');
    if(el){el.setAttribute('aria-invalid','true');el.focus()}
  }
  const privateIP=s=>/^(?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.|169\.254\.|fe80:|f[cd][0-9a-f]{2}:)|\.local\.?$/i.test(s);
  /** Return the first invalid field without mutating the draft during editing. */
  function serverError(){
    const host=N.host.trim(),port=N.port.trim();
    if(!host||host.length>253||!/^([\w.-]+|[0-9a-f:]+)$/i.test(host)||/^\d+\.\d+\.\d+\.\d+$/.test(host)&&host.split('.').some(s=>+s>255)){
      return {key:'host',text:'Enter a host name or IP address without a port.'};
    }
    if(!/^\d{1,5}$/.test(port)||Number(port)<1||Number(port)>65535){
      return {key:'port',text:'Enter a port from 1 to 65535.'};
    }
    if([...names.segment(N.serverName.trim())].length>64)return {key:'serverName',text:'The name is too long.'};
    if(N.page!=='setup'&&N.servers.some((s,k)=>s.host.toLowerCase()===host.toLowerCase()&&Number(s.port)===Number(port)&&!(N.sub==='edit'&&N.selected===k))){
      return {key:'host',text:'That server is already saved.'};
    }
    return null;
  }
  /** Commit the visible fields only after the user explicitly connects or saves. */
  function hostOK(){
    const issue=serverError();
    if(issue){err(issue.text,issue.key);return false}
    N.host=N.host.trim();N.port=String(Number(N.port));N.serverName=N.serverName.trim();
    return true;
  }
  function join(server){
    if(N.issue&&N.inChats){
      // Repair only the failed entry. Keep later additions, radio state and notification choices.
      const saved=N.servers.find(s=>s.host===server.host&&s.port===server.port)||N.issueServer;
      Object.assign(saved,server,{label:server.label||server.host,status:'Connected'});
      if(!N.servers.includes(saved))N.servers.push(saved);
      N.issue='';N.inChats=false;M.state.connected=true;
      M.go('empty');return;
    }
    N.issue='';
    M.state.connected=true;N.radio=R.create('radio-add');
    N.servers=[{...server,label:server.label||server.host,peers:0,status:'Connected'}];
    N.selected=0;
    PadAlerts.finishSetup();
  }
  /** Preserve every saved endpoint and its order on explicit confirmation in Notifications. */
  function addMagHopServer(){
    if(!N.servers.some(s=>s.host.toLowerCase()===prometheus.host && s.port===prometheus.port)){
      N.servers.push({...prometheus,status:'Connected',peers:0});
      updateRoutes();
    }
  }
  function copy(text){
    if(!navigator.clipboard?.writeText){M.toast('Copy is unavailable in this preview.');return}
    navigator.clipboard.writeText(text).then(()=>M.toast('Copied.')).catch(()=>M.toast('Couldn’t copy the log.'));
  }
  function exportLog(){
    const lines=['MagHop 1.0 (1) · '+(window.MagHopPresentation?.platform||'iPadOS 26')+' · Sample activity',dated(N.log.at(-1))+' – '+dated(N.log[0])+' (UTC+01:00)','',...N.log.slice().reverse().map(N.anon?safe:raw)].join('\n');
    if(N.copy)copy(lines);
    else{
      const link=document.createElement('a');
      link.href=URL.createObjectURL(new Blob([lines],{type:'text/plain;charset=utf-8'}));
      link.download='MagHop-activity.txt';link.click();
      setTimeout(()=>URL.revokeObjectURL(link.href),1000);
    }
  }

  function click(a,button){
    if(a.startsWith('event-')){
      N.event=Number(a.slice(6));N.offset=document.querySelector('.net-events').scrollTop;show('event');return;
    }
    if(a.startsWith('server-')){N.selected=Number(a.slice(7));show('detail');return}
    if(a.startsWith('relay-')){N.next=relays[Number(a.slice(6))];N.keep=true;show('review');return}
    switch(a){
      case 'name':
        if(!N.name.trim()){err('Enter a public name to continue.','name');return}
        WideStatus.setup(N.nameStep);
        M.state.name=N.name.trim();
        retainedConnection();return;
      case 'localSettings':show('settings');return;
      case 'editSetup':M.go('setup');return;
      case 'retrySetup':join(N.issueServer);return;
      case 'openDisconnected':
        M.state.connected=false;N.inChats=true;
        Object.assign(N.issueServer,{peers:0,status:'Disconnected'});
        N.servers=[N.issueServer];N.selected=0;
        M.go('empty');document.querySelector('.byline')?.focus({preventScroll:true});return;
      case 'chooseServer':
        if(N.serverChoice==='radio')chooseRadio();
        else if(N.serverChoice==='custom')M.go('setup');
        else join(prometheus);
        return;
      case 'setup':
        if(hostOK())join({label:N.serverName,host:N.host,port:N.port});
        return;
      case 'back':show('');return;
      case 'accept':{
        if(M.state.replaceIdentity)keepRoutes();
        if(M.state.replaceIdentity)PadAlerts.changeIdentity(true);
        const id=N.page==='import'?'onboarding-imported':'onboarding-restored';
        N.name='';discard();M.go(id);return;
      }
      case 'backup':case 'cancelReplace':discard();M.go(a==='backup'?'backup':'identity');return;
      case 'overview':if(N.page==='retry')M.go('connection');else show(combined()?'servers':'');return;
      case 'servers':show('servers');return;
      case 'radio':N.radioDraft={profile:N.radio.profile,sf:N.radio.sf};show('radio');return;
      case 'saveRadio':
        Object.assign(N.radio,N.radioDraft);
        if(N.radio.status==='none')reconnectRadio();else show('');
        return;
      case 'remove':case 'removeRadio':
        if(a==='remove'?!canRemoveServer():!hasSavedRadio())return;
        show(a);document.querySelector('[data-act="net:cancelRemoval"]')?.focus();return;
      case 'cancelRemoval':{
        const radio=N.sub==='removeRadio';
        show(radio?'radio':'detail');
        document.querySelector(radio?'[data-act="net:removeRadio"]':'[data-act="net:remove"]')?.focus();return;
      }
      case 'confirmRadio':
        N.radio=ConnectionRadio.create('radio-add');
        updateRoutes();
        show('');return;
      case 'dropRadio':
        N.radio.status='disconnected';updateRoutes();show('');return;
      case 'reconnectRadio':reconnectRadio();return;
      case 'announce':{
        if(!canAnnounce()||N.announcing)return;
        const menu=button?.closest('.net-connection-actions');
        N.announcing=true;
        if(menu){menu.open=false;button.disabled=true;menu.querySelector('summary').focus()}
        else M.render();
        M.toast('Announce requested.');
        setTimeout(()=>{
          N.announcing=false;
          const control=document.querySelector('[data-act="net:announce"]');
          if(control?.closest('.net-connection-actions'))control.disabled=!canAnnounce();
          else if(control)M.render();
        },1750);
        return;
      }
      case 'all':{
        const disconnect=combined()?tcpOnline():ready();
        N.servers.forEach(s=>s.status=disconnect?'Disconnected':'Connected');
        updateRoutes();M.render();return;
      }
      case 'toggle':{
        if(N.waiting)return;
        const s=current();
        if(ready()&&s.status==='Connected'){
          s.status='Disconnected';updateRoutes();M.render();
        }else{
          N.waiting=true;M.render();
          setTimeout(()=>{
            if(!N.servers.includes(s)){N.waiting=false;return}
            N.waiting=false;s.status='Connected';M.state.connected=true;
            if(document.querySelector('.net-window'))M.render();
            M.toast('Server connected.');
          },800);
        }
        return;
      }
      case 'edit':case 'add':
        N.serverName=a==='edit'&&current().label!==current().host?current().label:'';
        N.host=a==='edit'?current().host:'';N.port=a==='edit'?current().port:'4242';show(a);return;
      case 'saveHost':{
        if(!hostOK())return;
        const s={host:N.host,port:N.port,peers:0,label:N.serverName||N.host,status:'Disconnected'};
        if(N.sub==='edit')N.servers[N.selected]=s;
        else{N.servers.push(s);N.selected=N.servers.length-1}
        updateRoutes();
        show('detail');return;
      }
      case 'confirmRemove':
        if(!canRemoveServer())return;
        N.servers.splice(N.selected,1);
        N.selected=0;updateRoutes();if(!combined())M.go('connection');show(combined()?'servers':'');return;
      case 'relayBack':
        if(N.sub){show(N.sub==='addressReview'?'manual':'');return}
        M.go(N.page==='relay-manual'?relayPage():'connection');return;
      case 'copyRelay':{
        const address=currentRelay()?.id;
        if(!address)return;
        if(!navigator.clipboard?.writeText){M.toast('Copy is unavailable in this preview.');return}
        navigator.clipboard.writeText(address).then(()=>M.toast('Address copied.')).catch(()=>M.toast('Couldn’t copy the address.'));
        return;
      }
      case 'off':
        if(!N.relayOff)M.go('relay-off');
        return;
      case 'preferMagHop':
        if(relayMode()==='Automatic'){
          N.preferMagHop=!N.preferMagHop;
          if(N.previous?.id===currentRelay().id)N.previous=null;
          M.render();
        }
        return;
      case 'automatic':
        if(N.relayOff){N.relayOff=false;M.go('relay');return}
        if(!N.relay)return;
        N.next=null;N.keep=true;show('auto');return;
      case 'manualReview':{
        const id=N.manual.trim().toLowerCase();
        if(!/^[a-f0-9]{32}$/.test(id)){err('Enter all 32 hexadecimal digits.','manual');return}
        if([maya,address,'beee2e9c5c91c097b3d2a9e283ecabeb'].includes(id)){err('That’s a contact address. Enter a relay address.','manual');return}
        N.next=[magHopInbox,...relays].find(s=>s.id===id)||{name:'Unnamed relay',id};N.keep=true;show('addressReview');return;
      }
      case 'saveRelay':{
        const old=currentRelay(),next=N.next||automaticRelay();
        if(old?.id!==next.id)N.previous=N.keep?old:null;
        N.relayOff=false;N.relay=N.next;N.sub='';
        M.go('relay');M.toast('Offline delivery updated.');return;
      }
      case 'stopPrevious':N.previous=null;M.render();return;
      case 'latest':{
        const table=document.querySelector('.net-events');
        refreshLog(table);
        table.querySelector('.net-logline')?.focus({preventScroll:true});
        return;
      }
      case 'reset':reset();show('');return;
      case 'copyOne':copy(raw(reader.rows[N.event]));return;
      case 'wipe':N.log.length=0;reset();show('');M.toast('Activity log cleared.');return;
      case 'copy':case 'share':N.anon=true;N.copy=a==='copy';show('share');return;
      case 'anon':N.anon=!N.anon;M.render();return;
      case 'cancelShare':if(N.page==='diagnostics')M.go('activity');else show('');return;
      case 'export':exportLog();if(N.page==='diagnostics')M.go('activity');else show('');return;
      default:show(a);
    }
  }
  document.addEventListener('keydown',event=>{
    if(event.key==='Enter'&&event.target.closest('.net-removal .net-delete')){event.preventDefault();return}
    if(event.key!=='Enter'||event.isComposing||event.defaultPrevented||!event.target.closest('.net-window input[data-net]'))return;
    const button=document.querySelector('.net-window [data-net-default]');
    if(button){event.preventDefault();button.click()}
  });
  window.network={html,click,radioAttempt,keepRoutes,previewSetup,addMagHopServer,input:read,discard,previewRadio,radioBack,connectionPage,previewRelay,currentRelay,relayEnabled:()=>!N.relayOff};
})();
