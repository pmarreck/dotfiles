// A command is an exact preset or one of the bounded argument forms below.
// File contents are always data. No output is interpreted as a new command.
function records(file) {
  if (file.length > 1000 || /[^ -~\n]/.test(file))
    throw Error('Use up to 1,000 printable ASCII characters and line breaks.')
  const lines = file === '' ? [] : file.replace(/\n$/, '').split('\n')
  if (lines.length > 24) throw Error('Use at most 24 lines.')
  return lines
}

function group(file, wasm, json) {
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
  return json ? JSON.stringify(results) + '\n' :
    results.map(({key, count}) => key + '\t' + count + '\n').join('')
}

const print = lines => lines.map(s => s + '\n').join('')
const order = (a,b) => a < b ? -1 : a > b ? 1 : 0
const number = x => Number.isInteger(x) && Math.abs(x) < 2147483648 ? String(x) :
  (Math.abs(x) >= 1e6 || (x && Math.abs(x) < 1e-4) ?
    x.toExponential(5).replace(/\.?0+e/, 'e').replace(/e([+-])(\d)$/, 'e$10$2') :
    String(Number(x.toPrecision(6))))

function frequencies(items) {
  const counts = new Map()
  for (const key of items) counts.set(key, (counts.get(key) || 0) + 1)
  return [...counts]
}

function wordhist(text) {
  const top = frequencies(text.toLowerCase().match(/[a-z0-9]+/g) || [])
    .sort(([a,n],[b,m]) => m-n || order(b,a)).slice(0,5)
  return print(top.map(([word,n]) =>
    word.padEnd(15) + ' | ' + String(n).padStart(5) + ' ' + '█'.repeat(Math.floor(n/top[0][1]*40))))
}

function entropy(line) {
  let bits = 0
  for (const [,n] of frequencies(line)) {
    const p = n / line.length
    bits -= p * Math.log2(p)
  }
  return number(bits)
}

function markdown(lines, extract) {
  const heads = []
  let fence
  lines.forEach((line,i) => {
    const mark = line.match(/^\s*(`{3,}|~{3,})/)?.[1][0]
    if (mark) {
      if (!fence) fence = mark
      else if (mark === fence) fence = null
      return
    }
    const match = !fence && line.match(/^(#{1,6}) +(.*)$/)
    if (match) heads.push({start:i, level:match[1].length, text:match[2].replace(/ +#+ *$/, '').trim()})
  })
  for (const h of heads)
    h.end = heads.find(next => next.start > h.start && next.level <= h.level)?.start ?? lines.length
  if (extract) {
    const matches = heads.filter(h => h.text.toLowerCase() === 'build')
    if (matches.length !== 1) throw Error('Include exactly one heading named Build.')
    return print(lines.slice(matches[0].start, matches[0].end))
  }
  return print(heads.map(h => h.level + '  ' + String(h.start+1).padStart(5) + ':' +
    String(h.end-h.start).padEnd(4) + ' ' + '  '.repeat(h.level-1) + h.text))
}

function pairs(lines, table) {
  if (!table) {
    const parts = lines.map(line => line.split('='))
    if (parts.some(([key]) => !key)) throw Error('Use a nonempty key on each line.')
    const width = Math.max(...parts.map(([k]) => k.length))
    return print(parts.map(([k,v]) => k.padEnd(width) + ' = ' + (v ?? '')))
  }
  const entries = lines.map(line => line.match(/^([a-zA-Z_][a-zA-Z_0-9?]*)=(.*)$/))
    .filter(Boolean).sort((a,b) => order(a[1],b[1]))
  if (!entries.length) return '(No valid name=value pairs found.)\n'
  const width = i => Math.min(99, Math.max(1, ...entries.map(e => e[i].length)))
  const k = width(1), v = width(2)
  const cell = (s,w) => s.length > w ? s.slice(0,w-1)+'…' : s.padEnd(w)
  return print(['KEY'.padEnd(k) + ' | ' + 'VALUE'.padEnd(v), '-'.repeat(k)+'-+-'+'-'.repeat(v),
    ...entries.map(([,key,val]) => cell(key,k)+' | '+cell(val,v))])
}

function fold(line) {
  let out = ''
  while (line.length > 24) {
    const end = line.lastIndexOf(' ',23) + 1 || 24
    out += line.slice(0,end) + '\n'
    line = line.slice(end)
  }
  return out + line
}

function decode(text) {
  const hex = text.replace(/\s/g,'')
  if (!/^(?:[a-f0-9]{2})*$/i.test(hex)) throw Error('Enter pairs of hexadecimal digits.')
  const decoded = hex.replace(/../g, pair => String.fromCharCode(parseInt(pair,16)))
  if (/[^ -~\n]/.test(decoded)) throw Error('Only printable ASCII and newlines can be displayed.')
  return decoded
}

function calculate(tokens) {
  const stack = [], output = []
  for (const t of tokens) {
    if (/^[+-]?(?:\d*\.)?\d+$/.test(t)) stack.push(Number(t))
    else {
      if (stack.length < (['dup','drop','.','.s'].includes(t) ? 1 : 2)) throw Error('Error: Stack underflow')
      const b = stack.pop()
      switch (t) {
        case 'dup': stack.push(b,b); break
        case 'drop': break
        case 'swap': { const a = stack.pop(); stack.push(b,a); break }
        case '.': output.push(number(b)); break
        case '.s': output.push(number(b)); stack.push(b); break
        case '+': stack.push(stack.pop()+b); break
        case '-': stack.push(stack.pop()-b); break
        case '*': stack.push(stack.pop()*b); break
        case '/':
          if (!b) throw Error('Error: Division by zero')
          stack.push(stack.pop()/b)
          break
        default: throw Error('Unsupported operator.')
      }
    }
    if (!stack.every(Number.isFinite)) throw Error('Number out of range.')
  }
  if (stack.length === 1) output.push(number(stack[0]))
  if (stack.length > 1) output.push('Warning: '+stack.length+' items left on stack')
  return print(output)
}

function divide([a,b,digits='2']) {
  if (!Number(b)) throw Error('Use a nonzero denominator.')
  const scaled = BigInt(a)*10n**BigInt(digits)/BigInt(b)
  const places = Number(digits)
  const s = String(scaled < 0 ? -scaled : scaled).padStart(places+1,'0')
  return (scaled < 0 ? '-' : '') + (places ? s.slice(0,-places)+'.'+s.slice(-places) : s) + '\n'
}

function day(date) {
  const value = Date.parse(date+'T00:00:00Z')
  if (!Number.isFinite(value) || new Date(value).toISOString().slice(0,10) !== date)
    throw Error('Enter two valid calendar dates.')
  return value / 86400000
}

function automaton(rule, steps, width) {
  const n = rule === 30 ? width : Math.floor(width/2)
  const start = Math.floor(n/2) - (rule === 30 ? 0 : 2)
  let row = Array.from({length:n}, (_,i) => +(i >= start && i < start+(rule === 30 ? 1 : 3)))
  const cells = rule === 30 ? [' ','█'] : ['⚫️','⚪️']
  const rows = []
  for (let j=0; j<steps; j++) {
    rows.push(row.map(bit => cells[bit]).join(''))
    row = row.map((bit,i) => (rule >> (4*row[(i+n-1)%n]+2*bit+row[(i+1)%n])) & 1)
  }
  return print(rows)
}

export function catalog(seed) {
  const files = {
    jobs: seed,
    words: 'Sun, sun, sun!\nRain or sun?\nRain and wind.\nWind, rain.',
    signal: 'AAAAAA\nABABAB\nABCDABCD\n01234567',
    'guide.md': '# Project\n## Build\nRun the checks.\n### Linux\nUse Nix.\n## Ship\nPublish.',
    settings: 'theme=cobalt\nfont_size=16\ncursor=block\nline_height=1.2',
    colors: 'indigo,coral,teal,gold',
    prose: 'A small tool can do one thing well and pass the result along.',
    notes: 'Keep the tools small.\n  Make the output easy\nto read.',
    title: '   Bash and Nix   ',
    message: 'Hello, terminal!',
    bytes: '48 65 6C 6C 6F 21',
  }
  const list = []
  function file(category, id, label, cmd, path, hint, run, style) {
    list.push({category,id,label,cmd,path,hint,run,style,seed:files[path],tool:id === 'trim' ? id : cmd.split(' ')[0]})
  }
  function args(category, id, label, seed, pattern, hint, run, style) {
    list.push({category,id,label,cmd:id+' '+seed,path:'Arguments',hint,run,style,seed,pattern,tool:id})
  }

  const analyze = 'Analyze', format = 'Format', transform = 'Transform', math = 'Calculate', art = 'Patterns'
  file(analyze,'group_with_count','Count lines','group_with_count < jobs','jobs',
    'Add a duplicate job to change its count. Results are sorted by key.',
    (s,_,wasm) => group(s,wasm,false))
  file(analyze,'json','Show JSON','group_with_count --json < jobs','jobs',
    'Compare the same counts as an ordered array of keys and counts.',
    (s,_,wasm) => group(s,wasm,true))
  file(analyze,'wordhist','Graph word frequency','wordhist -n 5 < words','words',
    'Repeat a word to change its bar. The five most frequent words ignore case and punctuation.',
    wordhist,'graph')
  file(analyze,'shannon_entropy','Measure entropy','shannon_entropy < signal','signal',
    'Compare bits per character on each line. Try one repeated letter, then four distinct letters.',
    (_,lines) => print(lines.map(entropy)))
  file(analyze,'md-section','Outline Markdown','md-section guide.md','guide.md',
    'Add a heading. The outline shows its level, starting line and section length.',
    (_,lines) => markdown(lines,false))
  file(analyze,'build','Extract a section','md-section guide.md Build','guide.md',
    'Edit the Build section. It includes subheadings and stops at the next peer heading.',
    (_,lines) => markdown(lines,true))

  file(format,'align-on-equals','Align assignments','align-on-equals < settings','settings',
    'Add a longer key to move every equals sign. Use one key=value pair per line.',
    (_,lines) => pairs(lines,false))
  file(format,'name-value-to-table','Tabulate settings','name-value-to-table < settings','settings',
    'Turn the same assignments into a table sorted by key. Invalid names are skipped.',
    (_,lines) => pairs(lines,true))
  file(format,'quote-lines','Quote lines','quote-lines < jobs','jobs',
    'Add a line with double quotes. Already quoted lines pass through unchanged.',
    (_,lines) => print(lines.map(line => /^".*"$/.test(line) ? line : '"'+line.replaceAll('"','\\"')+'"')))
  file(format,'counted','Number output','counted cat jobs','jobs',
    'Insert a blank line to see how counted numbers every line from the sample file.',
    (_,lines) => print(lines.map((line,i) => (i+1)+' '+line)))
  file(format,'wrap','Wrap at 24 columns','wrap 24 < prose','prose',
    'Lengthen a word to see where the line breaks. Spaces are preferred.',
    text => text.split('\n').map(fold).join('\n'))
  file(format,'unwrap','Rejoin a paragraph','unwrap < notes','notes',
    'Join lines with a space and remove extra spaces around each break.',
    text => text.replace(/ *\n */g,' ').trimEnd())

  file(transform,'String.split','Split at commas','String.split , < colors','colors',
    'Add another color separated by a comma. Each field becomes a line.',
    text => text.replace(/\n+$/,'').replaceAll(',','\n'))
  file(transform,'Lines.join','Join with commas','Lines.join , < jobs','jobs',
    'Combine the job lines into one comma-separated list.',
    text => text.replaceAll('\n',',').replace(/,$/,''))
  file(transform,'downcase','Lowercase text','downcase < title','title',
    'Change the capitalization. Spaces around the text are preserved.',
    text => text.toLowerCase().replace(/\n+$/,'')+'\n')
  file(transform,'trim','Trim whitespace','cat title | trim','title',
    'Remove spaces and line breaks from the two ends of the entire input.',
    text => text.trim())
  file(transform,'tac','Reverse lines','tac < jobs','jobs',
    'Reverse newline-delimited records. A final line without a newline joins the previous one.',
    text => (text.match(/[^\n]*\n|[^\n]+$/g) || []).reverse().join(''))
  file(transform,'bin2hex','Encode text as hex','bin2hex < message','message',
    'Change a letter and watch its byte change. Each pair of digits represents one byte.',
    text => print([...text].map(c => c.charCodeAt(0).toString(16).padStart(2,'0')).join('').match(/.{1,60}/g) || []))
  file(transform,'hex2bin','Decode hex as text','hex2bin < bytes','bytes',
    'Enter hex pairs such as 48 69. This preview only displays printable ASCII and line breaks.',
    decode)

  args(math,'rpn','Calculate on a stack','3 dup * 4 dup * +',
    /^(?:[+-]?(?:\d*\.)?\d+|dup|swap|drop|\.s?|[+*/-])(?: +(?:[+-]?(?:\d*\.)?\d+|dup|swap|drop|\.s?|[+*/-]))*$/,
    'Enter numbers before operators. Try 10 3 - or 8 dup * . Use + - * / dup swap drop . .s.',
    calculate)
  args(math,'div','Divide to a precision','22 7 5',/^-?(?:0|[1-9]\d{0,6}) +-?(?:0|[1-9]\d{0,6})(?: +[0-8])?$/,
    'Enter two integers up to seven digits and optionally 0–8 decimal places. The result is truncated.',
    divide)
  args(math,'date_difference_days','Count calendar days','2024-02-28 2024-03-01',
    /^\d{4}-\d\d-\d\d +\d{4}-\d\d-\d\d$/,
    'Enter two dates as YYYY-MM-DD. Reverse them to get a negative interval.',
    ([a,b]) => (day(b)-day(a))+'\n')
  args(art,'rule30','Grow Rule 30','41 12',/^\d{1,2} +\d{1,2}$/,
    'Set the width (9–64) and rows (1–24). Each row grows from the one above, wrapping at the edges.',
    ([w,h]) => automaton(30,+h,+w),'pattern')
  args(art,'rule110','Grow Rule 110','10 40',/^\d{1,2} +\d{1,2}$/,
    'Set the rows (1–24) and width (9–64). Each cell takes two columns. The preview omits the delay.',
    ([h,w]) => automaton(110,+h,+w),'pattern')
  for (const item of list) item.cmd = commandFor(item,item.seed)
  return list
}

export function commandFor(example, value) {
  if (!example.pattern) return example.cmd
  if (value.length > 96 || /[^ -~]/.test(value) || !example.pattern.test(value.trim()))
    throw Error('Check the argument format above.')
  const args = value.trim().split(/ +/)
  if (example.style === 'pattern') {
    const [w,h] = example.id === 'rule30' ? args : [...args].reverse()
    if (+w < 9 || +w > 64 || +h < 1 || +h > 24) throw Error('Use 9–64 columns and 1–24 rows.')
    if (example.id === 'rule30') return 'WIDTH='+Number(w)+' LINES='+Number(h)+' rule30'
    return 'rule110 '+Number(h)+' '+Number(w)
  }
  return example.tool+' '+args.map(s => s === '*' ? "'*'" : s).join(' ')
}

export function simulate(example, value, wasm) {
  if (example.pattern) {
    commandFor(example,value)
    return example.run(value.trim().split(/ +/))
  }
  return example.run(value,records(value),wasm)
}

// A bare tool name opens its preset. The only variable shell-like syntax
// accepted is the same restricted argument grammar as in the editor.
export function lookup(list, text) {
  if (text.length > 160 || /[^ -~]/.test(text)) throw Error('Unknown command.')
  const exact = list.find(e => e.cmd === text || e.tool === text)
  if (exact) return {example:exact}
  for (const example of list.filter(e => e.pattern)) {
    const prefix = example.tool+' '
    const rule = text.match(/^WIDTH=(\d{1,2}) LINES=(\d{1,2}) rule30$/)
    let value
    if (example.id === 'rule30' && rule) value = rule[1]+' '+rule[2]
    else if (text.startsWith(prefix)) value = text.slice(prefix.length).replaceAll("'*'",'*')
    else continue
    commandFor(example,value)
    return {example,value}
  }
  throw Error('Unknown command. Choose a listed example or type a tool name.')
}
