/** Keep the displayed rows independent of the retained log and its arriving events. */
class ActivityReader {
  constructor(events, matches, waiting = 0) {
    this.events = events;
    this.matches = matches;
    this.refresh(waiting);
  }

  /** A new search or an explicit jump starts a new reading. */
  refresh(waiting = 0) {
    const matches = this.events.filter(this.matches);
    this.pending = matches.slice(0, waiting);
    this.rows = matches.slice(waiting);
    this.expired = new Set();
  }

  /** A matching event can only enter a populated list through the button. */
  receive(event, list, tooOld = () => false) {
    this.events.unshift(event);
    if (this.matches(event)) this.pending.push(event);
    while (this.events.length > 5000 || (this.events.length && tooOld(this.events.at(-1)))) {
      const oldest = this.events.pop();
      if (this.rows.includes(oldest)) this.expired.add(oldest);
      else this.pending = this.pending.filter(row => row !== oldest);
    }
    const changed = this.release(list);
    if (!this.rows.length && this.pending.length) {
      this.refresh();
      return true;
    }
    return changed;
  }

  /** Keep expired rows readable at the end, but never include them in an export. */
  release(list) {
    if (!this.expired.size || (list.scrollTop > 0 && list.scrollTop + list.clientHeight >= list.scrollHeight - 1)) return false;
    this.rows = this.rows.filter(row => !this.expired.has(row));
    this.expired.clear();
    if (!this.rows.length && this.pending.length) this.refresh();
    return true;
  }

  /** Preserve keyboard focus when only the count changes. */
  updateButton(slot, markup) {
    const count = this.pending.length;
    const button = slot.firstElementChild;
    if (!count || !button) {
      slot.innerHTML = count ? markup() : '';
      return;
    }
    const label = 'New events · ' + count;
    if (button.querySelector('span').textContent === label) return;
    button.querySelector('span').textContent = label;
    button.setAttribute('aria-label', this.label);
  }

  get label() {
    const count = this.pending.length;
    return count + (count === 1 ? ' new event' : ' new events') + ', show latest';
  }
}
