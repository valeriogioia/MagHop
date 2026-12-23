(() => {
  const boards = [
    { id: 'chats', pose: 'Closed', title: 'Chats', size: [1398, 2034],
      note: 'Find a conversation without losing the connection status.' },
    { id: 'chat', pose: 'Closed', title: 'Thread', size: [1398, 2034],
      note: 'Read one conversation on the outer display. Back returns to the list.' },
    { id: 'open', pose: 'Open', title: 'Split view', size: [2853, 2007],
      note: 'Keep the list in view as you read and reply.' },
    { id: 'seated', pose: 'Seated', title: 'Typing', size: [2007, 2853],
      note: 'Continue the same draft with the keyboard on the lower half.' }
  ]
  const roles = [
    ['Canvas', 'canvas'], ['Text', 'ink'], ['Action', 'accent'], ['Selection', 'chosen'],
    ['Outgoing', 'sent'], ['Incoming', 'received'], ['Unread', 'unread'], ['Connected', 'ok']
  ]
  const phases = {
    idle: 'Connected',
    check: 'Connected, checking for messages...',
    receive: 'Connected, receiving 4 of 7'
  }
  const $ = selector => document.querySelector(selector)
  const root = document.documentElement
  const params = new URLSearchParams(location.search)
  let current = boards.find(board => board.id === params.get('screen')) || boards[2]
  let theme = params.get('theme') === 'glass' ? 'glass' : 'pop'
  let scheme = params.get('scheme') === 'dark' ? 'dark' : 'light'
  const source = id => 'boards/' + theme + '-' + scheme + '/' + id + '.png'
  const query = () => '?' + new URLSearchParams({ screen: current.id, theme, scheme })

  function selectBoard() {
    const { id, pose, title, size, note } = current
    const name = pose + ' · ' + title
    const combination = theme === 'glass' ? 'Glass' : 'Pop'
    const label = name + ', ' + combination + (scheme === 'light' ? ' Light' : ' Dark')
    document.title = 'MagHop · iPhone Duo · ' + label
    document.querySelectorAll('.poses button').forEach(button => {
      button.setAttribute('aria-pressed', button.dataset.screen === id)
    })
    $('#name').textContent = name
    $('#summary').textContent = note
    $('#image').src = source(id)
    $('#image').alt = label
    $('#dimensions').textContent = size.map(n => n.toLocaleString('en-US')).join(' × ') + ' px'
    $('#full').href = $('#png').href = source(id)
    $('#full').setAttribute('aria-label', 'View full PNG of ' + label)
    $('[data-prototype]').href = '../MagHop-iPhone-Duo.html' + query()
    // Browser policies can prevent changing the query in a local file.
    if (location.search !== query()) {
      try { history.replaceState(null, '', query() + location.hash) } catch {}
    }
  }

  function applyAppearance() {
    root.dataset.theme = theme
    root.dataset.scheme = scheme
    document.querySelectorAll('.filters button').forEach(button => {
      const match = button.dataset.theme === theme || button.dataset.scheme === scheme
      button.setAttribute('aria-pressed', match)
    })
    document.querySelectorAll('.poses button').forEach(button => {
      button.querySelector('img').src = source(button.dataset.screen)
    })
    document.querySelectorAll('.example').forEach(link => {
      link.href = link.querySelector('img').src = source(link.dataset.pose)
    })
    const styles = getComputedStyle(root)
    $('.swatches').replaceChildren(...roles.map(([role, token]) => {
      const li = document.createElement('li')
      const sample = document.createElement('i')
      const value = document.createElement('code')
      value.textContent = styles.getPropertyValue('--' + token).trim()
      sample.style.backgroundColor = value.textContent
      li.append(sample, role, value)
      return li
    }))
    selectBoard()
  }

  boards.forEach(board => {
    const button = document.createElement('button')
    button.type = 'button'
    button.dataset.screen = board.id
    button.innerHTML = '<span class="thumb"><img alt=""></span><span><small></small><strong></strong></span>'
    button.querySelector('small').textContent = board.pose
    button.querySelector('strong').textContent = board.title
    button.addEventListener('click', () => {
      current = board
      selectBoard()
    })
    $('.poses').append(button)
  })
  document.querySelectorAll('.filters button').forEach(button => {
    button.addEventListener('click', () => {
      theme = button.dataset.theme || theme
      scheme = button.dataset.scheme || scheme
      applyAppearance()
    })
  })
  document.querySelectorAll('[data-phase]').forEach(button => {
    button.addEventListener('click', () => {
      document.querySelectorAll('[data-phase]').forEach(option => {
        option.setAttribute('aria-pressed', option === button)
      })
      $('#sync-label').textContent = phases[button.dataset.phase]
    })
  })
  applyAppearance()
})()
