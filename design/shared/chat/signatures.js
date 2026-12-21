/* An unavailable check and a failed check carry different meanings on every platform. */
window.MessageSignatures = Object.freeze({
  unchecked: {
    title: 'Not verified yet',
    value: 'Not verified yet',
    detail: 'Waiting for sender identity',
    help: 'MagHop can check the signature if the sender announces their identity within 7 days of arrival.'
  },
  unverified: {
    title: 'Couldn’t verify message',
    value: 'Couldn’t verify',
    detail: 'MagHop lacks the data to check who sent this.',
    help: 'Older versions didn’t save the data needed to verify the sender. For new messages, MagHop keeps it for up to 7 days.'
  }
});
