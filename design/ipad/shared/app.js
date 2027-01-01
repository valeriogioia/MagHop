/* Offline design reference. All identities and network events are fixtures. */
(() => {
'use strict';
const utf8=new TextEncoder(),graphemes=new Intl.Segmenter('en',{granularity:'grapheme'});
const $=q=>document.querySelector(q), $$=q=>Array.from(document.querySelectorAll(q));
const root=document.documentElement, query=new URLSearchParams(location.search);
const esc=value=>String(value??'').replace(/[<>"'&]/g,c=>({'<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;','&':'&amp;'})[c]);
const paths={
globe:'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0M2 12h20M12 2c5 5 5 15 0 20M12 2c-5 5-5 15 0 20',
close:'M6 6l12 12M6 18L18 6',plus:'M12 4v16M4 12h16',minus:'M4 12h16',chevron:'m9 5 7 7-7 7',back:'m15 5-7 7 7 7',down:'m6 9 6 6 6-6',arrow:'M12 20V4m-7 7 7-7 7 7',check:'m4 12 5 5L20 6',
edit:'M20 13v5c0 2-1 3-3 3H6c-2 0-3-1-3-3V7c0-2 1-3 3-3h6M10 14l1-4L19 2l3 3-8 8z',
user:'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0M3.5 21c0-9 17-9 17 0z',contacts:'M12 8a3.5 3.5 0 1 0-7 0 3.5 3.5 0 1 0 7 0M1.5 20c0-8.6 14-8.6 14 0zM15 5c5.7 0 5.7 6.7 0 6.7M16 14c4 0 6 2 6 5h-3',
settings:'M10 2h4l.6 2.7 1.8.8 2.4-1.3 2.1 2.3-1.1 2.4.7 1.6 2.1.3v3.1l-2.4.6-.7 1.7 1.2 2.2-2.4 2.4-2.5-1.3-1.6.7-.5 2.1h-3.5l-.6-2.5-1.7-.6-2.2 1.2-2.6-2.5 1.4-2.3-.8-1.7-2.3-.6v-3.2l2.5-.6.7-1.6L3.4 6l2.4-2.2 2.4 1.4 1.3-.6zM15.5 12a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0',
search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0m-2 5 6 6',
sidebar:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3M9 4v16m-4-12h1m-1 4h1',
panel:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3M15 4v16',
lock:'M6 10h12a1.5 1.5 0 0 1 1.5 1.5V20a1.5 1.5 0 0 1-1.5 1.5H6A1.5 1.5 0 0 1 4.5 20v-8.5A1.5 1.5 0 0 1 6 10M8 10V7a4 4 0 1 1 8 0v3M12 15v2',
key:'M21 7a5.5 5.5 0 1 1-11 0 5.5 5.5 0 1 1 11 0M11 10l-9 9v3h4v-3h3v-3l4-4M16.5 6h.5',
mic:'M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0zm-4 6q0 7 7 7t7-7m-7 7v4m-3 0h6',
copy:'M10 8h9q2 0 2 2v10q0 2-2 2h-9q-2 0-2-2V10q0-2 2-2M5 16q-2 0-2-2V4q0-2 2-2h10q2 0 2 2v1',
shield:'M12 2 3.5 5v6q0 7 8.5 11 8.5-4 8.5-11V5zM8 11l3 3 5-5',
trash:'M3 6h18M9 6V3h6v3m-10 0 1 15h12l1-15m-9 4v7m4-7v7',
download:'M12 2v13m-5-5 5 5 5-5M4 15v6h16v-6',upload:'M12 15V2M7 7l5-5 5 5M4 15v6h16v-6',
share:'M12 15V2M7 7l5-5 5 5M8 9H4v12h16V9h-4',
info:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0m-10-4v.4M11 11h1v5h1',
clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
done:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M7 12l3 3 7-7',
smile:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M8 14q4 5 8 0M9 9v.8M15 9v.8',
photo:'M5 4h14q3 0 3 3v10q0 3-3 3H5q-3 0-3-3V7q0-3 3-3M2 16l5-5 6 5 4-3 5 5M17 9a1.5 1.5 0 1 1-3 0 1.5 1.5 0 1 1 3 0',
camera:'M5 6h2l2-3h6l2 3h3q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V8q0-2 3-2M16 13a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
network:'M3 16 11 5m2 0 8 11M5 18h14M14 4a2 2 0 1 1-4 0 2 2 0 1 1 4 0M5 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0M23 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
server:'M3 4h18v6H3zM3 14h18v6H3zM6 7h1M6 17h1',
bell:'M4 17q2-3 2-8a6 6 0 0 1 12 0q0 5 2 8zM10 20q2 3 4 0',
folder:'M2 5h7l3 3h10v12H2zM2 11h20',
alert:'M10.5 4q1.5-2.5 3 0l8 14q1.5 2.5-1 2.5h-17q-2.5 0-1-2.5zM12 9v4m0 3v.3',
eye:'M2 12q10-15 20 0-10 15-20 0M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
qr:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h3v3h4v4m-7 0v-1m7-6v1M6.5 6.5v.1m11-.1v.1m-11 11v.1',
log:'M3 12h4l3-9 4 18 3-9h4',message:'M12 3a10 8.5 0 1 1-3 16.6L3 21l1-4A10 8.5 0 0 1 12 3Z',
palette:'M12 2a10 10 0 1 0 0 20q3 0 2-4t4-4c8 0 4-12-6-12M6 12v.2M9 7v.2M14 6v.2m4 3v.2',
sound:'M3 10v4m4-8v12m5-15v18m5-14v10m4-7v4',refresh:'M20 11A8 8 0 1 0 19 16M20 5v6h-6',
paperclip:'m21 11-9.3 9.3a5.8 5.8 0 0 1-8.2-8.2l9.3-9.3a4 4 0 0 1 5.7 5.6l-9.4 9.4a2 2 0 0 1-2.8-2.9l8.4-8.4',
sun:'M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1.5 1.5m13 13L20 20M4 20l1.5-1.5m13-13L20 4',
moon:'M20.5 15A9 9 0 0 1 9 3a9.3 9.3 0 1 0 11.5 12z',grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
expand:'M3 9V3h6m6 18h6v-6M3 3l6 6m6 6 6 6',reply:'M20 19c0-6-2-9-11-9V5l-7 7 7 7v-5q7-1 11 5Z',
file:'M5 2h9l5 5v15H5zM14 2v6h5M9 12h6m-6 4h4',
more:'M5 12h.2M12 12h.2M19 12h.2',play:'M6 4v16l14-8Z',pause:'M6 5h4v14H6zM14 5h4v14h-4z',
stop:'M5 5h14v14H5Z',ban:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M5 5l14 14'
};
function icon(name,size=18){
 return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="${['play','pause','stop'].includes(name)?'currentColor':'none'}" stroke="currentColor" stroke-width="${name==='more'?3.5:1.75}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]||paths.info}"/></svg>`;
}
const ib=(act,symbol,label,size=18,cls='mh-icon')=>`<button class="${cls}" data-act="${act}" aria-label="${esc(label)}" title="${esc(label)}">${icon(symbol,size)}</button>`;
const traffic=(main=false)=>`<div class="traffic">${main?'<i></i>':'<button aria-label="Close" data-act="close"></button>'}<i></i><i></i></div>`;
const btn=(a,t,c='')=>`<button class="mh-btn ${c}" data-act="${a}">${t}</button>`;
const opt=(a,k,t,detail='',cls='')=>`<button class="mh-choice ${cls}" data-act="${a}">${icon(k,17)}<span>${t}</span>${detail?'<small>'+detail+'</small>':''}</button>`;
const mark=`<svg class="rays" aria-hidden="true" viewBox="0 0 24 23" width="18" height="19"><path d="M3 13 6 3M9 15l8-10m-3 15 8-5" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round"/></svg>`;
/** Use the current identity only for profile rows. Initials and photos follow the destination. */
function avatar(name,size=38,live=false,address,initialsOnly=false){
 const text=String(name||'?'),initials=text.split(/\s+/).slice(0,2).map(p=>Array.from(p)[0]||'').join('').toUpperCase();
 const self=address===undefined;
 const left=!initialsOnly&&address===maya.address;
 const right=!initialsOnly&&(self?state.photo:address===luca.address&&!state.photo);
 const tone=left||right?'':AvatarTone.attrs(address,self?'self':undefined);
 return `<span class="av" aria-hidden="true" ${tone} style="--av:${size}px">${left||right?'<img alt="" src="ipad/shared/portrait.jpg" style="object-position:'+(left?'left':'right')+' center;clip-path:circle(50%);scale:'+(self?s.photoScale||1:1)+'">':esc(initials)}${live?'<i class="live"></i>':''}</span>`;
}


// A second presentation can reuse the local fixtures, editor and message actions.
const presentation=window.MagHopPresentation;
const catalog=window.PadScenes;
const screens=Object.assign({},...Object.values(catalog)),ids=Object.keys(screens);
// Sample last-heard times are independent of the last message and the chat header tier.
const person=(name,address,last,unread,heard,elapsed='Not heard yet',...messages)=>({name,address,last,unread,heard,elapsed,messages,draft:'',reply:null,files:[]});
const msg=(text,time,delivery='',type='text',extra={})=>({text,time,delivery,type,...extra});
const maya=person('Maya Chen','ee1475a82264881531d6b3ecfe264670','09:42',0,'Connected','Just now',
 msg('Did you make the early train?','08:12','Delivered','text',{early:true}),
 msg('Just! I’m at the trailhead now.','08:53','','text',{early:true}),
 msg('Send a photo when you reach the top.','08:55','Delivered','text',{early:true}),
 msg('Almost there. The mist is lifting.','09:28','','text',{early:true}),
 msg('How’s the view up there?','09:36','Delivered'),
 msg('Found the cabin. Worth the climb!','09:38','','photo',{emoji:'❤️'}),
 msg('Wow. Which trail did you take?','09:40','Delivered'),
 msg('Voice note','09:42','','voice'));
const luca=person('Luca Rossi','755fdabc7a4c21defceecdf3acbb63a8','09:31',2,'Active','11 min ago',msg('Did you get the map?','08:41','Delivered'),msg('Got it, thanks!','09:30'),msg('See you by the lake.','09:31'));
const people=[maya,luca,
 person('Noor Ali','95e368c2b85653cf7eb787bf8cddf00e','09:17',0,'Active','25 min ago',msg('The blue trail is open.','09:11'),msg('I’ll take that one.','09:17','Stored for delivery')),
 person('Eli Brooks','21c45d3883d3cc96d2102278c1ffa8dc','08:54',1,'Active','45 min ago',msg('Can you send a copy?','08:05','Delivered'),msg('Trail map.pdf','08:54','','file')),
 person('Sofia García','b8d5c660c870a602d49651f68540c62b','Yesterday',0,'Heard recently','15 hr ago',msg('Have a good trip!','18:41')),
 person('Kai Nakamura','b21600c2380982ae61f18882d54f3b26','Yesterday',0,'Heard recently','16 hr ago',msg('There’s a bakery by the lake.','17:20'),msg('I’ll bring coffee ☕️','17:22','Delivered')),
 person('Ada Wilson','4aed60d8955a6bf470424240b6f4f641','Monday',0,'Last heard 3 days ago','3 days ago',msg('How’s your connection?','17:30','Delivered'),msg('Back in range now.','18:00')),
 person('North Ridge','7045e12ee765282b1e3ccdc0b0c0001e','Sunday',0,'Last heard 4 days ago','4 days ago',msg('Cedar trail is clear.','08:42'))];
const pending=person('Sam Rivera','dc51b65b3933622bed4062907a6ef1af','09:42',0,'Last heard 1 day ago','1 day ago',
 msg('Change of plans.','08:52','Delivered'),msg('Is the cabin still open?','09:01','Not delivered','text',{reason:'Sending stopped.'}),msg('I’ll leave a map at the gate.','09:30','Stored for delivery'),msg('Let me know when you get there.','09:42','Waiting for path'));
const sendingToRelay='Sending to relay…';
let relayChat;
const filesChat=person('Eli Brooks','21c45d3883d3cc96d2102278c1ffa8dc','09:42',0,'Active','Just now',
 msg('Here’s the updated trail map.','09:32'),msg('Trail map.pdf','09:33','','file'),msg('Any changes to the route?','09:39','Delivered'),msg('Directions.m4a','09:42','','music'));
const warningChat=person('West Ridge','888f31143ea4494ea61b332ddd325917','09:42',0,'Not heard yet','Not heard yet',
 msg('The cabin is by the lake.','09:26','','unverified'),
 msg('Message from my second device.','09:34','','unchecked'),
 msg('Message with invalid signature','09:42','','invalid'));
const extraPeers=[person('Alice Scott','9670d501c0c83ccdb25f2c02811382e3','',0,'Active','8 min ago'),person('Hill station','81ca32cbd74d08fbb1d45ef1762385a2','',0,'Heard recently','3 hr ago')];
// Old bookmarks for the retired local network step open the custom form.
const start=query.get('screen')==='lan'?'setup':query.get('screen')||'chat';
const state={theme:query.get('theme')==='glass'?'glass':'pop',scheme:['dark','light'].includes(query.get('scheme'))?query.get('scheme'):'system',screen:'chat',name:'Alex Morgan',connected:true};
const s=state;
let current=maya,focusMsg=maya.messages.find(m=>m.type==='photo'),panel='',filter=false,find='',aside=false,hideSide=false,blank=false,narrow=false,peekSide=false,reading=null,selected=null,recording=0,sync=0,overlay='',jump=null;
let audio=new Audio('ipad/shared/directions.m4a'),speed=1,hot=null,timer,toastTimer,priorFocus;
let syncTimer,summaryTimer,syncSnapshot=false,firstBatch=true;
const isPrefs=()=>s.screen in catalog.Settings;
const isNet=()=>s.screen in catalog.Network||s.screen in catalog['First run'];
const isLockScreen=()=>s.screen==='locked'||s.screen==='instant-erase';
const showApp=()=>!(s.screen in catalog['First run'])&&!isLockScreen()&&s.screen!=='instant-alert';
const live=p=>p===maya&&s.connected&&!prefs.isBlocked(p.address);
const heard=p=>live(p)?'Connected':p.heard==='Connected'?'Active':p.heard;
const sys=matchMedia('(prefers-color-scheme: dark)');
function setTheme(){root.dataset.theme=s.theme;root.dataset.mode=s.scheme==='system'?(sys.matches?'dark':'light'):s.scheme}
function appearance(theme,scheme){s.theme=theme;s.scheme=scheme;setTheme();render()}
sys.addEventListener('change',()=>{setTheme();reference()});
function toast(t){
 const b=$('#toast'); clearTimeout(toastTimer); b.textContent=t;b.classList.add('visible');
 toastTimer=setTimeout(()=>b.classList.remove('visible'),2600);
}
function reference(){
 const sceneTitle=s.screen==='server-choice'&&query.get('radio')==='0'?'Choose a server':screens[s.screen][0];
 const sel=(action,label,val,choice,txt)=>`<button data-act="${action}:${val}" class="${val===choice?'current':''}" title="${label}" aria-label="${label}" aria-pressed="${val===choice}">${txt}</button>`;
 $('#reference').innerHTML=`<div class="ref-brand"><img src="mockups/mvp-app-icon.png" alt="">MagHop <small>iPadOS</small><a class="gallery-link" href="ipad/Boards.html" title="All boards and design system">Boards ${icon('grid',13)}</a></div>
 <div class="ref-h">${ib('prev','back','Previous screen',15,'ctl')}<button class="ref-screen" data-act="library" title="Browse all screens">${icon('grid',16)}${sceneTitle}${icon('down',15)}</button>${ib('next','chevron','Next screen',15,'ctl')}</div>
 <div class="ref-appearance"><div class="ref-segment">${sel('theme','Pop','pop',s.theme,'Pop')}${sel('theme','Glass','glass',s.theme,'Glass')}</div>
 <div class="ref-segment">${['system','light','dark'].map((m,i)=>sel('scheme',m,m,s.scheme,icon(['palette','sun','moon'][i],15))).join('')}</div>
 ${ib('guide','info','Design notes and keyboard shortcuts',18,'ctl')}${ib('expand','expand','Focus on the app · Esc to exit',17,'ctl')}</div>`;
 document.title=sceneTitle+' · MagHop for iPad';
 const locationQuery=new URLSearchParams(location.search);
 presentation?.reference({s,icon,ib,locationQuery});
 for(const key of ['screen','theme','scheme'])locationQuery.set(key,s[key]);
 try{history.replaceState(null,'','?'+locationQuery.toString())}catch{}
}
const match=(v,t)=>String(v).toLowerCase().includes(t.toLowerCase());
function highlight(str){
 const i=str.toLowerCase().indexOf(find.toLowerCase());
 return !find||i<0?esc(str):esc(str.slice(0,i))+'<mark>'+esc(str.slice(i,i+find.length))+'</mark>'+esc(str.slice(i+find.length));
}
const searchField=(key,hint,v='',label=hint)=>`<label class="mh-field">${icon('search',16)}<input type="search" id="${key}" placeholder="${hint}" aria-label="${label}" autocomplete="off" value="${esc(v)}"><button data-act="clear:${key}" aria-label="Clear search" ${v?'':'hidden'}>${icon('close',14)}</button></label>`;
function row(p,hit){
 const m=hit||p.messages.at(-1),at=people.indexOf(p),status=prefs.isBlocked(p.address)?'Blocked':m?.waiting?SavedContacts.hiddenPreview:m?.own?SavedContacts.ownAddress:m?.card?SavedContacts.preview(m.card,!!m.delivery):(live(p)?'Connected · ':'')+(m?.type==='photo'&&!m?.text?'Photo':m?.text||'Start a chat');
 return `<button class="mh-row ${p===current&&!hit&&!blank?'active':''}" data-act="pick:${at}:${hit?p.messages.indexOf(hit):-1}">${avatar(p.name,s.theme==='pop'?40:36,live(p),p.address)}
 <span class="item-copy"><span class="item-top"><strong class="clip">${highlight(p.name)}</strong><time>${esc(hit?hit.time:p.last)}</time></span>
 <span class="snippet">${!live(p)&&m?.type==='file'?icon('file',14):!live(p)&&m?.delivery?(m.delivery==='Trying'?WideFiles.waves:icon(m.delivery==='Delivered'?'done':'clock',13)):''}<span class="clip">${highlight(hit?hit.text:status)}</span>${!hit&&p.unread?'<b>'+p.unread+'</b>':''}</span></span></button>`;
}
function list(){
 const all=blank?[]:people.filter(p=>!WideContacts.blocked(p.address)&&(!filter||p.unread)&&!(people.includes(filesChat)&&p!==filesChat&&p.address===filesChat.address)),matches=all.filter(p=>match(p.name+' '+p.address,find));
 const hits=find?all.flatMap(p=>p.messages.filter(m=>m.type==='text'&&(!m.early||p.messages[0]?.scrollback||$('#app').clientHeight>=1030)&&match(m.text,find)).reverse().map(m=>row(p,m))).join(''):'';
 return (matches.length&&find?'<div class="mini-heading">Chats</div>':'')+matches.map(p=>row(p)).join('')+(hits?'<div class="mini-heading">Messages</div>'+hits:'')||`<div class="no-items">${find?'No results':filter?'No unread chats':'No chats yet'}</div>`;
}
/** Keep the same transport button across every inbox phase, including catalog previews. */
const syncExample=()=>syncSnapshot&&['checking','offline'].includes(s.screen);
const canRefresh=()=>syncExample()||(s.connected&&network.relayEnabled());
function connectionText(){
 if(!s.connected&&!syncExample())return network.radioAttempt()||'Disconnected';
 if(sync===1)return 'Connected, checking for messages…';
 if(sync===2)return syncTimer?'Connected, receiving 4 of 7':'Connected, receiving 0 of 1';
 return 'Connected';
}
/** The ring is decorative. VoiceOver gets the exact count once, on the connection button. */
const syncDescription=()=>sync===2?'Current transfer, 42 percent. Opens Connection':'Opens Connection';
function refreshIcon(){
 if(sync!==2)return icon('refresh',19);
 return '<svg class="sync-ring" aria-hidden="true" width="19" height="19" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2"><circle cx="10" cy="10" r="8" opacity=".18"/><circle cx="10" cy="10" r="8" pathLength="100" stroke-dasharray="42 58" stroke-linecap="round" transform="rotate(-90 10 10)"/></svg>';
}
/** Measure the rendered text, independent of the preview scale or window size. */
function fitStatus(label){
 const full=label.parentElement.getAttribute('aria-label');
 if(label.textContent!==full)label.textContent=full;
 if(label.clientWidth&&label.scrollWidth>label.clientWidth&&full.startsWith('Connected, ')){
   const short=full.slice('Connected, '.length);
   label.textContent=short[0].toUpperCase()+short.slice(1);
 }
}
const statusObserver=new ResizeObserver(entries=>{
 for(const {target} of entries)if(target.isConnected)fitStatus(target);
});
function sidebar(){
 const status=connectionText();
 return `<aside class="mh-side" aria-label="Chats"><div class="mh-top">${traffic(true)}${ib('toggle','sidebar','Hide sidebar · ⌃⌘S',17)}</div>
 <div class="mh-current"><h1>Chats${mark}</h1>${ib('screen:profile','settings','Settings · ⌘,',23)}${ib('plus','plus','New chat or add contact',27,'mh-icon mh-plus')}
 <button data-act="screen:connection" class="byline ${s.connected||syncExample()?'':network.radioAttempt()?'busy':'off'}" title="${status}" aria-label="${status}" aria-description="${syncDescription()}"><i aria-hidden="true"></i><span class="pad-status-text">${status}</span></button></div>
 ${searchField('find','Search chats',find)}
 <div class="mh-filter"><button class="${!filter?'on':''}" aria-pressed="${!filter}" data-act="all">All</button><button class="${filter?'on':''}" aria-pressed="${filter}" data-act="unread">Unread</button>${WideContacts.entry()}${network.relayEnabled()||syncExample()?`<button data-act="sync" class="sync" aria-label="Check for messages" title="Check for messages · ⌘R" ${canRefresh()?'':'disabled'}>${refreshIcon()}</button>`:''}</div>
 <div class="pad-list-area"><div class="mh-list">${list()}</div><div class="pad-sync-result" role="status" aria-atomic="true"></div></div>
 <div class="mh-person"><button class="person-tap" data-act="screen:profile">${avatar(s.name,32)}<span class="clip">${esc(s.name)}<small>My profile</small></span></button>${ib('screen:card','qr','Show my code',17)}</div>
 <div class="splitter" role="separator" aria-label="Resize chats" aria-orientation="vertical" aria-valuemin="260" aria-valuemax="400" aria-valuenow="310" tabindex="0"></div></aside>`;
}


const transcript='Hey, I just got to the lake. The bridge by the old mill is closed, so take the path past the bakery instead. When you reach the wooden gate, turn left and follow the blue signs. I’ll wait for you on the bench by the boathouse. There’s a great view of the mountains from here.';
const waveData=[3,8,2,13,19,15,7,5,11,3,7,20,24,17,5,9,5,7,4,11,8,14,24,16,20,15,23,17,14,9,5,7,11,5,3,6,9,3,5,6,3,5,3,9,8,4,3];
const waveSvg='<svg xmlns="http://www.w3.org/2000/svg" width="188" height="27" preserveAspectRatio="none" viewBox="0 0 188 27">'+waveData.map((h,i)=>`<rect x="${i*4}" y="${(27-h)/2}" rx="1.45" width="2.9" height="${h}"/>`).join('')+'</svg>';
root.style.setProperty('--wave','url("data:image/svg+xml,'+encodeURIComponent(waveSvg)+'")');
const clock=x=>'0:'+String(Math.floor(x||0)).padStart(2,'0');
function audioRow(m){
 const voice=m.type==='voice',time=m===hot?audio.currentTime:0,run=hot===m&&!audio.paused;
 return `<div class="audio-main"><button class="play" data-act="play" aria-label="${run?'Pause':'Play'} ${voice?'voice note':esc(m.text)}">${icon(run?'pause':'play',19)}</button>
 <div class="wave-wrap"><div class="wave-hit"><div class="wave" style="--progress:${time/23*100}%"></div><input aria-label="Playback position" type="range" min="0" max="23" step=".1" value="${time}"></div>
 <div class="sound-time"><span class="playhead">${clock(time)} / 0:23</span>${voice?'<span>41 KB</span>':''}</div></div>
 <button class="rate ${speed>1?'on':''}" data-act="rate" title="Playback speed">${speed}×</button></div>
 ${voice?`<div class="voice-foot"><button data-act="transcribe">${icon('sound',15)}${m.show?'Hide transcript':'Transcribe'}</button>${m.part?'':stamp(m)}</div>${m.show?'<div class="audio-text">'+transcript+'</div>':''}`:`<button class="voice-foot wf-audio-file" data-act="file" aria-description="Opens the file details" aria-label="File details, ${esc(m.text)}, 87 KB"><span>${esc(m.text)}</span>87 KB</button>`}`;
}
const statusIcon=d=>({'Delivered':'done','Sent':'check','Stored for delivery':'server','Not delivered':'alert'}[d]||'clock');
function deliveryText(m){return m.delivery==='Trying'?WideFiles.trying(current.name):m.delivery}
function stamp(m){
 if(m.delivery==='Trying'){
  const label=esc(deliveryText(m));
  return `<button data-act="info" class="stamp" title="Message info" aria-label="${esc(m.time)}, ${label}, Message info">${m.time} · ${WideFiles.waves}${label}</button>`;
 }
 if(m.delivery===sendingToRelay){
  return `<button data-act="info" class="stamp relay-sending" title="Message info" aria-label="${esc(m.time)}, Sending to relay…, Message info">${window.relaySendingReceipt(m.time)}</button>`;
 }
 return `<button data-act="info" class="stamp ${m.reason?'error':''}" title="Message info"${MessageSignatures[m.type]?' aria-label="Message info, '+m.time+', '+MessageSignatures[m.type].value+'"':''}>${m.time}${MessageSignatures[m.type]?icon('info',13):''}${m.delivery?' · '+icon(statusIcon(m.delivery),13)+esc(m.delivery):''}${m.reason?': '+esc(m.reason):''}</button>`}
function quoted(m,enabled=true){
 const content=`<span class="clip"><b>${m.delivery?'You':esc(current.name)}</b>${esc(m.text)}</span>`;
 return enabled?`<button class="quoted" data-act="quote:${current.messages.indexOf(m)}">${content}</button>`:`<div class="quoted">${content}${ib('cancelReply','close','Cancel reply',16)}</div>`;
}
function latestSignature(p){
 const last=p.messages.findLast(m=>!m.delivery);
 return !last?'Unknown':last.type==='invalid'?'Invalid':MessageSignatures[last.type]?.value||'Verified';
}
function signatureNotice(m){
 const notice=MessageSignatures[m.type];
 return '<div class="signature-note"><b>'+icon(m.type==='unchecked'?'clock':'info',16)+notice.title+'</b><p>'+esc(m.text)+'</p><small>'+notice.detail+'</small></div>';
}
function invalidMessage(m){
 return '<div class="invalid-card"><b>'+icon('alert',16)+' Invalid signature</b><p>This message may not be from the person shown.</p>'+(m.exposed?'<p>Meet me at the west gate.</p>':'')+btn('reveal',m.exposed?'Hide message':'Show message','link')+'</div>';
}
function bundle(m){
 return m.parts.map((f,i)=>{
 const b=f.type==='photo'?'<button data-act="screen:photo" class="mh-image"><img src="ipad/shared/lake.jpg" alt="A wooden cabin by an alpine lake"></button>':
 f.type==='file'?'<button class="doc" data-act="file" aria-description="Opens the file details">'+icon('file',24)+'<span>'+esc(f.title)+'<small>'+f.kb+' KB</small></span></button>':audioRow(f);
 return '<div class="part" data-part="'+i+'">'+b+'</div>';
 }).join('')+(m.caption?'<p>'+esc(m.caption)+'</p>':'');
}
function message(m,index){
 const voice=m.type==='voice',music=m.type==='music',photo=m.type==='photo',file=m.type==='file';
 const doc=`<button class="doc" data-act="${m.relayLimit?'info':'file'}"${m.relayLimit?'':' aria-description="Opens the file details"'}>${icon('file',25)}<span>${esc(m.text)}<small>${esc(m.size||'124 KB')}</small></span></button>`;
 const notice=MessageSignatures[m.type];
 const contents=m.card?WideContacts.bubble(m,current.name):m.parts?bundle(m):notice?signatureNotice(m):m.type==='invalid'?invalidMessage(m):voice||music?audioRow(m):photo?`<button data-act="screen:photo" class="mh-image"><img src="ipad/shared/lake.jpg" alt="A wooden cabin by an alpine lake"></button>${m.text?'<p>'+esc(m.text)+'</p>':''}`:file?doc:WideContacts.addressText(m.text);
 return `<article class="msg${m.early?' pad-old':''}${m.delivery?' mine':''}" data-index="${index}" tabindex="0" aria-label="${esc((m.delivery?'You':current.name)+', '+m.time+', '+(notice?notice.title+'. '+notice.detail+'. ':photo?'Photo. ':'')+m.text+(m.delivery?', '+deliveryText(m):''))}" aria-haspopup="menu">
 <div class="bubble${m.parts?' bundle':photo?' picture':voice||music?' audio':''}">${m.quote?quoted(m.quote):''}${contents}${m.caption&&!m.parts?'<p class="caption">'+esc(m.caption)+'</p>':''}${m.emoji?`<button class="react-badge" data-act="react:${m.emoji}" title="Remove reaction">${m.emoji}</button>`:''}</div>
 ${voice?'':stamp(m)}${m.reason?`<div class="ref-buttons">${btn('again','Try again','link')}${btn('delete','Delete','link red')}</div>`:''}
 <div class="context-btns">${notice||m.type==='invalid'?'':ib('reply','reply','Reply',15)}${ib('actions','more','Message actions',16)}</div></article>`;
}
function messageLog(){
 const list=current.messages,cut=reading?.person===current?reading.index:-1;
 return `<div class="mh-log"${list[0]?.scrollback?' data-history':''} tabindex="0" aria-label="Conversation history"><div class="mh-flow">${list.length?'<div class="dayline">'+(current.last.includes(':')?'Today':esc(current.last))+'</div>':''}
 ${list.map((m,i)=>(i===cut?'<div class="unread-line">Unread messages</div>':'')+message(m,i)).join('')||'<div class="no-items">Start a conversation with '+esc(current.name)+'.</div>'}</div></div>`;
}
function composer(){
 if(prefs.isBlocked(current.address))return `<div class="mh-compose"><div class="blocked-text">This contact is blocked. ${btn('screen:blocked','Manage blocked contacts','link')}</div></div>`;
 const has=current.files.length>0,ready=has||current.draft.trim();
 return `<div class="mh-compose">${current.reply?quoted(current.reply,false):''}
 ${has?fileTray():''}
 ${recording?`<div class="mh-row recorder">${ib('cancelRecord','close','Discard recording')}<b>${recording===1?'Recording…':'Review voice note'}</b><div class="wave"></div><time id="elapsed">${recording===1?'0:04':'0:23'}</time>${recording===1?ib('stopRecord','stop','Stop recording'):btn('addVoice','Add to message','main')}</div>`:
 `<div class="mh-send">${ib('attach','paperclip','Attach a file · ⇧⌘A',20)}
 <div class="mh-entry"><textarea id="draft" rows="1" placeholder="Message" aria-label="Message ${esc(current.name)}">${esc(current.draft)}</textarea><span id="limit"></span>${ib('emoji','smile','Insert emoji',20,'mh-icon emoji')}
 ${ib(ready?'send':'record',ready?'arrow':'mic',ready?'Send message':'Record a voice note',19,'mh-icon go'+(ready?'':' idle'))}</div></div><div id="over"></div><div id="spoken" class="sr" role="status"></div>`}</div>`;
}
function fileTray(){
 const total=current.files.reduce((sum,f)=>sum+f.kb,0),photo=current.files.some(f=>f.type==='photo');
 return `<div class="tray"><div class="tray-files">${current.files.map((f,i)=>`<div class="tray-item">${f.type==='photo'?'<img src="ipad/shared/lake.jpg" alt="">':icon(f.type==='voice'?'mic':'file',26)}<span class="clip">${esc(f.title)}<small>${f.kb} KB</small></span>${ib('remove:'+i,'close','Remove '+esc(f.title),15)}</div>`).join('')}</div>
 <div class="tray-size">${photo?'<label>Image quality <select aria-label="Image quality" id="quality">'+['Small','Medium','Original'].map((t,i)=>'<option '+(current.files.find(f=>f.type==='photo').kb===[94,285,1120][i]?'selected':'')+'>'+t+'</option>').join('')+'</select></label>':''}<b>${total} KB total</b></div>
 ${total>256?`<p>${total>1000?'The recipient may refuse this size. ':''}Over the 256 KB relay limit. ${photo?'Choose a smaller image or send directly.':'Send directly when connected.'}</p>`:''}</div>`;
}
function inspector(){
 const p=current,blocked=prefs.isBlocked(p.address);
 return `<aside class="mh-inspect" aria-label="${p.outsideFiles?'Conversation details':'Contact details'}"${p.outsideFiles?' data-outside-files':''}><div class="ins-title">${p.outsideFiles?'Conversation details':'Contact details'}${ib('inspector','close','Close contact details')}</div>
 <div class="ins-top">${avatar(p.name,82,live(p),p.address)}<h2>${esc(p.name)}</h2>${ContactStatus.header(p,heard(p),blocked)}</div>
 ${blocked?'':ChatLibrary.entry({name:p.name,hasItems:p===maya||!!p.outsideFiles})}
 <div class="mini-heading">LXMF address</div><button data-act="address" class="mh-address"><code>${p.address.slice(0,16)}<br>${p.address.slice(16)}</code>${icon('copy',17)}</button>
 ${blocked?btn('screen:blocked','Manage blocked contacts','link'):`<div class="mini-heading">Network</div><div class="ins-data">
 <div>Last announce <strong>${p===maya?'09:33':esc(p.heard==='Not heard yet'?'Never':heard(p))}</strong></div><button data-act="path">Delivery path <strong>${live(p)?'2 hops':'Details'} ${icon('chevron',12)}</strong></button>
 <div>Signature <strong>${latestSignature(p)}</strong></div></div>
 <div class="mini-heading">Offline delivery</div><div class="ins-data"><div>Receipts <strong>${p===maya?'Supported':'Not seen yet'}</strong></div></div>
 `}${p.outsideFiles?'':WideContacts.manage(p.address)}
 ${blocked?'':`<div class="ins-actions">${opt('block','ban','Block contact','','red')}${opt('screen:safety','shield','Report contact')}</div>`}</aside>`;
}
function thread(){
 const p=current;
 const nav=`<div class="mh-top inline-tools">${traffic(true)}${ib('toggle','sidebar','Show sidebar · ⌃⌘S')}</div>`;
 if(blank)return `<section class="mh-thread">${nav}<div class="empty"><img src="mockups/mvp-app-icon.png" alt=""><h2>Start a conversation</h2><p>Choose someone you know or share your code.</p>${btn('screen:new','New chat','main')}${btn('screen:card','Show my code','link')}</div></section>`;
 return `<section class="mh-thread" aria-label="Chat with ${esc(p.name)}">
 <header class="chat-top">${nav}<button data-act="inspector" class="ident" aria-label="${esc(p.name)}, ${live(p)?'direct link open':heard(p)}. Open details">${avatar(p.name,38,live(p),p.address)}<span class="clip"><strong class="clip">${esc(p.name)}</strong><small>${prefs.isBlocked(p.address)?'Blocked':heard(p)}</small></span></button>
 <div class="cover-tools">${ib('threadSearch','search','Find in conversation · ⌘F',19)}${ib('inspector','info','Contact details · ⌘I',20,'mh-icon'+(aside?' on':''))}${ib('tools','more','Conversation actions',19)}</div></header>
 ${panel==='threadFind'?'<div class="thread-search">'+searchField('local','Find in conversation')+'<span id="match-count"></span>'+ib('jumpNext','down','Next match')+ib('closeFind','close','Close search')+'</div>':''}
 ${WidePeers.banner(p.address)}${messageLog()}${composer()}</section>${aside?inspector():''}`;
}
const selection=()=>people.concat(extraPeers.filter(p=>!people.includes(p)));
function results(term=''){
 const matchPeople=selection().filter(p=>match(p.name+' '+p.address,term));
 const standard=matchPeople.map(p=>`<button class="mh-row" data-act="meet:${selection().indexOf(p)}">${avatar(p.name,36,false,p.address)}${ContactStatus.candidate(p,s.screen==='new'?p.elapsed:heard(p),prefs.isBlocked(p.address))}${icon('chevron',15)}</button>`).join('')||'<p class="no-items">No matching contacts or peers.</p>';
 return s.screen==='new'?WidePeers.historyResults(term,selection(),standard):standard;
}
const frame=(title,body,foot='',cls='')=>`<section class="mh-panel ${cls}" role="dialog" aria-modal="true" aria-label="${esc(title)}"><div class="panel-top">${traffic()}<strong>${esc(title)}</strong></div><div class="mh-scroll">${body}</div>${foot?'<div class="panel-foot">'+foot+'</div>':''}</section>`;
const cancel=btn('close','Cancel');
const tuple=(k,t)=>`<div><span>${k}</span><b>${t}</b></div>`;
function messageInfo(m){
 const side=m.delivery?'You':current.name;
 if(m.delivery===sendingToRelay){
  const details=tuple('Sent',esc(m.time))+tuple('Status',sendingToRelay)+tuple('Route','Offline delivery')+
   tuple('Relay',esc(m.relay))+tuple('Relay limit',esc(m.relayLimit))+tuple('Attachment',esc(m.size))+
   tuple('Trying until','Tomorrow at '+esc(m.time));
  return frame('Message info',`<p class="mini-heading">You</p><p class="sample-text">${esc(m.text)}</p>
   <div class="ins-data">${details}</div><p class="helper">Waiting for the relay to confirm storage.</p>`,
   btn('stop','Stop sending','red')+btn('close','Done','main'));
 }
 const notice=MessageSignatures[m.type];
 if(notice)return frame('Message info','<p class="mini-heading">'+esc(side)+'</p>'+signatureNotice(m)+'<div class="ins-data">'+tuple('Arrived',m.time)+tuple('Signature',notice.value)+'</div><p class="helper">'+notice.help+'</p>',btn('close','Done','main'));
 if(m.type==='invalid')return frame('Message info','<div class="ins-data">'+tuple('Arrived',m.time)+tuple('Signature','Invalid')+'</div><p class="helper">The sender could not be verified. Treat this content with caution.</p>',btn('close','Done','main'));
 return frame('Message info',`<p class="mini-heading">${esc(side)}</p><p class="sample-text">${WideContacts.addressText(m.text)}</p>
 <div class="ins-data">${tuple(m.delivery?'Sent':'Received',m.time)}${tuple('Status',esc(deliveryText(m)||'Received'))+(m.parts?m.parts.map(f=>tuple(esc(f.title),f.kb+' KB')).join(''):'')+(m.type==='music'||m.type==='file'?tuple('Attachment',m.type==='music'?'87 KB':esc(m.size||'124 KB')):'')}
 ${m.delivery==='Stored for delivery'?tuple('Relay',esc(m.relay||'North relay'))+tuple('Stored',m.time):['Sent','Queued'].includes(m.delivery)?tuple('Confirmation','Pending'):['Waiting for path','Trying'].includes(m.delivery)?tuple('Last attempt','09:43')+tuple('Attempts','3')+tuple('Trying until','Tomorrow at '+m.time):m.delivery==='Not delivered'?tuple('Reason',m.reason):tuple('Route','Direct link')+tuple(m.delivery?'Delivery confirmed':'Signature',m.delivery?m.time:'Verified')}
 </div><p class="helper">${m.delivery==='Stored for delivery'?'The relay has a copy. The recipient’s device has not confirmed delivery.':['Waiting for path','Trying'].includes(m.delivery)?'MagHop will try again while the app is running. Attempts pause when the app is suspended.':m.delivery==='Delivered'?'This time shows when delivery was confirmed. It does not indicate that the message was read.':m.reason?'Try again starts a new 24-hour window.':'The route describes this message only.'}</p>`,(['Waiting for path','Trying'].includes(m.delivery)?btn('stop','Stop sending','red'):m.reason?btn('again','Try again'):'')+btn('close','Done','main'));
}


let report='',activeChat=null,latestShortcut=null;
function fileCommands(m,opt){
 const parts=m.parts?.filter(f=>f.type==='file')||[];
 if(parts.length>1)return opt('files','file','Files…');
 if(m.card||m.missing||parts[0]?.missing||m.type==='text'||(m.type==='bundle'&&!parts.length))return '';
 return opt(parts.length?'sampleSave:file':'sampleSave','download','Save to Files')+opt('share','share','Share…');
}
function modal(){
 const p=current,n=esc(p.name);
 if(WideContacts.isDirectory(s.screen))return WideContacts.html();
 if(isPrefs())return prefs.html(s.screen);
 if(isNet())return network.html(s.screen);
 switch(overlay||s.screen){
 case 'scan':return frame('Scan QR code',presentation.scanner(),btn('screen:add','Back')+btn('sampleCode','Use sample code','main'));
 case 'new':return frame('New chat',searchField('who','Search by name or LXMF address')+'<div class="mini-heading">Contacts and known peers</div><div id="peers">'+results()+'</div>',btn('screen:card','Show my code','link')+btn('screen:add','Add contact','main'),'meeting');
 case 'add':return frame('Add contact',`<p>Choose someone you’ve heard on the network or enter their complete address.</p>${searchField('lookup','Find a peer by name')}<div id="found"></div><label class="stack-label">LXMF address<input spellcheck="false" class="mh-control" id="destination" placeholder="32 hexadecimal digits" autocomplete="off"></label>${btn('scan',icon('qr',16)+' Scan QR code','link')}<div id="invalid" role="alert"></div>`,cancel+btn('review','Review','main'));
 case 'verify':return frame('Review contact',`<p class="helper">Compare this address with your contact before sending a message.</p><code class="destination">${selected.address}</code><label class="stack-label">Saved name<input class="mh-control" id="alias" maxlength="48" value="${esc(selected.name)}"></label>`,btn('screen:add','Back')+btn('saveContact',WideContacts.adding()?'Save contact':'Save and open chat','main'));
 case 'info':return messageInfo(focusMsg);
 case 'block':return frame('Block '+p.name+'?',`<p>You won’t receive new messages from ${n}. Your chat will stay on this device.</p>`,cancel+btn('blockYes','Block contact','destructive'));
 case 'safety':return frame('Report '+p.name,`<p>MagHop moderators will see your address and can reply to you. You can block this contact separately.</p><label class="stack-label">Reason<select class="mh-control" id="reason"><option>Spam</option><option>Harassment</option><option>Illegal content</option><option>Other</option></select></label>
 <div class="ins-data">${tuple('Reported address','…'+p.address.slice(-8))}${tuple('Your address','…83ecabeb')}</div>
 <label class="stack-label">Additional details (optional)<textarea class="mh-control" id="reasonText" placeholder="Describe the issue"></textarea></label>
 <p class="helper">The report includes both public addresses and your reason. Only the messages you select below will be included.</p><div class="report-rows">${WideContacts.reportRows(p.messages)}</div>`,cancel+btn('report','Review report','main'));
 case 'checkReport':return frame('Review report',`<p>${report}</p><div class="mini-heading">Reported address</div><code class="destination">${p.address}</code><div class="mini-heading">Your address</div><code class="destination">beee2e9c5c91c097b3d2a9e283ecabeb</code><p class="helper">Your public key and signature let MagHop verify the source of the report. Moderators can reply to your address. This preview won’t send any data.</p>${prefs.isBlocked(p.address)?'<b>Already blocked</b>':'<label><input id="alsoBlock" type="checkbox" checked> Also block</label>'}`,cancel+btn('submit','Submit report','main'));
 case 'photo':return `<section class="photo-view" role="dialog" aria-label="Photo viewer"><div>${ib('close','close','Close photo')}<strong>${n} · 09:38</strong><a href="ipad/shared/lake.jpg" download="Lake.jpg" title="Save sample photo">${icon('download',20)}</a></div><img src="ipad/shared/lake.jpg" alt="Cabin below the mountains reflected in an alpine lake"></section>`;
 case 'delete':return frame('Delete message?',`<p>This removes the message from this device only. It can’t be undone.</p>`,cancel+btn('deleteYes','Delete message','destructive'));
 case 'stop':return frame('Stop sending?',`<p>MagHop will stop trying to send this message. You can try again later.</p>`,cancel+btn('stopYes','Stop sending','destructive'));
 case 'path':return frame('Delivery path',`<div class="ins-data">${tuple('Destination',n)}${tuple('Path',live(p)?'2 hops':'No current path')}${tuple('Direct link',live(p)?'Open':'Closed')}</div><p class="helper">A path tells MagHop how to route a message. It doesn’t tell you if ${n} is reading the chat.</p>`,btn('close','Done','main'));
 case 'file':return WideFiles.panel(frame,btn);
 }
 return '';
}
const emojis=['❤️','👍','😂','😮','😢','🙏'];
function popup(){
 let body='';
 if(panel==='plus')body=opt('screen:new','message','New chat','⌘N')+opt('screen:add','contacts','Add contact')+'<hr>'+opt('screen:card','qr','Show my code');
 if(panel==='tools')body=opt('inspector','info','Contact details','⌘I')+opt('threadSearch','search','Find in conversation','⌘F')+opt('screen:connection','server','Connection')+opt('screen:profile','settings','Settings','⌘,');
 if(panel==='attach')body=opt('videoPick:library','photo','Photo library')+opt('videoPick:camera','camera','Camera')+opt('videoPick:files','folder','Files')+opt('record','mic','Voice note');
 if(panel==='emoji'||panel==='actions')body=`<div class="emoji-list">${emojis.map(e=>`<button data-act="${panel==='emoji'?'insert':'react'}:${e}">${e}</button>`).join('')}</div>`;
 if(panel==='actions'){
 const m=focusMsg,d=m.delivery;
 if(m.waiting)return '<div id="pop" role="group" aria-label="Actions">'+opt('info','info','Message info')+opt('reportMessage','shield','Report sender…')+'</div>';
 if(MessageSignatures[m.type])return '<div id="pop" role="group" aria-label="Actions">'+opt('copy','copy','Copy')+opt('info','info','Message info')+'</div>';
 if(m.type==='invalid')return '<div id="pop" role="group" aria-label="Actions">'+opt('reveal','eye',m.exposed?'Hide message':'Show message')+(m.exposed?opt('copy','copy','Copy'):'')+opt('info','info','Message info')+'</div>';
 body+='<hr>'+opt('reply','reply','Reply')+(m.type==='text'||m.type==='bundle'?opt('copy','copy','Copy'):'')+fileCommands(m,opt)+(m.show?opt('copyText','copy','Copy transcript'):'')+opt('info','info','Message info');
 if(['Trying','Waiting for path','Queued','Preparing',sendingToRelay].includes(d))body+='<hr>'+opt('stop','ban','Stop sending','','red');
 if(!d)body+=opt('reportMessage','shield','Report message…');
 if(m.reason)body+=opt('again','refresh','Try again')+'<hr>'+opt('delete','trash','Delete message…','','red');
 }
 return body?`<div id="pop" role="group" aria-label="Actions">${body}</div>`:'';
}
function position(){
 const pop=$('#pop');if(!pop)return;
 let trigger=panel==='actions'?$('[data-index="'+current.messages.indexOf(focusMsg)+'"] .bubble'):$('[data-act="'+panel+'"]');
 if(!trigger)return;
 if(presentation)return presentation.position(pop,trigger,panel);
 const r=trigger.getBoundingClientRect(),a=$('#app').getBoundingClientRect(),x=r.left-a.left,y=r.top-a.top;
 const height=pop.offsetHeight,width=pop.offsetWidth;
 const px=panel==='actions'?(focusMsg.delivery?x-width-9:x+r.width+8):x;
 pop.style.left=Math.max(8,Math.min(px,a.width-width-8))+'px';
 pop.style.top=Math.max(8,Math.min(y+(panel==='actions'?0:r.height+6),a.height-height-8))+'px';
}
function showMenu(which){
 if(which==='actions')audio.pause();
 panel=panel===which?'':which;$('#pop')?.remove();
 $('#app').insertAdjacentHTML('beforeend',popup());position();$('#pop button')?.focus({preventScroll:true});
}
function fields(){
 const el=$('#draft');if(!el)return;
 el.style.height='auto';el.style.height=Math.min(el.scrollHeight,112)+'px';
 const value=el.value;
 const bytes=utf8.encode(value).length,frac=bytes/16000;
 const over=frac>1,send=value.trim().length||current.files.length;
 const relayOnly=!live(current)&&current.files.reduce((a,f)=>a+f.kb,0)>256;
 const disabled=over||Boolean(relayOnly);
 const go=$('.mh-entry .go');go.disabled=disabled;go.classList.toggle('idle',!send);go.dataset.act=send?'send':'record';
 if(go.dataset.ready!==String(!!send)){
 go.dataset.ready=String(!!send);go.innerHTML=icon(send?'arrow':'mic',19);}
 go.title=send?'Send message':'Record a voice note';go.setAttribute('aria-label',go.title);
 WideVideo.updateSend(go,over);
 const limit=$('#limit'),pct=Math.floor(frac*100);
 limit.innerHTML=frac<.8?'':`<span class="limit-ring ${over?'over':frac>=.95?'warn':''}" role="img" aria-label="Message length, ${over?'over 100':pct}% of the limit" style="--v:${Math.min(pct,100)}%;display:block">${over?'×':frac>=.95?'!':''}</span>`;
 let warn='';
 if(over){
 let remove=0,count=0;
 for(const {segment} of graphemes.segment(value)){
   if(count<=16000)count+=segment.length===1&&segment.charCodeAt(0)<128?1:utf8.encode(segment).length;
   if(count>16000)remove++;
 }
 warn='Remove '+remove+' character'+(remove===1?'':'s');
 }else if(relayOnly)warn='Reduce the size or wait for a direct link.';
 else if(frac>=.95)warn='Near the message limit';
 const overText=$('#over'),band=over?'over':frac>=.95?'warning':'safe';
 if(overText.textContent!==warn)overText.textContent=warn;
 if(current.lengthBand!==band&&document.activeElement===el)$('#spoken').textContent=over?'Message too long. '+warn:warn;
 current.lengthBand=band;
}
/** Align all three shortcut previews to the same received message at the bottom of the visible history. */
function positionHistory(log){
 const row=log.querySelector('[data-index="'+current.messages.findIndex(m=>m.time==='07:14'&&m.scrollback)+'"]');
 if(!row||!log.clientHeight)return;
 const viewport=log.getBoundingClientRect();
 const delta=(row.getBoundingClientRect().bottom-viewport.bottom)*log.clientHeight/viewport.height;
 log.scrollTop+=delta+6;
}
function render(initialScene){
 // Keep the live player, selection and scroll position across theme and size changes.
 if(ChatLibrarySheet.active){setTheme();reference();return}
 if(!canRefresh()||(!syncTimer&&!['checking','offline'].includes(s.screen)))resetSync();
 latestShortcut?.dispose();latestShortcut=null;
 const existingInspector=$('.mh-inspect'),old=$('.mh-log'),same=old&&activeChat===current;
 const top=same?old.scrollTop:0,stay=same&&old.scrollHeight-old.scrollTop-old.clientHeight>44;
 const left=$('.mh-list')?.scrollTop||0;
 const prior=document.activeElement,field=prior?.id,action=prior?.dataset?.act,caret=prior?.selectionStart,end=prior?.selectionEnd;
 const layer=modal();
 setTheme();reference();$('#app').classList.toggle('compact',narrow);
 $('#app').innerHTML=(showApp()?`<div class="mh-window ${hideSide?'no-side':''} ${peekSide?'peek':''} ${aside?'detail':''}" ${layer?'inert':''}>${sidebar()}${thread()}</div>`:'')+
 (layer?`<div class="scrim ${showApp()?'dim':''} ${isLockScreen()?'opaque':''}">${layer}</div>`:'')+popup();
 presentation?.decorate({s,current,aside,blank,hideSide,peekSide,panel,overlay,icon,ib});
 statusObserver.disconnect();
 const label=$('.pad-status-text');
 if(label){fitStatus(label);statusObserver.observe(label)}
 WideVideo.mount();
 activeChat=current;fields();position();updatePlayback();
 if(isNet())ServerOrder.hint($('#app'));
 if(aside&&!existingInspector&&old) $('.mh-inspect')?.classList.add('opening');
 const log=$('.mh-log');
 if(log){
  if(initialScene?.startsWith?.('jump-'))positionHistory(log);
  else log.scrollTop=stay&&!initialScene?top:log.scrollHeight;
 }
 if($('.mh-list'))$('.mh-list').scrollTop=left;
 const nextFocus=field?document.getElementById(field):action?$$('[data-act]').find(b=>b.dataset.act===action):null;
 if(nextFocus&&!nextFocus.closest('[inert]')){
 nextFocus.focus({preventScroll:true});if(caret!=null&&nextFocus.setSelectionRange)nextFocus.setSelectionRange(caret,end,prior.selectionDirection);
 }else if(layer&&field!=='sceneQuery')$('.scrim input:not(#ap-search,#directory-search,[type=checkbox],[type=range],[type=radio]:not(:checked)),.scrim [autofocus]')?.focus({preventScroll:true});
 WidePeers.mount();
 WideContacts.mount();
 WideStatus.sync();
 if(jump){const n=$('[data-index="'+current.messages.indexOf(jump)+'"]');n?.scrollIntoView({block:'center'});n?.classList.add('focus-msg');jump=null}
 if(log)latestShortcut=JumpLatest.wide({desktop:false});
}
function selectChat(p,m=null){
 if(!people.includes(p))people.unshift(p);
 if(p!==current)audio.pause();
 current=p;blank=false;aside=false;recording=0;hideSide=false;peekSide=false;overlay=panel='';
 reading=p.unread?{person:p,index:p.messages.length-p.unread}:null;p.unread=0;jump=m;
 s.screen='chat';presentation?.select();render();
 if(reading&&!m)$('.unread-line')?.scrollIntoView({block:'start'});
 if(!m&&!presentation)$('#draft')?.focus({preventScroll:true});
}
function go(id,fixture=false){
 WideStatus.prepare(id,fixture);
 ChatLibrarySheet.close();
 if(!fixture&&id==='connection'&&(!isNet()||s.screen.startsWith('relay')))id=network.connectionPage();
 if(!ids.includes(id))id='chat';
 syncSnapshot=fixture&&['checking','offline'].includes(id)&&(!s.connected||!network.relayEnabled());
 if(id!=='record'&&id!=='appearance'&&!isPrefs())recording=0;
 if(id==='contact'&&isNet())current=maya;
 if(s.screen==='import'&&id!=='import')s.replaceIdentity=false;
 if(isNet()&&!(id in catalog.Network)&&!(id in catalog['First run']))network.discard?.();
 if(id==='locked'||fixture||id==='photo')audio.pause();
 if(fixture){
 // The main conversation and shortcut demos include the earlier page of history.
 // Other fixtures retain their own transcript and search scope.
 maya.messages=maya.messages.filter(m=>!m.scrollback);
 if(id==='chat'||id.startsWith('jump-'))maya.messages.unshift(...JumpLatest.history().map(m=>({...m,scrollback:true})));
 WidePeers.prepare(ConnectionRadio.screens.includes(id)?'connection':id);
 network.previewRadio(id);
 network.previewRelay(id);
 network.previewSetup(id);
 resetSync();
 WideFiles.clear(people);
 if(people.includes(filesChat))people.splice(people.indexOf(filesChat),1);
 if(people.includes(warningChat))people.splice(people.indexOf(warningChat),1);
 if(people.includes(relayChat))people.splice(people.indexOf(relayChat),1);
 if(people.includes(pending))people.splice(people.indexOf(pending),1);
 filter=false;find='';current=maya;aside=false;reading=null;blank=false;hideSide=false;peekSide=false;narrow=false;focusMsg=maya.messages.find(m=>m.type==='photo');recording=0;
 maya.messages.filter(m=>m.type==='voice').forEach(m=>m.show=id==='transcript');
 if(maya.preview){maya.files=[];maya.reply=null;maya.draft='';maya.preview=false}
 }
 const previousScreen=s.screen;
 if(!fixture&&previousScreen in catalog['First run']&&['connection','connection-radio'].includes(id)){blank=true;hideSide=false;peekSide=small()}
 const contactExample=WideContacts.prepare(id,fixture,previousScreen,people,person,msg);
 if(contactExample){current=contactExample;focusMsg=current.messages.at(-1)}
 panel=overlay='';s.screen=id;
 presentation?.open(id,fixture,current);
 PadAlerts.enter(id,fixture);
 if(id==='chat'){aside=false;recording=0;peekSide=false}
 if(id==='list'){peekSide=true}
 if(id==='contact-public')current=people.find(p=>p.address===ContactStatus.publicExample);
 if(id==='contact'||id==='sheet'||id==='contact-public'){aside=true;peekSide=false}
 if(['empty','instant-notice','instant-large'].includes(id)){blank=true;hideSide=false;peekSide=small()}
 if(id==='unread'){current=people.find(p=>p.name==='Luca Rossi')||people[1];reading={person:current,index:1};current.unread=0}
 if(id==='relay-sending'){
  // Keep the example in flight so Message info and Stop sending can be inspected.
  relayChat=person('Ari Parker','601ca192355e487aaf27317ea42bc71b','09:42',0,'Heard recently','3 hr ago',
   msg('Can you send me the clip from the lake?','06:42'),
   msg('Lake trail.mp4','09:42',sendingToRelay,'file',{size:'16 MB',relay:'Lake relay',relayLimit:'20 MB'}));
  current=relayChat;people.unshift(current);focusMsg=current.messages.at(-1);
 }
 if(id==='delivery'||(id==='info'&&fixture)){current=pending;if(!people.includes(pending))people.unshift(pending);focusMsg=pending.messages.find(m=>m.delivery==='Stored for delivery')||pending.messages.at(-1)}
 if(!syncTimer&&['checking','offline'].includes(id))sync=id==='checking'?1:2;
 if(id==='invalid'||id==='audio'){current=id==='invalid'?warningChat:filesChat;people.unshift(current);focusMsg=current.messages.at(-1)}
 if(id==='search'){find='lake';peekSide=small()}
 if(id==='menu')panel='actions';
 if(id==='addMenu')panel='plus';
 if(id==='video-attach')panel='attach';
 if(id==='reply'){current.reply=focusMsg;current.draft='Saving this view for later.';current.preview=true}
 if(id==='record'){recording=1;startClock()}
 if(id==='attachment'){current.files=[sampleFile('photo'),sampleFile('file')];current.draft='The map and a photo from the north shore.';current.preview=true}
 if(id.startsWith('video-')){audio.pause();recording=0;aside=false;peekSide=false;blank=false}
 const fileExample=WideFiles.fixture(id,people,person,msg,maya);
 if(fileExample)({current,focusMsg,panel,overlay}=fileExample);
 WideVideo.enter(id,fixture,current,sampleFile,previousScreen);
 if(id.startsWith('shared-')||id==='video-media'){aside=true;peekSide=false}
 render(fixture?id:undefined);
 if(isPrefs()&&($('.ni-sheet')||PadAlerts.inSettings()))PadAlerts.focus();
 if(id==='instant-erase')$('.pref-panel [data-act="prefs:cancel"]')?.focus({preventScroll:true});
 if(id==='video-media')ChatLibrarySheet.open(current.name,current===maya||!!current.outsideFiles,'videos');
 if(id.startsWith('shared-'))ChatLibrarySheet.open(current.name,current===maya||!!current.outsideFiles,id.slice(7));
 if(id==='search')$('#find')?.focus();
 if(id==='new'&&!presentation)$('#who')?.focus();
}
function dismiss(){
 if($('#guide').open){$('#guide').close();return}
 if(ChatLibrarySheet.active)return ChatLibrarySheet.back();
 if(isPrefs()&&prefs.dismiss?.())return;
 if(isLockScreen()){if(root.hasAttribute('data-full'))full();return}
 if(panel&&panel!=='threadFind'){showMenu(panel);if(s.screen==='menu'){s.screen='chat';reference()}return}
 if(overlay==='file'&&WideFiles.key('Escape'))return;
 if(overlay){overlay='';render();return}
 if(WideContacts.dismiss())return;
 if($('.scrim')){
 if(network.radioBack())return;
 if(document.querySelector('.net-removal'))return network.click('cancelRemoval');
 if(document.querySelector('.net-setup-exit'))return network.click('openDisconnected');
 if(s.screen==='server-order')return go('connection');
 if($('.scrim [data-act="net:relayBack"]'))return network.click('relayBack');
 if(['server-choice','setup'].includes(s.screen))return $('.net-intro .net-footer .net-quiet').click();
 if(s.screen==='import'&&s.replaceIdentity)return go('identity');
 if(isNet())network.discard?.();
 go(aside?'contact':blank?'empty':'chat');priorFocus?.focus?.({preventScroll:true});return
 }
 if(panel==='threadFind'){panel='';render();return}
 if(aside){aside=false;go('chat');return}
 if(root.hasAttribute('data-full')){full();return}
 if(peekSide){peekSide=false;render();return}
 if(current.reply){current.reply=null;render();return}
 if(find){find='';go('chat');return}
 if(recording){recording=0;go('chat')}
}
function small(){return ($('#app').clientWidth||innerWidth)<(presentation?.collapseWidth||745)}
function full(){root.toggleAttribute('data-full');position()}
/** Keep this demo contact local. Saving never opens or creates a conversation. */
function savePeer(p){
 if(p.saved)WideContacts.remember(p);
 const chosen=selection().find(item=>item.address===p.addr);
 const elapsed=p.heard==null?'Not heard yet':p.heard+' min ago';
 if(chosen){chosen.name=ActivePeers.label(p);return chosen}
 const item=person(ActivePeers.label(p),p.addr,'',0,p.heard==null?'Not heard yet':'Active',elapsed);
 extraPeers.push(item);
 return item;
}
/** Reuse the same destination when the local name changes. */
function openPeer(p,details){
 network.discard();
 const target=savePeer(p);
 selectChat(target);
 if(details){aside=true;render()}
}
function openKnown(address){
 const person=selection().find(p=>p.address===address);
 if(person)selectChat(person);
}
function renameContact(addr,name){
 for(const p of selection())if(p.address===addr)p.name=name;
}
function sendCard(person,card){
 // Contact cards are ordinary messages. Sending one never consumes the recipient's draft.
 const p=savePeer(person);
 selectChat(p);
 const when=new Date().toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'});
 const status=s.connected?(live(p)?'Sent':'Trying'):'Queued';
 appendMessages(p,when,[msg(SavedContacts.preview(card),when,status,'contact',{card})]);
}
window.M={copy,state,searchField,sendCard,renameContact,openKnown,icon,esc,traffic,frame,btn,avatar,go,render,toast,appearance,savePeer,openPeer};


function guide(mode){
 const d=$('#guide'),lib=mode==='library';
 const keys=[['⌘ N','New chat'],['⇧ ⌘ F','Search chats'],['⌘ F',document.getElementById('directory-search')?'Search contacts':document.getElementById('ap-search')?'Search active peers':'Find in conversation'],['⌘ I','Contact details'],['⌘ ,','Settings'],['⌃ ⌘ S','Toggle sidebar'],['⇧ ⌘ A','Add attachment'],['⌘ R','Check for messages'],['⌘ Return','Send message'],['Return','Insert line break'],['⇧ F10','Message menu'],['Esc','Dismiss the active layer']];
 d.innerHTML=`<div class="guide-head"><h2 id="guideTitle">${lib?'Screen library':screens[s.screen][0]}</h2>${ib('exitGuide','close','Close')}</div>`+
 (lib?searchField('sceneQuery','Search screens')+`<div class="lib-scroll">${Object.entries(catalog).map(([group,items])=>`<div class="lib-section"><div class="mini-heading">${group}</div>${Object.entries(items).map(([id,[label]])=>`<button class="scene-link" data-act="scene:${id}">${label}${icon(s.screen===id?'check':'chevron',15)}</button>`).join('')}</div>`).join('')}<p class="no-items" hidden>No matching screens</p></div>`:
 `<div class="lib-scroll notes"><p>${screens[s.screen][1]}</p><h3>Keyboard shortcuts</h3>${keys.map(([key,label])=>`<div>${label}<kbd>${key}</kbd></div>`).join('')}<p class="helper">This is an offline prototype with sample data. Your browser may reserve some shortcuts. Native permissions, file checks, security and network activity are simulated.</p><div><a href="ipad/Boards.html#system">Design system</a><a href="ipad/boards/${s.theme}-${root.dataset.mode}/${s.screen}.png">Open PNG</a><a href="ipad/README.md">Handoff</a></div></div>`);
 presentation?.guide(d);d.showModal();if(lib)$('#sceneQuery').focus()
}
function sampleFile(type){
 return {photo:{title:'Photo',kb:94,type},file:{title:'Trail map.pdf',kb:124,type},music:{title:'Directions.m4a',kb:87,type},voice:{title:'Voice note',kb:41,type}}[type];
}
function stageFile(type){
 if(current.files.some(f=>f.type===type))return toast('Already attached.');
 current.files.push(sampleFile(type));s.screen='attachment';panel='';recording=0;render();$('#draft')?.focus()
}
function startClock(){let t=4;clearInterval(timer);timer=setInterval(()=>{if(recording!==1||!$('#elapsed')){clearInterval(timer);return}$('#elapsed').innerText=clock(++t);if(t===23){recording=2;render()}},1000)}
function send(){
 if(WideVideo.trySend())return;
 if(!$('#draft')||$('.go').disabled||!current.files.length&&!current.draft.trim())return;
 const items=current.files.length?current.files:[{type:'text'}],body=current.draft.trim(),d=s.connected?(live(current)?'Sent':'Trying'):'Queued';
 const p=current,when=new Date().toLocaleTimeString('en-GB',{hour:'2-digit',minute:'2-digit'});
 const added=items.length>1?[msg(body||'Attachments',when,d,'bundle',{parts:items.map(f=>({...f,part:true,text:f.title})),quote:p.reply,caption:body})]:items.map((f,i)=>{
 const text=f.type==='text'?body:f.type==='photo'?body:f.title;
 return msg(text,when,d,f.type,{quote:i?null:p.reply,size:f.kb+' KB',caption:i||['text','photo'].includes(f.type)?'':body});
 });
 p.files=[];p.draft='';p.reply=null;
 appendMessages(p,when,added);
}
function appendMessages(p,when,added){
 p.messages.push(...added);p.last=when;reading=null;
 if(people.includes(p)){people.splice(people.indexOf(p),1);people.unshift(p)}
 s.screen='chat';render();$('.mh-log').scrollTop=$('.mh-log').scrollHeight;$('#draft')?.focus();
 $('.msg:last-child')?.classList.add('just-sent');
 if(s.connected)setTimeout(()=>{added.forEach(m=>{if(!['Trying','Sent'].includes(m.delivery))return;
   if(live(p)){m.delivery='Delivered';return}
   const relay=network.currentRelay();
   if(relay){m.relay=relay.name;m.delivery='Stored for delivery'}
   else m.delivery='Waiting for path';
 });if(current===p&&!$('.scrim')&&!panel){for(const m of added){const st=$('[data-index="'+p.messages.indexOf(m)+'"] .stamp');if(st)st.outerHTML=stamp(m)}$('.mh-list').innerHTML=list()}},1300)
}
function mediaAt(el){
 const row=current.messages[+el.closest('[data-index]').dataset.index],part=el.closest('[data-part]');
 return part?row.parts[+part.dataset.part]:row;
}
function updatePlayback(){
 $$('.msg .audio-main').forEach(el=>{
 const m=mediaAt(el);
 const t=m===hot?audio.currentTime:0,run=m===hot&&!audio.paused;
 const b=el.querySelector('.play');b.innerHTML=icon(run?'pause':'play',19);b.setAttribute('aria-label',(run?'Pause ':'Play ')+m.text);
 el.querySelector('.wave').style.setProperty('--progress',Math.min(100,t/23*100)+'%');
 el.querySelector('input').value=t;el.querySelector('input').setAttribute('aria-valuetext',clock(t)+' of 0:23');
 el.querySelector('.playhead').textContent=clock(t)+' / 0:23';
 });
}
['play','pause','timeupdate','seeked'].forEach(event=>audio.addEventListener(event,updatePlayback));
audio.onended=()=>{audio.currentTime=0;updatePlayback()};
function activate(m){if(hot!==m){audio.pause();audio.currentTime=0;hot=m}}
function copy(text){
 if(!navigator.clipboard?.writeText)return toast('Copy unavailable in this browser.');
 navigator.clipboard.writeText(text).then(()=>toast('Copied')).catch(()=>toast('Copy unavailable in this browser.'));
}
/** A transport loss, Off or a new catalog example invalidates the pending sample. */
function resetSync(){
 clearTimeout(syncTimer);syncTimer=null;sync=0;
}
/** Leave search, filter, selection, scroll anchors, player and draft mounted. */
function showSync(step){
 sync=step;
 const label=$('.pad-status-text'),refresh=$('.mh-filter .sync');
 if(label){
   const button=label.parentElement,full=connectionText(),changed=button.title!==full;
   button.title=full;button.setAttribute('aria-label',full);fitStatus(label);
   if(changed&&!root.hasAttribute('data-board')&&!matchMedia('(prefers-reduced-motion: reduce)').matches)
     label.animate([{opacity:.55},{opacity:1}],{duration:150,easing:'ease-out'});
 }
 label?.closest('button')?.setAttribute('aria-description',syncDescription());
 if(refresh)refresh.innerHTML=refreshIcon();
}
/** Show one noninteractive summary over the list, without announcing each count. */
function finishSync(){
 syncTimer=null;showSync(0);
 const result=$('.pad-sync-result');
 if(result&&!$('.scrim')){
   result.textContent=firstBatch?'7 new messages in 2 chats':'Up to date';
   summaryTimer=setTimeout(()=>{result.textContent=''},2600);
 }
 firstBatch=false;
}
/** Pull, Refresh and Command-R all join the same in-flight manual request. */
function announceSync(){
 if(syncTimer||!canRefresh())return;
 clearTimeout(summaryTimer);
 const prior=$('.pad-sync-result');
 if(prior)prior.textContent='';
 if(s.screen==='refresh'){
   $('.pad-refresh')?.remove();
   s.screen='chat';reference();
 }
 showSync(1);
 syncTimer=setTimeout(()=>{
   if(!firstBatch)return finishSync();
   showSync(2);
   syncTimer=setTimeout(finishSync,1500);
 },900);
}
function pickContact(p){
 selected=p;overlay='verify';render();
}
function handle(button){
 const act=button.dataset.act,[a,k,i]=act.split(':'),mnode=button.closest('.msg');
 if(mnode)focusMsg=current.messages[Number(mnode.dataset.index)];
 if(a==='prefs')return prefs.click(act.slice(6),button);
 if(a==='net')return network.click(act.slice(4),button);
 if(a==='screen'){priorFocus=button;return go(k)}
 if(['plus','attach','emoji','actions','tools'].includes(a))return showMenu(a);
 if(panel&&panel!=='threadFind'){panel='';$('#pop')?.remove()}
 switch(a){
 case 'next':case 'prev':return go(ids[(ids.indexOf(s.screen)+(a==='next'?1:-1)+ids.length)%ids.length],true);
 case 'theme':return appearance(k,s.scheme);
 case 'scheme':return appearance(s.theme,k);
 case 'guide':case 'library':return guide(a);
 case 'scene':$('#guide').close();return go(k,true);
 case 'exitGuide':return $('#guide').close();
 case 'expand':return full();
 case 'toggle':if(presentation.stacked())return presentation.back();hideSide=!hideSide;break;
 case 'sampleCode':return pickContact(extraPeers[0]);
 case 'sync':return announceSync();
 case 'all':case 'unread':filter=a==='unread';break;
 case 'pick':return selectChat(people[k],people[k].messages[i]);
 case 'meet':
 if(WideContacts.blocked(selection()[k].address))return toast('Unblock this contact first.');
 return s.screen==='add'?pickContact(selection()[k]):selectChat(selection()[k]);
 case 'clear':{let field=document.getElementById(k);field.value='';field.dispatchEvent(new Event('input',{bubbles:true}));field.focus();return}
 case 'threadSearch':panel='threadFind';render();$('#local').focus();return;
 case 'jumpNext':return localSearch(true);
 case 'closeFind':panel='';break;
 case 'inspector':if(aside){aside=false;return go('chat')}return go('contact');
 case 'address':return copy(current.address);
 case 'reply':current.reply=focusMsg;s.screen='reply';render();$('#draft')?.focus();return;
 case 'cancelReply':current.reply=null;return go('chat');
 case 'quote':if(!current.messages[k])return toast('Original message unavailable.');jump=current.messages[k];break;
 case 'react':focusMsg.emoji=focusMsg.emoji===k?'':k;s.screen='chat';render();$('[data-index="'+current.messages.indexOf(focusMsg)+'"] .react-badge')?.classList.add('reacting');return;
 case 'insert':{const d=$('#draft');d.setRangeText(k,d.selectionStart,d.selectionEnd,'end');current.draft=d.value;fields();d.focus();return}
 case 'reveal':focusMsg.exposed=!focusMsg.exposed;break;
 case 'copy':case 'copyText':return copy(a==='copy'?(focusMsg.type==='invalid'?'Meet me at the west gate.':focusMsg.text):transcript);
 case 'share':return toast('Preview · Open the system share menu');
 case 'sampleSave':if(k==='file'||focusMsg.type==='file')return toast('Preview · Save to a folder');{
 const link=document.createElement('a');link.download=focusMsg.type==='photo'?'Lake.jpg':'Directions.m4a';link.href='ipad/shared/'+link.download.toLowerCase();link.click();return}
 case 'sample':return stageFile(k);
 case 'remove':current.files.splice(+k,1);if(!current.files.length)s.screen='chat';break;
 case 'videoPick':return WideVideo.source(k);
 case 'send':return send();
 case 'play':activate(mediaAt(button));if(audio.paused)audio.play().catch(()=>toast('This sample can’t play here.'));else audio.pause();return;
 case 'rate':speed=speed===2?1:speed+.5;audio.playbackRate=speed;break;
 case 'transcribe':{const m=mediaAt(button);m.show=!m.show;s.screen=m.show?'transcript':'chat';break}
 case 'record':audio.pause();return go('record');
 case 'cancelRecord':recording=0;return go('chat');
 case 'stopRecord':recording=2;break;
 case 'addVoice':return stageFile('voice');
 case 'file':case 'files':{
 const part=button.closest('.part')?.dataset.part;
 audio.pause();
 WideFiles.select(focusMsg,current.name,focusMsg.parts?.[part],a==='files'?'multiple':'details');
 overlay='file';break;
 }
 case 'wf':return WideFiles.act(k,i);
 case 'info':case 'delete':case 'block':case 'path':case 'stop':overlay=a;break;
 case 'deleteYes':current.messages=current.messages.filter(m=>m!==focusMsg);overlay='';toast('Message deleted from this device.');break;
 case 'again':focusMsg.reason='';focusMsg.delivery=s.connected?'Trying':'Queued';focusMsg.time='09:43';overlay='';toast('Trying again for up to 24 hours.');break;
 case 'stopYes':focusMsg.delivery='Not delivered';focusMsg.reason='Sending stopped.';overlay='';break;
 case 'blockYes':ContactStatus.remove(current.address);WideContacts.revoke(current.address);prefs.block(current.name,current.address);audio.pause();overlay='';toast('Contact blocked.');break;
 case 'reportMessage':go('safety');{const ch=$('input[name=reported][value="'+current.messages.indexOf(focusMsg)+'"]');if(ch)ch.checked=true}return;
 case 'report':report=esc($('#reason').value)+' · '+esc($('#reasonText').value.trim()||'No additional details');report+=$$('input[name=reported]:checked').map(i=>WideContacts.evidence(current.messages[+i.value])).filter(Boolean).map(text=>'<br>“'+text+'”').join('')||'<br>No messages selected.';overlay='checkReport';break;
 case 'submit':if($('#alsoBlock')?.checked){ContactStatus.remove(current.address);WideContacts.revoke(current.address);prefs.block(current.name,current.address)}go('chat');toast('Preview complete. No report was sent.');return;
 case 'scan':return go('scan');
 case 'review':{
 const address=$('#destination').value.trim().toLowerCase().replace(/^lxm:\/\//,'');
 if(!/^[a-f0-9]{32}$/.test(address)){$('#invalid').textContent='Enter all 32 hexadecimal digits.';return}
 if(address==='beee2e9c5c91c097b3d2a9e283ecabeb'){$('#invalid').textContent='This is your own address.';return}
 return pickContact(selection().find(p=>p.address===address)||person('',address,'',0,'Not heard yet'))}
 case 'saveContact':{
 if(WideContacts.blocked(selected.address))return toast('Unblock this contact first.');
 selected.name=$('#alias').value.trim()||selected.address.slice(-6);
 if(WideContacts.savedContact(selected)){
   if(!selection().some(p=>p.address===selected.address))extraPeers.push(selected);
   overlay='';return;
 }
 return selectChat(selected);
 }
 case 'close':return dismiss();
 }
 render();
}
document.addEventListener('click',e=>{
 if(e.target.closest('[data-shared-open]')){
   audio.pause();
   audio.pause();ChatLibrarySheet.open(current.name,current===maya||!!current.outsideFiles);
   return;
 }
 if(e.target.closest('.shared-surface'))return;
 const button=e.target.closest('button[data-act]');
 if(button)return handle(button);
 if(e.target.matches('.scrim.dim')||e.target===$('#guide')&&e.target.getBoundingClientRect().left>e.clientX)dismiss();
});
document.addEventListener('pointerdown',e=>{
 if($('#pop')&&!e.target.closest('#pop,[data-act=actions],[data-act=attach],[data-act=plus],[data-act=tools],[data-act=emoji]')){panel='';$('#pop').remove()}
 const zone=e.target.closest('.splitter');
 if(zone){zone.setPointerCapture(e.pointerId);zone.onpointermove=ev=>resize(ev.clientX-$('.mh-window').getBoundingClientRect().left);zone.onlostpointercapture=()=>zone.onpointermove=null}
});
function resize(n){
 const size=Math.round(Math.max(260,Math.min(400,n,$('.mh-window').clientWidth-482-(aside?282:0))));
 $('#app').style.setProperty('--side',size+'px');$('.splitter').setAttribute('aria-valuenow',size)
}
function context(el){focusMsg=current.messages[Number(el.dataset.index)];showMenu('actions')}
document.addEventListener('contextmenu',e=>{const el=e.target.closest('.msg');if(el&&!e.target.closest('input')&&!e.altKey){e.preventDefault();context(el)}});
let hit=0;
function localSearch(next){
 const q=$('#local').value.toLowerCase().trim();
 const items=$$('.msg').filter(el=>{el.classList.remove('focus-msg');return q&&match(current.messages[+el.dataset.index].text,q)});
 hit=next&&items.length?(hit+1)%items.length:0;
 $('#match-count').textContent=items.length?(hit+1)+' of '+items.length:q?'No matches':'';
 if(items.length){items[hit].classList.add('focus-msg');items[hit].scrollIntoView({block:'center'})}
}
document.addEventListener('input',e=>{
 const t=e.target,v=t.value||'';
 if(t.matches('[data-net]'))return network.input(t);
 if(t.type==='search'&&t.closest('.mh-field'))t.nextElementSibling.hidden=!v;
 if(t.id==='find'){find=v;$('.mh-list').innerHTML=list()}
 if(t.id==='draft'){current.draft=v;fields()}
 if(t.id==='who')$('#peers').innerHTML=results(v);
 if(t.id==='lookup')$('#found').innerHTML=v?results(v):'';
 if(t.id==='sceneQuery'){
 $$('.scene-link').forEach(b=>b.hidden=!match(b.textContent+' '+b.dataset.act+' '+screens[b.dataset.act.slice(6)][1],v));
 $$('.lib-section').forEach(n=>n.hidden=!n.querySelector('.scene-link:not([hidden])'));
 $('#guide .no-items').hidden=!!$('#guide .scene-link:not([hidden])');
 }
 if(t.id==='local')localSearch(false);
 if(t.matches('.wave-hit input')){activate(mediaAt(t));audio.currentTime=Number(v);updatePlayback()}
});
document.addEventListener('change',e=>{
 const t=e.target;
 if(t.matches('[data-net]'))network.input(t);
 if(t.id==='quality'){current.files.find(f=>f.type==='photo').kb=[94,285,1120][t.selectedIndex];render()}
});
document.addEventListener('keydown',e=>{
 if(e.defaultPrevented||e.isComposing)return;
 const t=e.target,k=e.key,cmd=e.metaKey||e.ctrlKey;
 if($('#guide').open){if(k==='Enter'&&t.id==='sceneQuery')$('.scene-link:not([hidden])')?.click();return}
 if(WideFiles.key(k)){e.preventDefault();return}
 if(k==='Escape'){e.preventDefault();dismiss();return}
 if($('.scrim')){
 if(k==='Tab'){
 const fields=$$('.scrim :is(input,textarea,button,select,a,summary,[tabindex="0"])').filter(n=>!n.disabled&&!n.matches('input[type=radio]:not(:checked)')&&n.getClientRects().length);
 if(!fields.includes(t)||t===(e.shiftKey?fields[0]:fields.at(-1))){e.preventDefault();(e.shiftKey?fields.at(-1):fields[0])?.focus()}
 }
 if(k==='Enter'&&t.id==='who')$('#peers button')?.click();
 return;
 }
 if(cmd&&!e.altKey){
 const a=({n:'screen:new',',':'screen:profile',i:'inspector',f:e.shiftKey?'global':'threadSearch',r:'sync',a:e.shiftKey?'attach':'',s:e.metaKey&&e.ctrlKey?'toggle':''})[k.toLowerCase()];
 if(a){e.preventDefault();if(a==='global'){peekSide=small();hideSide=false;render();$('#find').focus()}else if(!blank||!['inspector','threadSearch','attach'].includes(a))handle({dataset:{act:a},closest:()=>null});return}
 }
 if(k==='Enter'&&(presentation?e.metaKey:!e.shiftKey)&&t.id==='draft'){e.preventDefault();send()}
 if(k==='Enter'&&t.id==='local'){e.preventDefault();localSearch(true)}
 if(k==='Enter'&&t.id==='find')$('.mh-list button')?.click();
 if(k==='F10'&&e.shiftKey&&t.closest('.msg')){e.preventDefault();context(t.closest('.msg'))}
 if(t.matches('.splitter')&&k.startsWith('Arrow')){e.preventDefault();resize($('.mh-side').offsetWidth+(k==='ArrowRight'?12:-12))}
 if(['ArrowDown','ArrowUp'].includes(k)){
 const group=t.closest('#pop,.mh-list');if(group){e.preventDefault();const links=Array.from(group.querySelectorAll('button'));links[(links.indexOf(t)+(k==='ArrowUp'?-1:1)+links.length)%links.length].focus()}
 }
});
function fileDemo(files){
 if(!files?.length||!$('#draft')||$('.scrim'))return;
 if(WideVideo.pick(files))return;
 for(const f of files)stageFile(f.type.startsWith('image')?'photo':f.type.startsWith('audio')?'music':'file');
 toast('Preview only · Using sample attachments');
}
document.addEventListener('dragover',e=>{e.preventDefault();if($('#draft')&&!$('.scrim'))$('.mh-window').classList.add('drag')});
document.addEventListener('dragleave',e=>{if(!e.relatedTarget)$('.mh-window')?.classList.remove('drag')});
document.addEventListener('drop',e=>{e.preventDefault();$('.mh-window')?.classList.remove('drag');fileDemo(e.dataTransfer?.files)});
document.addEventListener('paste',e=>{if(e.target.id==='draft'&&e.clipboardData?.files.length){e.preventDefault();fileDemo(e.clipboardData.files)}});
window.addEventListener('resize',position);
document.addEventListener('scroll',e=>{if(e.target?.matches?.('.mh-log,.mh-list')&&$('#pop'))position()},true);
presentation?.connect({maya,msg,context,showMenu,announceSync,canPull:()=>canRefresh()&&!syncTimer,dismiss,position,pickContact,sampleContact:extraPeers[0]});
if(query.has('full'))full();
setTheme();go(start,true);
const shared=query.get('shared');
if(aside&&shared&&!ChatLibrarySheet.active){
 if(shared==='empty'){current=people[2];render()}
 ChatLibrarySheet.open(current.name,current===maya||!!current.outsideFiles,shared);
}
})();
