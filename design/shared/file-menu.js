/* Message actions on received files. The same menu is used at both ends of the AX5 example. */
const fileMenu=(()=>{
 const board=['mvp-file-menu-access','Message menu at maximum text',[
  ['maLargeFileMenu','First actions','Let each action wrap at its actual width. Keep the reaction bar and the shortened preview in place. Scroll just the actions when their measured height exceeds the remaining safe area.','Dynamic Type|Use a minimum row height of 46 pt and 8 pt of vertical padding on each side of the label. Never cap the height or shrink text.','maLargeFileMenuEnd,maFileSingle,maFileMany'],
  ['maLargeFileMenuEnd','Last actions','The same menu is scrolled to its last two commands. Message info and Report message each have their own divider, symbol and full tap target.','Focus|Scroll the focused action into view. Dismiss back to the same message. Offer the same actions to VoiceOver without a long press.','maLargeFileMenu,maFileListMissing,maLargeFile']
 ]];
 const isSample=frame=>board[2].some(([id])=>id===frame);
 /** Keep both exported positions on the same incoming message. */
 function prepare(v,add){
  add('received',['map']);
  v.item='map';v.modal='actions';return v;
 }
 /** A named audio file still uses the dedicated playback preview. */
 function supports(m){
  return m?.state==='received'&&!m.removed&&m.items.length>0&&
   !m.items.includes('photo')&&!m.items.includes('voice')&&!afKey(m);
 }
 /** Reuse the live file commands and the existing reaction bar. The lifted copy is inert. */
 function render(v,m){
  const files=phoneFiles.keys(m),f=maItems[files[0]],many=files.length>1;
  const title=many?files.length+' files':f.name;
  const meta=many?maSize(files.reduce((n,k)=>n+maItems[k].bytes,0)):maSize(f.bytes);
  const ax=isSample(v.frame);
  const preview='<div class="ctx-preview" aria-hidden="true"><div class="fm-document">'+
   '<span class="ma-file">'+icon(many?'bkFolder':f.glyph)+'</span><bdi>'+h(title)+'</bdi></div>'+
   '<div class="ctx-meta">'+h(meta)+' · '+h(m.time)+'</div></div>';
  const commands=maAction('audioReply','Reply','replyArrow')+
   (maVisibleText(m)?maAction('copyCaption','Copy','copy'):'')+phoneFiles.shortcuts(m)+
   maAction('info','Message info','info')+maAction('fileReport','Report message','flag');
  return '<div class="ma-modal ctx-layer vn-menu fm-menu'+(ax?' fm-maximum':'')+'" role="dialog" aria-modal="true" aria-label="Message actions">'+
   '<div class="ctx-scrim" data-ma="close"></div><div class="ctx-stack in">'+rxBar(m.rx)+preview+
   '<div class="ctx-popup" role="group" aria-label="File and message actions"'+
   (v.frame==='maLargeFileMenuEnd'?' data-menu-end':'')+'>'+commands+'</div></div></div>';
 }
 /** Use the real scroll view for the second snapshot, including the full-board dialog. */
 function position(root){
  for(const list of root.querySelectorAll('[data-menu-end]'))list.scrollTop=list.scrollHeight;
 }
 return {board,isSample,prepare,supports,render,position};
})();
