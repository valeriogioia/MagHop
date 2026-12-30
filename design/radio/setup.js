/* Connection examples. The radio, permission, and transfer states are all simulated. */
(() => {
  'use strict';
  const {start,$,el,device,mac,wide,icon,escape,btn,traffic,status}=RadioReference;
  const scenes={
    connection:['Connection','Open Add radio. TCP connections stay active throughout setup.'],
    choose:['Add radio','Choose how this device reaches the RNode. LoRa carries messages in both cases.'],
    wifi:['Wi-Fi details','Use the address and port shown by your radio. Use example fills sample values locally.'],
    connected:['Connected via Wi-Fi','Open the radio to inspect its transport and change the LoRa profile.'],
    error:['Radio unavailable','Retry just the radio or edit its address. No TCP server is disconnected.'],
    bluetooth:['Connected via Bluetooth LE','Bluetooth remains a separate choice. The SF value follows the active profile.']
  };
  const names={wifi:'Wi-Fi',bt:'Bluetooth LE'};
  const demo={host:'192.168.1.50',port:'7633'};
  let view, saved, host, port, err, profile, connected, timer, announce, endpoint;
  const group=html=>'<div class="group">'+html+'</div>';
  const header=name=>'<h1 tabindex="-1">'+name+'</h1>';
  const profiles=ConnectionRadio.profiles;
  const linked=()=>connected||saved;
  const radioGlyph=()=>saved||'radio';
  const sf=()=>profiles[profile];
  const kind=()=>saved?names[saved]+' · SF'+sf():'Bluetooth LE or Wi-Fi';

  function load(scene){
    clearTimeout(timer);
    saved=scene==='connected'?'wifi':scene==='bluetooth'?'bt':null;
    connected=true;err='';profile='Medium Fast';
    host=scene==='error'||saved==='wifi'?demo.host:'';
    port=demo.port;endpoint={...demo};
    if(scene==='error')err='Can’t reach the radio. Check its address and port.';
    announce='09:39';view=scene;
    paint();
  }

  /** Passive context stays readable around the interactive route rows. */
  function row(glyph,title,sub='',right='',action=''){
    const label=icon(glyph,mac()?17:21)+'<span>'+title+(sub?'<small>'+sub+'</small>':'')+'</span>'+right+(action?icon('right',14):'');
    return action?btn(action,label,'line'):'<div class="line">'+label+'</div>';
  }
  const state=(text,ok=true)=>'<small class="state '+(ok?'good':'')+'">'+text+'</small>';
  const caption=(title,extra='')=>'<h3>'+title+'<span>'+extra+'</span></h3>';

  function overview(){
    const servers=row('server','TCP servers','2 saved',state(connected?'1 connected':'Disconnected',connected),'servers');
    const radio=row(radioGlyph(),saved?'RNode Alba':'Add radio',kind(),saved?state('Connected'):'',saved?'detail':'choose');
    const details=btn('announce','Announce now','outline',linked()?'':'disabled');
    const summary=wide()?`<div class="summary"><i>${icon('network',24)}</i><div><h2>${linked()?'Connected':'Disconnected'}</h2><small>${mac()?(connected?'1':'0')+' of 2 TCP servers connected':'Last announce · '+announce}</small></div>${details}</div>`:
      '<div class="summary">'+state(linked()?'Connected':'Disconnected',!!linked())+'</div>';
    const routes=mac()?caption('TCP servers')+serverRows()+caption('Radio')+group(radio):group(servers+radio);
    const relay=row('chat','Offline delivery','', '<small>Automatic</small>');
    const peers=`<label class="mh-field">${icon('search',16)}<input type="search" aria-label="Search active peers" placeholder="Name or address"></label>
      ${caption('Active peers · '+(connected?3:saved?1:0),'Last 30 min')}<div class="group peers"></div>`;
    return summary+routes+(mac()?'':group(relay))+peers+(wide()?group((mac()?relay:'')+row('clock','Activity log','2 warnings in the last hour')):'');
  }

  function serverRows(){
    return group(row('server','North station','relay.north.example:4242',state(connected?'Connected':'Disconnected',connected),'tcp')+
      row('server','Community hub','hub.community.example:4242',state('Waiting to retry',false)));
  }

  /** Use the same address-based note and search rules as the full Connection list. */
  function peerRows(term=''){
    const people=[...ActivePeers.samples.slice(0,2),{name:'Kai Nakamura',addr:'b21600c2380982ae61f18882d54f3b26',heard:18}].slice(0,connected?3:saved?1:0);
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
      case 'detail':return group(row(saved,'RNode Alba',kind(),state('Connected')))+
        (saved==='wifi'?group(row('wifi',escape(endpoint.host),'Port '+escape(endpoint.port),'','wifi')):'')+
        group('<label>LoRa profile<select id="profile">'+Object.keys(profiles).map(p=>'<option value="'+p+'" '+(profile===p?'selected':'')+'>'+ConnectionRadio.profileLabel(p)+'</option>').join('')+'</select></label>')+
        '<a class="link" href="../MagHop-iOS.html?screen=settings#library">All radio settings ↗</a>'+btn('choose','Change connection method','link');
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
    $('#sample').disabled=!['wifi','error'].includes(view);
    if(focus)($('[name="'+focus+'"]')||$('[data-act="'+focus+'"]')||el.querySelector('h1'))?.focus({preventScroll:true});
  }
  const home=()=>saved==='bt'?'bluetooth':saved?'connected':'connection';
  function go(key,focus='title'){
    clearTimeout(timer);
    view=key;err=key==='error'?'Can’t reach the radio. Check its address and port.':'';
    paint(focus);
  }
  function back(){
    if(view==='wifi'||view==='busy'||view==='error'||view==='scan')return go('choose',view==='scan'?'scan':'wifi');
    if(view==='tcp'&&!mac())return go('servers','tcp');
    go(home(),saved?'detail':'choose');
  }
  el.addEventListener('keydown',e=>{if(e.key==='Escape')back()});
  el.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.act;
    if(!action)return;
    switch(action){
      case 'back':return back();
      case 'announce':announce='09:42';paint(action);$('.announce').textContent='Announce sent';return;
      case 'tcpToggle':connected=!connected;return go(home(),mac()?'tcp':'servers');
      case 'wifi':if(view==='detail'){host=endpoint.host;port=endpoint.port}return go('wifi');
      case 'pair':saved='bt';return go(home(),'detail');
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
    if(e.target.id==='profile'){profile=e.target.value;paint();$('#profile').focus()}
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
    timer=setTimeout(()=>{if(host.endsWith('.invalid'))return go('error','host');endpoint={host,port};saved='wifi';go(home(),'detail');$('.announce').textContent='RNode Alba connected.'},450);
  });
  function sample(){host=demo.host;port=demo.port;go('wifi','host')}
  const gallery=start({scenes,initial:'connection',load,paint,sample});
  load(gallery.scene);
})();
