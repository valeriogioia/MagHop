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

  return Object.freeze({
    samples, create, label, short, last,
    notice:'Names and photos aren’t verified. Check the address.',
    privacy:'Saved on this device. They won’t be notified.'
  });
})();
