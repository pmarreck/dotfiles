import assert from 'node:assert/strict'
import fs from 'node:fs'
import {simulate, commands} from './jobs.mjs'
const {instance} = await WebAssembly.instantiate(fs.readFileSync('group.wasm'))
const run = (i, file) => simulate(commands[i][1], file, instance.exports)
assert.equal(run(0, 'beta\nalpha\nbeta\nhello world\nalpha'), 'alpha\t2\nbeta\t2\nhello world\t1\n')
assert.equal(run(0, '\nalpha\n\n'), '\t2\nalpha\t1\n')
assert.equal(run(0, 'a\nA\naa\na \na'), 'A\t1\na\t2\na \t1\naa\t1\n')
assert.equal(run(0, ''), '')
assert.equal(run(1, ''), '[]\n')
assert.equal(run(1, 'beta\nalpha\nbeta\n'), '[{"key":"alpha","count":1},{"key":"beta","count":2}]\n')
assert.equal(run(2, 'a\nb "c"\n"d"\n'), '"a"\n"b \\"c\\""\n"d"\n')
assert.equal(run(3, 'a\n'), 'a\n')
assert.equal(run(0, 'x'.repeat(1000)), 'x'.repeat(1000) + '\t1\n')
assert.equal(run(0, Array.from({length:24}, (_,i)=>String(i)).join('\n')).trim().split('\n').length, 24)
for (const file of ['x'.repeat(1001), 'x\n'.repeat(25), '\x1b', '🚀']) assert.throws(() => run(0,file))
for (const input of ['ls', 'cat jobs | sh', 'cat jobs; id', 'cat jobs\n']) {
  assert.throws(() => simulate(input, '', instance.exports), /Unknown command/)
}
