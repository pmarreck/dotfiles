import {exerciseEditor} from "./editor-browser.mjs"
// Run the exact Pages artifact at its project subpath, without a web server.
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {createRequire} from 'node:module'
import {resolve} from 'node:path'
const [driver, executablePath, site, target] = process.argv.slice(2)
const {chromium} = createRequire(import.meta.url)(resolve(driver))
const {PNG} = createRequire(import.meta.url)(resolve(driver,"lib/utilsBundle.js"))
const browser = await chromium.launch({executablePath, args:['--disable-background-networking']})
const base = target || 'https://tour.invalid/dotfiles/'
const url = base + 'README.html'
const errors = []
try {
  for (const width of [1280,390,320,3440]) {
    const mobile = width < 700
    const page = await browser.newPage({viewport:{width,height:width===3440?1440:900},isMobile:mobile,hasTouch:mobile})
    page.setDefaultTimeout(8000)
    page.on('console',msg=>{if(msg.type()==='error') errors.push(msg.text().slice(0,180))})
    page.on('pageerror', e => errors.push(e.message))
    await page.route('**/*', route => {
      const path = route.request().url()
      if (![url,base+'icon.png',base+'index.html'].includes(path.split('#')[0])) {
        errors.push(path.slice(0,100))
        return route.abort()
      }
      return target ? route.continue() : route.fulfill({path:resolve(site, path.split('/').pop().split('#')[0])})
    })
    await page.goto(base+'index.html')
    await page.waitForURL(url)
    await page.waitForSelector('#tty canvas')
    assert.equal(await page.evaluate(()=>document.activeElement.id), mobile ? '' : 'cmd')
    assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth))
    const file = page.locator('#file'), cmd = page.locator('#cmd'), result = page.locator('#result')
    // Wait for Elm's animation-frame DOM patch and the engine reply.
    const settled = async () => {
      await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>resolve()))))
      await page.waitForFunction(()=>document.getElementById('status')?.textContent !== 'Running…')
    }
    await settled()
    if (width===3440) {
      const bench = await page.locator('#workbench').boundingBox()
      const examples = await page.locator('#examples').boundingBox()
      assert(bench.width>1400 && examples.x>=bench.x+bench.width)
    }
    const credit = page.getByRole('link',{name:'Berkeley Mono'})
    assert.equal(await credit.getAttribute('href'),'https://usgraphics.com/products/berkeley-mono')
    assert(await credit.isVisible())
    const summary = page.locator('summary')
    await summary.scrollIntoViewIfNeeded()
    assert(await summary.evaluate(e=>{
      const b=e.getBoundingClientRect()
      return [5,b.width/2,b.width-5].every(dx=>
        getComputedStyle(document.elementFromPoint(b.x+dx,b.y+b.height/2)).cursor==='pointer')
    }))
    if (mobile) await summary.tap()
    else await summary.press('Enter')
    assert(await page.locator('#runtime pre').isVisible())
    await summary.press('Space')
    assert(await page.locator('#runtime pre').isHidden())
    await page.locator('#workbench').scrollIntoViewIfNeeded()
    if (width===1280) {
      await page.evaluate(()=>document.body.style.zoom='200%')
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
      await page.evaluate(()=>document.body.style.zoom='')
    }
    await exerciseEditor(page,PNG,settled,width)
    await page.goto(url)
    await page.reload()
    await page.waitForSelector("#tty canvas")
    await settled()
    const seed = await file.inputValue(), transcript = await result.textContent()
    assert.equal(transcript, '$ group_with_count < jobs\nbuild\t2\nlint\t1\ntest\t3\n')
    assert.equal(await page.locator('summary').evaluate(s=>getComputedStyle(s).cursor),'pointer')
    const selected = async id => { await page.waitForFunction(id =>
      document.querySelector('#choices [aria-current]').hash === '#demo-'+id,id); await settled() }
    const tools = await page.locator('#choices a').evaluateAll(links =>
      links.map(a => ({id:a.hash.slice(6),name:a.querySelector('code').textContent})))
    assert.equal(tools.length,24)
    assert.equal(new Set(tools.map(t=>t.name)).size,22)
    for (const {id,name} of tools) {
      await page.selectOption('#picker',id)
      await selected(id)
      assert.equal(await page.locator('#source').getAttribute('href'),
        'https://github.com/pmarreck/dotfiles/blob/master/bin/'+name)
      assert.equal(page.url(),url+'#demo-'+id)
      const original = await result.textContent()
      assert.match(original,/^\$ .+\n.+/s)
      assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth), id)
      await file.fill('')
      await settled()
      assert.notEqual(await result.textContent(),original,id)
      await page.click('#reset')
      await settled()
      assert.equal(await result.textContent(),original,id)
    }
    await page.click('#next')
    await selected('group_with_count')
    await page.goBack()
    await selected('rule110')
    await page.goForward()
    await selected('group_with_count')
    await page.click('#prev')
    await selected('rule110')
    await page.locator('#width').press('Home')
    await page.locator('#steps').press('End')
    await settled()
    assert.equal(await file.inputValue(),'24 9')
    assert.equal((await result.textContent()).trim().split('\n').length,25)
    await cmd.fill('rpn 8 7 +')
    await cmd.press('Enter')
    await settled()
    await selected('rpn')
    assert.equal(await result.textContent(),'$ rpn 8 7 +\n15\n')
    assert.equal(page.url(),url+'#demo-rpn')
    await page.reload()
    await selected('rpn')
    assert.match(await result.textContent(),/\n25\n$/)
    await page.click('.picks a[href="#demo-wordhist"]')
    await selected('wordhist')
    await file.fill('Sun sun rain')
    await settled()
    assert.match(await result.textContent(),/sun +\| +2 █{40}/)
    await page.click('#choices a[href="#demo-align-on-equals"]')
    await selected('align-on-equals')
    await file.fill('two=2\none=1')
    await settled()
    await page.click('#next')
    await selected('name-value-to-table')
    assert.equal(await file.inputValue(),'two=2\none=1')
    assert.match(await result.textContent(),/one \| 1\ntwo \| 2/)
    await page.selectOption('#picker','hex2bin')
    await selected('hex2bin')
    await file.fill('1B5B324A')
    await settled()
    assert.match(await result.textContent(),/printable ASCII/)
    await page.selectOption('#picker','group_with_count')
    await selected('group_with_count')
    await file.fill('ship\nfix\nship')
    await settled()
    assert.match(await result.textContent(), /fix\t1\nship\t2/)
    await page.getByRole('link',{name:/Show JSON/}).click()
    await selected('json')
    assert.match(await result.textContent(), /"key":"ship","count":2/)
    await cmd.fill('quote-lines < jobs')
    await cmd.press('Enter')
    await settled()
    await selected('quote-lines')
    assert.match(await result.textContent(), /"ship"\n"fix"\n"ship"/)
    await cmd.fill('cat jobs; id')
    await cmd.press('Enter')
    await settled()
    assert.match(await result.textContent(), /Unknown command/)
    await page.getByRole('button',{name:/Read file/}).click()
    await settled()
    assert.equal(await result.textContent(),'$ cat jobs\nship\nfix\nship')
    await file.fill('x\n'.repeat(25))
    await settled()
    assert.match(await result.textContent(),/24 lines/)
    await page.click('#reset')
    await settled()
    await page.selectOption('#picker','group_with_count')
    await selected('group_with_count')
    assert.equal(await result.textContent(), transcript)
    assert.equal(await file.inputValue(),seed)
    assert.equal(await cmd.inputValue(),'')
    assert.equal(await page.evaluate(()=>localStorage.length+sessionStorage.length),0)
    await page.goto(url+'#guide')
    await page.reload()
    assert(await page.locator('#guide').isVisible())
    await page.click('a[href="#playground"]')
    await page.goBack()
    assert.equal(page.url(),url+'#guide')
    await page.goForward()
    assert.equal(page.url(),url+'#playground')
    console.log(width, 'passed')
    await page.close()
  }
  for (const mode of ['no-js','no-wasm','no-ghostty','interrupted-wasm']) {
    const p = await browser.newPage({viewport:{width:320,height:780},javaScriptEnabled:mode!=='no-js'})
    p.on('pageerror',e=>errors.push(e.message))
    p.on('console',msg=>{if(msg.type()==='error') errors.push(msg.text().slice(0,180))})
    if (mode==='no-wasm') await p.addInitScript(()=>{window.WebAssembly = undefined})
    if (mode==='no-ghostty') await p.addInitScript(()=>{Object.defineProperty(window,'GhosttyWeb',{get:()=>undefined,set:()=>{}})})
    if (mode==='interrupted-wasm') await p.addInitScript(()=>{
      window.fetch = async path => {
        if (!String(path).startsWith('data:application/wasm;')) console.error('Unexpected external fallback')
        throw new DOMException('Interrupted','AbortError')
      }
    })
    await p.goto('file://' + resolve(site,'README.html'))
    assert.match(await p.locator('#guide').textContent(),/group_with_count/)
    assert(await p.evaluate(()=>document.documentElement.scrollWidth <= innerWidth))
    if (mode==='no-ghostty' || mode==='interrupted-wasm') {
      await p.waitForFunction(()=>document.querySelector('#engine')?.textContent==='Text mode')
      assert.equal(await p.locator('#engine').textContent(),'Text mode')
      assert(await p.locator('#result').isVisible())
    } else {
      assert(await p.locator('#workbench').isHidden())
      assert.equal(await p.locator('#fallback article').count(),24)
      assert(await p.locator('#demo-rule30').isVisible())
    }
    console.log(mode, 'passed')
    await p.close()
  }
  assert.deepEqual(errors,[])
} finally {
  await browser.close()
}
