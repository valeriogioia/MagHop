(() => {
  const radioEnabled=setupParams.get("radio")!=="0";
  const references={
    restore:["mvp-rFile","Open restore demo"],
    import:["mvp-ikSource","Open import demo"],
    custom:["mvp-server","Open custom server demo"],
    radio:["first-method","Open radio setup demo"]
  };
  function updateReference(){
    const link=layer?.querySelector("a.mhs-demo");
    if(!link) return;
    const key=layer.dataset.page;
    const [screen]=references[key];
    const q=new URLSearchParams({screen,theme:root.dataset.theme,scheme:root.dataset.mode});
    if(!radioEnabled) q.set("radio","0");
    if(key==="radio"){
      q.set("device","iphone");
      q.set("origin","setup");
      link.href="../radio/index.html?"+q;
    }else{
      link.href="../MagHop-iOS.html?"+q+"#library";
    }
  }
  document.addEventListener("appearancechange",updateReference);
  const paths = {
    close:'M6 6l12 12M6 18L18 6',
    back:'M15.5 4 7.5 12l8 8',
    next:'M9 5l7 7-7 7',
    send:'M21.4 1.8q1.2-.4.8.8L15 21.8q-.4 1.1-.9.1L10 14l7.5-7.5L8.7 12.6 1.9 9.9q-1-.5.1-.95Z',
    backup:'M3 9a9 9 0 1 1 .7 7M3 4v5h5M12 7v5l3 2',
    key:'M21 8a5.5 5.5 0 0 1-7.5 5.1L11 15.6V18H8.5v2.5H3v-4l7.5-7.4A5.5 5.5 0 1 1 21 8ZM16.7 6.8h.1',
    globe:'M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 0 1 19 0ZM2.5 12h19M12 2.5C6.5 7 6.5 17 12 21.5 17.5 17 17.5 7 12 2.5Z',
    server:'M5 3.5h14q2 0 2 2v3q0 2-2 2H5q-2 0-2-2v-3q0-2 2-2ZM5 13.5h14q2 0 2 2v3q0 2-2 2H5q-2 0-2-2v-3q0-2 2-2ZM7 7h.2M7 17h.2M13 7h4M13 17h4',
    radio:'M12 12v9M12 8.5a1.8 1.8 0 1 1 0 3.6 1.8 1.8 0 0 1 0-3.6ZM8 6.3a5.6 5.6 0 0 0 0 8M16 6.3a5.6 5.6 0 0 1 0 8M5.2 3.5a9.5 9.5 0 0 0 0 13.6M18.8 3.5a9.5 9.5 0 0 1 0 13.6',
    scan:'M3 8V5a2 2 0 0 1 2-2h3M16 3h3a2 2 0 0 1 2 2v3M21 16v3a2 2 0 0 1-2 2h-3M8 21H5a2 2 0 0 1-2-2v-3M2 12h20',
    address:'M4 4.5h16q2 0 2 2v11q0 2-2 2H4q-2 0-2-2v-11q0-2 2-2ZM10 10a2.4 2.4 0 1 1-4.8 0 2.4 2.4 0 0 1 4.8 0ZM4.5 16q.5-2.1 3.1-2.1t3.1 2.1M14 10h5M14 14h3',
    lock:'M6.5 10V7.5a5.5 5.5 0 0 1 11 0V10M6 10h12q2 0 2 2v7q0 2-2 2H6q-2 0-2-2v-7q0-2 2-2ZM12 14v3'
  };
  const icon = key => `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${['back','next','close'].includes(key)?2.4:1.8}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[key]}"/></svg>`;
  const list = rows => '<div class="mhs-list">' + rows.map(([to, glyph, title, copy]) =>
    `<button type="button" class="mhs-row" data-mhs="${to}">${icon(glyph)}<span>${title}<small>${copy}</small></span>${icon('next')}</button>`
  ).join('') + '</div>';
  const note = text => `<div class="mhs-note">${text}</div>`;
  const action = (to, label) => `<button type="button" class="mhs-action" data-mhs="${to}">${label}</button>`;
  const info = (glyph, text) => `<div class="mhs-detail">${icon(glyph)}${text}</div>`;
  const person = (initial, name) => `<div class="mhs-person"><b aria-hidden="true">${initial}</b><span dir="auto">${name}</span></div>`;
  const maya = `<div class="mhs-detail">${person('M','Maya')}<span class="mhs-hash">605eba63f753dfa9f9290ec38f425ce7</span></div>` + action('saved','Add to contacts');
  const pages = {
    identity: ['Keep your identity', 'Your friends can still reach you at the same address.',
      list([
        ['restore','backup','Restore from backup','Use your MagHop backup file.'],
        ['import','key','Import identity','Use a private key from another app.']
      ]) + note('You’ll choose a name again. Your old chats stay on your previous device.')],
    restore: ['Restore from backup','Choose the backup file you saved in MagHop. Then enter the password you set for it.',
      info('lock','Check the address and backup date before you restore. If you forget the password, MagHop can’t reset it.')],
    import: ['Import identity','Use a key file or paste the private key from your other app. Check the address before saving.',
      info('key','The key is unencrypted. Anyone who has it can use your identity. Never send it to anyone.')],
    connection: ['Connection options','If you’re not sure, use Prometheus One.',
      list([
        ['default','globe','Prometheus One','Use Wi-Fi or mobile data.'],
        ['custom','server','Custom server','Use an address you were given.'],
        ...(radioEnabled?[['radio','radio','LoRa radio','Connect without internet using a compatible radio.']]:[])
      ]) + note('You can change your connection later in Settings.')],
    default: ['Prometheus One','You can start messaging with your usual internet connection. There’s nothing to set up.',
      info('globe','The server helps deliver your messages. It can’t read them.') + action('close','Back to setup')],
    custom: ['Custom server','If a friend or a community runs a server, ask them for its address and port.',
      info('server','Enter the address and leave the port at 4242 unless they give you a different one.')],
    radio: ['LoRa radio','You’ll need an RNode radio. Pair it over Bluetooth or Wi-Fi and match the radio settings of the people nearby.',
      info('radio','Large files may not send. Offline delivery needs a relay your radio can reach.')],
    friend: ['Add a friend','With a friend? Scan their code. If they’re somewhere else, ask them to send you their address.',
      list([
        ['scan','scan','Scan QR code','Try it with Maya’s sample code.'],
        ['address','address','Enter an address','Use the address a friend sent you.']
      ])],
    scan: ['Add Maya?','In this example, you’ve scanned Maya’s code. Check the address with her before you save it.', maya],
    address: ['Add Maya?','In this example, you’ve pasted the address Maya sent you. Check it with her before you save it.', maya],
    saved: [person('M','Maya'),'',
      `<div class="mhs-thread" role="log" aria-label="Message preview"></div>
       <div class="mhs-compose">
         <input type="text" aria-label="Message" value="Hi Maya! 👋" placeholder="Message" autocomplete="off">
         <button type="button" aria-label="Send" class="mhs-send">${icon('send')}</button>
       </div>
       <div class="mhs-intro">Preview only. Nothing will be sent.</div>`],
    code: ['My code','Ask a friend to scan your code in MagHop.',
      `<div class="mhs-card">${person('A','Alex')}<img src="art/sample.svg" alt="Sample code for this preview"><small>Sample code</small></div>` +
      note('Anyone with your code can message you. Only share it with people you want to hear from.')],
    chats: ['Chats','No chats yet. Add a friend to start a conversation.',
      action('friend','Add a friend') +
      note('To keep your address if you lose this device, go to <strong>Settings → Identity → Back up identity</strong>. The backup doesn’t include your chats.') +
      '<button type="button" class="mhs-replay" data-mhs="replay">Replay setup</button>']
  };
  const messages = [];
  const reset = () => { messages.length = 0; };
  document.getElementById('restart')?.addEventListener('click', reset);
  let layer, opener, stack = [], hidden = [];
  function close() {
    if (!layer) return;
    layer.remove();
    layer = null;
    hidden.forEach(el => { el.inert = false; });
    hidden = [];
    if (opener?.isConnected) opener.focus({preventScroll:true});
  }
  function show(key) {
    const [title, intro, content] = pages[key];
    layer.innerHTML = `<div class="mhs-panel" role="dialog" aria-modal="true" aria-labelledby="mhs-title">
      <div class="mhs-top">${stack.length ? `<button type="button" aria-label="Back" data-mhs="back">${icon('back')}</button>` : '<span></span>'}
        <button type="button" aria-label="Close" data-mhs="close">${icon('close')}</button>
      </div>
      <div class="mhs-body"><div class="mhs-title" id="mhs-title" role="heading" aria-level="2">${title}</div>
        ${intro ? `<div class="mhs-intro">${intro}</div>` : ''}${content}
      </div>
    </div>`;
    if (key === 'code') {
      const name = document.querySelector('#demo #name')?.value?.trim() || 'Alex';
      layer.querySelector('.mhs-person span').textContent = name;
      layer.querySelector('.mhs-person b').textContent = Array.from(name)[0].toUpperCase();
    }
    if (key === 'chats' && messages.length) {
      const recent = document.createElement('div');
      recent.className = 'mhs-list mhs-recent';
      recent.innerHTML = `<button type="button" class="mhs-row mhs-contact" data-mhs="saved">
        <b aria-hidden="true">M</b><span>Maya<small dir="auto"></small></span>${icon('next')}</button>`;
      recent.querySelector('small').textContent = messages.at(-1);
      layer.querySelector('.mhs-intro').replaceWith(recent);
    }
    if (key === 'saved') {
      const thread = layer.querySelector('.mhs-thread');
      const draft = layer.querySelector('.mhs-compose input');
      const send = layer.querySelector('.mhs-send');
      function addBubble(text) {
        const bubble = document.createElement('div');
        bubble.className = 'mhs-out';
        bubble.dir = 'auto';
        bubble.textContent = text;
        thread.append(bubble);
      }
      if (messages.length) {
        messages.forEach(addBubble);
        thread.scrollTop = thread.scrollHeight;
        draft.value = '';
        send.disabled = true;
      }
      function preview() {
        const text = draft.value.trim();
        if (!text) return;
        messages.push(text);
        addBubble(text);
        thread.scrollTop = thread.scrollHeight;
        draft.value = '';
        send.disabled = true;
        draft.focus({preventScroll:true});
      }
      draft.addEventListener('input', () => { send.disabled = !draft.value.trim(); });
      draft.addEventListener('keydown', event => {
        if (event.key === 'Enter' && !event.isComposing) { event.preventDefault(); preview(); }
      });
      send.addEventListener('click', preview);
    }
    layer.dataset.page = key;
    if(Object.hasOwn(references,key)){
      const link=document.createElement("a");
      link.className="mhs-demo";
      link.target="_blank";
      link.rel="noopener";
      link.textContent=references[key][1]+" ↗";
      link.setAttribute("aria-label",references[key][1]+", opens in a new tab");
      layer.querySelector(".mhs-body").append(link);
      updateReference();
    }
    layer.querySelector('button').focus({preventScroll:true});
  }
  window.closeSheet = close;
  window.openSheet = key => {
    const demo = document.getElementById('demo');
    if (!demo || !Object.hasOwn(pages,key) || (key==="radio"&&!radioEnabled)) return;
    close();
    stack = [];
    opener = document.activeElement;
    hidden = [...demo.children].filter(el => !el.inert);
    hidden.forEach(el => { el.inert = true; });
    layer = document.createElement('div');
    layer.className = 'mhs-layer';
    layer.addEventListener('click', event => {
      event.stopPropagation();
      const to = event.target.closest('[data-mhs]')?.dataset.mhs;
      if (event.target === layer || to === 'close') return close();
      if (to === 'back') return show(stack.pop());
      if (to === 'replay') { reset(); close(); window.goStep(1); return; }
      if (!to) return;
      if (to === 'saved' && layer.dataset.page !== 'chats') stack = [];
      else stack.push(layer.dataset.page);
      show(to);
    });
    layer.addEventListener('keydown', event => {
      event.stopPropagation();
      if (event.key === 'Escape') { event.preventDefault(); close(); }
      if (event.key !== 'Tab') return;
      const buttons = layer.querySelectorAll('button:enabled,input:enabled,a[href]');
      const first = buttons[0], last = buttons[buttons.length-1];
      if (event.target === (event.shiftKey ? first : last)) {
        event.preventDefault();
        (event.shiftKey ? last : first).focus();
      }
    });
    demo.append(layer);
    show(key);
  };
  const entry=setupParams.get("sheet");
  if(["identity","connection","friend","code","chats"].includes(entry)) window.openSheet(entry);
})();
