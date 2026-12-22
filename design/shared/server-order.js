/* One gesture for Connection and Servers. No networking or changes to connection priority. */
(() => {
  let drag, menu, swallow, introduced=false, practiced=false;
  const selector='button[data-server-index]';
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const list=root=>[...root.querySelectorAll(selector)];
  const label=row=>row.querySelector('strong').textContent;
  const enabled=row=>row&&list(row.parentElement).length>1;
  const clamp=(n,lo,hi)=>Math.min(Math.max(n,lo),hi);

  /** Move using the model's original indices, even when some routes are hidden. */
  function commit(row,target) {
    const {parentElement:root}=row,rows=list(root);
    const from=Number(row.dataset.serverIndex),to=Number(target.dataset.serverIndex);
    const position=rows.indexOf(target);
    if(from===to)return;
    practiced=true;
    const container=root.closest('.mv-body,.net-body'),offset=container.scrollTop;
    const query=root.closest('.mv-body')?'#mock .mv-body':'.net-window .net-body';
    root.dispatchEvent(new CustomEvent('server-move',{bubbles:true,detail:{from,to}}));
    const updated=document.querySelector(query);
    if(!updated)return;
    const moved=list(updated)[position];
    if(!moved)return;
    updated.scrollTop=offset;
    moved.focus({preventScroll:true});
    moved.scrollIntoView({block:'nearest'});
    moved.classList.add('sort-land');
    const status=updated.querySelector('.sort-live');
    if(status)status.textContent=label(moved)+', '+(position+1)+' of '+rows.length;
  }

  /** Clear all transient cues on drop, cancellation or loss of the active view. */
  function finish(save){
    if(!drag)return;
    const {row,root,active,frame,timer,rows,to}=drag;
    drag=null;
    clearTimeout(timer);
    cancelAnimationFrame(frame);
    row.classList.remove('sort-press','sort-lift');
    root.classList.remove('sort-active');
    root.style.removeProperty('--drop-y');
    rows.forEach(el=>el.style.removeProperty('--shift'));
    if(!active)return;
    // A long press must never also open the server detail.
    swallow=root;
    setTimeout(()=>{if(swallow===root)swallow=null},550);
    if(!root.isConnected)return;
    if(save&&row!==rows[to])commit(row,rows[to]);
    else row.classList.add('sort-land');
  }

  /** Use untransformed row centers for stable hit testing in the scaled previews. */
  function move(){
    const d=drag;
    if(!d?.active)return;
    const {root,scroll,rows,row,y,from}=d;
    if(!root.isConnected){finish(false);return}
    const limits=scroll.getBoundingClientRect();
    if(y<limits.top+28)scroll.scrollTop-=6;
    if(y>limits.bottom-28)scroll.scrollTop+=6;
    const rect=root.getBoundingClientRect(),scale=rect.height/root.offsetHeight;
    const offset=(y-d.start+ d.top-rect.top)/scale;
    const delta=clamp(offset,rows[0].offsetTop-row.offsetTop,rows.at(-1).offsetTop+rows.at(-1).offsetHeight-row.offsetTop-row.offsetHeight);
    // A neighbor gives way once the leading edge crosses its midpoint.
    // Using two centers would require dragging past the last full row.
    const top=row.offsetTop+delta,bottom=top+row.offsetHeight;
    let to=from;
    rows.forEach((el,k)=>{
      const mid=el.offsetTop+el.offsetHeight/2;
      if(k<from&&top<mid)to=Math.min(to,k);
      if(k>from&&bottom>mid)to=Math.max(to,k);
    });
    const slot=rows[to].offsetTop+(to>from?rows[to].offsetHeight-row.offsetHeight:0);
    row.style.setProperty('--shift',(reduced.matches?slot-row.offsetTop:delta)+'px');
    if(d.to!==to){
      d.to=to;
      rows.forEach((el,k)=>{
        if(k===from)return;
        const shift=k>=to&&k<from?row.offsetHeight:k>from&&k<=to?-row.offsetHeight:0;
        el.style.setProperty('--shift',shift+'px');
      });
      root.style.setProperty('--drop-y',slot+'px');
    }
    d.frame=requestAnimationFrame(move);
  }

  /** Keep quick taps and scrolling native until the 350 ms hold completes. */
  function begin(e){
    const row=e.target.closest(selector);
    if(!enabled(row)||!e.isPrimary||e.button!==0||drag)return;
    const root=row.parentElement,rows=list(root);
    root.classList.remove('sort-demo','sort-hint');
    row.classList.remove('sort-land');
    row.classList.add('sort-press');
    drag={root,row,rows,id:e.pointerId,x:e.clientX,y:e.clientY,start:e.clientY,
      from:rows.indexOf(row),scroll:root.closest('.net-body,.mv-body')};
    drag.timer=setTimeout(()=>{
      if(!root.isConnected){finish(false);return}
      drag.active=true;
      drag.top=root.getBoundingClientRect().top;
      root.classList.add('sort-active');
      row.classList.remove('sort-press');
      row.classList.add('sort-lift');
      try{row.setPointerCapture(e.pointerId)}catch{finish(false);return}
      move();
    },350);
  }
  document.addEventListener('pointerdown',e=>{
    if(menu&&!menu.contains(e.target))closeMenu();
    swallow=null;begin(e);
  },true);
  document.addEventListener('pointermove',e=>{
    if(!drag||e.pointerId!==drag.id)return;
    if(!drag.active&&Math.hypot(e.clientX-drag.x,e.clientY-drag.start)>8){finish(false);return}
    drag.y=e.clientY;
  },true);
  document.addEventListener('touchmove',e=>{if(drag?.active&&e.cancelable)e.preventDefault()},{passive:false});
  document.addEventListener('pointerup',e=>{
    if(drag?.id!==e.pointerId)return;
    if(drag.active){
      drag.y=e.clientY;
      cancelAnimationFrame(drag.frame);
      move();
    }
    finish(true);
  },true);
  document.addEventListener('pointercancel',e=>{if(drag?.id===e.pointerId)finish(false)},true);
  window.addEventListener('blur',()=>finish(false));
  document.addEventListener('click',e=>{
    if(swallow&&swallow.contains(e.target)){e.stopImmediatePropagation();e.preventDefault();swallow=null}
  },true);

  /** Offer explicit movement without dragging for secondary click and keyboard users. */
  function closeMenu(){menu?.remove();menu=null}
  /** Place the move controls immediately after the selected row. */
  function choices(row){
    closeMenu();
    const root=row.parentElement,rows=list(root),index=rows.indexOf(row);
    root.classList.remove('sort-demo','sort-hint');
    menu=document.createElement('div');
    menu.className='server-moves';
    menu.setAttribute('role','group');
    menu.setAttribute('aria-label','Move '+label(row));
    for(const delta of [-1,1]){
      const target=rows[index+delta],button=document.createElement('button');
      button.type='button';
      button.textContent=delta<0?'Move up':'Move down';
      button.disabled=!target;
      button.onclick=()=>{closeMenu();commit(row,target)};
      menu.append(button);
    }
    row.after(menu);
    menu.querySelector(':enabled').focus();
  }
  document.addEventListener('contextmenu',e=>{
    const row=e.target.closest(selector);
    if(!enabled(row))return;
    e.preventDefault();
    if(e.pointerType!=='touch'&&!drag)choices(row);
  },true);
  window.addEventListener('keydown',e=>{
    if(e.key==='Escape'&&(menu||drag)){
      e.preventDefault();e.stopPropagation();
      menu?.previousElementSibling.focus();
      closeMenu();finish(false);return;
    }
    const row=e.target.closest?.(selector);
    if(!enabled(row))return;
    if(e.key==='ContextMenu'||(e.shiftKey&&e.key==='F10')){
      e.preventDefault();e.stopPropagation();choices(row);return;
    }
    if(!e.altKey||!['ArrowUp','ArrowDown'].includes(e.key))return;
    e.preventDefault();e.stopPropagation();closeMenu();
    const rows=list(row.parentElement),target=rows[rows.indexOf(row)+(e.key==='ArrowDown'?1:-1)];
    if(target)commit(row,target);
  },true);
  // Only a completed lift counts. Navigating away or interrupting it allows a replay.
  document.addEventListener('animationend',e=>{
    if(e.animationName!=='sort-invite'||!e.target.matches(selector))return;
    const root=e.target.parentElement;
    if(!root.classList.contains('sort-hint'))return;
    introduced=true;
    root.classList.remove('sort-hint');
  });
  reduced.addEventListener('change',()=>{
    if(reduced.matches)document.querySelectorAll('.sort-hint').forEach(root=>root.classList.remove('sort-hint'));
  });
  /** Teach the gesture once. A dedicated board also rehearses the full move. */
  function hint(container){
    const row=container.querySelector(selector);
    if(!enabled(row))return;
    const root=row.parentElement;
    if(root.classList.contains('sort-demo')){
      if(practiced)root.classList.remove('sort-demo');
      return;
    }
    if(introduced||practiced||reduced.matches)return;
    root.classList.add('sort-hint');
  }
  window.ServerOrder={
    hint,
    attrs:k=>'data-server-index="'+k+'" aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown" aria-description="Hold and drag to reorder, or press Option and an arrow key to move up or down."',
    live:'<span role="status" aria-atomic="true" class="sort-live"></span>'
  };
})();
