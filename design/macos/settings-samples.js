// These controls operate only on the examples in the gallery.
(() => {
  /** Find one specimen by its native component name. */
  const section = name => document.querySelector('[data-component="' + name + '"]')
  const preview = section('SettingsPaneScroll')
  preview.addEventListener('change', event => {
    const mode = event.target.value
    const banner = preview.querySelector('.pref-banner')
    banner.querySelector('strong').textContent = mode === 'none' ? 'MagHop' : 'Alice'
    banner.querySelector('span span').textContent = mode === 'full' ? 'See you at six!' : 'New message'
  })

  const contact = section('SettingsContactScreen')
  /** Reflect the switch value and explain the previous relay choice. */
  function setSwitch(button, checked) {
    button.setAttribute('aria-checked', String(checked))
    if (contact.contains(button)) {
      contact.querySelector('#lab-previous').textContent = checked
        ? 'Old messages stay on this relay. Its operator can see these checks.'
        : 'Messages stay on the old relay. You may miss them if checks stop.'
    }
  }
  for (const toggle of document.querySelectorAll('.settings-lab [role=switch]')) {
    toggle.addEventListener('click', () => setSwitch(toggle, toggle.getAttribute('aria-checked') !== 'true'))
  }

  /** Announce temporary feedback within the active specimen. */
  function result(sample, message) {
    const stage = sample.querySelector('.settings-lab')
    let output = stage.querySelector('output')
    if (!output) {
      output = document.createElement('output')
      output.className = 'lab-toast'
      stage.append(output)
    }
    clearTimeout(output.timer)
    output.textContent = message
    output.timer = setTimeout(() => {output.textContent = ''}, 1800)
  }

  let previous = true
  /** Restore the last confirmed collection preference. */
  const cancel = () => {
    setSwitch(contact.querySelector('[role=switch]'), previous)
    result(contact, 'No changes made')
  }
  contact.querySelector('[data-cancel]').onclick = cancel
  contact.querySelector('[data-confirm]').onclick = () => {
    previous = contact.querySelector('[role=switch]').getAttribute('aria-checked') === 'true'
    result(contact, 'Automatic selected')
  }
  const action = section('ScreenActions')
  const form = action.querySelector('form')
  form.addEventListener('submit', event => {
    event.preventDefault()
    const field = form.elements.namedItem('label')
    field.defaultValue = field.value
    result(action, 'Name saved')
  })
  form.addEventListener('reset', () => result(action, 'Changes canceled'))
  form.addEventListener('keydown', event => {
    if (event.key === 'Escape' && !event.isComposing) form.reset()
  })

  // Illustrate the local-host hint and the two independent field errors.
  for (const sample of document.querySelectorAll('.settings-lab .net-fields')) {
    const host = sample.querySelector('input[name=host]')
    const port = sample.querySelector('input[name=port]')
    const local = sample.parentElement.querySelector('#lab-local')
    /** Keep the error linked to its field and avoid duplicate announcements. */
    function feedback(field, message) {
      field.setAttribute('aria-invalid', String(Boolean(message)))
      const note = document.getElementById(field.getAttribute('aria-describedby').split(' ')[0])
      if (note.textContent !== message) note.textContent = message
    }
    sample.addEventListener('input', () => {
      const address = host.value.trim().toLowerCase()
      const number = port.value.trim()
      const issue = !address ? 'Enter a host name or IP address.'
        : address.includes('://') ? 'Enter only the address, without http:// or similar.'
        : /\s/.test(address) ? 'A host can’t contain spaces.'
        : address.includes('/') ? 'Enter only the address, without a path.'
        : /^[^:]+:\d+$/.test(address) ? 'Put the port in the Port field.' : ''
      feedback(host, issue)
      feedback(port, /^\d+$/.test(number) && +number > 0 && +number <= 65535 ? '' : 'Enter a port from 1 to 65535.')
      if (local) {
        const lan = /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|169\.254\.|fe80:|f[cd][0-9a-f]{2}:)|\.local\.?$/.test(address)
        local.hidden = Boolean(issue) || !lan
      }
    })
  }

  const link = section('.dangerLink')
  const sheet = section('MacRemoveServerSheet')
  const dialog = document.querySelector('#lab-remove')
  const panel = sheet.querySelector('.lab-removal').cloneNode(true)
  panel.querySelector('h4').id = 'lab-remove-title'
  panel.querySelector('p').id = 'lab-remove-note'
  dialog.append(panel)
  link.querySelector('[data-remove-link]').onclick = () => {
    dialog.showModal()
    dialog.querySelector('[data-cancel]').focus()
  }
  /** Return to the initiating sample after a simulated removal or cancellation. */
  function respond(source, remove) {
    if (source === dialog) dialog.close()
    result(source === dialog ? link : sheet, remove ? 'Sample server removed' : 'Server kept')
  }
  for (const source of [sheet, dialog]) {
    source.querySelector('[data-cancel]').onclick = () => respond(source, false)
    source.querySelector('[data-confirm]').onclick = () => respond(source, true)
    source.addEventListener('keydown', event => {
      if (event.key === 'Enter' && event.target.matches('[data-confirm]')) event.preventDefault()
      if (event.key === 'Escape') {
        event.preventDefault()
        respond(source, false)
      }
    })
  }
  contact.addEventListener('keydown', event => {
    if (event.key === 'Escape') cancel()
  })
})()
