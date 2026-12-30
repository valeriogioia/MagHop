/* Local demonstration only. Bluetooth connects to the RNode, LoRa carries messages. */
window.ConnectionRadio=(()=>{
  const screens=Object.freeze(['connection-radio','radio-add','radio-down','radio-only']);
  // Nina Vale was heard on the RNode and on a TCP server in the combined examples.
  const peer='f781cb3e604792d88043e5cb3bbaea30';
  const profiles=Object.freeze({
    'Short Turbo':7, 'Short Fast':7, 'Short Slow':8, 'Medium Fast':9,
    'Medium Slow':10, 'Long Turbo':11, 'Long Fast':11, 'Long Moderate':11
  });
  const icon='<svg viewBox="0 0 24 24" width="21" height="21" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5.5 6 18 17l-6 5V2l6 5L5.5 18"/></svg>';

  /** Return an independent radio draft, separate from the server list and its retry timers. */
  function create(screen){
    const status=screen==='radio-add'?'none':screen==='radio-down'?'disconnected':'ready';
    return {status,name:'RNode Alba',profile:'Medium Fast',sf:9,radioOnly:screen==='radio-only'};
  }

  /** Keep spoken and visible setup states in sync across window sizes. */
  function label(status){
    return {ready:'Connected',none:'Add radio',disconnected:'Disconnected',connecting:'Connecting'}[status];
  }

  /** Present the effective spreading factor without modifying the stored profile key. */
  function profileLabel(profile,sf){
    return profile+' · SF'+(profiles[profile]??sf);
  }

  return Object.freeze({screens,peer,profiles,icon,create,label,profileLabel});
})();
