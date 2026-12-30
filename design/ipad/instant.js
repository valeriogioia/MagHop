/* MH-001. A local iPad presentation. No permission request, registration or network activity. */
window.PadAlerts = (() => {
  'use strict';
  const N = InstantNotifications, c = N.copy;
  const forms = ['instant-notice','instant-update','instant-large'];
  const action = key => 'data-act="prefs:instant:' + key + '"';
  let state = N.create(), panel = '', origin = '', returnFocus = '', big = false;
  let pendingSetup = null;
  function changeIdentity(replacing=false){
    pendingSetup = N.changeIdentity(state,replacing);
  }
  function finishSetup(){
    const next = pendingSetup;
    pendingSetup = null;
    if (next?.reviewed) {
      state = next;
      M.go('empty');
    } else {
      state = next || N.create('notice');
      origin = 'empty';
      big = false;
      M.go('instant-notice');
    }
  }
  const heading = title => `<h2 tabindex="-1" id="ni-title">${title}</h2>`;
  const cta = (id,text) => `<button ${action(id)} class="pref-btn pref-main">${text}</button>`;
  const row = (id,text) => `<button ${action(id)} class="pref-row ni-link">${text}${M.icon('chevron',14)}</button>`;

  /** A fixture starts fresh. Inside a flow, keep the same draft through resize and disclosure. */
  function enter(id,fixture){
    panel = returnFocus = '';
    if (fixture) {
      pendingSetup = null;
      const key = id.slice(8);
      state = N.create(id==='instant-large'?'notice':id==='instant-server'?'other':id.startsWith('instant-')?key:'on');
      big = id==='instant-large';
      origin = forms.includes(id) ? id==='instant-update'?'chat':'empty' : 'notifications';
      if (id==='instant-server') panel = returnFocus = 'server';
    }
    if (id==='instant-info') panel = returnFocus = 'info';
  }

  /** The note is the switch description, including the offline or denied explanation. */
  function choice(){
    return `<button role="switch" ${action('toggle')} aria-checked="${state.enabled}" aria-describedby="ni-note"
       class="pref-row" ${N.disabled(state)?'aria-disabled="true"':''}><span>${c.title}</span>
       <i aria-hidden="true" class="pref-switch" aria-checked="${state.enabled}"></i></button>`;
  }
  function privacy(){
    return `<section class="ni-info">
      ${c.sections.map(({title,paragraphs})=>`<h3>${title}</h3>${paragraphs.map(text=>`<p>${text}</p>`).join('')}`).join('')}
      <a href="${c.url}" target="_blank" rel="noopener noreferrer">${c.policy} ${M.icon('arrow',15)}</a>
    </section>`;
  }
  function intro(){
    return `<div class="ni-intro"><div class="ni-bell">${M.icon('bell',32)}</div>
       ${heading(c.noticeTitle)}<p id="ni-note">${c.notice}</p>
       <div class="pref-group">${choice()}${row('info',c.link)}</div></div>
       <footer>${cta('next', c.next)}</footer>`;
  }
  function permission(){
    return `<div class="ni-question">
      ${heading('“MagHop” Would Like to Send You Notifications')}
      <p>Notifications may include alerts, sounds, and icon badges. These can be configured in Settings.</p>
      <div><button ${action('deny')}>Don’t Allow</button><button ${action('grant')}>Allow</button></div></div>`;
  }
  function review(){
    const server = panel==='server';
    const title = server?'Add MagHop server?':'MagHop';
    const label = server?'Prometheus One':'Allow Notifications';
    return `<div class="ni-intro"><div class="ni-bell">${M.icon(server?'network':'bell',30)}</div>
      ${heading(title)}
      <div class="pref-group"><div class="pref-row"><span>${label}</span>
       ${server?'1.maghop.app:4242':`<button aria-label="Allow Notifications" class="pref-switch" role="switch" aria-checked="${state.permission==='granted'}" ${action('allow')}></button>`}
      </div></div><p>${server?'Your other servers will stay connected.':'This preview only changes the sample permission.'}</p></div>
      <footer>${server?`<button class="pref-btn" ${action('back')}>Cancel</button>${cta('add','Add server')}`:cta('back','Back to MagHop')}</footer>`;
  }
  /** This is the entire alert for delayed downloads and for an unavoidable silent alert. */
  function alert(){
    return `<section class="ni-lock" aria-label="Lock Screen">
       ${M.icon('lock',28)}<b>Friday, December 18</b><time>9:42</time>
       <button class="pref-banner" ${action('open')}><img class="pref-mark" src="mockups/mvp-app-icon.png" alt="">
       <span><strong>${c.alertTitle}</strong>${c.alertBody}</span><small>now</small></button></section>`;
  }
  /** The explanation inherits the current presentation, including its Back action. */
  const inSettings = () => panel==='info' && !forms.includes(M.state.screen);
  function details(heading, body) {
    heading.innerHTML = `<button aria-label="Back to Notifications" ${action('back')}>${M.icon('back',20)}</button>` +
      `<h2 tabindex="-1" id="ni-title">${c.link}</h2>`;
    body.innerHTML = privacy();
  }
  function sheet(page){
    if (inSettings()) return '';
    if (page==='instant-alert') return alert();
    let body;
    if (panel==='info') body = `<header><button aria-label="Back" ${action('back')}>${M.icon('back',20)}</button>
      ${heading(c.link)}</header>${privacy()}`;
    else if (panel==='permission') body = permission();
    else if (panel==='server' || panel==='system') body = review();
    else if (forms.includes(page) && !state.reviewed) body = intro();
    else return '';
    return `<section class="pref-window ni-sheet ni-${panel||'draft'} ${big?'ni-big':''}"
      role="${panel==='permission'?'alertdialog':'dialog'}" aria-modal="true" aria-labelledby="ni-title">${body}</section>`;
  }
  function settings(){
    const ask = state.permission==='ask', denied = N.disabled(state);
    const status = ask?'Not set':denied?'Off in Settings':'On';
    const command = ask?'Enable notifications':denied?'Open Settings':'Manage in Settings';
    return `<div class="pref-group ni-settings">
      <div class="pref-row">Message notifications<span class="${!ask&&!denied?'pref-ok':''}">${status}</span></div>
      ${choice()}</div><div class="pref-note ni-status" id="ni-note">${N.note(state)}</div>
      <div class="ni-links">${row('info',c.link)}${state.enabled&&state.other&&!denied?row('server',c.add):''}</div>
      <div class="pref-group">${row(ask?'permission':'system',command)}</div>`;
  }
  function focus(key){
    const target = key ? document.querySelector('['+action(key)+']') : document.querySelector('#ni-title');
    target?.focus({preventScroll:true});
    target?.scrollIntoView({block:'nearest'});
  }
  function show(key){
    returnFocus = key;
    panel = key;
    M.render();
    focus();
  }
  /** Return directly to the control that opened the sheet, including at a compact width. */
  function back(){
    const target = returnFocus || 'info';
    if (M.state.screen==='instant-info'||M.state.screen==='instant-server') M.go('notifications');
    else {panel='';M.render()}
    focus(target);
  }
  function click(key){
    switch(key) {
      case 'toggle':
        if (!N.disabled(state)) {N.toggle(state);M.render();focus('toggle')}
        return;
      case 'next':
        if (N.proceed(state)==='prompt') return show('permission');
        M.go(origin);return;
      case 'grant':case 'deny':
        N.authorize(state,key==='grant');
        M.go(forms.includes(M.state.screen)?origin:'notifications');return;
      case 'allow':
        N.authorize(state,state.permission!=='granted');M.render();focus('allow');return;
      case 'back':return back();
      case 'add':
        network.addMagHopServer();state.other=false;
        M.go('notifications');focus('info');M.toast('Server added.');return;
      case 'open':M.go('locked');return;
      default:return show(key);
    }
  }
  function dismiss(){
    if (panel==='permission') return true;
    if (panel) {back();return true}
    return forms.includes(M.state.screen) && !state.reviewed;
  }
  // The pending removal, if any, still belongs to the old address.
  const linkNote = () => N.linked(state) ? ' '+c.delete : '';
  const eraseWarning = () => N.erasure(N.linked(state));
  return {enter,sheet,settings,click,dismiss,focus,linkNote,eraseWarning,inSettings,details,changeIdentity,finishSetup};
})();
