/* Connection · simulated interfaces. No Bluetooth access or network traffic. */
(() => {
  const D=Duo,R=ConnectionRadio,{icon}=D;
  const sheet=document.querySelector('#duo-sheet');
  const maya=ActivePeers.samples.find(p=>p.id==='saved');
  const servers=[
    {name:'Prometheus One',host:'1.maghop.app:4242',peers:ActivePeers.samples.map(p=>p.addr)},
    {name:'Lake Station',host:'lake.example:4242',peers:[maya.addr]},
    {name:'Field Hub',host:'hub.example:4242',peers:[]}
  ];
  let radio,connected,timer;
  function reset(id){
    clearTimeout(timer);
    radio=R.create(id);
    connected=new Set(radio.radioOnly?[]:servers.slice(0,2));
  }
  reset('connection-radio');

  function scene(pose){
    if(pose!=='Cover')return 'radio-'+pose.toLowerCase();
    if(!connected.size)return 'radio-only';
    return radio.status==='none'?'radio-add':radio.status==='ready'?'connection-radio':'radio-down';
  }
  function scope(peers,page){
    const routes=page==='server'?[servers[0]]:[...connected];
    const addresses=new Set(routes.flatMap(server=>server.peers));
    if(page!=='server'&&radio.status==='ready')addresses.add(R.peer);
    return peers.filter(p=>addresses.has(p.addr));
  }
  const state=(text,up)=>`<span class="dr-state${up?' dr-ready':''}">${text}</span>`;
  const row=(action,symbol,title,detail,status='',disclose=true,disabled=false)=>
    `<button type="button" class="dr-row" data-peer-action="${action}" ${disabled?'disabled':''}>
      ${symbol}<span class="dp-who"><b>${title}</b><small>${detail}</small></span>${status}${disclose?icon('right',17):''}</button>`;

  function radioRow(){
    const {name,sf,status}=radio;
    return status==='none'?row('radio',R.icon,'Add radio','RNode via Bluetooth LE'):
      status==='ready'?row('radio',R.icon,name,'Bluetooth LE · SF'+sf,state(R.label(status),true)):
      status==='connecting'?row('radio',R.icon,name,'Bluetooth LE',state(R.attempt(radio)+'…',false),false,true):
      row('radio',R.icon,name,'Bluetooth LE · Disconnected','<span class="dr-retry">Reconnect</span>',false);
  }
  function summary(header){
    const count=connected.size;
    const tcp=row('tcp',icon('network'),'TCP servers',servers.length+' saved',state(count?count+' connected':'Disconnected',count));
    return `<div class="dr-summary">${header}
      <div class="dp-card">${tcp}${radioRow()}</div>
      <h2>Messaging</h2>
      <div class="dp-card">${row('relay',icon('chat'),'Offline delivery','Automatic · MagHop inbox')}</div>
      <p class="dr-last">${icon('clock',16)}Last announce received <span>4 min ago</span></p>
    </div>`;
  }

  function open(action,showPeers,sync,redraw){
    const item=(key,content)=>`<button type="button" data-route="${key}">${content}</button>`;
    const info=(title,detail)=>`<span class="dp-who"><b>${title}</b><small>${detail}</small></span>`;
    const focus='[data-peer-action="'+action+'"]';
    const finish=text=>{D.dismiss(false);redraw(focus);D.toast(text)};
    const connect=()=>{
      D.dismiss(false);
      radio.status='connecting';
      redraw();
      timer=setTimeout(()=>{
        radio.status='ready';
        if(!D.peers.visible()||!D.view().radio)return;
        const current=document.activeElement;
        if(current===document.body)redraw(focus);
        else {
          // A delayed callback must not steal focus from a sheet, search or peer action.
          const stale=document.querySelector('.dr-row[data-peer-action=radio]:disabled');
          if(stale)stale.outerHTML=radioRow();
        }
        D.toast(radio.name+' connected');
      },1000);
    };
    function menu(title,body,choose){
      D.present(title,'<div class="dr-sheet">'+body+'</div>');
      sheet.onclick=e=>{
        const route=e.target.closest('[data-route]')?.dataset.route;
        if(route)choose(route);
      };
    }
    function settings(){
      const add=radio.status==='none';
      const options=[...Object.keys(R.profiles),'Custom'].map(p=>
        `<option value="${p}" ${p===radio.profile?'selected':''}>${R.profileLabel(p,radio.sf)}</option>`).join('');
      const factors=Array.from({length:8},(_,i)=>i+5).map(sf=>
        `<option value="${sf}" ${sf===radio.sf?'selected':''}>SF${sf}</option>`).join('');
      menu('Radio settings',
        `<p>${radio.name} · Bluetooth LE</p><label>LoRa profile<select name="profile">${options}</select></label>
        <label>Spreading factor<select name="factor">${factors}</select></label>`+
        item('save',add?'Connect radio':'Save'),()=>{
          radio.profile=profile.value;
          radio.sf=R.profiles[profile.value]??Number(factor.value);
          if(add)return connect();
          finish('Radio settings saved');
        });
      const profile=sheet.querySelector('[name=profile]'),factor=sheet.querySelector('[name=factor]');
      profile.onchange=()=>{factor.parentElement.hidden=profile.value!=='Custom'};
      factor.onchange=()=>{profile.selectedOptions[0].textContent=R.profileLabel('Custom',factor.value)};
      profile.onchange();
    }
    if(action==='radio'){
      if(radio.status==='none')return menu('Add radio','<p>Choose a nearby Bluetooth LE radio.</p>'+
        item('setup',R.icon+info(radio.name,'RNode · Nearby')+icon('right',18)),settings);
      if(radio.status==='disconnected')return connect();
      return settings();
    }
    if(action==='relay')return menu('Offline delivery',
      '<p>Automatic · MagHop inbox</p><p>When a contact is unreachable, MagHop can store encrypted messages on a relay.</p>'+
      item('sync',icon('refresh')+'Check for messages'),()=>{D.dismiss(false);sync()});
    menu('TCP servers',servers.map((server,index)=>item(index,info(server.name,server.host)+
      state(connected.has(server)?'Connected':'Disconnected',connected.has(server))+icon('right',16))).join(''),key=>{
      const server=servers[Number(key)],up=connected.has(server);
      const detail=up?(server===servers[0]?item('view',icon('contacts')+'Active peers'+icon('right',18)):
        '<p>Active peers · '+server.peers.length+'</p>'):item('connect',icon('network')+'Connect');
      menu(server.name,`<p>${server.host}</p><p>${up?'Connected':'Disconnected'}</p>`+detail,choice=>{
        if(choice==='view'){D.dismiss(false);showPeers();return}
        connected.add(server);
        finish(server.name+' connected');
      });
    });
  }
  D.radio={reset,scene,scope,summary,open};
})();
