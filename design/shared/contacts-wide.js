/* Saved destinations in the Mac and iPad design references. */
(() => {
  const pad=!!window.PadScenes;
  const scenes={
    contacts:['Contacts','Open the address book beside Unread. Browse saved names for this identity even without a connection or a chat. Names without a leading letter appear under # at the end.'],
    'contacts-search':['Search contacts','Search the entire saved list by name or address. Compare the short addresses of people with the same name.'],
    'contacts-detail':['Saved contact','Check the full address before choosing Message. Go back to the same contact, search and scroll position.'],
    'contacts-blocked':['Blocked contact','Keep the saved name and address. Suppress the photo, personal status and Message. Unblocking requires confirmation.'],
    'contacts-menu':['Contact actions',pad?'Touch and hold a row or press Shift F10 to share or remove that contact.':'Secondary-click a row or press Shift F10 to share or remove that contact.'],
    'contacts-share':['Share contact','Check the public name and full address. Search saved recipients by name or address. Nothing leaves MagHop.'],
    'contacts-recipient':['Choose a recipient','Tab moves to search. Select one saved recipient, then confirm with Send or ⌘Return. Escape cancels.'],
    'contacts-sent':['Contact sent','View contact opens the local entry. Send a public name and LXMF address only. Preserve existing drafts.'],
    'contacts-received':['Contact received','Hide unverified details. Identify your own address. Add contact opens a review. For a late card, its timestamp opens Message info.'],
    'contacts-review':['Review shared contact','Check the full address with the person. Save a private name on this device or cancel.'],
    'contacts-remove':['Remove from Contacts','Cancel is the safe default. Keep the conversation and any existing block.'],
    'contacts-removed':['Contact removed','Return to the list with one fewer contact. Keep messages, the search and scroll position.'],
    'contacts-none':['No matching contacts','Clear search to see everyone saved on this device. A search never queries the network.'],
    'contacts-empty':['No contacts yet','Add a contact without starting a conversation. Saved contacts stay separate from the people MagHop has heard on the network.']
  };
  Object.assign((window.PadScenes||window.MacScenes).Messages,scenes);
  const app=document.getElementById('app');
  if(!app)return;

  const C=SavedContacts, kind=pad?'mh':'mac';
  const $=q=>app.querySelector(q);
  const field=()=>$('#directory-search');
  const list=()=>$('#directory-list');
  const control=id=>$('[data-directory="'+id+'"]');
  const row=addr=>$('[data-directory-address="'+addr+'"]');
  const esc=t=>M.esc(t);
  const chatOnly=id=>id==='contacts-sent'||id==='contacts-received';
  const isDirectory=id=>!!layer||Object.hasOwn(scenes,id)&&!chatOnly(id);
  const samples=C.create(),luca=samples.find(p=>p.id==='luca');
  const normal=samples.map(p=>p.id==='luca'?{...p,blocked:false,heard:11,status:'At the lake 🎣'}:p);
  const eli=normal.find(p=>p.id==='eli'),maya=normal.find(p=>p.id==='maya');
  const alex='beee2e9c5c91c097b3d2a9e283ecabeb';
  const saved=new Map(normal.map(p=>[p.addr,p]));
  let example,exampleChats,originalName;
  let layer='',subject='',recipient='',query='',shared,source='',draft='',fromList=false;
  let detailScroll=0,recipientScroll=0,inspectorScroll=0,originIndex=-1;
  const book=()=>empty?firstSave:example||saved;
  const lookup=addr=>contacts().find(p=>p.addr===addr);
  const firstSave=new Map();
  let sampleBlock=false,empty=false,adding=false,term='',selected='',confirming=false,offset=0,origin='',focus='',notice;

  /** Project the current identity only. Fixture overrides stay in their own examples. */
  function contacts(){
    const items=[...book().values()];
    return C.filter(items.map(p=>({...p,blocked:blocked(p.addr)})),'').map(p=>p.name?p:{...p,name:C.short(p)});
  }
  const blocked=addr=>sampleBlock&&addr===luca.addr||prefs.isBlocked(addr);
  const current=()=>contacts().find(p=>p.addr===selected);
  const entry=()=>`<button class="directory-open" data-act="screen:contacts" aria-label="Contacts" title="Contacts" aria-haspopup="dialog">${C.icon(pad?21:17)}<span>Contacts</span></button>`;

  /** Returning from Add contact reuses the same sheet instead of opening a chat. */
  function prepare(id,fixture,previous,people,person,msg){
    layer=subject=query=recipient='';shared=null;fromList=false;detailScroll=recipientScroll=inspectorScroll=0;
    if(fixture){
      if(exampleChats){
        people.splice(0,people.length,...exampleChats);
        M.state.name=originalName;
        exampleChats=null;
      }
      example=null;
    }
    if(adding&&!fixture&&['add','scan'].includes(id))return;
    adding=false;confirming=false;focus='';sampleBlock=false;empty=false;
    if(!Object.hasOwn(scenes,id))return;
    origin=fixture?'chat':previous;
    offset=0;selected='';term='';
    if(fixture){
      example=new Map(normal.map(p=>[p.addr,{...p}]));
      sampleBlock=id==='contacts-blocked';empty=id==='contacts-empty';
      if(empty)firstSave.clear();
      if(id==='contacts-detail')selected=normal.find(p=>p.id==='maya').addr;
      if(sampleBlock)selected=luca.addr;
      if(id==='contacts-search')term='Alex';
      if(id==='contacts-none')term='Robin';
      if(chatOnly(id)||id==='contacts-review'){
        // Keep the receiver's unsaved address and the sender's history in separate examples.
        const received=id!=='contacts-sent';
        const text=['Are you joining us on Saturday?','Yes! I just need a ride to the trailhead.',
          'Eli’s driving from town. He has two seats left.','Perfect! Can you share his contact?'];
        const lines=text.map((t,i)=>msg(t,['09:31','09:34','09:37','09:40'][i],i%2===Number(received)?'Delivered':''));
        shared=C.card(eli);
        if(received){
          const cards=C.receivedCards(maya.addr).map(({time,waiting,own,card,caption})=>
            msg(waiting?C.hiddenTitle:own?C.ownAddress:C.preview(card),time,'',waiting?C.hiddenState:'contact',{card:card||{},waiting,own,contactText:caption}));
          lines.splice(0,lines.length,...cards);
        }else lines.push(msg(C.preview(shared),'09:41','Delivered','contact',{card:shared}));
        exampleChats=people.slice();originalName=M.state.name;
        if(received){
          example.delete(eli.addr);example.delete(maya.addr);
          example.set(alex,{addr:alex,name:'Alex Morgan',publicName:'Alex Morgan',saved:true,heard:1});
          M.state.name=maya.name;
        }
        const target=received?example.get(alex):maya;
        const chat=person(target.name,target.addr,'09:41',0,'Active','1 min ago',...lines);
        people.splice(0,people.length,chat,...people.filter(p=>![maya.addr,eli.addr].includes(p.address)));
        if(id==='contacts-review'){
          source=target.name;draft=shared.name;layer='review';focus='panel';originIndex=lines.length-1;
        }
        return chat;
      }
      if(id==='contacts-menu'){layer='menu';subject=eli.addr;fromList=true}
      if(id==='contacts-share'||id==='contacts-recipient'){
        layer='share';selected=subject=eli.addr;
        if(id==='contacts-recipient')recipient=maya.addr;
      }
      if(id==='contacts-remove'){selected=subject=eli.addr;layer='remove'}
      if(id==='contacts-removed')example.delete(eli.addr);
    }
    focus=term?'search':'panel';
  }

  /** Ordinary saves and peer actions use exactly the same address as the directory. */
  function remember(p){
    const addr=p.addr||p.address;
    const existing=book().get(addr);
    WidePeers.setSaved(addr,true,p.name);
    book().set(addr,{id:addr,saved:true,status:'',heard:p.addr?p.heard:null,...existing,name:p.name,addr,
      announcedName:p.announcedName||existing?.announcedName||'',publicName:p.publicName||existing?.publicName||''});
  }

  /** Unblocking cannot immediately restore the previous photo or status. */
  function revoke(addr){
    const p=book().get(addr);
    if(p){p.status='';p.heard=null;p.revoked=true}
  }
  /** Use initials only while a contact is blocked. */
  const avatar=(p,size)=>M.avatar(p.name,size,false,p.addr,p.blocked||p.revoked);
  const action=(id,label,style='')=>`<button type="button" class="${kind}-btn ${style}" data-directory="${id}">${label}</button>`;
  const address=p=>`<button class="${kind}-address" data-directory="copy" aria-label="Copy LXMF address, ${esc(p.addr.split('').join(' '))}"><code dir="ltr">${esc(p.addr.slice(0,16))}<wbr>${esc(p.addr.slice(16))}</code>${M.icon('copy',17)}</button>`;

  /** A whole row opens details. Highlight a namesake's address even after narrowing to one. */
  function contactRow(p,all){
    const secondary=C.secondary(all,p),suffix=p.addr.slice(-4).split('').join(' ');
    const label=[p.name,p.blocked?'Blocked':secondary===p.status?secondary:'','Address ending in '+suffix].filter(Boolean).join(', ');
    return `<button type="button" class="${kind}-row directory-row" data-directory="open" data-directory-address="${esc(p.addr)}" aria-label="${esc(label)}" aria-description="Show contact details. More actions with Shift F10." aria-keyshortcuts="Shift+F10">
      ${avatar(p,pad?40:34)}<span class="item-copy"><strong dir="auto">${esc(p.name)}</strong>
      ${secondary?'<small dir="auto">'+(p.blocked?M.icon('ban',14):'')+esc(secondary)+'</small>':''}</span>${M.icon('chevron',pad?17:14)}</button>`;
  }
  function results(all,hits){
    if(!hits.length)return `<div class="directory-empty">${all.length?M.icon('search',36):C.icon(40)}
       <h2>${all.length?'No matching contacts':'No contacts yet'}</h2>
       <p>${all.length?'Try a different name or address.':'Save a name and LXMF address to find them here.'}</p>
       ${all.length?action('clear','Clear search','link'):action('add','Add contact','main')}</div>`;
    return C.groups(hits).map(([letter,group])=>`<section class="directory-group" aria-label="${esc(letter)}">
      <h3>${esc(letter)}</h3><div>${group.map(p=>contactRow(p,all)).join('')}</div></section>`).join('');
  }

  /** Keep the address fully visible and make a conversation an explicit choice. */
  function detail(p){
    const activity=p.heard==null?'Not heard yet':p.heard<120?'Active':p.heard<1440?'Heard recently':'Last heard '+Math.floor(p.heard/1440)+' days ago';
    const copy=confirming?'<p>You’ll be able to exchange messages and calls again.</p>':
      p.blocked?'<p>You’ve blocked this contact.</p>':p.revoked?'<p>Not heard yet</p>':ContactStatus.header({address:p.addr},activity,false);
    const alias=!p.blocked&&p.announcedName&&p.announcedName!==p.name?
      '<div class="ins-data"><div>Announced name <strong dir="auto">'+esc(p.announcedName)+'</strong></div></div>':'';
    const controls=confirming?action('cancel','Cancel','main')+action('confirm','Unblock'):
      p.blocked?action('unblock','Unblock…'):action('message',M.icon('message',18)+'Message','main');
    return `<div class="directory-detail">
      <div class="ins-top">${avatar(p,pad?82:72)}<h2 dir="auto">${esc(p.name)}</h2>
      ${copy}</div>${alias}
      <div class="mini-heading">LXMF address</div>${address(p)}
      <div class="directory-actions">${controls}</div>
      ${confirming?'':`${p.blocked?'':`<div class="mini-heading">Offline delivery</div><div class="ins-data"><div>Receipts <strong>${p.id==='maya'?'Supported':'Not seen yet'}</strong></div></div>`}${manage(p.addr)}`}</div>`;
  }

  const glyph=key=>C.actionIcon(key,pad?21:17);
  const titleOf=card=>card.name||'LXMF contact';
  const face=(card,size)=>M.avatar(card.name||'?',size,false,card.addr,true);
  const first=name=>String(name).trim().split(/\s+/)[0];
  const liveBook=()=>C.recipients(contacts(),lookup(subject),query);
  const safeCard=p=>p&&!p.blocked?C.card(p):null;
  const item=(id,label,style='',attrs='')=>`<button type="button" class="${kind}-btn ${style}" data-people="${id}" ${attrs}>${label}</button>`;

  /** The conversation inspector and directory detail use the same two bottom rows. */
  function manage(addr){
    const p=lookup(addr);
    if(!p)return '';
    const button=(key,label)=>`<button type="button" data-people="${key}" data-address="${esc(addr)}">${glyph(key)}<span>${label}</span>${key==='share'?M.icon('chevron',15):''}</button>`;
    return `<div class="directory-manage">${safeCard(p)?button('share','Share contact'):''}${button('remove','Remove from Contacts')}</div>`;
  }
  function menu(){
    const p=lookup(subject);
    const command=(id,icon,label)=>`<button type="button" data-people="${id}" data-address="${p.addr}" role="menuitem">${icon}<span>${label}</span></button>`;
    return `<div class="directory-mask directory-context"><div class="directory-menu" role="menu" aria-label="${esc(p.name)}">
      ${p.blocked?'':command('message',M.icon('message',18),'Message')}
      ${safeCard(p)?command('share',glyph('share'),'Share contact'):''}
      ${command('copy',M.icon('copy',18),'Copy address')}<hr>${command('remove',glyph('remove'),'Remove from Contacts')}
      </div></div>`;
  }
  function question(){
    const p=lookup(subject);
    const duplicate=contacts().some(other=>other.addr!==p.addr&&other.name===p.name);
    const label=duplicate?p.name+' · '+C.short(p):p.name;
    return `<div class="directory-mask"><section role="alertdialog" aria-modal="true" aria-labelledby="remove-question" aria-describedby="remove-consequence" class="directory-alert">
      <h2 id="remove-question">Remove <bdi>${esc(label)}</bdi> from Contacts?</h2>
      <p id="remove-consequence">${esc(C.removeNote(p))}</p>
      <div>${item('cancelRemoval','Cancel')}${item('confirmRemoval','Remove','destructive')}</div>
    </section></div>`;
  }
  const removalText=p=>p.name+' removed from Contacts';
  const noticeMarkup=()=>`<div role="status" class="directory-notice">${glyph('check')}${esc(removalText(eli))}</div>`;

  function shell(title,body,foot,variant){
    const chrome=pad?M.traffic().replace('data-act="close"','data-people="cancel"'):'';
    return `<section class="${kind}-panel directory directory-${variant}" role="dialog" tabindex="-1" aria-modal="true" aria-label="${title}">
      <div class="panel-top"><div>${chrome}</div><strong>${title}</strong><div></div></div>
      <div class="${kind}-scroll">${body}</div>
      <div class="panel-foot">${pad?'':item('cancel','Cancel')}${foot}</div></section>`;
  }
  /** Single selection. A filtered-out choice is cleared before a send can be confirmed. */
  function recipientGroups(){
    const all=contacts(),matches=liveBook();
    if(!matches.length)return `<div class="directory-empty">${M.icon('search',32)}<h2>${query?'No matching contacts':'No other contacts'}</h2><p>${query?'Try a different name or address.':'Save another contact to share this card.'}</p>${query?item('reset','Clear search','link'):''}</div>`;
    const recent=query.trim()?[]:['maya','noor','kai'].map(id=>matches.find(p=>p.id===id)).filter(Boolean);
    const groups=C.groups(matches.filter(p=>!recent.includes(p)));
    if(recent.length)groups.unshift(['Recent',recent]);
    return groups.map(([key,rows])=>`<section class="directory-group" aria-label="${esc(key)}"><h3>${esc(key)}</h3><div>
      ${rows.map(p=>{
        const suffix=C.secondary(all,p)===C.short(p)?'<small>'+esc(C.short(p))+'</small>':'';
        const chosen=p.addr===recipient;
        return `<button type="button" class="${kind}-row directory-row" data-people="recipient" data-address="${p.addr}" aria-pressed="${chosen}" aria-label="${esc(p.name)}, address ending in ${p.addr.slice(-4).split('').join(' ')}">
          ${avatar(p,pad?40:34)}<span class="item-copy"><strong dir="auto">${esc(p.name)}</strong>${suffix}</span>
          <span class="recipient-check" aria-hidden="true">${chosen?C.actionIcon('check',16):''}</span></button>`;
      }).join('')}</div></section>`).join('');
  }
  function sendButton(){
    const p=liveBook().find(p=>p.addr===recipient);
    const duplicate=p&&contacts().some(other=>other.addr!==p.addr&&other.name===p.name);
    const to=p&&(duplicate?p.name+' · '+C.short(p):first(p.name));
    return item('send',glyph('send')+(p?'<span>Send to '+esc(to)+'</span>':'Send'),'main',p?'aria-label="Send to '+esc(p.name)+', address ending in '+p.addr.slice(-4).split('').join(' ')+'"':'disabled');
  }
  function picker(){
    const card=safeCard(lookup(subject));
    const note=C.shareNote(card);
    const content=`<div class="share-intro"><div class="share-summary">${face(card,pad?54:46)}<div>
      <strong dir="auto">${esc(titleOf(card))}</strong><code dir="ltr">${esc(card.addr)}</code></div></div>
      <p>${esc(note)}</p><h3>Send to</h3></div>
      ${M.searchField('recipient-search','Name or address',query,'Search recipients')}
      <div id="recipient-list">${recipientGroups()}</div>`;
    return shell('Share contact',content,sendButton(),'picker');
  }

  /** Render only the two card fields. Never resolve a local photo or personal status. */
  function bubble(m,sender){
    if(m.waiting)return '<div class="directory-bubble">'+C.waiting()+'</div>';
    const card=m.card,known=lookup(card.addr),add=!known&&!blocked(card.addr);
    if(m.own)return `<div class="directory-bubble"><span>${face(card,pad?46:42)}<span><strong>${C.ownAddress}</strong><code dir="ltr">${C.short(card)}</code></span></span></div>`;
    const caption=m.contactText?'<small class="directory-caption" dir="auto">'+esc(m.contactText)+'</small>':'';
    const spoken=[m.delivery?'Shared by you':'Shared by '+sender,titleOf(card),'Address ending in '+card.addr.slice(-4).split('').join(' '),m.contactText,add?'Add contact':'View contact'].filter(Boolean).join(', ');
    const data=`aria-label="${esc(spoken)}" data-people="card" data-address="${card.addr}" data-card-name="${esc(card.name)}" data-source="${esc(sender)}"`;
    return `<button type="button" class="directory-bubble" ${data}><span>${face(card,pad?46:42)}<span><strong dir="auto">${esc(titleOf(card))}</strong><code dir="ltr">${C.short(card)}</code></span></span>${caption}<span>${add?glyph('add')+'Add contact':'View contact'+M.icon('chevron',14)}</span></button>`;
  }
  const addressText=text=>C.addressText(text,esc);

  /** Show exactly the eligible evidence on both the selection and review screens. */
  function evidence(m){
    if(m.waiting)return '';
    if(!m.card)return addressText(m.text||'Photo');
    const card=m.card;
    return (card.name?'Contact: '+esc(card.name)+'<br>':'')+'LXMF address:<br>'+addressText(card.addr)+
      (m.contactText?'<br>'+addressText(m.contactText):'');
  }
  function reportRows(messages){
    return messages.map((m,i)=>{
      if(m.delivery)return '';
      if(m.waiting)return '<div class="helper">'+esc(C.hiddenPreview)+'</div>';
      return '<label><input type="checkbox" name="reported" value="'+i+'"><span>'+evidence(m)+'</span></label>';
    }).join('');
  }

  function review(){
    const isBlocked=blocked(shared.addr);
    const content=`<div class="directory-detail">
      <div class="ins-top">${face(shared,pad?76:66)}<h2 dir="auto">${esc(titleOf(shared))}</h2>
      <p>${source?'Shared by '+esc(source):'Shared by you'}</p></div>
      <div class="mini-heading">LXMF address</div>${address(shared).replace('data-directory="copy"','data-people="copy"')}
      ${isBlocked?'<p>This address is blocked.</p>':`<label class="stack-label" for="shared-name">Contact name <span>(optional)</span></label>
        <input id="shared-name" class="${kind}-control" dir="auto" autocomplete="off" value="${esc(draft)}" placeholder="Contact name">
        <p>This name is only for your contact list.</p>
        <div class="share-note">${M.icon('info',18)}<span>${esc(C.trustNote(shared))}</span></div>`}
    </div>`;
    return shell('Review contact',content,isBlocked?item('cancel','Done','main'):item('save','Save contact','main'),'review');
  }


  /** Reuse the platform's panel, navigation controls, search field and row kit. */
  function html(){
    if(layer==='share')return picker();
    if(layer==='review')return review();
    if(layer==='remove'&&(!Object.hasOwn(scenes,M.state.screen)||chatOnly(M.state.screen)))return question();
    const all=contacts(),p=all.find(p=>p.addr===selected),hits=C.filter(all,term);
    const title=p?(confirming?'Unblock contact?':'Contact details'):'Contacts';
    const count=p||!all.length?'':`<small id="directory-count">${esc(C.count(hits.length,all.length,term))}</small>`;
    const add=!p&&all.length?`<button type="button" data-directory="add" title="Add contact" aria-label="Add contact">${M.icon('plus',pad?24:19)}</button>`:'';
    const back=p?`<button type="button" data-directory="back" aria-label="Back to Contacts" title="Back to Contacts">${M.icon('back',pad?21:17)}</button>`:'';
    const chrome=pad&&p?back:M.traffic().replace('data-act="close"','data-directory="close"')+back;
    const bar=`<div class="panel-top"><div>${chrome}</div><div><strong>${title}</strong>${count}</div><div>${add}</div></div>`;
    const search=all.length?M.searchField('directory-search','Name or address',term,'Search contacts'):'';
    const body=p?detail(p):search+`<div id="directory-list">${results(all,hits)}</div><span class="contact-spoken" id="directory-live" role="status" aria-atomic="true"></span>`;
    const sheet=`<section class="${kind}-panel directory" role="dialog" tabindex="-1" aria-modal="true" aria-label="${title}" ${layer?'inert':''}>${bar}<div class="${kind}-scroll">${body}</div></section>`;
    return sheet+(layer==='menu'?menu():layer==='remove'?question():M.state.screen==='contacts-removed'?noticeMarkup():'');
  }

  /** Move focus into the sheet without preselecting a destructive or closing action. */
  function mount(){
    if(!$('.directory')&&!layer)return;
    if(list())list().scrollTop=offset;
    if($('.directory-detail'))$('.directory-detail').scrollTop=detailScroll;
    if(layer==='menu'){positionMenu();$('.directory-menu button')?.focus({preventScroll:true});return}
    if(layer==='remove'){$('[data-people=cancelRemoval]').focus({preventScroll:true});return}
    if(layer==='share')$('#recipient-list').scrollTop=recipientScroll;
    const target=focus==='search'?field():focus==='panel'?$('.directory'):control(focus);
    if(target)target.focus({preventScroll:true});
    focus='';
  }

  /** Update only the scrolling rows while the user is typing. */
  function search(){
    term=field().value;
    field().parentElement.querySelector('button').hidden=!term;
    const all=contacts(),matches=C.filter(all,term);
    list().innerHTML=results(all,matches);
    list().scrollTop=offset=0;
    const label=C.count(matches.length,all.length,term);
    $('#directory-count').textContent=label;
    clearTimeout(notice);
    const live=$('#directory-live');
    notice=setTimeout(()=>{if(live.isConnected)live.textContent=label},400);
  }
  function showList(){
    const addr=selected;
    confirming=false;selected='';detailScroll=0;
    M.render();
    (row(addr)||field()||control('add'))?.focus({preventScroll:true});
  }
  function close(){
    sampleBlock=false;adding=false;empty=false;
    M.state.screen=origin||'chat';M.render();
    $('[data-act="screen:contacts"]')?.focus({preventScroll:true});
  }
  function returnFromAdd(){
    adding=false;M.state.screen='contacts';focus='add';M.render();
  }
  /** Return true if a save was initiated by Contacts. No chat is created in that case. */
  function savedContact(p){
    remember(p);
    if(!adding)return false;
    term='';offset=0;
    returnFromAdd();
    const target=row(p.address);
    target?.scrollIntoView({block:'nearest'});
    target?.focus({preventScroll:true});M.toast('Contact saved.');
    return true;
  }
  function act(id,button){
    const p=current();
    switch(id){
      case 'open':offset=list().scrollTop;selected=button.dataset.directoryAddress;focus='back';return M.render();
      case 'clear':field().value='';field().dispatchEvent(new Event('input',{bubbles:true}));return field().focus();
      case 'close':return close();
      case 'back':if(confirming)return act('cancel');return showList();
      case 'copy':return M.copy(p.addr);
      case 'message':if(p&&!p.blocked)return M.openPeer(p,false);return;
      case 'unblock':confirming=true;focus='cancel';return M.render();
      case 'cancel':confirming=false;focus='unblock';return M.render();
      case 'confirm':
        if(!confirming||!p?.blocked)return;
        revoke(p.addr);sampleBlock=false;prefs.unblock(p.addr);
        confirming=false;focus='message';M.render();return M.toast('Contact unblocked.');
      case 'add':offset=list().scrollTop;adding=true;return M.go('add');
    }
  }
  function positionMenu(){
    const anchor=row(subject),menu=$('.directory-menu');
    if(!anchor||!menu)return;
    const mask=menu.parentElement;
    anchor.classList.add('directory-context-row');
    const box=anchor.getBoundingClientRect(),base=mask.getBoundingClientRect(),scale=base.width/mask.clientWidth;
    const x=(box.right-base.left)/scale-36,y=(box.top-base.top)/scale;
    // Place to the right if possible. Compact windows overlap the trailing edge instead.
    menu.style.left=Math.max(8,Math.min(x,mask.clientWidth-menu.offsetWidth-8))+'px';
    menu.style.top=Math.max(8,Math.min(y,mask.clientHeight-menu.offsetHeight-8))+'px';
  }
  new ResizeObserver(positionMenu).observe(app);
  function openMenu(anchor){
    if(layer)return;
    subject=anchor.dataset.directoryAddress;
    offset=list().scrollTop;fromList=true;layer='menu';M.render();
  }
  function returnLayer(){
    const previousLayer=layer;
    if(previousLayer==='share')query='';
    const selectedFromList=fromList;
    fromList=false;layer='';
    if(M.state.screen==='contacts-review')M.state.screen='contacts-received';
    if(['contacts-remove','contacts-share','contacts-recipient','contacts-menu'].includes(M.state.screen))M.state.screen='contacts';
    M.render();
    const inspector=$('.mac-inspect,.mh-inspect');
    if(inspector)inspector.scrollTop=inspectorScroll;
    const target=selectedFromList?row(subject):previousLayer==='review'?$('[data-index="'+originIndex+'"] [data-people=card]'):$('[data-people="'+previousLayer+'"]');
    target?.focus({preventScroll:true});
  }
  function removeContact(p){
    if(layer!=='remove'||!p)return;
    const inDirectory=$('.directory');
    const before=C.filter(contacts(),term),index=before.findIndex(person=>person.addr===p.addr);
    const next=before[index+1]||before[index-1];
    const erased=safeCard({...p,blocked:false});
    if(sampleBlock&&p.blocked)prefs.block(p.name,p.addr);
    book().delete(p.addr);
    M.renameContact(p.addr,erased?.name||C.short(p));
    WidePeers.setSaved(p.addr,false,erased?.name||'');
    layer='';fromList=false;subject='';selected='';detailScroll=0;
    if(inDirectory){
      M.state.screen='contacts';
      M.render();
      const target=(next&&row(next.addr))||control('clear')||field()||control('add');
      target?.focus({preventScroll:true});
      if(target?.matches('.directory-row'))target.scrollIntoView({block:'nearest'});
    }else{
      M.render();
      const inspector=$('.mac-inspect,.mh-inspect');
      if(inspector)inspector.scrollTop=inspectorScroll;
      $('.ins-title button')?.focus({preventScroll:true});
    }
    M.toast(removalText(p));
  }
  function actionFor(button){
    const id=button.dataset.people;
    const p=lookup(button.dataset.address||subject);
    switch(id){
      case 'share':
      case 'remove':
        if(!p)return M.toast(C.unavailable.open);
        if(id==='share'&&!safeCard(p))return M.toast(C.unavailable.share);
        if(!layer){
          fromList=false;detailScroll=$('.directory-detail')?.scrollTop||0;
          inspectorScroll=$('.mac-inspect,.mh-inspect')?.scrollTop||0;
        }
        recipient=query='';recipientScroll=0;
        subject=p.addr;layer=id;focus='panel';return M.render();
      case 'message':if(p&&!p.blocked){layer='';M.openPeer(p,false)}return;
      case 'copy':
        if(layer==='menu'){returnLayer();return M.copy(p.addr)}
        if(shared)return M.copy(shared.addr);
        return;
      case 'cancelRemoval':
      case 'cancel':query='';return returnLayer();
      case 'confirmRemoval':return removeContact(p);
      case 'recipient':
        recipient=recipient===p.addr?'':p.addr;
        refreshRecipients();$('[data-people=recipient][data-address="'+p.addr+'"]')?.focus({preventScroll:true});return;
      case 'reset':$('#recipient-search').value='';$('#recipient-search').dispatchEvent(new Event('input',{bubbles:true}));$('#recipient-search').focus();return;
      case 'send':{
        const card=safeCard(p),to=liveBook().find(other=>other.addr===recipient);
        if(layer!=='share')return;
        if(!card){returnLayer();return M.toast(C.unavailable.share)}
        if(!to){recipient='';refreshRecipients();return M.toast(C.unavailable.recipient)}
        layer='';M.sendCard(to,card);return;
      }
      case 'card':
        originIndex=Number(button.closest('.msg').dataset.index);
        subject=button.dataset.address;
        if(p){
          origin=M.state.screen;term='';offset=detailScroll=0;
          selected=p.addr;focus='back';M.state.screen='contacts';M.render();return;
        }
        shared={addr:subject,name:button.dataset.cardName};
        source=button.closest('.mine')?'':button.dataset.source;
        draft=shared.name;layer='review';fromList=false;focus='panel';return M.render();
      case 'save':{
        if(layer!=='review'||blocked(shared.addr)||lookup(shared.addr))return;
        const name=draft.trim();
        remember({addr:shared.addr,name,publicName:shared.name,heard:null});
        M.renameContact(shared.addr,name||C.short(shared));returnLayer();M.toast('Contact saved.');return;
      }
    }
  }
  function refreshRecipients(){
    if(!liveBook().some(p=>p.addr===recipient))recipient='';
    const results=$('#recipient-list');
    results.innerHTML=recipientGroups();results.scrollTop=recipientScroll;
    $('[data-people=send]').outerHTML=sendButton();
  }

  /** Contacts context menu also works with a hardware keyboard in a scaled tablet. */
  function handleKey(e){
    const anchor=e.target.closest('[data-directory=open]');
    if(anchor&&(e.key==='ContextMenu'||e.shiftKey&&e.key==='F10')){
      e.preventDefault();openMenu(anchor);return true;
    }
    if(layer==='share'&&e.target.closest('.directory-picker')){
      if(e.key==='Tab'&&!e.shiftKey&&e.target.matches('.directory-picker')){
        e.preventDefault();$('#recipient-search').focus();return true;
      }
      if(e.key==='Enter'&&e.metaKey&&!e.ctrlKey&&!e.shiftKey&&!e.altKey){
        e.preventDefault();
        if(!e.repeat)$('[data-people=send]:enabled')?.click();
        return true;
      }
    }
    if(layer==='remove'&&e.key==='Tab'){
      e.preventDefault();
      const next=e.target.dataset.people==='cancelRemoval'?'confirmRemoval':'cancelRemoval';
      $('[data-people="'+next+'"]').focus();return true;
    }
    if(layer==='menu'&&['ArrowDown','ArrowUp','Tab'].includes(e.key)){
      const commands=[...app.querySelectorAll('.directory-menu button')],i=commands.indexOf(e.target);
      const delta=e.key==='ArrowUp'||e.shiftKey?-1:1;
      e.preventDefault();commands[(i+delta+commands.length)%commands.length].focus();return true;
    }
    if(layer==='review'&&e.target.id==='shared-name'&&e.key==='Enter'){
      e.preventDefault();$('[data-people=save]')?.click();return true;
    }
    return false;
  }
  app.addEventListener('contextmenu',e=>{
    const anchor=e.target.closest('[data-directory=open]');
    if(anchor){e.preventDefault();openMenu(anchor)}
  });
  let hold;
  function cancelHold(){if(hold)clearTimeout(hold.timer);hold=null}
  app.addEventListener('pointerdown',e=>{
    cancelHold();
    const anchor=e.target.closest('[data-directory=open]');
    if(!pad||!anchor||!e.isPrimary||e.button!==0)return;
    hold={x:e.clientX,y:e.clientY,timer:setTimeout(()=>{if(anchor.isConnected)openMenu(anchor)},500)};
  });
  app.addEventListener('pointermove',e=>{if(hold&&Math.hypot(e.clientX-hold.x,e.clientY-hold.y)>9)cancelHold()});
  for(const name of ['pointerup','pointercancel'])document.addEventListener(name,cancelHold);
  app.addEventListener('click',e=>{
    const target=e.target.closest('[data-people]');
    if(target)actionFor(target);
    else if(e.target.matches('.directory-mask'))returnLayer();
  });
  app.addEventListener('input',e=>{
    if(e.target.id==='shared-name')draft=e.target.value;
    if(e.target.id==='recipient-search'){
      query=e.target.value;recipientScroll=0;
      e.target.parentElement.querySelector('button').hidden=!query;
      refreshRecipients();
    }
  });
  app.addEventListener('scroll',e=>{
    if(e.target.id==='recipient-list')recipientScroll=e.target.scrollTop;
    if(e.target.matches('.directory-detail'))detailScroll=e.target.scrollTop;
  },true);


  /** Escape unwinds confirmation, details, search text, then the directory. */
  function dismiss(){
    if(layer){returnLayer();return true}
    if(adding){returnFromAdd();return true}
    if(!$('.directory'))return false;
    act(confirming?'cancel':selected?'back':term?'clear':'close');
    return true;
  }
  app.addEventListener('click',e=>{
    const button=e.target.closest('button[data-directory]');
    if(button)act(button.dataset.directory,button);
  });
  app.addEventListener('input',e=>{if(e.target===field())search()});
  app.addEventListener('scroll',e=>{if(e.target===list())offset=e.target.scrollTop},true);
  document.addEventListener('keydown',e=>{
    if(!$('.directory')||e.isComposing||e.defaultPrevented||document.querySelector('#guide[open]'))return;
    if(handleKey(e))return;
    if(layer&&layer!=='share')return;
    const search=layer==='share'?$('#recipient-search'):field();
    const rows=[...app.querySelectorAll(layer==='share'?'#recipient-list .directory-row':'#directory-list .directory-row')],i=rows.indexOf(e.target);
    if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='f'&&search){search.focus();search.select()}
    else if(e.target===search&&e.key==='ArrowDown')(rows[0]||control('clear'))?.focus();
    else if(i!==-1&&e.key==='ArrowDown')rows[i+1]?.focus();
    else if(i!==-1&&e.key==='ArrowUp')(rows[i-1]||search)?.focus();
    else if(e.target===search&&e.key==='Enter'&&rows[0])rows[0].click();
    else if(e.target===control('clear')&&e.key==='ArrowUp')search.focus();
    else return;
    e.preventDefault();
  });
  window.WideContacts={entry,html,manage,bubble,addressText,evidence,reportRows,mount,prepare,isDirectory,dismiss,savedContact,remember,blocked,revoke,adding:()=>adding};
})();
