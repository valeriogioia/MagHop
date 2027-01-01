/* Local demonstration only. Bluetooth connects to the RNode, LoRa carries messages. */
window.ConnectionRadio=(()=>{
  const screens=Object.freeze(['connection-radio','radio-add','radio-down','radio-only']);
  // Nina Vale was heard on the RNode and on a TCP server in the combined examples.
  const peer='f781cb3e604792d88043e5cb3bbaea30';
  const profiles=Object.freeze({
    'Short Turbo':7, 'Short Fast':7, 'Short Slow':8, 'Medium Fast':9,
    'Medium Slow':10, 'Long Turbo':11, 'Long Fast':11, 'Long Moderate':11
  });
  // Match antenna.radiowaves.left.and.right. The row text identifies the transport.
  const antenna='<path d="M12 11v10M7.8 6.8a6 6 0 0 0 0 8.4M16.2 6.8a6 6 0 0 1 0 8.4M5 4a10 10 0 0 0 0 14M19 4a10 10 0 0 1 0 14"/><circle cx="12" cy="11" r="2.25" fill="currentColor" stroke="none"/>';
  const icon='<svg viewBox="0 0 24 24" width="21" height="21" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" aria-hidden="true">'+antenna+'</svg>';

  /** Return an independent radio draft, separate from the server list and its retry timers. */
  function create(screen){
    const status=screen==='radio-add'?'none':screen==='radio-down'?'disconnected':'ready';
    return {status,name:'RNode Alba',profile:'Medium Fast',sf:9,radioOnly:screen==='radio-only',dropped:screen==='radio-down'};
  }

  /** A user-initiated disconnect does not simulate the lost-link example. */
  function attempt(radio,detail=false){
    if(radio?.status!=='connecting')return '';
    if(detail)return radio.dropped?'Reconnecting to radio…':'Connecting to radio…';
    return radio.dropped?'Reconnecting':'Connecting';
  }

  /** Keep spoken and visible setup states in sync across window sizes. */
  function label(status){
    return {ready:'Connected',none:'Add radio',disconnected:'Disconnected',connecting:'Connecting'}[status];
  }

  /** Present the effective spreading factor without modifying the stored profile key. */
  function profileLabel(profile,sf){
    return profile+' · SF'+(profiles[profile]??sf);
  }

  return Object.freeze({screens,peer,profiles,antenna,icon,create,attempt,label,profileLabel});
})();
