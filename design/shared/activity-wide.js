/** iPad and Mac share one offline simulation. The initial board shows three matches waiting. */
class WideActivityReader extends ActivityReader {
  constructor(events, matches, examples) {
    super(events, matches);
    this.examples = [examples[3], examples[1], examples[0]];
    this.sequence = 0;
  }

  /** Simulate a burst or a later arrival without changing the source fixtures. */
  sample() {
    const row = this.examples[this.sequence % this.examples.length].slice();
    const clock = Date.parse('2026-12-18T09:42:11Z') + (++this.sequence * 15000);
    row[0] = new Date(clock).toISOString().slice(11, 19);
    return row;
  }

  /** The button is outside the scrolling area and never resizes it. */
  jump() {
    const count = this.pending.length;
    return count ? '<button type="button" class="net-btn" data-act="net:latest" aria-label="'+this.label+'">'+
      '<svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20V4m-7 7 7-7 7 7"/></svg>'+
      '<span>New events · '+count+'</span></button>' : '';
  }

  /** Replace the list only on explicit refresh, empty results or retention changes. */
  table(logTable) {
    if (!this.sequence) {
      for (let i=0; i<3; i++) this.events.unshift(this.sample());
      this.refresh(3);
    }
    queueMicrotask(() => this.watch(logTable));
    return '<div class="net-feed"><div class="net-events" role="group" aria-label="Activity, newest first" aria-live="off">'+
      logTable()+'</div><div class="net-jump-slot">'+this.jump()+'</div></div>';
  }

  /** Stop the sample clock when this pane closes or is replaced. */
  watch(logTable) {
    clearInterval(this.clock);
    const list = document.querySelector('.net-events');
    if (!list) return;
    const slot = list.nextElementSibling;
    const update = changed => {
      if (changed) list.innerHTML = logTable();
      this.updateButton(slot, () => this.jump());
    };
    list.onscroll = () => { if (this.release(list)) update(true); };
    this.clock = setInterval(() => {
      if (!list.isConnected) { clearInterval(this.clock); return; }
      if (document.hidden || document.querySelector('dialog[open]')) return;
      const first = !this.events.length;
      update(this.receive(this.sample(), list));
      if (first) list.closest('.net-window').querySelectorAll('[data-act="net:clear"],[data-act="net:copy"],[data-act="net:share"]').forEach(button => button.disabled = false);
    }, 15000);
  }
}
