/* iPadOS design reference. All actions run against in-memory samples. */
(() => {
 const $=s=>document.querySelector(s),root=document.documentElement;
 const app=$('#app'),stage=$('#stage'),keys=$('#pad-keys');
 const q=new URLSearchParams(location.search);
 const sizes={landscape:[1194,834],portrait:[834,1194],compact:[510,744]};
 let fixed=Object.hasOwn(sizes,q.get('layout'))?q.get('layout'):'',format,bridge,keyboard=false,showList=false,large=false;
 const stacked=()=>large||app.clientWidth<780;
 root.toggleAttribute('data-board',q.has('board'));
 function size(){
   const [w,h]=sizes[format]||sizes.landscape;
   const gap=stage.clientWidth<620?8:36;
   const ratio=Math.min((stage.clientWidth-gap)/(w+36),(stage.clientHeight-gap)/(h+36));
   root.style.setProperty('--w',w+'px');root.style.setProperty('--h',h+'px');
   root.style.setProperty('--fit',Math.max(.05,ratio));root.dataset.layout=format;
 }
 function layout(){
   const side=$('.mh-side'),thread=$('.mh-thread'),ins=$('.mh-inspect');
   const single=stacked(),list=single&&showList;
   app.toggleAttribute('data-stack',single);
   app.toggleAttribute('data-list',list);
   app.toggleAttribute('data-large',large);
   const floating=!!ins&&(app.clientWidth<1100||large);
   app.toggleAttribute('data-sheet',floating);
   const modal=!!$('.scrim');
   app.toggleAttribute('data-modal',modal);
   app.toggleAttribute('data-inspect',!!ins);
   app.toggleAttribute('data-blank',!!$('.mh-thread .empty'));
   if(side)side.inert=!!(single&&!list)||floating;
   if(thread)thread.inert=list||floating;
   if(ins){ins.role=floating?'dialog':'complementary';ins.setAttribute('aria-modal',String(floating))}
   const button=$('.inline-tools [data-act=toggle]');
   if(button){
     button.innerHTML=M.icon(single?'back':'sidebar',22);
     const title=single?'Back to Chats':$('.no-side')?'Show Chats':'Hide Chats';
     button.title=title;button.setAttribute('aria-label',title);
   }
   keys.hidden=!(keyboard&&!modal&&!list&&!ins&&$('#draft'));
   root.toggleAttribute('data-keys',!keys.hidden);
   if(!keys.hidden&&!keys.firstChild)drawKeys();
 }
 function drawKeys(){
   const rows=['q w e r t y u i o p ⌫','a s d f g h j k l return','⇧ z x c v b n m , . ⇧','.?123 space .?123 hide'];
   keys.innerHTML='<div class="predict"><span>the</span><span>lake</span><span>trail</span></div>'+rows.map(r=>'<div class="key-row">'+r.split(' ').map(k=>`<button data-key="${k}" class="${k==='space'?'space':k.length>1||'⌫⇧'.includes(k)?'ctrl':''}" aria-label="${k==='hide'?'Hide keyboard':k}">${k==='hide'?M.icon('down',25):k}</button>`).join('')+'</div>').join('');
 }
 function keyPress(key){
   const el=$('#draft');if(!el)return;
   if(key==='hide'){keyboard=false;layout();el.blur();return}
   if(key==='⇧'){keys.classList.toggle('caps');return}
   if(key==='.?123'){
     const numbers=keys.classList.toggle('nums');
     keys.querySelectorAll('.key-row button').forEach(b=>{
       if(b.className)return;
       const i='qwertyuiopasdfghjklzxcvbnm,.'.indexOf(b.dataset.key);
       if(i!==-1)b.textContent=numbers?'1234567890@#$%&-+()!?/;:*_,.'[i]:b.dataset.key;
     });
     return
   }
   let a=el.selectionStart,b=el.selectionEnd;
   if(key==='⌫'&&a===b&&a){
     const segments=new Intl.Segmenter('en',{granularity:'grapheme'}).segment(el.value);
     a=segments.containing(a-1).index;
   }
   const text=({return:'\n',space:' ','⌫':''})[key]??(keys.classList.contains('caps')?key.toUpperCase():key);
   el.setRangeText(text,a,b,'end');el.dispatchEvent(new Event('input',{bubbles:true}));el.focus({preventScroll:true});
 }
 function position(pop,trigger,panel){
   const r=trigger.getBoundingClientRect(),a=app.getBoundingClientRect(),scale=a.width/app.clientWidth;
   const x=(r.left-a.left)/scale,y=(r.top-a.top)/scale;
   const w=pop.offsetWidth,h=pop.offsetHeight,W=app.clientWidth,H=app.clientHeight;
   const side=panel==='actions';
   const left=side?(x+r.width/scale+w+24<W?x+r.width/scale+12:x-w-10):x+r.width/scale/2-w/2;
   const top=side?y-24:y+r.height/scale+h+28<H?y+r.height/scale+6:y-h-7;
   pop.style.left=Math.max(10,Math.min(W-w-10,left))+'px';
   pop.style.top=Math.max(28,Math.min(H-h-19,top))+'px';
 }
 function back(){
   showList=true;keyboard=false;M.go('list');$('.mh-list .active')?.focus({preventScroll:true});
 }
 window.MagHopPresentation={
   platform:'iPadOS 26',collapseWidth:780,position,back,stacked,
   connect(api){bridge=api},
   open(id,fixture,current){
     if(fixture){
       format=fixed||PadFormats[id]||'landscape';size();
       large=id==='type';showList=['list','addMenu','refresh','search','offline'].includes(id);
       keyboard=id==='keyboard';
       if(keyboard){current.draft='Meet you at the lake';current.preview=true}
     }
     if(id==='list')showList=true;
     if(['contact','contact-public','sheet'].includes(id))showList=false;
   },
   select(){showList=keyboard=false},
   reference({locationQuery}){
     const options=Object.keys(sizes).map(name=>`<option value="${name}" ${name===format?'selected':''}>${name[0].toUpperCase()+name.slice(1)}</option>`).join('');
     $('.ref-appearance').insertAdjacentHTML('afterbegin',`<select aria-label="Preview size" id="pad-size">${options}</select>`);
     if(fixed)locationQuery.set('layout',fixed);else locationQuery.delete('layout');
   },
   decorate({s,current,aside,peekSide,icon}){
     const gear=$('.mh-person [data-act="screen:profile"].mh-icon'),add=$('.mh-plus');
     if(gear&&add){gear.innerHTML=icon('settings',23);add.before(gear);add.innerHTML=icon('plus',27)}
     if(aside)$('.mh-inspect').insertAdjacentHTML('beforebegin','<button class="sheet-shade" tabindex="-1" aria-label="Close details" data-act="inspector"></button>');
     if(peekSide)showList=true;
     if(s.screen==='list')showList=true;
     if(s.screen==='swipe')$('[data-index="5"]')?.classList.add('armed');
     if(s.screen==='refresh')$('.mh-list')?.insertAdjacentHTML('beforebegin','<div class="pad-refresh">'+icon('refresh',21)+' Release to check for messages</div>');
     if($('#draft')&&keyboard){
       const input=$('#draft');input.inputMode='none';
       input.setSelectionRange(input.value.length,input.value.length);
     }
     layout();
   },
   scanner(){return `<div class="scan-demo"><div>${M.icon('qr',144)}</div></div><h3>Scan a contact’s code</h3><p class="helper">Center the QR code in the frame to review the address.</p>`},
   guide(){}
 };
 $('#reference').addEventListener('change',e=>{
   if(e.target.id!=='pad-size')return;
   fixed=format=e.target.value;size();M.render();
 });
 keys.addEventListener('pointerdown',e=>e.preventDefault());
 keys.addEventListener('click',e=>{
   const b=e.target.closest('button');
   if(b)keyPress(b.className?b.dataset.key:b.textContent);
 });
 const refreshSize=()=>{size();layout();bridge?.position()};
 new ResizeObserver(refreshSize).observe(stage);
 new ResizeObserver(()=>{layout();bridge?.position()}).observe(app);


 // Keep vertical scrolling native. A long press and a right swipe have keyboard equivalents.
 let gesture=null,suppress=0;
 function release(cancel){
   const g=gesture;if(!g)return;gesture=null;
   clearTimeout(g.timer);
   g.node.style.removeProperty('translate');g.node.classList.remove('armed');
   g.hint?.remove();
   if(g.fired||g.ready)suppress=performance.now()+430;
   if(cancel||!g.ready||g.fired)return;
   if(g.pull){if(M.state.screen==='refresh')M.state.screen='chat';bridge.announceSync()}
   else g.node.querySelector('[data-act=reply]')?.click();
 }
 app.addEventListener('pointerdown',e=>{
   release(true);
   if(!e.isPrimary||e.button!==0||e.target.closest('input,textarea,#pop,.scrim,.voice-foot,.audio-main,.stamp,.context-btns'))return;
   const node=e.target.closest('.msg[data-index],.mh-list');if(!node)return;
   const pull=node.classList.contains('mh-list');if(pull&&(node.scrollTop>0||!network.relayEnabled()))return;
   const g=gesture={node,pull,x:e.clientX,y:e.clientY,id:e.pointerId};
   if(!pull)g.timer=setTimeout(()=>{
     if(g!==gesture)return;
     g.fired=true;bridge.context(node);
   },490);
 });
 document.addEventListener('pointermove',e=>{
   const g=gesture;if(!g||g.fired||g.id!==e.pointerId)return;
   const scale=app.getBoundingClientRect().width/app.clientWidth;
   const dx=(e.clientX-g.x)/scale,dy=(e.clientY-g.y)/scale;
   if(Math.hypot(dx,dy)<8&&!g.moving)return;
   clearTimeout(g.timer);
   if(!g.pull&&!g.node.querySelector('[data-act=reply]'))return release(true);
   if(!g.moving&&(g.pull?dy<Math.abs(dx):dx<Math.abs(dy)))return release(true);
   if(!g.moving){g.moving=true;g.node.setPointerCapture(e.pointerId)}
   const amount=Math.max(0,Math.min(74,g.pull?dy:dx));
   // Keep pull-to-refresh independent of the shared touch reply threshold.
   g.ready=amount>=(g.pull?56:54);
   if(g.pull){
     if(!g.hint){g.hint=document.createElement('div');g.hint.className='pull-hint';g.node.before(g.hint)}
     g.hint.textContent=g.ready?'Release to check for messages':'Pull to refresh';
     g.hint.style.height=amount+'px';
   }else{
     g.node.classList.toggle('armed',g.ready);
     g.node.style.translate=Math.min(amount,g.node.matches('.mine')?20:70)+'px';
   }
 });
 document.addEventListener('pointerup',()=>release(false));
 document.addEventListener('pointercancel',()=>release(true));
 app.addEventListener('click',e=>{
   if(performance.now()<suppress&&e.isTrusted&&e.detail){e.preventDefault();e.stopImmediatePropagation()}
 },true);
 app.addEventListener('contextmenu',e=>{if(gesture?.fired){e.preventDefault();e.stopImmediatePropagation()}},true);
 app.addEventListener('scroll',e=>{
   if(e.target.matches('.mh-list'))e.target.toggleAttribute('data-below',e.target.scrollTop>0);
 },true);
})();
