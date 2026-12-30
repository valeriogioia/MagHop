/* iPad presentation for the shared Settings and Network examples. */
(function () {
  'use strict';
  const {prefs, network} = window;
  const {html, click, dismiss} = prefs;
  const done = '<button class="pad-done" data-act="close">Done</button>';
  const backupSwitch = '[data-act="prefs:includeChats"]';
  let includeChats = false; // Fresh install. Sample choices live only in this preview.

  function backupGroup(enabled) {
    return `<h3 class="pref-group-title">Backups</h3>
      <div class="pref-group">
        <button class="pref-row" role="switch" aria-checked="${enabled}" data-act="prefs:includeChats"
          aria-describedby="pad-backup-hint">
          <span>Include chats in device backups</span>
          <i class="pref-switch" aria-hidden="true" aria-checked="${enabled}"></i>
        </button>
        <button class="pref-row" data-act="screen:deviceBackups">
          <span>How backups work</span><span class="pref-end">${M.icon('chevron',14)}</span>
        </button>
      </div>
      <div class="pref-note" id="pad-backup-hint">${enabled ?
        'Anyone restoring a backup may read your chats. iCloud Backup is end-to-end encrypted only with Advanced Data Protection. Encrypt computer backups separately.' :
        'New backups won’t include chats.'}</div>`;
  }

  function backupHelp() {
    return `<div class="pad-help">
      <h3 class="pref-group-title">Device backups</h3>
      <p>Turn on “Include chats in device backups” to include messages, contacts, saved names, photos, files, voice notes, drafts and reactions in your next iCloud or computer backup.</p>
      <p>Anyone restoring a backup may read your chats. iCloud Backup is end-to-end encrypted only with Advanced Data Protection. Encrypt computer backups separately.</p>
      <h3 class="pref-group-title">What stays out</h3>
      <p>Your identity key, transcripts and their index, received profile photos, heard peers and activity log are always excluded.</p>
      <p>Turning chat backups off leaves earlier backups unchanged. A direct transfer between devices may work, but isn’t guaranteed.</p>
      <h3 class="pref-group-title">Identity backup</h3>
      <p>Save your identity key and blocked addresses in a separate encrypted file. You’ll need the password to restore it.</p>
      <button class="pref-btn pref-main" data-act="screen:backup">Back up identity</button>
    </div>`;
  }

  const confirmation = `<div class="pref-cover pad-confirm">
    <section class="pref-panel" role="alertdialog" aria-modal="true" aria-labelledby="pref-panel-title" aria-describedby="pad-warning">
      <h3 id="pref-panel-title">Keep chats out of backups?</h3>
      <div id="pad-warning">
        <p>Your next iCloud or computer backup won’t include chats, contacts or attachments. Nothing will be deleted from this device or earlier backups.</p>
        <p>Restoring that backup won’t bring your chats back. A direct transfer between devices may work, but isn’t guaranteed.</p>
      </div>
      <div class="pref-actions">
        <button class="pref-btn" data-act="prefs:keepIncluded">Cancel</button>
        <button class="pref-btn pref-main" data-act="prefs:keepExcluded">Keep out of backups</button>
      </div>
    </section>
  </div>`;

  prefs.html = function (page) {
    const overlay = PadAlerts.sheet(page);
    if (overlay) return overlay;
    if (page==='instant-erase') return html(page);
    if (page.startsWith('instant-')) page = 'notifications';
    const help = page === 'deviceBackups';
    const confirm = page === 'excludeChats';
    const source = help || confirm ? 'privacy' : page;
    const template = document.createElement('template');
    const markup = html(source);
    if (source === 'locked') return markup;

    template.innerHTML = markup;
    const sheet = template.content.querySelector('.pref-window');
    const heading = sheet.querySelector('.pref-heading');
    const body = sheet.querySelector('.pref-body');
    sheet.querySelector('.pref-caption').remove();
    sheet.querySelector('.pref-settings-title').insertAdjacentHTML('beforeend', done);
    heading.querySelector('.pref-x').outerHTML = done;
    if (PadAlerts.inSettings()) {
      PadAlerts.details(heading, body);
      return template.innerHTML;
    }
    if (help) {
      heading.querySelector('h2').textContent = 'How backups work';
      heading.insertAdjacentHTML('afterbegin',
        `<button data-act="screen:privacy" aria-label="Back to Privacy">${M.icon('back',20)}</button>`);
      body.innerHTML = backupHelp();
    } else if (source === 'privacy') {
      body.insertAdjacentHTML('beforeend', backupGroup(confirm || includeChats));
    }
    if (!heading.querySelector('[data-act^="screen:"]')) {
      heading.insertAdjacentHTML('afterbegin',
        `<button class="pad-back" data-act="prefs:root" aria-label="Back to Settings">${M.icon('back',20)}</button>`);
    }
    if (confirm) {
      sheet.querySelectorAll('.pref-content,.pref-side').forEach(el => el.setAttribute('inert',''));
      sheet.insertAdjacentHTML('beforeend', confirmation);
      queueMicrotask(() => document.querySelector('.pad-confirm button')?.focus({preventScroll:true}));
    }
    return template.innerHTML;
  };

  function updateBackup(value) {
    includeChats = value;
    M.go('privacy');
    const control = document.querySelector(backupSwitch);
    control?.focus({preventScroll:true});
    control?.scrollIntoView({block:'nearest'});
  }
  prefs.click = function(action, button) {
    if (action.startsWith('instant:')) return PadAlerts.click(action.slice(8));
    switch (action) {
      case 'root': {
        const sheet = button.closest('.pref-window');
        sheet.classList.add('pad-index');
        sheet.querySelector('nav [aria-current]')?.focus({preventScroll:true});
        return;
      }
      case 'includeChats': return includeChats ? M.go('excludeChats') : updateBackup(true);
      case 'keepIncluded': return updateBackup(true);
      case 'keepExcluded': return updateBackup(false);
      case 'system': return M.toast('Preview only · Settings → Notifications → MagHop');
      default: return click(action, button);
    }
  };
  prefs.dismiss = function() {
    if (PadAlerts.dismiss()) return true;
    if (!document.querySelector('.pad-confirm')) return dismiss();
    updateBackup(true);
    return true;
  };

})();
