// Run the exact Pages artifact at its project subpath, without a web server.
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {createRequire} from 'node:module'
import {resolve} from 'node:path'
const [driver, executablePath, site, target] = process.argv.slice(2)
const {chromium} = createRequire(import.meta.url)(resolve(driver))
const browser = await chromium.launch({executablePath, args:['--disable-background-networking']})
const base = target || 'https://tour.invalid/dotfiles/'
const url = base + 'README.html'
const errors = []
try {
  for (const width of [1280,390,320]) {
    const mobile = width < 700
    const page = await browser.newPage({viewport:{width,height:900},isMobile:mobile,hasTouch:mobile})
    page.setDefaultTimeout(8000)
    page.on('pageerror', e => errors.push(e.message))
    await page.route('**/*', route => {
      const path = route.request().url()
      if (![url,base+'icon.png',base+'index.html'].includes(path.split('#')[0])) {
        errors.push(path.slice(0,100))
        return route.abort()
      }
      return target ? route.continue() : route.fulfill({path:resolve(site, path.split('/').pop().split('#')[0])})
    })
    await page.goto(url)
    await page.waitForSelector('#tty canvas')
    assert.equal(await page.evaluate(()=>document.activeElement.id), mobile ? '' : 'cmd')
    assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth))
    const file = page.locator('#file'), cmd = page.locator('#cmd'), result = page.locator('#result')
    const seed = await file.inputValue(), transcript = await result.textContent()
    assert.equal(transcript, '$ group_with_count < jobs\nbuild\t2\nlint\t1\ntest\t3\n')
    assert.equal(await page.locator('summary').evaluate(s=>getComputedStyle(s).cursor),'pointer')
    await file.fill('ship\nfix\nship')
    assert.match(await result.textContent(), /fix\t1\nship\t2/)
    await page.getByRole('button',{name:/Show JSON/}).click()
    assert.match(await result.textContent(), /"key":"ship","count":2/)
    await cmd.fill('quote-lines < jobs')
    await cmd.press('Enter')
    assert.match(await result.textContent(), /"ship"\n"fix"\n"ship"/)
    await cmd.fill('cat jobs; id')
    await cmd.press('Enter')
    assert.match(await result.textContent(), /Unknown command/)
    await page.getByRole('button',{name:/Read file/}).click()
    assert.equal(await result.textContent(),'$ cat jobs\nship\nfix\nship')
    await file.fill('x\n'.repeat(25))
    assert.match(await result.textContent(),/24 lines/)
    await page.click('#reset')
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
  for (const mode of ['no-js','no-wasm','no-ghostty']) {
    const p = await browser.newPage({viewport:{width:320,height:780},javaScriptEnabled:mode!=='no-js'})
    if (mode==='no-wasm') await p.addInitScript(()=>{window.WebAssembly = undefined})
    if (mode==='no-ghostty') await p.addInitScript(()=>{Object.defineProperty(window,'GhosttyWeb',{get:()=>undefined,set:()=>{}})})
    await p.goto('file://' + resolve(site,'README.html'))
    assert.match(await p.locator('#guide').textContent(),/group_with_count/)
    assert(await p.evaluate(()=>document.documentElement.scrollWidth <= innerWidth))
    if (mode==='no-ghostty') {
      assert.equal(await p.locator('#engine').textContent(),'Text mode')
      assert(await p.locator('#result').isVisible())
    } else assert(await p.locator('#workbench').isHidden())
    console.log(mode, 'passed')
    await p.close()
  }
  assert.deepEqual(errors,[])
} finally {
  await browser.close()
}
