import fs from 'node:fs'
import assert from 'node:assert/strict'
const dir = process.argv[2]
const files = ['.nojekyll','README.html','card.png','icon.png','index.html']
assert.deepEqual(fs.readdirSync(dir).sort(), files)
for (const file of files) {
  const path = dir + '/' + file
  assert(fs.lstatSync(path).isFile())
  const data = fs.readFileSync(path)
  assert(data.length < 900000)
  if (file.endsWith('.png')) {
    assert.equal(data.toString('hex',0,8), '89504e470d0a1a0a')
    const dims = [data.readUInt32BE(16), data.readUInt32BE(20)]
    assert.deepEqual(dims, file === 'icon.png' ? [180,180] : [1200,630])
  }
  assert.doesNotMatch(data.toString('latin1'), /@@[A-Z]+@@|\/home\/|\/Users\/|\/nix\/store|\.ts\.net|BEGIN .*PRIVATE KEY|gh[pousr]_|@font-face|localStorage|sessionStorage/i)
}
const page = fs.readFileSync(dir+'/README.html','utf8')
const links = [...page.matchAll(/\b(?:href|src|content)="(https?:[^"]+)"/g)].map(m=>m[1])
const allowed = ['https://usgraphics.com/products/berkeley-mono','https://github.com/pmarreck/dotfiles','https://github.com/pmarreck/dotfiles/tree/master/bin',
  ...['group_with_count','quote-lines'].map(name=>'https://github.com/pmarreck/dotfiles/blob/master/bin/'+name),
  'https://pmarreck.github.io/dotfiles/README.html','https://pmarreck.github.io/dotfiles/card.png']
assert.deepEqual(new Set(links), new Set(allowed))
assert.equal(page.match(/id="frontmatter"/g).length, 1)
assert.equal(JSON.parse(page.match(/id="frontmatter">([^<]+)/)[1]).schema, 1)
const index = fs.readFileSync(dir+'/index.html','utf8')
assert.match(index, /http-equiv="refresh" content="0; url=README.html"/)
assert.deepEqual([...index.matchAll(/href="([^"]+)"/g)].map(m=>m[1]),
  ['README.html','https://usgraphics.com/products/berkeley-mono'])
assert.doesNotMatch(index,/<script|\bsrc=/i)
assert.match(page,/Elm\.Main\.init\(/)
