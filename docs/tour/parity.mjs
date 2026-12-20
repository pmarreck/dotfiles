// Test-only adapter. Run in a separate Nix derivation, never in the site.
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {spawnSync} from 'node:child_process'
import {catalog, simulate} from './jobs.mjs'

const {instance} = await WebAssembly.instantiate(fs.readFileSync('group.wasm'))
const readme = fs.readFileSync('README.md','utf8')
const jobs = readme.match(/^\$ printf '%s\\n' ([a-z ]+) \| group_with_count$/m)[1].split(' ').join('\n')+'\n'
for (const example of catalog(jobs)) {
  let program = './bin/'+example.tool
  let argv = example.pattern ? example.seed.split(' ') : []
  const input = example.pattern ? '' : example.seed
  const env = {...process.env}
  switch (example.id) {
    case 'json': argv = ['--json']; break
    case 'wordhist': argv = ['-n','5']; break
    case 'md-section': argv = ['-']; break
    case 'build': argv = ['-','Build']; break
    case 'trim':
      // trim checks for a real pipe. Node's child stdin is a socket.
      fs.writeFileSync('title',input)
      program = 'bash'
      argv = ['-c','cat title | trim']
      break
    case 'counted':
      fs.writeFileSync('jobs',input)
      argv = ['cat','jobs']
      break
    case 'wrap': argv = ['24']; break
    case 'Lines.join': case 'String.split': argv = [',']; break
    case 'name-value-to-table':
      program = 'luajit'
      argv = ['bin/name-value-to-table.lua']
      break
    case 'rule30': [env.WIDTH,env.LINES] = argv; argv = []; break
    case 'rule110': env.RULE110_DELAY = '0'; break
  }
  const native = spawnSync(program,argv,{
    input, env, encoding:'utf8', timeout:15000, stdio:[example.pattern?'ignore':'pipe','pipe','pipe'],
  })
  assert.equal(native.status,0,example.id)
  assert.equal(simulate(example,example.seed,instance.exports),native.stdout,example.id)
  console.log('pass', example.id)
}

const div = catalog(jobs).find(e => e.id === 'div')
for (const value of ['137 8 3','12 0','12 5']) {
  const native = spawnSync('./bin/div',value.split(' '),{encoding:'utf8',timeout:5000})
  if (value === '12 0') {
    assert.equal(native.status,1)
    assert.match(native.stderr,/division by 0/)
    assert.throws(()=>simulate(div,value,instance.exports),/nonzero denominator/)
  } else {
    assert.equal(native.status,0)
    assert.equal(simulate(div,value,instance.exports),native.stdout)
  }
  console.log('pass div',value)
}
