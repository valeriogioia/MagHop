/* File handoff examples for the iPad and Mac design references.
   Only local fixtures are rendered. No app, file picker or script is launched. */
(() => {
  const pad=Boolean(window.PadScenes), catalog=window.PadScenes||window.MacScenes;
  const scenes={
    'direct-attempt':['Trying a direct delivery','Show radio waves only during a live attempt. Queued and a clock mean the message is idle.'],
    'file-details':['File details',pad?'Tap a file in chat. Open uses Quick Look. Save to Files and Share… are always available for local files.':'Click a file in chat. Open uses the default app. Press Space for Quick Look. Save… and Share… keep the original file.'],
    'file-preview':['Inline preview','Only TXT, PDF and supported audio have an inline preview. Keep the same actions for every local file.'],
    'file-warning':['Outside Contacts','Ask before opening an otherwise ordinary document from someone outside Contacts. Cancel keeps the copy closed.'],
    'file-script':['Script from a contact','A saved contact does not exempt a script from the first-open question.'],
    'file-combined':['Two reasons to check','Combine the sender and configuration profile warnings. Cancel is the default.'],
    'file-long':['Long filename','Wrap the full filename including the extension. Keep the sender and actions visible.'],
    'file-large':[pad?'File details · AX5':'File details · Enlarged text',pad?'At the largest text size stack actions and scroll the body independently.':'Text enlargement stress test. The Mac panel normally uses fixed point sizes. Wrap names and retain the footer.'],
    'file-opening':['Opening a file','Show progress in place. Ignore repeat requests and let the user cancel.'],
    'file-quicklook':['Quick Look',pad?'Return to File details with Done.':'Space previews the selected document. Escape returns to File details.'],
    'file-failed':['Cannot open a file','Offer Share… to try another app and keep saving available.'],
    'file-missing':['File no longer available','Keep the name, sender and original size. Remove all file actions.'],
    'file-actions':['Several files in chat','Use one Files… command for the whole message. A single local file keeps its Save and Share shortcuts.'],
    'file-list-missing':['Files · Missing copy','Keep the missing file in order. Select it to see its original size and how to get a new copy.'],
    'file-multiple':['Choose a file','List files in message order. Select one to see its details and actions.']
  };
  Object.assign(catalog.Messages,scenes,{
    'shared-details':['Shared in chat · File details','Keep Show in chat available. Select Open to try the GPX track in the system viewer.'],
    'shared-warning':['Shared in chat · First open',pad?'Ask in a card inside the existing sheet. The file stays covered until a choice is made.':'Ask before the first Open or Quick Look. Return or Escape cancels the question.'],
    'shared-opening':['Shared in chat · Opening','Allow one pending request. Cancel stays in the footer.'],
    'shared-failed':['Shared in chat · Cannot open','Promote Share… to try another app. Save stays available.'],
    'shared-missing':['Shared in chat · Missing copy','Preserve the filename and original size. The only action is Show in chat.'],
    'shared-unverified':['Shared in chat · Not verified yet','Keep the signature note and Show in chat. Withhold the contents and all file actions.']
  });
  if(!document.getElementById('app'))return;

  const copies=new WeakSet();
  const risks={
    script:'Scripts can run commands on your device.',
    app:'Apps can run code on your device.',
    installer:'Installers can add software to your device.',
    profile:'Profiles can change your device settings.'
  };
  const names={gpx:'GPX track',pdf:'PDF document',txt:'Plain text',m4a:'Audio file',wav:'Audio file',docx:'Word document',sh:'Shell script',app:'Application',pkg:'Installer',mobileconfig:'Configuration profile',shortcut:'Script',dmg:'Installer',zip:'ZIP archive',mp4:'Video file'};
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
    if(!(id in scenes)&&id!=='shared-warning')return;
    clear(people);
    if(id==='shared-warning'){
      // Keep Maya's saved contact and the first-open question on distinct destinations.
      const last=msg('Trail map.pdf','09:15','','file',{size:'482 KB',unknown:true});
      example=person('Alex Rivera','40adf9bf39edcb9ad7503a3f409917ea','09:15',0,'Active','27 min ago',
        msg('Here’s the trail map.','09:14'),last);
      example.outsideFiles=true;
      people.unshift(example);
      return {current:example,focusMsg:last,panel:'',overlay:''};
    }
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
    const f=({warning:file('Lake weekend.docx',84,{unknown:true}),preview:parts[1],
      script:file('Build route.sh',1,{risk:'script'}),
      combined:file('Lodge.mobileconfig',1,{risk:'profile',unknown:true}),
      long:file('North shore weekend itinerary and arrival times.docx',84),
      large:file('Lake weekend.docx',84,{large:true}),
      opening:file('Route notes.docx',96),quicklook:file('Route notes.docx',96),
      missing:file('Trail map.pdf',124,{missing:true})})[mode]||parts[0];
    const multi=['multiple','actions','list-missing'].includes(mode);
    if(mode==='list-missing')parts.splice(0,parts.length,file('Lake weekend.docx',84,{missing:true}),parts[1],file('North ridge.gpx',35,{unsupported:true}));
    const last=multi?msg('Here are the route files.','09:42','','bundle',{parts,caption:'Here are the route files.'}):
      msg(f.title,'09:42','','file',{...f,size:f.kb+' KB'});
    const known=['script','long','large','list-missing'].includes(mode);
    if(known){saved=maya;people.splice(people.indexOf(maya),1)}
    example=person(known?maya.name:f.unknown?'Alex Rivera':'Ari Parker',
      known?maya.address:f.unknown?'40adf9bf39edcb9ad7503a3f409917ea':'601ca192355e487aaf27317ea42bc71b','09:42',0,'Active','Just now',
      msg('Is the north trail open?','09:38','Delivered'),msg('Yes, I have the latest route.','09:41'),last);
    people.unshift(example);
    const initial={script:'warning',combined:'warning','list-missing':'multiple',long:'details',large:'details'};
    select(last,example.name,null,initial[mode]||mode);
    return {current:example,focusMsg:last,panel:mode==='actions'?'actions':'',overlay:mode==='actions'?'':'file'};
  }
  function info(f){
    const title=f.title||f.text,ext=title.split('.').pop().toLowerCase();
    // These are simulated engine flags. Production uses the verified file type.
    const risk=risks[f.risk||({sh:'script',shortcut:'script',app:'app',pkg:'installer',dmg:'installer',mobileconfig:'profile'})[ext]];
    return {title,ext,type:names[ext]||'File',size:f.size||(f.kb||(f.type==='music'?87:124))+' KB',risk};
  }
  function header(f,inList=false){
    const {title,ext,type,size}=info(f);
    const separator=pad&&f.large?'\n':' · ';
    const description=f.missing?(inList?'File no longer on this device':size):type+separator+size;
    return '<span class="wf-doc" aria-hidden="true">'+M.icon('file',34)+'<b>'+(/^[a-z0-9]{1,4}$/.test(ext)?ext.toUpperCase():'FILE')+'</b></span>'+
      '<span class="wf-heading"><strong><bdi>'+M.esc(title)+'</bdi></strong><span>'+M.esc(description)+'</span></span>';
  }
  function preview(ext){
    if(ext==='m4a')return '<audio controls preload="none" aria-label="Play Directions.m4a" src="'+(pad?'ipad/shared':'macos')+'/directions.m4a"></audio>';
    if(ext==='txt')return '<div class="wf-text">Meet at the wooden bridge at 10:30. Bring water and a windbreaker.</div>';
    if(ext==='pdf'||ext==='docx')return '<div class="wf-paper"><small>NORTH SHORE &nbsp; / &nbsp; TRAIL 04</small><h2>Lake trail</h2><p>Cross the wooden bridge and follow the shoreline to the boathouse.</p><div><b>3.2 km</b> &nbsp; · &nbsp; 55 min &nbsp; · &nbsp; Easy</div></div>';
    return '';
  }
  /** Use the same native-sized confirmation in chat and in the collection sheet. */
  function question(f,who,shared=false){
    const reasons=[f.unknown?'This sender isn’t in your contacts.':'',info(f).risk].filter(Boolean).join(' ');
    const body='<div class="wf-file">'+header(f)+'</div><div class="wf-from">From <b><bdi>'+M.esc(who)+'</bdi></b></div>'+
      '<div class="wf-warning">'+M.icon('alert',19)+'<div>'+reasons+' Only open it if you trust the sender and expected this file.</div></div>';
    const controls=M.btn('wf:cancel','Cancel','main').replace('<button','<button autofocus')+M.btn('wf:confirm','Open');
    const card=M.frame('Open this file?',body,controls,'wf wf-confirm').replace('role="dialog"','role="alertdialog"').replace('aria-label="Close window"','aria-label="Close"');
    return shared?card.replace('data-act="close"','data-sc="cancel"').replaceAll('data-act="wf:', 'data-sc="'):card;
  }
  function panel(makePanel,btn){
    const frame=(...args)=>makePanel(...args).replace('aria-label="Close window"','aria-label="Close"');
    const {title,ext,risk}=info(item), name=M.esc(title), from=M.esc(sender);
    const fileRow='<div class="wf-file">'+header(item)+'</div><div class="wf-from">From <b>'+from+'</b></div>';
    const action=(a,t,c='')=>btn('wf:'+a,t,c);
    const back=list?action('list','Files','link').replace('<button','<button aria-label="Back"'):'';
    if(state==='multiple')return frame('Files',files.map((f,i)=>{
      const {title,size,type}=info(f);
      const label=[title,f.missing?'':type,size,f.missing?'File no longer on this device':'Available'].filter(Boolean).join(', ');
      return '<button class="wf-file" aria-label="'+M.esc(label)+'" aria-description="Opens the file details" data-act="wf:pick:'+i+'">'+header(f,true)+M.icon('chevron',16)+'</button>';
    }).join(''),btn('close','Done','main'),'wf');
    if(state==='warning')return question(item,sender);
    if(state==='quicklook')return frame('Quick Look','<div class="wf-file">'+header(item)+'</div>'+preview(ext),action('cancel','Done','main'),'wf wf-look');
    const status=(a,b)=>'<div class="wf-state" role="status" aria-atomic="true" aria-label="'+name+'. '+a+'. '+b+'"><strong>'+a+'</strong>'+b+'</div>';
    if(item.missing)return frame('File details',fileRow+status('File no longer on this device','Ask the sender to share it again.'),back+btn('close','Done','main'),'wf');
    if(state==='opening')return frame('File details',fileRow+'<div class="wf-opening" role="status" aria-label="Opening '+name+'"><i aria-hidden="true"></i>Opening…</div>',action('cancel','Cancel'),'wf');
    const failed=state==='failed';
    const detail=failed?status('Couldn’t open this file','Share it to try another app.'):
      (['txt','pdf','m4a'].includes(ext)&&!risk&&(!item.unknown||copies.has(item))?preview(ext):'<p class="wf-hint">No inline preview.'+(pad?' Choose Open to try Quick Look.':'')+'</p>');
    const hint=!pad&&!failed?'<p class="wf-hint wf-key">Press Space for Quick Look.</p>':'';
    const share=action('share','Share…',failed?'main':'');
    const foot=back+action('save',pad?'Save to Files':'Save…')+(failed?share.replace('<button','<button autofocus'):share+action('open','Open','main'));
    return frame('File details',fileRow+detail+hint,foot,item.large?'wf wf-large':'wf');
  }
  function act(a,i){
    if(item.missing&&['open','look','confirm','save','share'].includes(a))return;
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
    if(a==='list')document.querySelector('[data-act="wf:pick:'+files.indexOf(item)+'"]')?.focus({preventScroll:true});
  }
  function key(k){
    if(!document.querySelector('.scrim:not(.shared-scrim) .wf'))return false;
    if(k==='Escape'&&list&&!['multiple','quicklook','warning','opening'].includes(state)){act('list');return true}
    if(k==='Escape'&&['warning','quicklook','opening'].includes(state)){act('cancel');return true}
    if(k===' '&&document.activeElement?.closest('.wf :is(button,input,audio)'))return false;
    if(!pad&&k===' '&&!item.missing&&state==='details'){act('look');return true}
    if(!pad&&k===' '&&state==='quicklook'){act('cancel');return true}
    return false;
  }
  const trying=name=>!name||name==='Unnamed'?'Trying to reach the recipient…':'Trying to reach '+name.trim().split(/\s+/)[0]+'…';
  const waves='<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="10" r="1.5" fill="currentColor"/><path d="M12 12v10M8 6a5.7 5.7 0 0 0 0 8M16 6a5.7 5.7 0 0 1 0 8M5 3a10 10 0 0 0 0 14M19 3a10 10 0 0 1 0 14"/></svg>';
  window.WideFiles={select,clear,fixture,panel,act,key,trying,waves,question};
})();
