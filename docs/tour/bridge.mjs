// Only strings and request numbers cross the simulation boundary. Commands
// are parsed by jobs.mjs and can only resolve to an entry in this catalog.
async function mount(examples,bytes) {
  let wasm
  try {
    wasm = (await WebAssembly.instantiate(bytes)).instance.exports
  } catch {
    // Elm reports the failure alongside the static examples.
  }
  const title = document.title
  const flags = {
    hash: location.hash, available:!!wasm,
    examples:examples.map(({run,pattern,...item}) => ({
      ...item, kind:item.style === 'pattern' ? 'pattern' : pattern ? 'arguments' : 'file'
    }))
  }
  const {ports} = Elm.Main.init({node:document.getElementById('mount'),flags})
  if (!wasm) return
  function respond({serial,action,id,value}) {
    const entry = examples.find(e => e.id === id)
    if (!Number.isSafeInteger(serial) || !entry || typeof value !== 'string' || value.length > 1000)
      return {tag:'error',message:'Invalid request.'}
    try {
      if (action === 'parse') {
        const match = lookup(examples,value)
        const e = match.example
        return {tag:'parsed',id:e.id,value:match.value ?? (e.pattern && e.cmd === value ? e.seed : null)}
      }
      if (action === 'run')
        return {tag:'output',cmd:commandFor(entry,value),text:simulate(entry,value,wasm)}
    } catch (error) {
      return {tag:'error',message:error.message}
    }
    return {tag:'error',message:'Unknown request.'}
  }
  const controller = new AbortController()
  const {signal} = controller
  const run = req => ports.answer.send({serial:req.serial,...respond(req)})
  const cursor = pos => {
    const field = document.getElementById('cmd')
    if (!field || !Number.isInteger(pos) || pos < 0 || pos > field.value.length) return
    field.setSelectionRange(pos,pos)
    field.parentElement.repaint()
  }
  const present = ({hash,title:tool,move,focus}) => {
    if (!examples.some(e => e.tool === tool && (!hash || hash === '#demo-'+e.id))) return
    if (hash && location.hash !== hash) history.pushState(null,'',hash)
    document.title = tool+' · '+title
    requestAnimationFrame(() => {
      if (signal.aborted) return
      const bench = document.getElementById('workbench')
      const field = document.getElementById('cmd')
      if (!field || !bench) return
      const box = bench.getBoundingClientRect()
      if (move && (box.top < 0 || box.bottom > innerHeight)) bench.scrollIntoView()
      if (focus && matchMedia('(min-width:701px) and (pointer:fine)').matches &&
          (move || document.activeElement === document.body || document.activeElement.id === 'reset'))
        field.focus({preventScroll:true})
      field.parentElement.repaint()
    })
  }
  ports.request.subscribe(run)
  ports.present.subscribe(present)
  ports.setCursor.subscribe(cursor)
  const route = () => ports.fragment.send(location.hash)
  addEventListener('hashchange',route,{signal})
  document.addEventListener('click',event => {
    const link = event.target.closest('a[href^="#demo-"]')
    if (link && link.hash === location.hash && !event.metaKey && !event.ctrlKey &&
        !event.shiftKey && !event.altKey) route()
  },{signal})
  addEventListener('pagehide',event => {
    if (!event.persisted) {
      controller.abort()
      ports.request.unsubscribe(run)
      ports.present.unsubscribe(present)
      ports.setCursor.unsubscribe(cursor)
    }
  },{signal})
}
