// These exact strings are the entire command language. No tokenization or shell.
export const commands = [
  ['Count lines', 'group_with_count < jobs'],
  ['Show JSON', 'group_with_count --json < jobs'],
  ['Quote lines', 'quote-lines < jobs'],
  ['Read file', 'cat jobs'],
]

export function simulate(command, file, wasm) {
  if (file.length > 1000 || /[^ -~\n]/.test(file))
    throw Error('Use up to 1,000 printable ASCII characters, one job per line.')
  const lines = file === '' ? [] : file.replace(/\n$/, '').split('\n')
  if (lines.length > 24) throw Error('Use at most 24 lines.')
  const mode = commands.findIndex(([, text]) => command === text)
  if (mode < 0) throw Error('Unknown command. Choose a command below.')
  if (mode === 3) return file
  if (mode === 2) {
    return lines.map(line => /^".*"$/.test(line) ? line : '"' + line.replaceAll('"', '\\"') + '"')
      .map(line => line + '\n').join('')
  }

  const data = file && !file.endsWith('\n') ? file + '\n' : file
  const {memory, input, group} = wasm
  new Uint8Array(memory.buffer, input.value, data.length).set(new TextEncoder().encode(data))
  const ptr = group(data.length)
  if (!ptr) throw Error('Too many records.')
  const rows = new Uint32Array(memory.buffer, ptr, 75)
  const results = []
  for (let i = 0; i < 72 && rows[i+2]; i += 3) {
    results.push({key: data.slice(rows[i], rows[i]+rows[i+1]), count: rows[i+2]})
  }
  return mode === 1 ? JSON.stringify(results) + '\n' :
    results.map(({key, count}) => key + '\t' + count + '\n').join('')
}
