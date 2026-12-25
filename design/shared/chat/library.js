/* Shared in chat · in-memory design fixtures only. No account data, link previews or network requests. */
window.ChatLibrary = (() => {
  const sources = new URL('.',document.currentScript.src);
  const esc = text => String(text).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const glyphs = {
    photos:'M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Zm-2 12 5-5 5 5 3-3 5 5M16 8a1.3 1.3 0 1 1-2.6 0A1.3 1.3 0 0 1 16 8Z',
    voice:'M2 10v4m4-8v12m4-16v20m4-15v10m4-13v16m4-10v4',
    files:'M5 3a1 1 0 0 1 1-1h8l5 5v14a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1Zm9-1v6h5M9 12h6m-6 4h4',
    links:'M10 13.8a4.9 4.9 0 0 0 7.4-.3l2.4-2.4a5 5 0 0 0-7.1-7.1L11 5.7M14 10.2a4.9 4.9 0 0 0-7.4.3l-2.4 2.4a5 5 0 0 0 7.1 7.1l1.7-1.7',
    next:'m9 5 7 7-7 7',back:'m15 5-7 7 7 7',close:'M6 6l12 12M6 18 18 6',
    search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0ZM16 16l5 5',
    play:'M7 4.5q0-2 1.8-1l12 7.5q1.6 1 0 2l-12 7.5q-1.8 1-1.8-1Z',
    pause:'M5 4h5v16H5zM14 4h5v16h-5z',
    chat:'M20 5c-2-2-5-3-8-3C6.5 2 2 5.8 2 10.8c0 3 1.5 5.1 4.1 6.9L5 22l6.5-2.5c6 .2 10.5-3.8 10.5-8.7 0-2.1-.6-4-2-5.8Z',
    copy:'M5 16H4q-2 0-2-2V4q0-2 2-2h10q2 0 2 2v1M10 8h10q2 0 2 2v10q0 2-2 2H10q-2 0-2-2V10q0-2 2-2Z',
    share:'M12 15V2m-5 5 5-5 5 5M8 10H4v12h16V10h-4',
    external:'M14 4h6v6M20 4 9 15M9 5H5q-2 0-2 2v12q0 2 2 2h12q2 0 2-2v-4',
    download:'M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4',
    missing:'M12 3 2 21h20L12 3Zm0 6v5m0 3v.1',
    folder:'M2 7V5q0-2 2-2h5l2 3h9q2 0 2 2v10q0 2-2 2H4q-2 0-2-2Zm0 2h20'
  };
  const icon = (id,n=20) => `<svg aria-hidden="true" width="${n}" height="${n}" viewBox="0 0 24 24" fill="${['play','pause'].includes(id)?'currentColor':'none'}" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"><path d="${glyphs[id]}"/></svg>`;
  const labels = {photos:'Media',files:'Files',voice:'Voice notes',links:'Links'};
  const dates = ['Dec 18','Dec 17','Dec 16','Dec 15','Nov 29','Nov 28','Nov 27','Nov 26'];
  const times = ['09:38','09:15','08:56','17:40','16:27','11:08','10:52','09:32','08:41','18:19','14:02','13:25'];
  const shots = ['Found the cabin. Worth the climb!','Coffee with a view','The trail to the ridge','A morning at the lake','Boats at the jetty','A curious cow','Mist in the pines','The red cable car','Alpine wildflowers','The village at sunset','A picnic on the trail'];
  const samples = {
    photos:shots.map((title,i)=>({title,day:[0,0,0,1,1,2,4,4,4,5,6,7][i],time:times[i]})),
    // These local samples model the result of validating a complete attachment.
    files:[
      {title:'Trail map.pdf',size:'482 KB',day:0,preview:'pdf',page:['North Ridge','Lake loop','6.4 km round trip','Follow the water to the old mill. Turn left at the bridge and climb to the cabin.'],photo:0},
      {title:'Hiking notes.txt',size:'2 KB',day:1,preview:'txt',text:'Saturday, 08:15\n\nMeet at the trailhead. Take the blue trail if the bridge is open. Otherwise follow the signs to the bakery.\n\nBring water and a warm layer.'},
      {title:'Cabin booking.pdf',size:'126 KB',day:2,preview:'pdf',page:['Pine House','Booking confirmed','Dec 17 – 19, 2026','Cabin 4 · Lake view. Pick up the key at the front desk after 15:00.'],photo:3},
      {title:'North ridge.gpx',size:'35 KB',day:3},
      {title:'Field recording.m4a',size:'190 KB',day:0,time:'08:39',preview:'audio',start:0,length:23},
      {title:'Packing list.txt',size:'4 KB',day:5,preview:'txt',text:'Overnight hike\n\nWaterproof jacket\nHeadlamp\nWater\nSnacks\nGloves\nSpare socks'},
      {title:'Trip documents.zip',size:'830 KB',day:6,missing:true}
    ],
    voice:[
      [0,0,23,'Hey, I just got to the lake. The bridge by the old mill is closed, so take the path past the bakery instead.'],
      [1,0,4,''],[2,5,8,''],[3,13,10,''],[4,0,13,''],[6,14,9,'']
    ].map(([day,start,length,transcript])=>({title:'Voice note',day,start,length,transcript})),
    links:[
      ['trails.example','/dolomites/lake-loop','The lake trail for tomorrow',0],
      ['maps.example','/view?lat=46.62&lon=12.30','Meet at the trailhead',1],
      ['huts.example','/visit/hours','The cabin is open until six.',2],
      ['rail.example','/journey/mountain-line','Here’s the early train.',4],
      ['weather.example','/forecast/north-ridge','Sunday looks good!',5]
    ].map(([title,path,caption,day])=>({title,url:'https://'+title+path,caption,day}))
  };
  for (const [type,list] of Object.entries(samples)) list.forEach((v,i)=>Object.assign(v,{type,i,id:type+'-'+i,mine:i%3===1,time:type==='voice'&&i===0?'09:42':v.time||times[i+1]}));
  // Only ready, verified videos are searchable as media. Keep the existing photo fixtures for the photo pager.
  const movie={type:'video',id:'movie-lake',title:'Lake trail.mov',caption:'The bridge is open again.',day:0,time:'09:40',mine:false,length:18};
  const media=[movie,...samples.photos];
  const all=[movie,...Object.values(samples).flat()];
  const itemsFor=tab=>tab==='photos'?media:samples[tab];
  const thumb=(i,alt='')=>`<span class="sc-pic${i===0?' sc-cabin':''}" ${alt?'role="img" aria-label="'+esc(alt)+'"':'aria-hidden="true"'} style="--crop-x:${((i===3?0:i)%4)*100/3}%;--crop-y:${Math.floor(i/4)*50}%"></span>`;
  function entry({name,hasItems}){
    const summary=hasItems?all.length+' items':'No items';
    return `<button type="button" class="sc-entry" data-shared-open aria-label="Shared in chat with ${esc(name)}, ${summary}"><span class="sc-entry-mark">${icon('folder',21)}</span><span class="sc-entry-copy"><strong>Shared in chat</strong><small>${summary}</small></span>${hasItems?'<span class="sc-stack">'+thumb(2)+thumb(1)+thumb(0)+'</span>':''}${icon('next',16)}</button>`;
  }
  const who=(s,item)=>item.mine?'You':s.name;
  const meta=(s,item)=>esc(who(s,item))+' · '+dates[item.day]+' · '+item.time;
  const length=t=>Math.floor(t/60)+':'+String(Math.floor(t)%60).padStart(2,'0');
  const round=(act,ic,label,disabled=false)=>`<button ${disabled?'disabled ':''}type="button" aria-label="${esc(label)}" data-sc="${act}" class="sc-round">${icon(ic,21)}</button>`;
  const action=(act,ic,text,primary=false)=>`<button type="button" data-sc="${act}" class="sc-action${primary?' sc-main':''}">${icon(ic,18)}${text}</button>`;
  const documentIcon=item=>{
    const ext=item.title.split('.').at(-1).toUpperCase();
    return `<span aria-hidden="true" class="sc-doc sc-${ext}"><i></i><b>${ext}</b></span>`;
  };
  const cue=(s,item)=>who(s,item)+', '+dates[item.day]+', '+item.time;
  const playbackLabel=(s,item)=> (item.type==='files'?item.title:'voice note')+', '+cue(s,item)+', '+item.length+' seconds';
  function playerRow(s,item){
    const isCurrent=s.playing===item.id, t=isCurrent?s.elapsed:0, playing=isCurrent&&!s.paused;
    const bars=Array.from({length:47},(_,j)=>{
      const x=j+item.i*6;
      const h=3+Math.round(30*Math.abs(Math.sin(x*.267)*Math.cos(x*1.12))*(x%9===1?.1:1));
      return '<i'+(j/47<t/item.length?' class="sc-elapsed"':'')+' style="height:'+h+'px"></i>'
    }).join('');
    return `<div class="sc-voice" data-voice="${item.id}">
      ${item.type==='voice'?`<div class="sc-vtop"><b>${esc(who(s,item))}</b><button type="button" class="sc-subtle" data-sc="item:${item.id}" aria-label="Voice note details, ${esc(cue(s,item))}">${dates[item.day]} · ${item.time} ${icon('next',15)}</button></div>`:''}
      <div class="sc-audio">${round('play:'+item.id,playing?'pause':'play',(playing?'Pause':'Play')+' '+playbackLabel(s,item))}
        <div class="sc-wave"><span aria-hidden="true" style="--played:${100*t/item.length}%">${bars}</span><input aria-label="Playback position, ${esc(playbackLabel(s,item))}" type="range" min="0" max="${item.length}" step="0.1" value="${t}" aria-valuetext="${length(t)} of ${length(item.length)}"></div>
        <span class="sc-clock">${length(t||item.length)}</span>
        <button type="button" class="sc-speed" data-sc="rate" aria-label="Playback speed, ${s.speed} times">${s.speed}×</button>
      </div>
    </div>`;
  }
  function row(s,item){
    const subtitle=meta(s,item);
    if(item.type==='voice')return playerRow(s,item);
    const attrs='type="button" data-sc="item:'+item.id+'"';
    if(item.type==='video'){
      const label='Video, '+item.length+' seconds, '+item.caption+' '+cue(s,item)+'. Open video';
      return `<button ${attrs} class="sc-tile sc-movie" aria-label="${esc(label)}">${thumb(0)}<span aria-hidden="true">${icon('play',11)}${length(item.length)}</span></button>`;
    }
    if(item.type==='photos')return `<button ${attrs} class="sc-tile" aria-label="${esc(item.title+', '+cue(s,item))}">${thumb(item.i)}</button>`;
    const file=item.type==='files';
    const record=`<button ${attrs} class="sc-row"${file?' aria-description="Opens the file details"':''}>
      ${file?documentIcon(item):'<span class="sc-url">'+icon('links',21)+'</span>'}
      <span class="sc-details"><b>${esc(item.title)}</b>
      ${file?'':'<span class="sc-caption">'+esc(item.caption)+'</span>'}
      <small>${file?(item.missing?'Unavailable':item.size)+' · ':''}${subtitle}</small></span>${icon('next',17)}
    </button>`;
    // Keep details and playback as sibling controls so scrubbing never opens the file.
    return file&&fileScene(item)==='audio'?record+playerRow(s,item):record;
  }
  function requested(options){
    const {initial='photos',name='Maya Chen',hasItems=true,platform='ios'}=options;
    // Keep an attachment's sender and its verification state across a round trip through Files.
    const handoff=['warning','opening','failed'].includes(initial)?initial:null;
    const restricted=initial==='unverified',unknown=initial==='warning';
    const item=({warning:samples.files[0],opening:samples.files[0],unverified:samples.files[0],
      failed:samples.files[3],photo:samples.photos[0],link:samples.links[0]})[initial]||
      samples.files.find(file=>fileScene(file)===initial);
    // A paused example makes progress visible in the board without starting audio.
    const pausedFile=initial==='audioInline'&&samples.files.find(file=>fileScene(file)==='audio');
    if(pausedFile)return {platform,name,hasItems,tab:'files',thread:false,search:false,query:'',offsets:{},speed:1.5,elapsed:8,paused:true,playing:pausedFile.id};
    return {platform,name,handoff,locked:restricted?item:null,unknown:unknown?item:null,kind:initial==='videos'?'videos':'all',hasItems:hasItems&&initial!=='empty',tab:item?.type|| (Object.hasOwn(labels,initial)?initial:'photos'),item,thread:false,search:false,query:'',offsets:{},speed:1,elapsed:0,paused:true};
  }
  function list(s){
    const {tab,query}=s;
    const matches=s.hasItems?itemsFor(tab).filter(v=>
      (tab!=='photos'||!s.kind||s.kind==='all'||(s.kind==='videos')===(v.type==='video'))&&
      [v.title,v.caption,v.url,who(s,v),dates[v.day],v.type==='video'?'Video '+length(v.length):v.type==='photos'?'Photo':''].some(x=>x?.toLowerCase().includes(query.trim().toLowerCase()))):[];
    matches.sort((a,b)=>a.day-b.day);
    if(!matches.length){
      const what=tab==='photos'&&s.kind!=='all'?s.kind:labels[tab].toLowerCase();
      return `<div class="sc-zero"><span>${icon(s.hasItems?'search':tab,36)}</span>
        <strong>${s.hasItems?'No results':'No '+what+' yet'}</strong>
        <p>${s.hasItems?'Try another search in '+what+'.':labels[tab]+' you and '+esc(s.name)+' share in this chat will appear here.'}</p>
        ${s.hasItems?action('reset','close','Clear search'):''}</div>`;
    }
    return [0,4].map((start,i)=>{
      const items=matches.filter(v=>v.day>=start&&v.day<start+4);
      if(!items.length)return '';
      return `<section class="sc-group"><div class="sc-month"><strong>${i?'November':'December'} 2026</strong><span>${items.length}</span></div>
       <div class="${tab==='photos'?'sc-grid':'sc-records'}">${items.map(item=>row(s,item)).join('')}</div></section>`;
    }).join('');
  }


  function content(s) {
    const {tab,name}=s;
    const kind=tab==='photos'&&s.hasItems?`<div role="group" aria-label="Media filter" class="sc-kind">${['All','Photos','Videos'].map(text=>`<button type="button" aria-pressed="${s.kind===text.toLowerCase()}" data-sc="kind:${text.toLowerCase()}"><span>${text}</span></button>`).join('')}</div>`:'';
    const tabs=Object.entries(labels).map(([id,label])=>`<button type="button" class="sc-tab" data-sc="tab:${id}" aria-label="${label}, ${s.hasItems?itemsFor(id).length:0} items" aria-pressed="${tab===id}">${icon(id,19)}<span>${label}</span><b>${s.hasItems?itemsFor(id).length:0}</b></button>`).join('');
    const search=`<div class="sc-query">${icon('search',18)}<input type="search" autocomplete="off" placeholder="Search ${labels[tab].toLowerCase()}" aria-label="Search ${labels[tab].toLowerCase()}" value="${esc(s.query)}"></div>`;
    return `<div class="sc-rail">
      <div class="sc-head">${round('back',s.platform==='ios'?'back':'close','Back to contact details')}
       <div><strong>Shared in chat</strong><small>${esc(name)}</small></div>
       ${round('search',s.search?'close':'search',s.search?'Close search':'Search shared content')}</div>
      <div class="sc-tabs" role="group" aria-label="Shared content type">${tabs}</div></div>
      <div class="sc-body">
       <div class="sc-wide-heading"><strong>${labels[tab]}</strong>${round('search',s.search?'close':'search',s.search?'Close search':'Search shared content')}</div>
       ${kind}${s.search?search:''}
       <div class="sc-feed" tabindex="0" role="region" aria-label="${labels[tab]}">${list(s)}</div>
      </div>`;
  }
  /** Unknown formats retain their metadata without invoking a viewer. */
  function fileScene(item) {
    if(item.missing)return 'missing';
    return ['txt','pdf','audio'].includes(item.preview)?item.preview:'details';
  }
  function fileDetails(s,item) {
    const kind=fileScene(item);
    const type=s.locked===item?'':{audio:'Audio file',pdf:'PDF document',txt:'Plain text',details:'GPX track'}[kind];
    const header=`<div class="sc-doc-head">${documentIcon(item)}<div><b><bdi>${esc(item.title)}</bdi></b><small>${type?type+' · ':''}${item.size}</small></div></div>`;
    if(s.locked===item){
      const note=MessageSignatures.unchecked;
      return header+`<div class="sc-zero sc-notice"><span>${icon('missing',34)}</span>
        <strong>${note.title}</strong><p>${note.detail}</p></div>`;
    }
    if(s.handoff==='failed')return header+`<div class="sc-zero sc-notice" role="alert">
      <span>${icon('missing',34)}</span><strong>Couldn’t open this file</strong><p>Share it to try another app.</p></div>`;
    if(s.handoff==='opening')return header+`<div class="sc-zero sc-notice" role="status" aria-label="Opening ${esc(item.title)}"><strong>Opening…</strong></div>`;
    // The local preview of a file from outside Contacts waits for explicit approval.
    if(s.unknown===item)return `<div class="sc-records sc-file-info">${header}<p>${s.platform==='mac'?'No inline preview. Press Space for Quick Look.':'No inline preview. Choose Open to try Quick Look.'}</p></div>`;
    switch(kind){
      case 'missing':
        return header+`<div class="sc-zero sc-notice"><span>${icon('missing',34)}</span>
          <strong>File no longer on this device</strong><p>Ask the sender to share it again.</p></div>`;
      case 'audio':
        return `<div class="sc-records sc-file-player">${header}${playerRow(s,item)}</div>`;
      case 'txt':
        return header+`<div class="sc-paper sc-text-file">${esc(item.text)}</div>`;
      case 'pdf': {
        const [label,title,sub,body]=item.page;
        return header+`<div class="sc-paper"><small>${esc(label)}</small><strong>${esc(title)}</strong>
          ${thumb(item.photo)}<b>${esc(sub)}</b><p>${esc(body)}</p></div>`;
      }
      default:
        return `<div class="sc-records sc-file-info">${header}<p>No inline preview. ${s.platform==='mac'?'Press Space for Quick Look.':'Choose Open to try Quick Look.'}</p></div>`;
    }
  }
  function fileActions(s) {
    if(s.item.missing||s.item===s.locked)return action('jump','chat','Show in chat',true);
    if(s.handoff==='opening')return action('cancel','close','Cancel');
    const mac=s.platform==='mac',failed=s.handoff==='failed';
    const save=action('save','download',mac?'Save…':'Save to Files');
    const other=save+(failed?'':action('share','share','Share…'));
    const primary=failed?action('share','share','Share…',true):action('launch','external','Open',true);
    return s.platform==='ios'?primary+'<div class="sc-link-buttons">'+other+'</div>':
      '<div class="sc-link-buttons sc-file-actions">'+other+primary+'</div>';
  }
  const linkReview=item=>`<div class="sc-link-card"><span>${icon('links',27)}</span><strong>${esc(item.title)}</strong><p>${esc(item.url)}</p></div>`;
  function preview(s) {
    const m=s.item;
    const photo=m.type==='photos',link=m.type==='links';
    const title=photo?'Photo':link?'Link details':m.type==='files'?'File details':'Voice note';
    const sender=esc(who(s,m));
    const jump=action('jump','chat','Show in chat',true);
    const file=m.type==='files';
    const available=file&&!m.missing&&m!==s.locked;
    const jumpIcon=available?round('jump','chat','Show in chat'):'';
    const canSave=s.platform==='mac'&&!link&&!m.missing;
    const details=photo?`<div class="sc-fullpic">${thumb(m.i,m.title)}</div><p class="sc-note">${esc(m.title)}</p>`:
      link?linkReview(m)+`<p class="sc-note">${esc(m.caption)}</p><p class="sc-hint">Check the address before opening this link in your browser.</p>`:
      m.type==='files'?fileDetails(s,m):
      `<div class="sc-records">${playerRow(s,m)}</div>${m.transcript?'<p class="sc-transcript">'+esc(m.transcript)+'</p>':''}`;
    const controls=photo?round('prev','back','Previous photo',m.i===0)+`<span>${m.i+1} of ${samples.photos.length}</span>`+round('next','next','Next photo',m.i===samples.photos.length-1):'';
    return `<div class="sc-detail">
      <div class="sc-head">${round('back','back',file?'Back':'Back to '+labels[s.tab].toLowerCase())}
       <div><strong>${title}</strong><small>${sender} · ${dates[m.day]} · ${m.time}</small></div>${jumpIcon}</div>
      <div class="sc-stage"${available?' tabindex="0" role="group" aria-label="'+esc(m.title)+'"':''}>${details}</div>
      <div class="sc-foot">${photo?'<div class="sc-stepper">'+controls+'</div>':''}
       ${link?'<div class="sc-link-buttons">'+action('copy','copy','Copy link')+action('open','external','Open link')+'</div>':''}
       ${file?fileActions(s):canSave?'<div class="sc-link-buttons">'+action('save','download','Save…')+jump+'</div>':jump}</div></div>`;
  }
  function original(s){
    const m=s.item;
    const quote=m.type==='photos'?thumb(m.i,m.title)+esc(m.title):m.type==='voice'?playerRow(s,m):m.type==='links'?esc(m.caption)+'<br>'+esc(m.url):documentIcon(m)+' '+esc(m.title)+' · '+(m.missing?'Unavailable':m.size);
    return `<div class="sc-detail">
      <div class="sc-head">${round('back','back','Back to shared item')}<div><strong>${esc(s.name)}</strong><small>${dates[m.day]}, 2026</small></div></div>
      <div class="sc-stage sc-thread"><div class="sc-bubble ${m.mine?'':'sc-out'}">${m.type==='photos'&&m.i===0?'How’s the view up there?':'How’s the trip going?'}</div>
      <section tabindex="-1" class="sc-found" aria-label="Original message">
       <div class="sc-bubble ${m.mine?'sc-out':''}">${quote}</div><small>${meta(s,m)}</small>
      </section><div class="sc-bubble ${m.mine?'':'sc-out'}">${m.type==='photos'&&m.i===0?'Wow. Which trail did you take?':'Thanks for sending this!'}</div></div>
      <div class="sc-foot">${action('return','back','Return to '+labels[s.tab].toLowerCase())}</div></div>`;
  }
  /** Present the question inside the existing sheet and keep the original file underneath. */
  function question(s){
    const from=who(s,s.item);
    if(s.platform!=='ios'){
      return '<div class="sc-ask-layer">'+WideFiles.question({...s.item,unknown:true},from,true)+'</div>';
    }
    return `<div class="sc-ask-layer"><section class="sc-alert" role="alertdialog" aria-modal="true" aria-label="Open this file?">
      <strong>Open this file?</strong>
      <p><bdi>${esc(s.item.title)}</bdi><br>PDF document from <bdi>${esc(from)}</bdi></p>
      <p>This sender isn’t in your contacts. Only open it if you trust the sender and expected this file.</p>
      <div><button class="sc-action sc-main" data-sc="cancel">Cancel</button><button class="sc-action" data-sc="confirm">Open</button></div>
    </section></div>`;
  }
  function render(s){
    const ask=s.handoff==='warning';
    // The desktop panel uses the host's control styles. The phone alert uses the sheet tokens.
    return `<div class="sc-shell" data-platform="${s.platform}"><div class="sc-layout"${ask?' inert aria-hidden="true"':''}>${s.thread?original(s):s.item?preview(s):content(s)}</div><div class="sc-toast" role="status"></div>${ask&&s.platform==='ios'?question(s):''}</div>${ask&&s.platform!=='ios'?question(s):''}`;
  }
  const controllers=new WeakMap();
  function mount(el,options){
    controllers.get(el)?.dispose();
    const s=requested(options);
    const $=selector=>el.querySelector(selector);
    let player=null,timer,opening;
    function cancelOpen(){
      clearTimeout(opening);s.handoff=null;
    }
    function openFile(look){
      const file=s.item;
      if(s.thread||file?.type!=='files'||file.missing||file===s.locked||s.handoff)return;
      if(s.unknown===file){
        stop();s.look=look;s.handoff='warning';draw('.sc-ask-layer .panel-foot [data-sc=cancel],.sc-alert [data-sc=cancel]');return;
      }
      stop();s.handoff='opening';draw('[data-sc=cancel]');
      opening=setTimeout(()=>{
        if(s.item!==file||!el.isConnected||s.thread)return;
        // The GPX sample demonstrates an unavailable system viewer.
        s.handoff=fileScene(file)==='details'?'failed':null;
        draw(s.handoff?'[data-sc=share]':'[data-sc=launch]');
        if(!s.handoff)announce((look?'Quick Look':'Default app')+' · '+file.title+' (preview only)');
      },850);
    }
    const announce=text=>{
      const live=$('.sc-toast');
      if(!live)return;
      live.textContent=text;clearTimeout(timer);
      timer=setTimeout(()=>{live.textContent=''},2600);
    };
    function sync(){
      for(const row of el.querySelectorAll('[data-voice]')){
        const item=all.find(m=>m.id===row.dataset.voice);
        const current=s.playing===item.id, t=current?s.elapsed:0, playing=current&&!s.paused;
        row.querySelectorAll('.sc-wave i').forEach((bar,i)=>bar.classList.toggle('sc-elapsed',i/47<t/item.length));
        const button=row.querySelector('.sc-round');
        const label=playing?'Pause':'Play';
        if(!button.getAttribute('aria-label').startsWith(label)){
          button.innerHTML=icon(playing?'pause':'play',21);
          button.setAttribute('aria-label',label+' '+playbackLabel(s,item));
        }
        const slider=row.querySelector('input');
        slider.value=t;slider.setAttribute('aria-valuetext',length(t)+' of '+length(item.length));
        row.querySelector('.sc-wave span').style.setProperty('--played',(100*t/item.length)+'%');
        row.querySelector('.sc-clock').textContent=length(t||item.length);
      }
    }
    function stop(){
      player?.pause();s.paused=true;s.playing=null;s.elapsed=0;sync();
    }
    function usePlayer(){
      if(player)return player;
      player=new Audio(new URL('directions.m4a',sources).href);
      player.addEventListener('timeupdate',()=>{
        const item=all.find(m=>m.id===s.playing);
        if(!item||player.seeking)return;
        s.elapsed=Math.max(0,player.currentTime-item.start);
        if(s.elapsed>=item.length)stop();
        else sync();
      });
      player.addEventListener('ended',stop);
      player.addEventListener('pause',()=>{s.paused=player.paused;sync()});
      return player;
    }
    function play(item,offset){
      const resume=!player&&item.id===s.playing;
      const audio=usePlayer(),same=item.id===s.playing;
      if(resume&&offset===undefined)audio.currentTime=item.start+s.elapsed;
      if(same&&!audio.paused&&offset===undefined){audio.pause();s.paused=true;sync();return}
      if(!same||offset!==undefined){
        s.elapsed=offset||0;s.playing=item.id;
        audio.currentTime=item.start+s.elapsed;
      }
      if(offset===undefined){
        el.ownerDocument.querySelectorAll('audio').forEach(a=>a.pause());
        audio.playbackRate=s.speed;
        audio.play().catch(()=>{if(s.playing){stop();announce(item.type==='files'?'Couldn’t play this file.':'Couldn’t play this voice note.')}});
      }
      s.paused=audio.paused;sync();
    }
    function draw(target){
      const detail=s.item?.type==='files'?fileScene(s.item):s.item?.type==='photos'?'photo':s.item?.type==='links'?'link':null;
      const category=s.tab==='photos'&&s.kind==='videos'?'videos':options.initial==='audioInline'&&s.tab==='files'?'audioInline':s.tab;
      options.onScene?.(s.hasItems ? (s.handoff||(s.locked&&s.item===s.locked?'unverified':detail)||category) : 'empty');
      el.innerHTML=render(s);
      if(s.playing)sync();
      if($('.sc-feed'))$('.sc-feed').scrollTop=s.offsets[s.tab]||0;
      if(!target&&s.handoff==='warning')target='.sc-ask-layer .panel-foot [data-sc=cancel],.sc-alert [data-sc=cancel]';
      if(!target&&s.handoff==='failed')target='[data-sc=share]';
      if(!target&&s.handoff==='opening')target='[data-sc=cancel]';
      if(!target&&s.platform==='mac'&&s.item?.type==='files')target='.sc-stage[tabindex]';
      if(target)$(target)?.focus({preventScroll:true});
    }
    function restore(){
      cancelOpen();
      if(s.item.type==='files')stop();
      const id=s.item.id;s.thread=false;s.item=null;
      draw('[data-sc="item:'+id+'"]');
      const target=$('[data-sc="item:'+id+'"]');
      if(target)target.scrollIntoView({block:'nearest'});
    }
    function focusSearch(){
      const trigger=[...el.querySelectorAll('[data-sc=search]')].find(v=>v.offsetWidth>0);
      trigger?.focus({preventScroll:true});
    }
    function back(){
      if(s.handoff==='warning'||s.handoff==='opening'){cancelOpen();draw('[data-sc=launch]')}
      else if(s.thread){s.thread=false;draw('[data-sc=jump]')}
      else if(s.item)restore();
      else if(s.search){s.query='';s.search=false;draw();focusSearch()}
      else options.onBack?.();
    }
    function move(delta){
      const photos=samples.photos;
      const next=s.item.i+delta;
      if(!photos[next])return;
      s.item=photos[next];draw('[data-sc="'+(next===0?'next':next===photos.length-1?'prev':delta>0?'next':'prev')+'"]');
    }
    function click(e){
      const button=e.target.closest('[data-sc]');
      if(!button||!el.contains(button))return;
      e.stopPropagation();
      const [action,id]=button.dataset.sc.split(':');
      const item=all.find(m=>m.id===id);
      if($('.sc-feed')&&!s.search)s.offsets[s.tab]=$('.sc-feed').scrollTop;
      switch(action){
        case 'kind':
          if(s.kind!==id){
            s.kind=id;s.offsets.photos=0;
            options.onCategory?.(id==='videos'?'videos':'photos');
          }
          draw('[data-sc="kind:'+id+'"]');break;
        case 'tab':
          if(s.tab!==id){stop();s.tab=id;s.query='';s.search=false;options.onCategory?.(id==='photos'&&s.kind==='videos'?'videos':id)}
          draw('[data-sc="tab:'+id+'"]');break;
        case 'search':
          s.search=!s.search;s.query='';draw(s.search?'.sc-query input':null);if(!s.search)focusSearch();break;
        case 'reset':s.query='';draw('.sc-query input');break;
        case 'item':
          if(item.id!==s.playing)stop();
          if(item.type==='video'){options.onVideo?.(item);break}
          s.item=item;draw(s.platform==='mac'&&item.type==='files'&&!item.missing&&item!==s.locked?'.sc-stage':'[data-sc=back]');break;
        case 'back':back();break;
        case 'prev':move(-1);break;
        case 'next':move(1);break;
        case 'play':play(item);break;
        case 'rate':
          s.speed=s.speed===1?1.5:s.speed===1.5?2:1;
          if(player)player.playbackRate=s.speed;
          for(const node of el.querySelectorAll('.sc-speed')){
            node.textContent=s.speed+'×';node.setAttribute('aria-label','Playback speed, '+s.speed+' times');
          }
          break;
        case 'jump':if(s.item.type==='files'){cancelOpen();stop()}s.thread=true;draw('.sc-found');break;
        case 'return':restore();break;
        case 'copy':
          if(!navigator.clipboard?.writeText){announce('Clipboard unavailable.');break}
          navigator.clipboard.writeText(s.item.url).then(()=>announce('Link copied')).catch(()=>announce('Couldn’t copy link.'));
          break;
        case 'confirm':
          if(s.handoff!=='warning'||s.item!==s.unknown)break;
          s.unknown=null;s.handoff=null;openFile(s.look??s.platform!=='mac');break;
        case 'launch':openFile(s.platform!=='mac');break;
        case 'cancel':cancelOpen();draw('[data-sc=launch]');break;
        case 'share':announce('Share sheet · '+s.item.title+' (preview only)');break;
        case 'save':{
          const name=s.item.type==='photos'?'Photo.jpg':s.item.type==='voice'?'Voice note.m4a':s.item.title;
          if(s.platform==='mac'&&window.MacSavePanel)window.MacSavePanel(name);
          else announce('Save to Files · '+name+' (preview only)');
          break;
        }
        case 'open':announce('Preview only · This example link stays in MagHop.');break;
      }
    }
    function input(e){
      if(e.target.type==='search'){
        s.query=e.target.value;
        const feed=$('.sc-feed');feed.innerHTML=list(s);feed.scrollTop=0;
        if(s.playing&&!feed.querySelector('[data-voice="'+s.playing+'"]'))stop();
        else if(s.playing)sync();
      }else if(e.target.type==='range'){
        const id=e.target.closest('[data-voice]').dataset.voice;
        play(all.find(m=>m.id===id),Number(e.target.value));
      }
    }
    function keyboard(e){
      if(s.handoff==='warning'&&e.key==='Tab'){
        const controls=[...el.querySelectorAll('.sc-ask-layer button')];
        e.preventDefault();e.stopPropagation();
        controls[(controls.indexOf(e.target)+(e.shiftKey?-1:1)+controls.length)%controls.length].focus();
        return;
      }
      if((s.handoff==='opening'||s.handoff==='warning')&&e.key==='Escape'){
        e.preventDefault();e.stopPropagation();cancelOpen();draw('[data-sc=launch]');return;
      }
      if(e.key==='Escape'||e.key==='Tab')return;
      if(s.platform==='mac'&&e.key===' '&&e.target.closest('.sc-stage')&&!e.target.closest('button,input')){
        e.preventDefault();openFile(true);
      }
      if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'&&!s.item){
        e.preventDefault();s.search=true;draw('.sc-query input');
      }
      if(s.item?.type==='photos'&&!s.thread&&['ArrowLeft','ArrowRight'].includes(e.key)){
        e.preventDefault();move(e.key==='ArrowLeft'?-1:1);
      }
      e.stopPropagation();
    }
    function dispose(){
      cancelOpen();stop();clearTimeout(timer);
      el.removeEventListener('click',click);el.removeEventListener('input',input);el.removeEventListener('keydown',keyboard);
      controllers.delete(el);
    }
    controllers.set(el,{dispose,back});
    el.addEventListener('click',click);el.addEventListener('input',input);el.addEventListener('keydown',keyboard);
    draw();
    return dispose;
  }
  return {entry,view:options=>render(requested(options)),mount,back:el=>controllers.get(el)?.back()};
})();
