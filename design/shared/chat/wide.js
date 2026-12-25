/* One sheet for the resizable iPad and Mac prototypes. */
window.ChatLibrarySheet = (() => {
  const app = document.getElementById('app');
  const platform = document.documentElement.dataset.device === 'pad' ? 'ipad' : 'mac';
  let sheet;

  function setCategory(category) {
    const url = new URL(location.href);
    if (category) url.searchParams.set('shared', category);
    else url.searchParams.delete('shared');
    try { history.replaceState(null, '', url.href); } catch {}
  }

  function close(restoreFocus = false) {
    if (!sheet) return;
    const { layer, host, cleanUp, inspector, origin } = sheet;
    sheet = null;
    cleanUp?.();
    layer.remove();
    host.inert = false;
    setCategory(null);
    if (restoreFocus) {
      // Catch up with delivery changes and theme choices made behind the sheet.
      const offset = inspector.scrollTop;
      M.state.screen = origin;
      M.render();
      const entry = app.querySelector('[data-shared-open]');
      if (entry) {
        entry.closest('aside').scrollTop = offset;
        entry.focus({ preventScroll: true });
      }
    }
  }

  function open(name, hasItems, initial = 'photos') {
    const entry = app.querySelector('[data-shared-open]');
    if (!entry || sheet || app.querySelector('.scrim')) return;
    const host = entry.closest('.mh-window, .mac-window');
    const layer = document.createElement('div');
    layer.className = 'scrim dim shared-scrim';
    const surface = document.createElement('section');
    surface.className = 'shared-surface';
    surface.setAttribute('role', 'dialog');
    surface.setAttribute('aria-modal', 'true');
    surface.setAttribute('aria-label', 'Shared in chat with ' + name);
    surface.tabIndex = -1;
    layer.append(surface);
    app.append(layer);
    host.inert = true;
    sheet = { layer, host, surface, inspector: entry.closest('aside'), origin:['sheet','contact-public'].includes(M.state.screen)?M.state.screen:'contact' };
    const onCategory = category => {
      if (hasItems && ['photos','videos','files','voice','links'].includes(category)) {
        M.state.screen = category==='videos'?'video-media':'shared-' + category;
        M.render();
        setCategory(null);
      } else setCategory(hasItems ? category : 'empty');
    };
    onCategory(initial);
    sheet.cleanUp = ChatLibrary.mount(surface, {
      platform, name, hasItems, initial, onCategory, onBack: () => close(true),
      onVideo: () => { close(); M.go('video-player'); }
    });
    if (!surface.contains(document.activeElement)) surface.focus({ preventScroll: true });
  }

  return {
    open, close,
    get active() { return Boolean(sheet); },
    back() { ChatLibrary.back(sheet.surface); }
  };
})();
