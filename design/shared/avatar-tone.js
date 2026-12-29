/* Match MagHopTheme.avatarTone(for:dark:). Only the first destination byte chooses a color. */
window.AvatarTone=(()=>{
 // Stable sample IDs for older mock data without an address. Never use a display name as an ID.
 const samples=Object.freeze({
  self:0xbe,'alex-morgan':0xbe,maya:0xee,luca:0x75,eli:0x21,noor:0x95,sofia:0xb8,kai:0xb2,
  ava:0x59,ren:0xba,alex:0x45,ines:0x39,ada:0x4a,nina:0xf7
 });
 /** Resolve an address first. Use zero for an unknown sample, just like an empty destination. */
 function byte(address,id){
  const hex=String(address||'').trim();
  return /^[\da-f]{32}$/i.test(hex)?parseInt(hex.slice(0,2),16):Object.hasOwn(samples,id)?samples[id]:0;
 }
 /** Both indices stay valid across a live theme or appearance change. */
 function attrs(address,id){
  const first=byte(address,id);
  return 'data-avatar-pop="'+(first%3)+'" data-avatar-glass="'+(first%4)+'"';
 }
 return Object.freeze({attrs,byte});
})();
