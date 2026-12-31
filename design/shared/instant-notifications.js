/* MH-001. Local design examples for iPhone, iPad and Duo. */
window.InstantNotifications = (() => {
  const notice = 'For faster alerts, MagHop’s server links your address to this device and sees when messages arrive and how large they are. It can’t read your messages.';
  const unlink = 'We’ll also remove the link between this address and this device.';
  const copy = Object.freeze({
    title: 'Instant notifications',
    noticeTitle: 'Get messages sooner',
    notice,
    note: notice,
    next: 'Continue',
    link: 'What our server sees',
    policy: 'Privacy policy',
    url: 'https://maghop.app/privacy/',
    sections: [
      { title: 'MagHop’s server', paragraphs: [
        'Our server links your MagHop address to a code from Apple that identifies MagHop on this device. It sees when a message arrives for you and how large it is. It can’t read your text or open your photos, videos, voice notes or files.',
        'The sender’s app tells our server which updates don’t need a “New message” alert. The server can’t tell who sent an update or whether it’s a receipt, reaction, profile photo or status update.'
      ] },
      { title: 'Apple', paragraphs: ['Apple sees when MagHop sends an alert to this device. We send only “New message”. Apple sees neither the sender nor the message.'] },
      { title: 'Which messages arrive sooner?', paragraphs: ['Only messages that reach MagHop’s server. Alerts for other messages may arrive later.'] },
      { title: 'If you turn this off', paragraphs: ['Our server removes the link between your address and this device. Messages may arrive later. Everything else still works.'] }
    ],
    off: 'Our server removes the link between your address and this device. Messages may arrive later.',
    denied: 'Notifications are off in Settings.',
    pending: 'Not active yet. MagHop will try again.',
    removing: 'We’ll remove the link between your address and this device when you’re back online.',
    other: 'Works for messages that pass through MagHop’s server.',
    add: 'Add MagHop server',
    delete: unlink,
    replace: unlink,
    eraseWarning: 'This permanently removes the identity, chats, contacts and pending messages from this device. Without a backup or private key, the identity is lost. This can’t be undone.',
    alertTitle: 'MagHop',
    alertBody: 'New message'
  });

  /** Keep the local choice separate from system permission and server availability. */
  function create(key = 'on') {
    return {
      enabled: !['off', 'removing'].includes(key),
      permission: ['notice', 'ask'].includes(key) ? 'ask' : key === 'denied' ? 'denied' : 'granted',
      reviewed: !['notice', 'update'].includes(key),
      offline: ['pending', 'removing'].includes(key),
      other: key === 'other'
    };
  }

  /** Keep device-level choices. A fresh setup after deletion needs a new review. */
  function changeIdentity(state, replacing) {
    const next = create();
    next.enabled = state.enabled;
    next.permission = state.permission;
    next.reviewed = replacing && state.reviewed;
    return next;
  }

  /** A denied system permission preserves the previous choice. */
  function disabled(state) {
    return state.reviewed && state.permission === 'denied';
  }

  /** Use the same context for the visible note and the switch description. */
  function note(state) {
    if (!state.reviewed) return copy.notice;
    if (disabled(state)) return copy.denied;
    if (!state.enabled) return state.offline ? copy.removing : copy.off;
    if (state.offline) return copy.pending;
    return state.other ? copy.other : copy.note;
  }

  /** A request may have reached the server even when its reply is still pending. */
  function linked(state) {
    return state.reviewed && ((state.enabled && state.permission === 'granted') || state.offline);
  }

  /** Keep the existing warning and include the link only for an affected identity. */
  function erasure(linkedIdentity) {
    return copy.eraseWarning + (linkedIdentity ? ' ' + unlink : '');
  }

  /** Before Continue the selection stays a draft, even when toggled twice. */
  function toggle(state) {
    if (!disabled(state)) state.enabled = !state.enabled;
    return state.enabled;
  }

  /** Both choices lead to the system question if permission is still undecided. */
  function proceed(state) {
    state.reviewed = true;
    return state.permission === 'ask' ? 'prompt' : 'done';
  }

  /** Simulate the system decision without a real request or registration. */
  function authorize(state, allowed) {
    state.permission = allowed ? 'granted' : 'denied';
  }

  return Object.freeze({ copy, create, changeIdentity, disabled, note, linked, erasure, toggle, proceed, authorize });
})();
