// One disposable file, exact presets, and a native prompt for keyboards and AT.
// Keep a text copy of the entire result even when only the first rows fit.
async function mount({seed, commands, execute}) {
  const q = selector => document.querySelector(selector)
  const file = q('#file'), prompt = q('#cmd'), screen = q('#tty'), result = q('#result')
  const desktop = matchMedia('(min-width: 701px) and (pointer: fine)')
  let term, current, transcript
  function focus() {
    if (desktop.matches) prompt.focus({preventScroll:true})
  }
  function render() {
    const cols = Math.max(24, Math.floor(q('.screen').clientWidth / 10))
    const rows = transcript.replace(/\n$/, '').replaceAll('\t', '        ').split('\n')
    const fits = term && rows.reduce((n, s) => n + Math.max(1, Math.ceil(s.length/cols)), 0) <= 7
    screen.hidden = !fits
    result.classList.toggle('sr-only', Boolean(fits))
    if (result.textContent !== transcript) result.textContent = transcript
    if (fits) {
      term.resize(cols, 7)
      term.write('\x1b[2J\x1b[H\x1b[?25l\x1b[33m$\x1b[0m ' +
        transcript.slice(2).replace(/\n$/, '').replaceAll('\n','\r\n'))
    }
  }
  function run(cmd) {
    current = cmd
    let output
    try {
      output = execute(cmd, file.value)
    } catch (error) {
      // Never echo unknown input into a terminal emulator.
      output = error.message
    }
    const known = commands.some(([, text]) => text === cmd)
    transcript = '$ ' + (known ? cmd : '?') + '\n' + output
    q('#choices').querySelectorAll('button').forEach((button, i) =>
      button.setAttribute('aria-pressed', commands[i][1] === cmd))
    render()
  }
  function edit() {
    const count = file.value ? file.value.replace(/\n$/, '').split('\n').length : 0
    q('#numbers').textContent = Array.from({length:Math.min(count, 25)}, (_,i) => i+1).join('\n')
    q('#total').textContent = count + (count === 1 ? ' line' : ' lines')
    q('#numbers').scrollTop = file.scrollTop
    run(current)
  }
  function reset() {
    current = commands[0][1]
    file.value = seed
    file.scrollTop = file.scrollLeft = 0
    prompt.value = ''
    edit()
    focus()
  }
  for (const [name, cmd] of commands) {
    const b = document.createElement('button')
    b.textContent = name
    const code = document.createElement('code')
    code.textContent = cmd
    b.append(code)
    b.onclick = () => { prompt.value = ''; run(cmd); focus() }
    q('#choices').append(b)
  }
  file.oninput = edit
  file.onscroll = () => { q('#numbers').scrollTop = file.scrollTop }
  q('#reset').onclick = reset
  q('form').onsubmit = event => {
    event.preventDefault()
    run(prompt.value || current)
    prompt.value = ''
    focus()
  }
  q('#workbench').hidden = q('#reset').hidden = false
  q('#hint').hidden = false
  reset()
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
    if (desktop.matches && document.activeElement === document.body) focus()
    new ResizeObserver(render).observe(q('.screen'))
    render()
  } catch {
    term = null
    q('#engine').textContent = 'Text mode'
    render()
  }
}
