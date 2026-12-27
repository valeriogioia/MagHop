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
  return Object.freeze({create,filter,groups,short,secondary,count,icon});
})();
