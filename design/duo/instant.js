/* MH-001. One draft for all five positions. All system actions are local examples. */
(() => {
  'use strict';
  const D = Duo, N = InstantNotifications, c = N.copy, icon = D.icon;
  const root = document.querySelector('#duo-instant'), screen = document.querySelector('#duo-screen');
  const pages = ['notice', 'info', 'review', 'alert', 'delete', 'replace', 'erase'];
  const poses = {Cover:'instant', Open:'instant-info', Book:'instant-large', Upright:'instant-delete', Seated:'instant-update'};
  const previews = ['Name and message', 'Name only', 'No preview'];
  let choice = N.create(), page, origin, preview = 0, large, keep, previous;
  const visible = () => !root.hidden;
  const button = (key, text, cls = '') => `<button data-in="${key}" class="${cls}">${text}</button>`;
  const back = title => button('back',icon('back',19)+title,'dn-link dn-back');
  const heading = label => `<h1 tabindex="-1">${label}</h1>`;
  const sections = items => items.map(({title,paragraphs}) =>
    `<section><h2>${title}</h2>${paragraphs.map(text => `<p>${text}</p>`).join('')}</section>`).join('');
  const link = () => button('info',c.link + icon('right',16),'dn-link dn-more');
  const toggle = () => `<button class="dn-row" data-in="toggle" role="switch" aria-checked="${choice.enabled}" aria-describedby="dn-note"${N.disabled(choice)?' disabled':''}>${c.title}<i aria-hidden="true"></i></button>`;
  const explanation = () => `<p id="dn-note">${N.note(choice)}</p>`;
  const scroll = html => `<div class="dn-pane"><div class="dn-inner">${html}</div></div>`;

  /** Keep each section inside one scrolling region when a fold is active. */
  function spread(first, second) {
    if (root.classList.contains('dn-preferences')) return scroll(first + second);
    return ['Seated','Book','Open'].includes(D.view().pose) ? scroll(first)+scroll(second) : scroll(first+second);
  }

  /** Show the current choice independently of how much text can appear on the lock screen. */
  function settings() {
    const status = {ask:'Not set',granted:'On',denied:'Off in Settings'}[choice.permission];
    const action = {ask:'Enable notifications',granted:'Manage in Settings',denied:'Open Settings'}[choice.permission];
    const other = choice.other && choice.enabled && !N.disabled(choice);
    const permission = `<div class="dn-row">Message notifications<small>${status}</small></div>`;
    const top = back('Settings')+heading('Notifications')+
      `<div class="dn-group">${permission}${toggle()}</div>`;
    const reminder = link()+(other?button('review', c.add + icon('right',16),'dn-link dn-add'):'');
    const next = `<div class="dn-group">${button('previews','Notification previews<small>'+previews[preview]+'</small>'+icon('right',16),'dn-row')}</div>`+
      button('manage',action,'dn-link dn-manage');
    return spread(top+explanation()+reminder,next);
  }

  /** No other action can confirm this notice. */
  function notice() {
    if(D.view().pose==='Seated')return `<div class="dn-invite" role="dialog" aria-label="${c.noticeTitle}">
      <div><div class="dn-bell">${icon('bell',35)}</div>${heading(c.noticeTitle)}${explanation()}</div>
      <div><div class="dn-group">${toggle()}</div>${link()}${button('continue',c.next,'dn-main')}</div>
    </div>`;
    if(large)return `<article class="dn-access" role="dialog" aria-labelledby="dn-title">
      <div class="dn-pane"><h1 id="dn-title" tabindex="-1">${c.noticeTitle}</h1>${explanation()}
        <div class="dn-group">${toggle()}</div>${link()}</div>
      ${button('continue',c.next,'dn-main')}</article>`;
    return `<article class="dn-modal" role="dialog" aria-labelledby="dn-title">
      <div class="dn-bell">${icon('bell',35)}</div>
      <h1 id="dn-title" tabindex="-1">${c.noticeTitle}</h1>${explanation()}
      <div class="dn-group">${toggle()}</div>${link()}${button('continue',c.next,'dn-main')}</article>`;
  }

  /** Simulate the OS question separately from the service preference. */
  function prompt() {
    return `<article class="dn-modal dn-dialog" role="alertdialog" aria-labelledby="dn-title">
      <h1 id="dn-title" tabindex="-1">“MagHop” Would Like to Send You Notifications</h1>
      <p>Notifications may include alerts, sounds, and icon badges. These can be configured in Settings.</p>
      ${button('deny','Don’t Allow','dn-link')}${button('allow','Allow','dn-link')}</article>`;
  }

  /** Show the sentence only when a link exists in this sample. */
  function identity(replace) {
    const label = replace?'Replace identity':'Delete identity';
    const message = replace?'Replace …'+D.selfAddress.slice(-8)+' with …86f319bc and erase the current chats, contacts and pending messages? This can’t be undone.':
      'Remove the identity ending in '+D.selfAddress.slice(-8)+' from this device? Without a backup of your private key, you can’t recover this identity or use its address again.';
    return `<article class="dn-modal dn-dialog" role="alertdialog" aria-labelledby="dn-title">
      <h1 id="dn-title" tabindex="-1">${replace?'Replace identity?':'Delete this identity?'}</h1>
      <p>${message} ${replace?c.replace:c.delete}</p>
      ${replace?'':'<a class="dn-link" href="MagHop-iOS.html?screen=mvp-bkStart#library">Back up first</a>'}
      ${button('confirm',label,'dn-link dn-danger')}${button('cancel','Cancel','dn-link')}</article>`;
  }

  /** Use only generic alert information, including its accessible name. */
  function alert() {
    return `<div class="dn-lock">${icon('lock',24)}<time>9:42</time>
      <article><img src="mockups/mvp-app-icon.png" width="46" height="46" alt="">
      <div>${heading(c.alertTitle)}${c.alertBody}</div><small>now</small></article></div>`;
  }

  /** Reuse one disclosure wherever it was opened. */
  function content() {
    switch(page) {
      case 'notice': return notice();
      case 'info': return spread(back('Back')+heading(c.link)+sections(c.sections.slice(0,2)),
        sections(c.sections.slice(2))+`<a class="dn-link" target="_blank" rel="noopener noreferrer" href="${c.url}">${c.policy} ↗</a>`);
      case 'prompt': return prompt();
      case 'delete': case 'replace': return identity(page==='replace');
      case 'erase':return `<article class="dn-modal dn-dialog" role="alertdialog" aria-labelledby="dn-title" aria-describedby="dn-loss">
        <h1 id="dn-title" tabindex="-1">Erase local data?</h1>
        <p id="dn-loss">${N.erasure(N.linked(choice))}</p>
        ${button('cancel','Cancel','dn-link')}${button('erase','Erase local data','dn-link dn-danger')}</article>`;
      case 'forgot':return scroll(heading('Forgot your PIN?')+
        '<p>Your PIN can’t be reset. Without a backup or your private key, you’ll lose access to this identity if you erase local data.</p>'+
        '<a class="dn-link" href="MagHop-iOS.html?screen=mvp-lkUnlock#library">Try again</a>'+
        button('askErase','Erase local data…','dn-link dn-danger'));
      case 'erased':return scroll(heading('Local data erased')+'<p>Set up MagHop to start again or restore an identity backup.</p>'+
        '<a class="dn-link" href="MagHop-iOS.html?screen=mvp-name#library">Set up MagHop</a>');
      case 'alert': return alert();
      case 'review': return scroll(back('Notifications')+heading('Add server')+
        '<div class="dn-group"><div class="dn-row">'+icon('network')+'Prometheus One</div><div class="dn-row">Server<small>1.maghop.app</small></div><div class="dn-row">Port<small>4242</small></div></div>'+
        '<p>Your existing servers will stay connected.</p>'+button('add','Add server','dn-main')+button('back','Cancel','dn-link dn-cancel'));
      case 'previews': return scroll(back('Notifications')+heading('Notification previews')+
        '<div class="dn-group">'+previews.map((name,i)=>`<button class="dn-row" aria-pressed="${preview===i}" data-in="preview-${i}">${name}${preview===i?icon('check'):''}</button>`).join('')+'</div>');
      case 'system': return scroll(back('MagHop')+heading('MagHop')+
        `<div class="dn-group"><button class="dn-row" data-in="permission" role="switch" aria-checked="${choice.permission==='granted'}">Allow Notifications<i aria-hidden="true"></i></button></div>`);
      default: return settings();
    }
  }

  /** Keep the conversation visible only as an inert backdrop for the Settings pane. */
  function backdrop(show) {
    if (show) {
      D.updateList();
      D.updateThread();
    }
    screen.toggleAttribute('data-instant-context',show);
    for(const node of screen.querySelectorAll('#duo-list, #duo-thread'))node.inert=show;
  }

  /** Preserve focus through state changes and posture changes. */
  function paint(focus) {
    root.dataset.page=page;
    if(visible()){
      const title=page==='settings'?'Notifications':page==='notice'?c.noticeTitle:page==='info'?c.link:'';
      if(title && D.view().id!==('instant-'+page) && D.view().id!=='instant') {
        document.querySelector('#duo-pose').textContent=D.view().pose+' · '+title;
        document.querySelector('#duo-hint').textContent='Your choices stay in place as you fold the device.';
      }
    }
    root.classList.toggle('dn-large',large);
    const inSettings = page==='settings'||(page==='info'&&origin==='settings');
    const pane = inSettings && D.view().pose!=='Seated';
    backdrop(pane && D.view().split);
    root.classList.toggle('dn-preferences',pane);
    root.classList.toggle('dn-compact',pane||(!['settings','info'].includes(page)&&!(D.view().pose==='Seated'&&page==='notice')));
    root.innerHTML=content();
    if(page==='erase')focus='cancel';
    const target = focus && root.querySelector('[data-in="'+focus+'"]');
    (target||root.querySelector('h1'))?.focus({preventScroll:!target});
  }

  function go(next,focus) {
    page=next;
    paint(focus);
  }

  function backToSettings() {
    D.backToChats();
    D.action('settings');
    document.querySelector('#duo-sheet [data-option=notifications],#duo-settings:not([hidden]) [data-option=notifications]')?.focus({preventScroll:true});
  }

  function backAction() {
    if (page==='info') return go(origin,'info');
    if (page==='previews') return go('settings','previews');
    if (page==='review') return go('settings','review');
    if (page==='system') return go('settings','manage');
    if (page==='settings') return backToSettings();
    if (page==='erase') return go('forgot','askErase');
    if (['delete','replace'].includes(page)) D.backToChats();
  }

  root.addEventListener('keydown',e=>{
    if(e.key==='Escape'){e.preventDefault();backAction()}
  });
  root.addEventListener('click',e=>{
    const action=e.target.closest('button')?.dataset.in;
    if(!action)return;
    switch(action){
      case 'back': case 'cancel':return backAction();
      case 'toggle':N.toggle(choice);return paint(action);
      case 'info':origin=page;return go('info');
      case 'continue':return N.proceed(choice)==='prompt'?go('prompt'):D.backToChats();
      case 'allow':case 'deny':N.authorize(choice,action==='allow');return D.backToChats();
      case 'review':case 'previews':return go(action);
      case 'add':choice.other=false;go('settings','toggle');return D.toast('Prometheus One added');
      case 'manage':return go(choice.permission==='ask'?'prompt':'system');
      case 'permission':N.authorize(choice,choice.permission!=='granted');return paint(action);
      case 'askErase':return go('erase');
      case 'erase':return go('erased');
      case 'confirm':D.backToChats();return D.toast('Sample only. Your identity is unchanged.');
      default:if(action.startsWith('preview-')){preview=Number(action.slice(-1));paint(action)}
    }
  });

  /** Enter from a board or retain the in-progress draft when the device folds. */
  function enter(id) {
    const active=D.view().instant;
    root.hidden=!active;
    screen.toggleAttribute('data-instant',active);
    if(!active){
      if(screen.hasAttribute('data-instant-context'))backdrop(false);
      root.replaceChildren();return false;
    }
    D.pauseVoice();
    document.querySelector('#duo-rail').innerHTML='';
    if(!keep) {
      const key=id.split('-')[1]||'on';
      choice=N.create(key==='review'?'other':key);
      large=id.endsWith('-large');
      page=key==='update'?'notice':pages.includes(key)?key:'settings';
      origin='settings';
      preview=0;
    }
    keep=false;
    paint(previous);
    previous=null;
    return true;
  }
  function fold(pose){
    previous=document.activeElement?.dataset.in;
    keep=true;
    D.show(poses[pose]);
  }
  function begin(){
    page='settings';
    origin='settings';
    keep=true;
    D.show(poses[D.view().pose]);
  }
  D.instant={visible,enter,fold,begin};
})();
