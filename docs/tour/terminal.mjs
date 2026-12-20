// Ghostty only paints short output. The native pre stays selectable and
// accessible. Never let the library focus its internal keyboard textarea.
class Output extends HTMLElement {
  static observedAttributes = ['data-transcript']
  async connectedCallback() {
    const controller = this.controller = new AbortController()
    const {signal} = controller
    try {
      await GhosttyWeb.init()
      if (signal.aborted) return
      const terminal = this.terminal = new GhosttyWeb.Terminal({
        cols:40, rows:7, cursorBlink:false, fontSize:16,
        fontFamily:getComputedStyle(this).getPropertyValue('--mono'),
        theme:{background:'#193549', foreground:'#ffffff', yellow:'#ffc600'}
      })
      terminal.focus = () => {}
      terminal.open(this)
      const fit = () => this.paint()
      this.resize = new ResizeObserver(fit)
      this.resize.observe(this.parentNode)
      document.fonts.addEventListener('loadingdone',fit,{signal})
      await document.fonts.ready
      if (!signal.aborted) fit()
    } catch {
      this.fallback()
    }
  }
  attributeChangedCallback() { this.paint() }
  paint() {
    if (!this.terminal) return
    try {
      const text = this.dataset.transcript
      const cols = Math.max(1, Math.floor(this.parentNode.clientWidth / 10))
      const lines = text.replace(/\n$/, '').split('\n')
      const fits = text && lines.length <= 7 && lines.every(s =>
        s.replaceAll('\t','        ').length <= cols) && !/[^\x20-\x7e\n\t]/.test(text)
      this.toggleAttribute('ready',!!fits)
      if (!fits) return
      this.terminal.resize(cols,7)
      this.terminal.write('\x1b[?25l\x1b[2J\x1b[H\x1b[33m$\x1b[0m ' +
        lines.join('\r\n').slice(2))
    } catch {
      this.fallback()
    }
  }
  fallback() {
    this.removeAttribute('ready')
    this.disconnectedCallback()
    // Startup may fail synchronously while Elm is still mounting the view.
    queueMicrotask(() => {
      if (this.isConnected) this.dispatchEvent(new Event('unavailable'))
    })
  }
  disconnectedCallback() {
    this.controller?.abort()
    this.resize?.disconnect()
    this.terminal?.dispose()
    this.terminal = null
  }
}

// A paint-only shadow tree follows the browser's actual selection. Native
// editing (including clipboard, IME and undo) stays on the slotted textarea.
class CommandLine extends HTMLElement {
  constructor() {
    super()
    const root = this.attachShadow({mode:'open'})
    root.innerHTML = '<style>div{position:relative;z-index:1;color:transparent;pointer-events:none;white-space:pre-wrap;word-break:break-all;overflow-wrap:anywhere;min-height:1lh}span{color:#193549;background:#ffc600}</style><div aria-hidden="true"><span></span></div><slot></slot>'
    this.cell = root.querySelector('span')
    this.beforeCell = document.createTextNode('')
    this.afterCell = document.createTextNode('')
    this.cell.before(this.beforeCell)
    this.cell.after(this.afterCell)
  }
  connectedCallback() {
    const field = this.querySelector('#cmd')
    const motion = matchMedia('(prefers-reduced-motion: reduce)')
    const {signal} = this.controller = new AbortController()
    const paint = () => {
      const {value,selectionStart:start,selectionEnd:end} = field
      const show = start === end && !/[^\x20-\x7e]/.test(value)
      this.toggleAttribute('block',show)
      this.beforeCell.data = value.slice(0,start)
      this.cell.textContent = value[start] || '\u00a0'
      this.afterCell.data = value.slice(start+1)
      this.cell.style.visibility = show ? 'visible' : 'hidden'
      this.pulse?.cancel()
      if (show && field.matches(':focus') && document.hasFocus() && !document.hidden && !motion.matches) {
        this.pulse = this.cell.animate([{opacity:1},{opacity:0}], {
          duration:500, direction:'alternate', iterations:Infinity,
          easing:'cubic-bezier(.33333333,0,.66666667,1)'
        })
      }
    }
    for (const [target,events] of [[field,['input','selectionchange','focus','blur']],
      [window,['focus','blur']],[document,['visibilitychange']],[motion,['change']]]) {
      for (const event of events) target.addEventListener(event,paint,{signal})
    }
    this.repaint = paint
    paint()
  }
  disconnectedCallback() {
    this.controller.abort()
    this.pulse?.cancel()
  }
}
customElements.define('ghostty-output',Output)
customElements.define('command-line',CommandLine)
