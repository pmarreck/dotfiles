import fs from 'node:fs'
import {execFileSync} from 'node:child_process'
import assert from 'node:assert/strict'
import {simulate, catalog} from './jobs.mjs'

const read = path => fs.readFileSync(path, 'utf8')
const html = input => execFileSync('pandoc', ['-f','gfm-raw_html','-t','html5','--wrap=none','--no-highlight'], {input, encoding:'utf8'})
const escape = text => text.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
const json = x => JSON.stringify(x).replaceAll('<','\\u003c')
const md = read('README.md')
const repo = 'https://github.com/pmarreck/dotfiles'
const base = 'https://pmarreck.github.io/dotfiles/'
const title = 'dotfiles · Bash command playground'
const description = 'Explore Bash tools with editable examples, from word frequency charts and Markdown sections to calculators and cellular automata.'
const card = base + 'card.png'
const alt = 'dotfiles, Bash tools for Linux and macOS, with a sleeping tabby'
const meta = {
  'og:title':title, 'og:type':'website', 'og:description':description, 'og:url':base+'README.html',
  'og:image':card, 'og:image:width':1200, 'og:image:height':630, 'og:image:alt':alt,
  'twitter:card':'summary_large_image', 'twitter:title':title, 'twitter:description':description,
  'twitter:image':card, 'twitter:image:alt':alt,
}
const example = md.match(/\x60{3}console\n([^\x60]+)\x60{3}/)[1]
const [command, ...output] = example.split('\n')
const seed = command.match(/^\$ printf '%s\\n' ([a-z ]+) \| group_with_count$/)[1].split(' ').join('\n') + '\n'
const wasm = fs.readFileSync('group.wasm')
const {instance} = await WebAssembly.instantiate(wasm)
const examples = catalog(seed)
assert.equal(simulate(examples[0], seed, instance.exports), output.join('\n'))
const tools = [...new Set(examples.map(e => e.tool))]
assert(md.includes(tools.length+' commands from [bin/]'))
const credit = '<span><a href="https://usgraphics.com/products/berkeley-mono">Berkeley Mono</a> by U.S. Graphics Company.</span>'
const fallback = '<p>Static examples · Enable JavaScript and WebAssembly to edit the samples.</p>'+
  examples.map(e => '<article id="demo-'+e.id+'"><h3>'+e.label+'</h3><pre><code>'+
    escape((e.pattern ? '' : '$ cat '+e.path+'\n'+e.seed.trimEnd()+'\n')+
      '$ '+e.cmd+'\n'+simulate(e,e.seed,instance.exports))+'</code></pre></article>').join('\n')
for (const [,id] of md.matchAll(/README\.html#demo-([\w.-]+)/g)) assert(examples.some(e=>e.id===id), id)
const guide = md.split('## Try the tools\n')[1].split('\n## Install')[0]
// The pinned UMD loader tries two network paths after the embedded data URL
// fails (including when navigation interrupts a fetch). Keep it offline.
const ghostty = read('package/dist/ghostty-web.umd.cjs')
  .replace(',"./ghostty-vt.wasm","/ghostty-vt.wasm"', '')
assert(ghostty.includes('data:application/wasm;base64,'))
assert(!ghostty.includes('ghostty-vt.wasm'))
const pieces = {
  ELM:read('elm.min.js'), BRIDGE:read('bridge.mjs'), CREDIT:credit, FALLBACK:fallback,
  LEAD:html(md.split('\n\n')[1]), CONSOLE:escape(example.trimEnd()), SEED:json(seed),
  GUIDE:html(guide.replaceAll('](bin/', ']('+repo+'/blob/master/bin/').replaceAll(base+'README.html#demo-', '#demo-')),
  DESCRIPTION:description, REPO:repo,
  PREVIEW:Object.entries(meta).map(([k,v]) =>
    '<meta '+(k.startsWith('og:') ? 'property' : 'name')+'="'+k+'" content="'+v+'">').join('\n'),
  META:json({schema:1,kind:'guide',title,language:'en',sources:['README.md'],demo:'group_with_count'}),
  STYLE:read('style.css'), CAT:read('cat.svg'), JOBS:read('jobs.mjs'), TERMINAL:read('terminal.mjs'),
  WASM:wasm.toString('base64'), GHOSTTY:ghostty,
  LICENSE:escape('ghostty-web 0.4.0\n'+read('package/LICENSE')+'\nGhostty\n'+read('LICENSE.ghostty')+'\n'+read('elm.licenses')),
}
const page = read('page.html').replace(/@@([A-Z]+)@@/g, (_, k) => {
  assert(Object.hasOwn(pieces,k), k)
  return pieces[k]
})
const out = process.argv[2]
fs.writeFileSync(out+'/README.html', page)
fs.writeFileSync(out+'/index.html', '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>dotfiles</title><meta http-equiv="refresh" content="0; url=README.html"><a href="README.html">Open the dotfiles playground</a><footer>'+credit+'</footer></html>')
