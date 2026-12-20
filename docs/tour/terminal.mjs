// Only the preset ID goes into the URL. Drafts live in this page's memory.
async function mount({examples, lookup, commandFor, execute}) {
  const q = selector => document.querySelector(selector)
  const file = q('#file'), prompt = q('#cmd'), screen = q('#tty'), result = q('#result')
  const picker = q('#picker'), width = q('#width'), steps = q('#steps')
  const desktop = matchMedia('(min-width: 701px) and (pointer: fine)')
  const drafts = new Map()
  const key = e => e.pattern ? e.id : e.path
  const hash = e => '#demo-'+e.id
  const links = [...document.querySelectorAll('#choices a')]
  const title = document.title
  let term, current, transcript, reading = false
  function focus() {
    if (desktop.matches) prompt.focus({preventScroll:true})
  }

  function render() {
    const cols = Math.max(20, Math.floor(q('.screen').clientWidth / 10))
    const rows = transcript.replace(/\n$/, '').replaceAll('\t','        ').split('\n')
    const fits = term && !current.style &&
      rows.reduce((n,s) => n + Math.max(1, Math.ceil(s.length/cols)),0) <= 7
    screen.hidden = !fits
    result.classList.toggle('sr-only', Boolean(fits))
    result.classList.toggle('graphic', Boolean(current.style))
    if (result.textContent !== transcript) {
      result.textContent = transcript
      result.scrollTop = result.scrollLeft = 0
    }
    if (fits) {
      term.resize(cols, 7)
      term.write('\x1b[2J\x1b[H\x1b[?25l\x1b[33m$\x1b[0m ' +
        transcript.slice(2).replace(/\n$/, '').replaceAll('\n','\r\n'))
    }
  }

  function edit() {
    const input = file.value
    drafts.set(key(current),input)
    const count = input ? input.replace(/\n$/, '').split('\n').length : 0
    q('#numbers').textContent = Array.from({length:Math.min(count,25)}, (_,i) => i+1).join('\n')
    q('#total').textContent = current.pattern ? '' : count + (count === 1 ? ' line' : ' lines')
    q('#numbers').scrollTop = file.scrollTop
    q('#read').setAttribute('aria-pressed',reading)
    let cmd = current.tool
    try {
      cmd = commandFor(current,input)
      if (current.style === 'pattern') {
        const values = input.trim().split(/ +/)
        const [w,h] = current.id === 'rule30' ? values : values.reverse()
        width.value = w
        steps.value = h
      }
      const output = execute(current,input)
      transcript = reading ? '$ cat '+current.path+'\n'+input : '$ '+cmd+'\n'+output
    } catch (error) {
      transcript = '$ '+cmd+'\n'+error.message
    }
    render()
  }

  function select(example, move = false) {
    current = example
    reading = false
    const index = examples.indexOf(current)
    const total = examples.length
    picker.value = current.id
    q('#position').textContent = (index+1)+' / '+total
    q('#prev').href = hash(examples[(index+total-1)%total])
    q('#next').href = hash(examples[(index+1)%total])
    for (const link of links) {
      if (link.hash === hash(current)) link.setAttribute('aria-current','true')
      else link.removeAttribute('aria-current')
    }
    q('#hint').textContent = current.hint
    q('#source').href = q('.brand').href+'/blob/master/bin/'+current.tool
    q('#filename').textContent = current.pattern ? 'Arguments' : '~/'+current.path
    q('#read').hidden = Boolean(current.pattern)
    q('#sliders').hidden = current.style !== 'pattern'
    q('.editor').classList.toggle('pattern',current.style === 'pattern')
    file.maxLength = current.pattern ? 96 : 1000
    file.wrap = current.pattern ? 'soft' : 'off'
    file.value = drafts.get(key(current)) ?? current.seed
    file.scrollTop = file.scrollLeft = 0
    prompt.value = ''
    document.title = current.tool+' · '+title
    edit()
    if (move) {
      const box = q('#playground').getBoundingClientRect()
      if (box.top < 0 || box.bottom > innerHeight) q('#playground').scrollIntoView()
      focus()
    }
  }
  function route() {
    if (location.hash && !location.hash.startsWith('#demo-')) return
    select(examples.find(e => hash(e) === location.hash) || examples[0], Boolean(location.hash))
  }
  function navigate(example) {
    if (location.hash === hash(example)) select(example,true)
    else location.hash = hash(example)
  }

  for (const [name,items] of Map.groupBy(examples, e => e.category)) {
    const group = document.createElement('optgroup')
    group.label = name
    for (const e of items) group.append(new Option(e.tool+'  ·  '+e.label,e.id))
    picker.append(group)
  }
  picker.onchange = () => navigate(examples.find(e => e.id === picker.value))
  addEventListener('hashchange',route)
  for (const a of document.querySelectorAll('a[href^="#demo-"]')) {
    a.addEventListener("click", event => {
      if (a.hash === location.hash && !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey) route()
    })
  }
  file.oninput = () => { reading = false; edit() }
  file.onscroll = () => { q('#numbers').scrollTop = file.scrollTop }
  width.oninput = steps.oninput = () => {
    file.value = (current.id === 'rule30' ? [width,steps] : [steps,width]).map(c => c.value).join(' ')
    edit()
  }
  q('#read').onclick = () => { reading = !reading; edit() }
  q('#reset').onclick = () => {
    drafts.delete(key(current))
    select(current)
    focus()
  }
  q('form').onsubmit = event => {
    event.preventDefault()
    const text = prompt.value
    prompt.value = ''
    try {
      if (!text) { reading = false; edit() }
      else if (!current.pattern && text === 'cat '+current.path) { reading = true; edit() }
      else {
        const {example,value} = lookup(examples,text)
        if (value !== undefined || text === example.cmd && example.pattern)
          drafts.set(key(example),value ?? example.seed)
        navigate(example)
      }
    } catch (error) {
      transcript = '$ ?\n'+error.message
      render()
    }
    focus()
  }
  q('#workbench').hidden = false
  q('#fallback').hidden = true
  select(examples[0])
  route()
  if (!location.hash) focus()
  try {
    await GhosttyWeb.init()
    const terminal = new GhosttyWeb.Terminal({
      cols:40, rows:7, fontSize:16, fontFamily:'"Berkeley Mono",monospace',
      theme:{background:'#193549', foreground:'#ffffff', yellow:'#ffc600', cursor:'#ffc600'}
    })
    screen.hidden = false
    screen.inert = true
    terminal.open(screen)
    term = terminal
    if (!location.hash && document.activeElement === document.body) focus()
    new ResizeObserver(render).observe(q('.screen'))
    render()
  } catch {
    term = null
    q('#engine').textContent = 'Text mode'
    render()
  }
}
