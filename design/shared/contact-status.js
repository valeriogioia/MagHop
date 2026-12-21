/* Personal status in the iPad and Mac design references. The samples represent
   accepted, unexpired notes for one local identity. Resolve by destination. */
window.ContactStatus = (() => {
  const publicExample = 'b8d5c660c870a602d49651f68540c62b';
  const notes = new Map([
    ['ee1475a82264881531d6b3ecfe264670', {text:'On a hike 🏔️'}],
    ['755fdabc7a4c21defceecdf3acbb63a8', {text:'At the lake 🎣'}],
    ['95e368c2b85653cf7eb787bf8cddf00e', {text:'أراكم غدًا 🌙'}],
    [publicExample, {text:'Back Monday', public:true}]
  ]);

  /** Keep the note isolated from the name, address and independent network activity. */
  function noteText(note) {
    return `<bdi dir="auto" class="contact-note">${M.esc(note.text)}</bdi>`;
  }

  /** Render the full bio first and keep source and reachability together below it. */
  function header(peer, activity, blocked) {
    if (blocked) return '<p>Blocked</p>';
    const note = notes.get(peer.address);
    if (!note) return `<p>${M.esc(activity)}</p>`;
    const source = note.public ? 'Public' : 'Shared privately';
    return `<div class="contact-bio"><span class="contact-spoken">Personal status. </span>${noteText(note)}</div>
      <p class="contact-meta"><span>${M.icon(note.public ? 'globe' : 'lock', 14)}${source}</span>
      <span class="contact-separator" aria-hidden="true">·</span><span>${M.esc(activity)}</span></p>`;
  }

  /** Keep a compact address in both pickers, even when two names match. */
  function candidate(peer, activity, blocked) {
    const note = !blocked && notes.get(peer.address);
    const address = peer.address.slice(0,4) + '…' + peer.address.slice(-4);
    const source = note?.public ? '<span class="contact-public">Public · </span>' : '';
    const status = note ? noteText(note) + (note.public ? '' : '<span class="contact-spoken">Shared privately. </span>') : '';
    return `<span class="item-copy contact-choice"><strong>${M.esc(peer.name)}</strong>${status}
      <small>${source}<bdi dir="ltr">${M.esc(address)}</bdi> · ${blocked ? 'Blocked' : M.esc(activity)}</small></span>`;
  }

  /** Blocking, expiry and revocation discard the note. Unblocking cannot restore it. */
  function remove(address) {
    notes.delete(address);
  }

  return {header, candidate, remove, publicExample};
})();
