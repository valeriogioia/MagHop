/* A device-local address book for one identity. Each prototype gets its own copy.
   The two Alex entries have no chat. One has never been heard on the network. */
window.SavedContacts = (() => {
  const fixtures = [
    ['ada','Ada Wilson','4aed60d8955a6bf470424240b6f4f641',4320],
    ['alex','Alex Park','8d4901a134ef48028483c56a72049a6c',null],
    ['twin','Alex Park','f20b857946dcf3ab310955a931238d01',2880],
    ['eli','Eli Brooks','21c45d3883d3cc96d2102278c1ffa8dc',45],
    ['ines','Inés Vidal','61085eb94111541c545bc013f1c74613',null],
    ['kai','Kai Nakamura','b21600c2380982ae61f18882d54f3b26',960],
    ['luca','Luca Rossi','755fdabc7a4c21defceecdf3acbb63a8',null],
    ['maya','Maya Chen','ee1475a82264881531d6b3ecfe264670',0,'On a hike 🏔️'],
    ['noor','Noor Ali','95e368c2b85653cf7eb787bf8cddf00e',25,'أراكم غدًا 🌙'],
    ['sofia','Sofia García','b8d5c660c870a602d49651f68540c62b',900,'Back Monday'],
    ['zoe','Zoë Åström','e3d185ed67fd403da17679540299474e',12],
    ['yui','佐藤 結衣','c01a562e707fd7a84c9d6813a8215442',null]
  ];

  const collator = new Intl.Collator(undefined,{sensitivity:'base',numeric:true});
  const locale = collator.resolvedOptions().locale;
  const fold = value => String(value || '').trim().normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().replace(/\s+/g,' ');
  const hex = value => value.replace(/\s+/g,'').toLowerCase();
  const short = p => p.addr.slice(0,6)+'…'+p.addr.slice(-4);

  /** Every script can supply a letter. Keep numeric, symbolic and unnamed entries together. */
  function section(name) {
    const first = String(name || '').replace(/^[\s\p{Default_Ignorable_Code_Point}]+/u,'').normalize('NFC').match(/^\p{L}/u)?.[0];
    if (!first) return '#';
    const base = fold(first);
    const letter = collator.compare(first,base) === 0 ? base : first;
    return Array.from(letter.toLocaleUpperCase(locale))[0];
  }

  /** Sort and deduplicate only the saved records provided by the current identity. */
  function filter(rows,query='') {
    const byAddress = new Map();
    for (const p of rows) {
      if (p.saved === false || !p.addr) continue;
      byAddress.set(hex(p.addr),p);
    }
    const name=fold(query), address=hex(query);
    const sorted = [...byAddress.values()]
      .filter(p=>!name || fold(p.name).includes(name) || hex(p.addr).includes(address))
      .sort((a,b)=>collator.compare(a.name || '',b.name || '') || a.addr.localeCompare(b.addr));
    return groups(sorted).flatMap(([,people])=>people);
  }

  /** Represent a blocked saved destination without a photo, status or live link. */
  function create() {
    return filter(fixtures.map(([id,name,addr,heard,status=''])=>({
      id,name,addr,heard,status,saved:true,blocked:id==='luca',announcedName:id==='maya'?'Juniper':''
    })));
  }

  /** Preserve the first appearance of each letter and append # only when needed. */
  function groups(rows) {
    const sections=new Map(), other=[];
    for (const p of rows) {
      const key=section(p.name);
      if (key==='#') { other.push(p); continue; }
      if (!sections.has(key)) sections.set(key,[]);
      sections.get(key).push(p);
    }
    if (other.length) sections.set('#',other);
    return [...sections];
  }

  /** Keep duplicate names distinguishable even after an address narrows the list. */
  function secondary(rows,p) {
    if (p.blocked) return 'Blocked · '+short(p);
    if (!p.name?.trim() || rows.some(other=>other.addr!==p.addr && fold(other.name)===fold(p.name))) return short(p);
    return p.status || '';
  }

  const count = (shown,total,query='') => (query.trim() ? shown+' of ' : '') + total + (total===1?' contact':' contacts');
  const icon = (size=20) => `<svg aria-hidden="true" focusable="false" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4.3" y="2.5" width="16.5" height="19" rx="3.5"/><path d="M2.2 7h3.6m-3.6 5h3.6m-3.6 5h3.6"/><circle cx="12.9" cy="9.3" r="2.5"/><path d="M8.8 17.1c.5-2 2-3.1 4.1-3.1s3.6 1.1 4.1 3.1"/></svg>`;

  // Fixtures model the last publicly announced names separately from editable local names.
  const announced = new Map(fixtures.filter(([, , ,heard])=>heard!=null)
    .map(([id,name,addr])=>[addr,id==='maya'?'Juniper':name]));
  const owner='beee2e9c5c91c097b3d2a9e283ecabeb';
  const addressOf = p => hex(String(typeof p==='string' ? p : p?.addr || ''));

  /** Whitelist the two fields allowed in a card. Never fall back to the local label. */
  function card(p) {
    const addr=addressOf(p);
    if (!p || p.blocked || p.isSelf || p.self || p.saved===false || addr===owner || !/^[a-f0-9]{32}$/.test(addr)) return null;
    const name=String(p.announcedName || p.publicName || announced.get(addr) || '')
      .replace(/[\p{Cc}\p{Bidi_Control}]/gu,' ').replace(/\s+/g,' ').trim();
    return {addr,name};
  }

  /** Match saved recipients by their local names or addresses regardless of presence. */
  function recipients(rows,subject,query='',selfAddress='') {
    const excluded=new Set([owner,addressOf(selfAddress),addressOf(subject)]);
    return filter(rows,query).filter(p=>!excluded.has(addressOf(p)) && card(p));
  }

  /** Escape the entire text first. The break opportunity adds no characters to a copied address. */
  const addressText=(text,escape)=>escape(text).replace(/\b([0-9a-f]{16})([0-9a-f]{16})\b/gi,
    '<code class="directory-lxmf" dir="ltr">$1<wbr>$2</code>');

  // These labels describe the current card, never a private nickname.
  const preview=(card,mine=false)=>(mine?'You: ':'')+(card.name?'Contact · '+card.name:'Contact');
  const shareNote=card=>card.name?'Only the public name and LXMF address will be sent.':'Only the LXMF address will be sent.';
  const trustNote=card=>'Check the address with '+(card.name?.trim().split(/\s+/)[0]||'this person')+' before sharing sensitive information.';
  const unavailable=Object.freeze({
    share:'You can no longer share this contact.',
    recipient:'This recipient is unavailable. Choose someone else.',
    open:'This contact is no longer available.'
  });

  // Receiving examples use Maya's address book. No sender data is exposed before verification.
  function receivedCards(selfAddress) {
    return [
      {time:'09:38',waiting:true},
      {time:'09:39',own:true,card:{addr:selfAddress,name:'Maya Chen'}},
      {time:'09:41',caption:'Eli can give you a ride.',card:card(create().find(p=>p.id==='eli'))}
    ];
  }
  // A missing check has no payload in these fixtures, including previews and accessibility text.
  const ownAddress='This is your address';
  const hiddenTitle='Contact details hidden';
  const hiddenState=new URLSearchParams(location.search).get('cardCheck')==='ended'?'unverified':'unchecked';
  const hiddenReason=hiddenState==='unverified'
    ?'Couldn’t verify message':'Message not verified yet';
  const hiddenPreview=hiddenTitle+' · '+hiddenReason;
  const waiting=()=>'<span class="card-waiting">'+icon(22)+'<span>'+hiddenTitle+'<small>'+hiddenReason+'</small></span></span>';

  function removeNote(p) {
    if (p?.blocked) return 'Your messages will stay. This address will stay blocked.';
    return 'Your messages will stay. This person can still write to you but won’t receive updates you share only with contacts.';
  }

  const person='M15 20v-1.6c0-3.1-3.1-4.8-6.4-4.8s-6.4 1.7-6.4 4.8V20h12.8ZM8.6 10a3.7 3.7 0 1 1 0-7.4 3.7 3.7 0 0 1 0 7.4Z';
  const paths={
    share:'M3 19.5c1.1-9 5-11.9 11.3-12V3.7l7 7-7 6.9v-4.1c-5.8-.1-8.6 1.4-11.3 6Z',
    remove:person+'M15.5 10.5h7',add:person+'M19 7v7m-3.5-3.5h7',
    send:'M22 1.9a1.1 1.1 0 0 0-1.3-.2L2.4 9.5c-.9.4-.9 1.4.1 1.8l6.3 2.2 9-7.7-7.3 9 2.1 6.6c.3.9 1.5.9 1.9 0l7.8-18.2a1.2 1.2 0 0 0-.3-1.3Z',
    check:'M4 13l5 5L20 6'
  };
  const actionIcon=(key,size=21)=>`<svg aria-hidden="true" focusable="false" width="${size}" height="${size}" viewBox="0 0 24 24" fill="${key==='send'?'currentColor':'none'}" stroke="${key==='send'?'none':'currentColor'}" stroke-width="${key==='check'?2.6:1.85}" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[key] || ''}"/></svg>`;
  return Object.freeze({create,filter,groups,short,secondary,count,icon,addressText,card,recipients,removeNote,actionIcon,preview,shareNote,trustNote,unavailable,receivedCards,ownAddress,hiddenState,hiddenTitle,hiddenPreview,waiting});
})();
