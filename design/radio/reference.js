/* MH-012. Shared controls and platform chrome for the local reference. */
window.RadioReference=(()=>{
  'use strict';
  const $ = sel => document.querySelector(sel);
  const el = $('#preview'), root = document.documentElement;
  const url = new URL(location.href), q = url.searchParams;
  const device = () => root.dataset.device;
  const wide = () => ['ipad','mac'].includes(device());
  const mac = () => device()==='mac';
  const paths={
    back:'m15 5-7 7 7 7', right:'m9 5 7 7-7 7', plus:'M12 4v16M4 12h16', search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0m-2 5 6 6',
    lock:'M6 10h12q2 0 2 2v8q0 2-2 2H6q-2 0-2-2v-8q0-2 2-2M7 10V7a5 5 0 0 1 10 0v3M12 15v2',
    chat:'M4 4h16v13H9l-5 4ZM8 10h8',
    close:'M6 6l12 12M6 18L18 6',check:'M3 12l6 6L21 5',
    clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
    stop:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9 9h6v6H9z',
    trash:'M3 6h18M6 6l1 15h10l1-15M9 6V3h6v3m-5 4v7m4-7v7',
    sidebar:'M3 4h18v16H3zM10 4v16', info:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0m-10-4v.4M11 11h1v5h1',
    signal:'M3 20v-3M8 20v-8M13 20V8M18 20V3', wifi:'M2 9a17 17 0 0 1 20 0M5 13a12 12 0 0 1 14 0M8 17a6 6 0 0 1 8 0M12 21v-.1',
    battery:'M3 6h16v12H3zM22 11v2M6 9h10v6H6z',
    network:'M3 16 11 5m2 0 8 11M5 18h14M14 4a2 2 0 1 1-4 0 2 2 0 1 1 4 0M5 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0M23 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
    send:'M12 20V4m-7 7 7-7 7 7', file:'M5 2h9l5 5v15H5zM14 2v6h5M9 12h6M9 16h6',
    radio:'M12 12v9m-2-10a2 2 0 1 0 4 0 2 2 0 1 0-4 0M7 6q-5 5 0 10M17 6q5 5 0 10M4 3q-8 8 0 16M20 3q8 8 0 16',
    server:'M3 4h18v6H3zM3 14h18v6H3zM6 7h3M6 17h3',
    paper:'M3 11 21 3l-7 18-3-7zm8 3L21 3',
    clip:'m21 11-9.3 9.3a5.8 5.8 0 0 1-8.2-8.2l9.3-9.3a4 4 0 0 1 5.7 5.6l-9.4 9.4a2 2 0 0 1-2.8-2.9l8.4-8.4'
  };
  const icon = (name,w=20)=>name==='bt'?ConnectionRadio.icon:`<svg aria-hidden="true" width="${w}" height="${w}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
  const escape = s=>String(s).replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[ch]);
  const btn=(id,label,style='',attrs='')=>`<button data-act="${id}" class="${style}" ${attrs}>${label}</button>`;
  const traffic=()=>'<span class="traffic" aria-hidden="true"><i></i><i></i><i></i></span>';
  function status(){
    if(mac())return '';
    const signal=icon('signal',17)+icon('wifi',18)+icon('battery',22);
    return device()==='duo'?'<div class="rail" aria-hidden="true"><i></i><b>9:42</b>'+signal+'</div>':
      '<div class="status" aria-hidden="true"><span>9:42'+(wide()?' &nbsp; Tue Dec 29':'')+'</span><span>'+signal+'</span></div>';
  }

  /** Gallery controls never change a pending choice. Board URLs always identify static fixtures. */
  function start({scenes,initial,load,paint,sample,desktop=[626,828]}){
    const devices={iphone:['iPhone',390,844],ipad:['iPad',1194,834],mac:['Mac',...desktop],duo:['iPhone Duo',466,678]};
    let scene=Object.hasOwn(scenes,q.get('screen'))?q.get('screen'):initial;
    root.dataset.device=Object.hasOwn(devices,q.get('device'))?q.get('device'):'iphone';
    root.dataset.theme=q.get('theme')==='glass'?'glass':'pop';
    root.dataset.mode=q.get('scheme')==='dark'?'dark':'light';
    if(q.has('board'))root.dataset.board='';
    function fit(){
      const [,w,h]=devices[device()];
      const box=$('#canvas');
      const scale=root.hasAttribute('data-board')?1:Math.min(1.16,(box.clientWidth-38)/w,(box.clientHeight-32)/h);
      el.style.cssText='width:'+w+'px;height:'+h+'px;transform:scale('+Math.max(scale,.1)+')';
    }
    function sync(id){
      if(Object.hasOwn(scenes,id))scene=id;
      const mode=root.dataset.mode,theme=root.dataset.theme;
      for(const key of ['device','theme','mode'])document.querySelectorAll('.library [data-'+key+']').forEach(b=>b.setAttribute('aria-pressed',String(root.dataset[key]===b.dataset[key])));
      $('#example').value=scene;
      $('#caption').textContent=scenes[scene][1];
      $('#board').href='boards/'+theme+'-'+mode+'/'+device()+'-'+scene+'.png';
      for(const [key,value] of Object.entries({screen:scene,theme,scheme:mode,device:device()}))q.set(key,value);
      try{history.replaceState(null,'',url.href)}catch{}
      fit();
    }
    $('#devices').innerHTML=Object.entries(devices).map(([id,[name]])=>'<button data-device="'+id+'">'+name+'</button>').join('');
    $('#example').innerHTML=Object.entries(scenes).map(([id,[name]])=>'<option value="'+id+'">'+name+'</option>').join('');
    $('#example').onchange=e=>load(e.target.value);
    $('#reset').onclick=()=>load(scene);
    $('#sample').onclick=sample;
    $('header.library').onclick=e=>{
      const b=e.target.closest('button');if(!b)return;
      if(b.dataset.device)root.dataset.device=b.dataset.device;
      if(b.dataset.theme)root.dataset.theme=b.dataset.theme;
      if(b.dataset.mode)root.dataset.mode=b.dataset.mode;
      paint();
    };
    new ResizeObserver(fit).observe($('#canvas'));
    return {scene,sync};
  }
  return {start,$,el,device,wide,mac,icon,escape,btn,traffic,status};
})();
