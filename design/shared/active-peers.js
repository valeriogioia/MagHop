/* Active peers · independent local fixtures for the four interactive references.
   Only the LXMF address identifies a selection. The id selects a board example. */
window.ActivePeers = (() => {
  const samples = Object.freeze([
    {id:'new',     name:'Nina Vale',  addr:'f781cb3e604792d88043e5cb3bbaea30', heard:5,  saved:false, blocked:false},
    {id:'saved',   name:'Maya Chen',  addr:'ee1475a82264881531d6b3ecfe264670', heard:11, saved:true,  blocked:false},
    {id:'blocked', name:'Kai Brooks', addr:'78225647b68e2a04bca731ac7f2eb096', heard:18, saved:false, blocked:true},
    {id:'unnamed', name:'',           addr:'2ea9c0a0112233445566778899004cc3', heard:26, saved:false, blocked:false}
  ].map(Object.freeze));

  /** A separate copy keeps a simulated save or unblock out of unrelated boards. */
  const create = () => samples.map(person => ({...person}));
  /** Keep the fallback out of the editable local name. */
  const label = person => person.name.trim() || 'Unnamed';
  /** Short addresses distinguish list rows. Always show the full value before an action. */
  const short = person => person.addr.slice(0,6)+'…'+person.addr.slice(-4);
  /** A recent observation describes an event and makes no presence claim. */
  const last = person => person.heard === 0 ? 'Last heard just now' : 'Last heard '+person.heard+' min ago';

  // Simulated accepted statuses for this identity. Public age is independent of last heard.
  const statuses = new Map([
    [samples[0].addr, {text:'Back Monday', source:'public', ageMinutes:5}],
    [samples[1].addr, {text:'On a hike 🏔️', source:'private'}],
    ['9e3779b140828d75c3ee2d17a15664a7', {text:'On the trail until sunset. Back this evening.', source:'private'}]
  ]);
  /** Resolve the note by destination on each render, including in an open peer sheet. */
  function personal(person) {
    if (person.blocked || person.statusRevoked) return null;
    const note = statuses.get(person.addr.toLowerCase());
    if (!note || !['private','public'].includes(note.source)) return null;
    if (note.source === 'public' && !(note.ageMinutes >= 0 && note.ageMinutes < 1440)) return null;
    const text = note.text.replace(/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g,' ').trim();
    if (!text || new TextEncoder().encode(text).length > 50) return null;
    return {text, source:note.source, spoken:'Status, \u2068'+text+'\u2069'};
  }

  return Object.freeze({
    samples, create, label, short, last, personal,
    notice:'Names and photos aren’t verified. Check the address.',
    privacy:'Saved on this device. They won’t be notified.'
  });
})();

/* Search projections shared by Connection and individual server examples.
   The caller supplies only observations in the selected identity and server scope. */
window.PeerSearch = (() => {
  const unknown = 'ab9d3021f810ee5b69a1305a4322bcaf';
  const queries = {matches:'Nina', one:'Juniper', none:'Robin', address:unknown};

  /** Populate the long-list example with two namesakes and a locally renamed contact. */
  function create() {
    const people = ActivePeers.create();
    people[1].announcedName = 'Juniper';
    people.splice(1,0,{id:'twin',name:'Nina Vale',addr:'6142a34ab5463543a1967b015bf4da1f',heard:8,saved:false,blocked:false});
    const names = ['Léa Tran','Alex West','Ana López','André Silva','Rosa Kim','Sam Rivera',
      'Milo Grant','佐藤 結衣','Ravi Patel','Drew Singh','Sofia Costa','Theo Park','Jules Roy',
      'Remy Shaw','Noor Ali','Lara Müller','Cora Green','Ben Rossi','Pia Falk','Blair Fox',
      'Avery Ng','Eli Turner','Imani Reed','Charlie Gray','伊藤 蓮','Zoe James','Rory Hill',
      'Gabriel Cruz','Marta Kowalska'];
    names.forEach((name,i) => {
      const prefix = Math.imul(i+1, 0x9e3779b1) >>> 0;
      const addr = prefix.toString(16).padStart(8,'0')+'40828d75c3ee2d17'+((prefix ^ 0x3f611d16) >>> 0).toString(16).padStart(8,'0');
      people.push({id:'recent'+i,name,addr,heard:Math.min(29,i+1),saved:i%7===0,blocked:false});
    });
    return people.sort((a,b) => a.heard-b.heard);
  }

  /** Robin is in local history, outside every recent sample. */
  const earlier = () => ({id:'earlier',name:'Robin Ellis',addr:'b7cfd021af663f6472b2036174b87b2a',heard:65,saved:false,blocked:false});
  const query = state => queries[state] || '';
  const hex = text => text.replace(/\s+/g,'').toLowerCase();
  const fold = text => (text || '').trim().normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().replace(/\s+/g,' ');
  const complete = text => /^[a-f0-9]{32}$/.test(hex(text)) ? hex(text) : '';

  /** A repeated address gets the freshest observation, preserving the caller's row order. */
  function scope(rows) {
    const recent = new Map();
    for (const p of rows) {
      if (!(p.heard >= 0 && p.heard <= 30)) continue;
      const key = hex(p.addr);
      const old = recent.get(key);
      if (!old || p.heard < old.heard) recent.set(key,p);
    }
    return [...recent.values()];
  }

  /** Match both names and the whole address, including parts hidden by the ellipsis. */
  function match(rows,text) {
    const name = fold(text), address = hex(text);
    if (!name) return rows;
    return rows.filter(p => fold(p.name).includes(name) || fold(p.announcedName).includes(name) ||
      hex(p.addr).includes(address));
  }

  /** Explain an alias match only when the displayed name and address cannot explain it. */
  function matchedAlias(p,text) {
    if (!p.saved || !p.announcedName || !text.trim()) return '';
    return !match([{...p,announcedName:''}],text).length ? p.announcedName : '';
  }

  /** Resolve duplicate names in the unfiltered list, even for one address match. */
  const ambiguous = (rows,p) => !p.name.trim() || rows.some(other =>
    hex(other.addr) !== hex(p.addr) && fold(other.name) === fold(p.name));
  const filter = (rows,text) => match(scope(rows),text);
  const heading = (shown,total,text) => 'Active peers · '+(text.trim() ? shown+' of ' : '')+total;
  const count = (shown,total) => total === 0 ? 'No active peers.' :
    (shown === 0 ? 'No matches' : shown === 1 ? '1 match' : shown+' matches')+
    ' among '+total+(total === 1 ? ' active peer.' : ' active peers.');

  /** Use a separate polite status for each mounted list. Live observations stay silent. */
  const timers = new WeakMap();
  function announce(region,shown,total) {
    if (!region) return;
    clearTimeout(timers.get(region));
    region.textContent = '';
    timers.set(region,setTimeout(() => {
      if (region.isConnected) region.textContent = count(shown,total);
      timers.delete(region);
    },400));
  }

  return Object.freeze({create,earlier,query,complete,scope,match,filter,matchedAlias,ambiguous,heading,count,announce});
})();
