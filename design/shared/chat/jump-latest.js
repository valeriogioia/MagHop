/* Shared transcript shortcut for iPad, Mac and the folding phone. */
window.JumpLatest = (() => {
  const title='Jump to latest message';
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');

  /** Each visible part of a conversation contributes its remaining scroll distance. */
  function bind({host,scroller,composer,send,desktop=false,target,minTop,place}) {
    const panes=[scroller].flat().filter(Boolean);
    if(!host||!composer||!panes.length)return null;
    const controller=new AbortController(),{signal}=controller;
    const button=document.createElement('button');
    button.type='button';
    button.className=desktop?'jump-latest desktop':'jump-latest';
    button.hidden=true;
    button.setAttribute('aria-label',title);
    if(desktop)button.title=title;
    button.innerHTML='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m4 8.5 8 8 8-8"/></svg>';
    host.append(button);
    let frame=0,visible=false;
    const end=pane=>Math.max(0,pane.scrollHeight-pane.clientHeight);
    const distance=()=>panes.reduce((sum,pane)=>sum+(pane.clientHeight?Math.max(0,end(pane)-pane.scrollTop):0),0);

    /** Use the real Send control and composer, including trays, quotes and keyboard insets. */
    function refresh(){
      const gap=distance();
      if(!frame)visible=visible?gap>44:gap>=88;
      if(!visible||!host.offsetWidth||!host.offsetHeight){button.hidden=true;return}
      // Seated Duo measures its hinge-safe pane before the 3D preview transform.
      if(place){button.hidden=false;place(button);return}
      const parent=host.getBoundingClientRect(),dock=composer.getBoundingClientRect();
      const scaleX=parent.width/host.offsetWidth,scaleY=parent.height/host.offsetHeight;
      if(!scaleX||!scaleY){button.hidden=true;return}
      const anchor=send?.getBoundingClientRect();
      const size=desktop?32:44;
      const center=anchor?.width?anchor.left+anchor.width/2:dock.right-(size/2+16)*scaleX;
      const left=(center-parent.left)/scaleX-host.clientLeft-size/2;
      const top=(dock.top-parent.top)/scaleY-host.clientTop-size-8;
      button.hidden=!dock.width||top<0||dock.top-(size+8)*scaleY<(minTop?.()??parent.top);
      button.style.top=top+'px';
      button.style.left=Math.max(0,Math.min(host.clientWidth-size,left))+'px';
    }

    /** Cancel only the programmatic travel. Native scrolling continues under the pointer. */
    function stop(){
      if(!frame)return;
      cancelAnimationFrame(frame);
      frame=0;
      refresh();
    }
    /** Align the last edge of every pane in one interruptible, distance-independent motion. */
    function jump(){
      if(frame)return;
      const started=performance.now(),positions=panes.map(pane=>pane.scrollTop);
      function tick(now){
        if(!host.isConnected)return;
        const t=reduced.matches?1:Math.max(0,Math.min(1,(now-started)/280));
        panes.forEach((pane,i)=>{
          const finish=end(pane);
          pane.scrollTop=finish-(finish-positions[i])*(1-t)**3;
        });
        if(t<1){frame=requestAnimationFrame(tick);return}
        frame=0;
        refresh();
        if(composer.contains(document.activeElement))return;
        const last=target?.()||panes.at(-1).lastElementChild;
        if(last){
          if(!last.hasAttribute('tabindex'))last.tabIndex=-1;
          last.focus({preventScroll:true});
        }
      }
      tick(started);
    }
    button.addEventListener('pointerdown',e=>{
      if(composer.contains(document.activeElement))e.preventDefault();
    },{signal});
    button.addEventListener('click',jump,{signal});
    const observer=new ResizeObserver(refresh);
    for(const node of [host,composer,send,...panes])if(node)observer.observe(node);
    for(const pane of panes)pane.addEventListener('scroll',refresh,{passive:true,signal});
    for(const event of ['pointerdown','touchstart','wheel','keydown']){
      document.addEventListener(event,stop,{passive:true,capture:true,signal});
    }
    refresh();
    return {button,refresh,jump,dispose(){
      controller.abort();
      observer.disconnect();
      cancelAnimationFrame(frame);
      button.remove();
    }};
  }

  /** The wide references use the same structure with platform-specific class prefixes. */
  function wide({desktop=false}={}){
    const prefix=desktop?'mac':'mh';
    const host=document.querySelector('.'+prefix+'-thread');
    if(!host)return null;
    const scroller=host.querySelector('.'+prefix+'-log');
    const composer=host.querySelector('.'+prefix+'-compose');
    return bind({host,scroller,composer,desktop,send:composer?.querySelector('.go'),
      target:()=>scroller.querySelector('.msg:last-of-type')});
  }

  /** Earlier exchanges lead into the existing morning hike without changing delivery states. */
  function history(){
    return [
      ['Morning! Still up for the lake?', '07:02',true],
      ['Absolutely. I’m packing now.', '07:03'],
      ['The north trail is clear today.', '07:05',true],
      ['Good to know. Is the old bridge open?', '07:07'],
      ['Yes, take the left fork just after it.', '07:08',true],
      ['Is that the one by the mill?', '07:11'],
      ['That’s it. There’s a blue arrow on the oak.', '07:12',true],
      ['Got it. I’ll save the map before I leave.', '07:14'],
      ['Can you see the cabin from the path?', '07:20'],
      ['Just the roof. You’ll see the dock first.', '07:21',true],
      ['I’ll look for it.', '07:23'],
      ['It gets windy on the ridge.', '07:27',true],
      ['I’ve got my jacket and an extra layer.', '07:29'],
      ['I’ll be by the red canoe this afternoon.', '07:32',true],
      ['Perfect. I’m heading to the station.', '07:39'],
      ['Safe travels!', '07:41',true],
      ['Thanks. I’ll send a photo from the top.', '07:42'],
      ['The light should be beautiful by then.', '07:43',true]
    ].map(([text,time,mine])=>({text,time,delivery:mine?'Delivered':'',type:'text'}));
  }
  return {bind,wide,history};
})();
