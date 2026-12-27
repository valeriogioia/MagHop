/* Shared prototype copy. This switch changes the preview only. */
window.MediaPrivacy = {
  enabled: false,
  section: 'Photos and videos',
  label: 'Remove metadata',
  note(mobile) {
    return 'Removes the date, location and camera details from photos and videos you send. When off, recipients can see these details.' +
      (mobile ? ' Photos and videos added from Files keep their original details.' : '');
  },
  draft(enabled, fromFiles=false) {
    if (fromFiles) return 'Added from Files. This video keeps its original metadata.';
    return enabled ? 'Date, location and camera details will be removed.' :
      'This video keeps its metadata, including date and location.';
  },
  trim(enabled) {
    return enabled ? 'The trimmed copy won’t include the date, location or camera details. Your original stays unchanged.' :
      'The trimmed copy keeps its metadata. Your original stays unchanged.';
  },
  error(name) {
    return 'The details could not be removed from “'+name+'”. Remove it or choose another video.';
  }
};
