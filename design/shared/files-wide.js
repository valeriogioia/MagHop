/* File handoff examples for the iPad and Mac design references.
   Only local fixtures are rendered. No app, file picker or script is launched. */
(() => {
  const pad=Boolean(window.PadScenes), catalog=window.PadScenes||window.MacScenes;
  const scenes={
    'direct-attempt':['Trying a direct delivery','Show radio waves only during a live attempt. Queued and a clock mean the message is idle.'],
    'file-details':['File details',pad?'Tap a file in chat. Open uses Quick Look. Save to Files and Share… are always available for local files.':'Click a file in chat. Open uses the default app. Press Space for Quick Look. Save… and Share… keep the original file.'],
    'file-preview':['Inline preview','Only TXT, PDF and supported audio have an inline preview. Keep the same actions for every local file.'],
    'file-warning':['Confirm before opening','Ask once for each copy from an unknown sender or with active content. Cancel keeps the file closed.'],
    'file-opening':['Opening a file','Show progress in place. Ignore repeat requests and let the user cancel.'],
    'file-quicklook':['Quick Look',pad?'Return to File details with Done.':'Space previews the selected document. Escape returns to File details.'],
    'file-failed':['Cannot open a file','Offer Share… to try another app and keep saving available.'],
    'file-missing':['File no longer available','Keep the name, sender and original size. Remove all file actions.'],
    'file-actions':['Several files in chat','Use one Files… command for the whole message. A single local file keeps its Save and Share shortcuts.'],
    'file-multiple':['Choose a file','List files in message order. Select one to see its details and actions.']
  };
  Object.assign(catalog.Messages,scenes);
  if(!document.getElementById('app'))return;

  const copies=new WeakSet();
  const risks={
    script:'Scripts can run commands on your device.',
    app:'Apps can run code on your device.',
    installer:'Installers can add software to your device.',
    profile:'Profiles can change your device settings.'
  };
  const names={gpx:'GPS track',pdf:'PDF document',txt:'Plain text',m4a:'Audio',docx:'Word document',sh:'Shell script',app:'Application',pkg:'Installer',mobileconfig:'Configuration profile'};
  const file=(title,kb,extra={})=>({type:'file',title,kb,...extra});
  let item, files, sender, state, list, target, timer, example, saved;
  function clear(people){
    clearTimeout(timer);
    const i=people.indexOf(example);
    if(i>=0)people.splice(i,1);
    if(saved){people.splice(Math.max(i,0),0,saved);saved=null}
  }
  function select(m,who,f,mode='details'){
    clearTimeout(timer);
    files=(m.parts||[m]).filter(p=>p.type==='file'||p.type==='music');
    item=f||files[0];
    sender=m.delivery?'You':who;
    state=mode==='preview'?'details':mode;
    list=state==='multiple';
    target=pad?'look':'app';
  }
  function fixture(id,people,person,msg,maya){
    if(!(id in scenes))return;
    clear(people);
    if(id==='direct-attempt'){
      // Keep Maya's live conversation and draft separate from this example.
      const current={...maya,heard:'Active',elapsed:'8 min ago',messages:[
        msg('Meet at the trailhead?','09:34'),msg('I’ll bring the map.','09:35','Delivered'),
        msg('Are you still near the lake?','09:42','Trying')
      ]};
      saved=maya;
      example=current;
      people.splice(people.indexOf(maya),1,current);
      return {current,focusMsg:current.messages.at(-1),panel:'',overlay:''};
    }
    const parts=[file('North shore.gpx',38,{unsupported:true}),file('Trail map.pdf',124),file('Meeting point.txt',2),file('Directions.m4a',87)];
    const mode=id.slice(5);
    const f=({warning:file('Update trail.sh',4,{risk:'script',unknown:true}),preview:parts[1],
      opening:file('Route notes.docx',96),quicklook:file('Route notes.docx',96),
      missing:file('Trail map.pdf',124,{missing:true})})[mode]||parts[0];
    const multi=['multiple','actions'].includes(mode);
    const last=multi?msg('Here are the route files.','09:42','','bundle',{parts,caption:'Here are the route files.'}):
      msg(f.title,'09:42','','file',{...f,size:f.kb+' KB'});
    example=person('Ari Parker','601ca192355e487aaf27317ea42bc71b','09:42',0,'Active','Just now',
      msg('Is the north trail open?','09:38','Delivered'),msg('Yes, I have the latest route.','09:41'),last);
    people.unshift(example);
    select(last,example.name,null,mode);
    return {current:example,focusMsg:last,panel:mode==='actions'?'actions':'',overlay:mode==='actions'?'':'file'};
  }
  function info(f){
    const title=f.title||f.text,ext=title.split('.').pop().toLowerCase();
    // These are simulated engine flags. Production uses the verified file type.
    const risk=risks[f.risk||({sh:'script',app:'app',pkg:'installer',mobileconfig:'profile'})[ext]];
    return {title,ext,type:names[ext]||'File',size:f.size||(f.kb||(f.type==='music'?87:124))+' KB',risk};
  }
  function header(f){
    const {title,ext,type,size}=info(f);
    return '<span class="wf-doc" aria-hidden="true">'+M.icon('file',34)+'<b>'+M.esc(ext.slice(0,6).toUpperCase())+'</b></span>'+
      '<span class="wf-heading"><strong>'+M.esc(title)+'</strong><span>'+M.esc(type)+' · '+M.esc(size)+'</span></span>';
  }
  function preview(ext){
    if(ext==='m4a')return '<audio controls preload="none" aria-label="Play Directions.m4a" src="'+(pad?'ipad/shared':'macos')+'/directions.m4a"></audio>';
    if(ext==='txt')return '<div class="wf-text">Meet at the wooden bridge at 10:30. Bring water and a windbreaker.</div>';
    if(ext==='pdf'||ext==='docx')return '<div class="wf-paper"><small>NORTH SHORE &nbsp; / &nbsp; TRAIL 04</small><h2>Lake trail</h2><p>Cross the wooden bridge and follow the shoreline to the boathouse.</p><div><b>3.2 km</b> &nbsp; · &nbsp; 55 min &nbsp; · &nbsp; Easy</div></div>';
    return '';
  }
  function panel(frame,btn){
    const {title,ext,risk}=info(item), name=M.esc(title), from=M.esc(sender);
    const fileRow='<div class="wf-file">'+header(item)+'</div><div class="wf-from">From <b>'+from+'</b></div>';
    const action=(a,t,c='')=>btn('wf:'+a,t,c);
    const back=list?action('list','Files','link'):'';
    if(state==='multiple')return frame('Files',files.map((f,i)=>'<button class="wf-file" data-act="wf:pick:'+i+'">'+header(f)+M.icon('chevron',16)+'</button>').join(''),btn('close','Done','main'),'wf');
    if(state==='warning'){
      const riskText=[item.unknown?'This sender isn’t in your contacts.':'',risk].filter(Boolean).join(' ');
      return frame('Open this file?',fileRow+'<div class="wf-warning">'+M.icon('alert',19)+'<div>'+riskText+' Only open it if you trust the sender and expected this file.</div></div>',
        action('cancel','Cancel','main').replace('<button','<button autofocus')+action('confirm','Open'),'wf wf-confirm');
    }
    if(state==='quicklook')return frame('Quick Look','<div class="wf-file">'+header(item)+'</div>'+preview(ext),action('cancel','Done','main'),'wf wf-look');
    const status=(a,b)=>'<div class="wf-state" role="status" aria-atomic="true" aria-label="'+name+'. '+a+'. '+b+'"><strong>'+a+'</strong>'+b+'</div>';
    if(item.missing)return frame('File details',fileRow+status('File no longer on this device','Ask the sender to share it again.'),back+btn('close','Done','main'),'wf');
    if(state==='opening')return frame('File details',fileRow+'<div class="wf-opening" role="status" aria-label="Opening '+name+'"><i aria-hidden="true"></i>Opening…</div>',action('cancel','Cancel'),'wf');
    const failed=state==='failed';
    const detail=failed?status('Couldn’t open this file','Share it to try another app.'):
      (['txt','pdf','m4a'].includes(ext)&&!risk&&(!item.unknown||copies.has(item))?preview(ext):'<p class="wf-hint">No inline preview.'+(pad?' Choose Open to try Quick Look.':'')+'</p>');
    const hint=!pad&&!failed?'<p class="wf-hint wf-key">Press Space for Quick Look.</p>':'';
    const foot=back+action('save',pad?'Save to Files':'Save…')+action('share','Share…',failed?'main':'')+(failed?'':action('open','Open','main'));
    return frame('File details',fileRow+detail+hint,foot,'wf');
  }
  function act(a,i){
    if(a==='save'&&!pad)return window.MacSavePanel(info(item).title);
    if(a==='share'||a==='save'){M.toast(a==='share'?'Preview · Share '+info(item).title:'Preview · Save '+info(item).title);return}
    if(a==='pick'){item=files[+i];state='details'}
    if(a==='list')state='multiple';
    if(a==='cancel'){clearTimeout(timer);state='details'}
    if(a==='open'||a==='look'||a==='confirm'){
      if(item.missing||state==='opening')return;
      if(a==='confirm')copies.add(item);
      else target=a==='look'||pad?'look':'app';
      if((item.unknown||info(item).risk)&&!copies.has(item))state='warning';
      else{
        state='opening';
        timer=setTimeout(()=>{
          if(!document.querySelector('.wf-opening'))return;
          const {ext,risk}=info(item);
          state=item.unsupported||risk?'failed':target==='app'?'details':
            ['m4a','txt','pdf','docx'].includes(ext)?'quicklook':'failed';
          M.render();
          if(state==='details')M.toast('Preview · Open in the default app');
        },900);
      }
    }
    M.render();
  }
  function key(k){
    if(!document.querySelector('.wf'))return false;
    if(k==='Escape'&&['warning','quicklook','opening'].includes(state)){act('cancel');return true}
    if(k===' '&&document.activeElement?.closest('.wf :is(button,input,audio)'))return false;
    if(!pad&&k===' '&&!item.missing&&state==='details'){act('look');return true}
    if(!pad&&k===' '&&state==='quicklook'){act('cancel');return true}
    return false;
  }
  const trying=name=>!name||name==='Unnamed'?'Trying to reach the recipient…':'Trying to reach '+name.trim().split(/\s+/)[0]+'…';
  const waves='<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="10" r="1.5" fill="currentColor"/><path d="M12 12v10M8 6a5.7 5.7 0 0 0 0 8M16 6a5.7 5.7 0 0 1 0 8M5 3a10 10 0 0 0 0 14M19 3a10 10 0 0 1 0 14"/></svg>';
  window.WideFiles={select,clear,fixture,panel,act,key,trying,waves};
})();
