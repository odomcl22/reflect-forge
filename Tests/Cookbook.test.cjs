'use strict'
// Run the checked-in recipes against copies of the UI source in memory.
// Like all repository tests, run this only on reviewed, trusted source.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const registry = require('../UI/registry.js')
const read = name => fs.readFileSync(path.resolve(__dirname, '..', name), 'utf8')
const book = read('Cookbook.md')
const prose = book.replace(/^```[a-z]+\n[\s\S]*?\n```$/gm, '')
for(const line of prose.split('\n'))assert.equal(line.split('`').length % 2,1,'Unpaired inline code')
const snippets = language => [...book.matchAll(/^```([a-z]+)\n([\s\S]*?)\n```$/gm)]
  .filter(([,name]) => name === language).map(([, ,code]) => code)
for(const [,link] of prose.matchAll(/\]\(([a-zA-Z][^)]+)\)/g)){
  const file = decodeURIComponent(link.split('#')[0])
  assert(fs.statSync(path.resolve(__dirname,'..',file)).isFile(), file)
}
const plugin = registry.parsePlugin(snippets('json')[0])
assert.throws(() => registry.expand('explain-file',plugin.skills,new Set()), /read/)
const skill = registry.expand('explain-file',plugin.skills,new Set(['read']))
assert.equal(skill.mode,'Plan')
assert.equal(skill.text,plugin.skills[0].text)

const [palette, tipStyle] = snippets('css')
const colors = Object.fromEntries([...palette.matchAll(/--(mint|accent):#([a-f0-9]{6});/g)].map(([,key,value])=>[key,value]))
assert.deepEqual(Object.keys(colors),['mint','accent'])
const ocean = /:root\[data-theme=ocean\]\s*\{[^}]*\}/
const appearance = read('UI/appearance.css').replace(ocean,rule=>
  rule.replace(/--(mint|accent):#[a-f0-9]{6}/g,(_,key)=>'--'+key+':#'+colors[key]))
assert(appearance.match(ocean)[0].includes('--mint:#'+colors.mint+';--accent:#'+colors.accent))
const native = read('Sources/Browser.swift').split('static let ocean =')[1].split('static let contrast')[0]
const original = native.match(/mint:rgb\(0x\w+\),focus:rgb\(0x\w+\)/)[0]
assert(book.includes(original))
assert(book.includes('mint:rgb(0x'+colors.mint+'),focus:rgb(0x'+colors.accent+')'))
assert(tipStyle.includes('blockquote.readingTip'))
const run = (code, scope, filename) => vm.runInNewContext(code,scope,{filename,timeout:3000})
run(read('Tests/appearance.test.cjs'),{console,require(name){
  if(name==='node:assert/strict')return assert
  assert.equal(name,'node:fs')
  return {readFileSync(file){return file==='UI/appearance.css'?appearance:read(file)}}
}},'appearance.test.cjs')

const [tip, lines, label] = snippets('js')
let source = read('UI/markdown.js')
const quote = /out\.push\('<blockquote>'\+quote\.join[\s\S]*?\+'<\/blockquote>'\)/
if(!source.includes('readingTip')){
  assert.match(source,quote)
  source = source.replace(quote,()=>tip)
}
const header = "return '<section class=\"source\"><header><bdi>'+escape(lang||'Code')+'</bdi>'+"
if(!source.includes('forgeLineLabel')){
  assert(source.includes(header))
  source = source.replace(header,()=>header+'\n'+label)
}
const load = (withLines=true) => {
  const scope={URL}
  run((withLines?lines+';\n':'')+source,scope,'markdown-with-recipes.js')
  return scope.markup
}
const markup = load()
assert.match(markup('> [!TIP] Keep **both**.'), /class="readingTip"><p><strong>Tip\.<\/strong> Keep <strong>both<\/strong>/)
assert.doesNotMatch(markup('> [!TIP] <button data-action="approve">x</button>'),/<button/)
assert.doesNotMatch(markup('~~~\n> [!TIP] x\n~~~'),/readingTip/)
assert.equal(markup('> normal'),'<blockquote><p>normal</p></blockquote>')
assert.match(markup('~~~\nfirst\nsecond\n~~~'),/<span>2 lines<\/span>/)
assert.match(markup('~~~\nfirst'),/<span>1 line<\/span>/)
assert.match(markup('~~~\n~~~'),/<span>0 lines<\/span>/)
assert.doesNotMatch(load(false)('~~~\nfirst\n~~~'),/1 line/)
run(lines+';\n'+source+'\n'+read('Tests/markdown.test.js'), {URL,console,require(name){
  if(name==='node:assert/strict')return assert
  assert.equal(name,'../UI/markdown.js')
}},'markdown.test.js')
console.log('PASS cookbook links, plugin requirements, Ocean contrast, tip rendering and code line counts in memory')
