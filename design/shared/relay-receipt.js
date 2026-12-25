/* One receipt for an in-flight deposit. The native symbol is SF Symbols paperplane. */
(() => {
  const path = 'M20.9 2.3 2.8 9.5c-.9.4-.9 1.1.1 1.4l7.5 2.7 2.7 7.5c.3 1 1 1 1.4.1l7.2-18.1c.3-.8 0-1.1-.8-.8ZM10.4 13.6 21.3 2.7';
  window.relayPaperplane = () =>
    `<svg class="relay-paperplane" viewBox="0 0 24 24" width="12" height="12" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" style="width:1em;height:1em;min-width:12px;min-height:12px;vertical-align:-.13em"><path d="${path}"/></svg>`;

  // Keep the original time in the same slot. Only the visible status is spoken with it.
  window.relaySendingReceipt = time => {
    const clock = document.createElement('time');
    clock.textContent = time;
    return `<span class="relay-sending-receipt">${clock.outerHTML}<span aria-hidden="true"> · </span>${window.relayPaperplane()}&nbsp;Sending to relay…</span>`;
  };
})();
