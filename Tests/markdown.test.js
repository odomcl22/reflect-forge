const assert=require('node:assert/strict')
require('../UI/markdown.js')

const tasks=markup('- [x] **Checked**\n  4. *Read*\n- [ ] Test\n- Normal')
assert.match(tasks,/<ul role="list">/)
assert.match(tasks,/role="img" aria-label="Complete"/)
assert.match(tasks,/role="img" aria-label="Incomplete"/)
assert.match(tasks,/<strong>Checked<\/strong><ol start="4" role="list"><li><em>Read<\/em><\/li><\/ol><\/li>/)
assert.match(tasks,/<li>Normal<\/li>/)
assert.doesNotMatch(tasks,/<(?:input|button)|data-action/)
assert.equal(markup('> First\r\n> Next\r\n>\r\n> **End**\nAside'),
  '<blockquote><p>First<br>Next</p><p><strong>End</strong></p></blockquote><p>Aside</p>')

const grid=markup('Results\n| Item | First | Last |\n|:---|:---:|---:|\n| A\\|B | \x60x|y\x60 | **5** |\nNext')
assert.match(grid,/^<p>Results<\/p><div class="readingTable" role="region" aria-label="Scrollable table" tabindex="0"><table>/)
assert.match(grid,/<th scope="col" class="cell-center">First<\/th>/)
assert.match(grid,/<td class="cell-left">A\|B<\/td><td class="cell-center"><code>x\|y<\/code>/)
assert.match(grid,/<td class="cell-right"><strong>5<\/strong><\/td>/)
assert.match(grid,/<\/table><\/div><p>Next<\/p>$/)
assert.match(markup('A|B\n---|---\nx|y|z'),/<\/table><\/div><p>x\|y\|z<\/p>/)
assert.doesNotMatch(markup('A|B\n---|---|---\nx|y'),/<table>/)

const reference=markup('[Guide](HTTPS://EXAMPLE.ORG/a(b)?id=5&lang=en#intro)')
const expected='https://example.org/a(b)?id=5&amp;lang=en#intro'
assert(reference.includes('data-action="openReference" data-url="'+expected+'"'))
assert(reference.includes('<bdi>Guide</bdi> <bdi dir="ltr">'+expected+'</bdi>'))
assert.doesNotMatch(reference,/href=|src=|<a\b/)
assert.match(markup('[Click](https://bücher.example/)'),/>https:\/\/xn--bcher-kva\.example\/</)
assert.match(markup('Visit (https://example.org/docs).'),/data-url="https:\/\/example\.org\/docs".*<\/button>\)\./)
assert.match(markup('<https://example.org/>'),/data-url="https:\/\/example\.org\/"/)
assert.match(markup('**[One](https://example.org/)**'),/^<p><strong><button/)
for(const bad of ['javascript:alert(1)','data:text/html,test','file:///tmp/test','//host','https:///bad',
    'http://example.org','https://user:pass@example.org','https://@example.org','https://example.org:0',
    'https://example.org\\other','https://example.org\u202e/path','https://examp\u0000le.org',
    'https://example.org/" onclick="confirm()','https://example.org/'+'a'.repeat(4096)]){
  assert.doesNotMatch(markup('[Link]('+bad+')'),/<button/)
}
for(const text of ['![image](https://example.org/a.png)','\x60https://example.org/x\x60',
    '<button data-action="approve">Go</button>','<img src="https://example.org/">',
    '[Guide](https://example.org/','> <iframe srcdoc="test">','- <script>alert(1)</script>',
    'A|B\n---|---\n<img src=x>|<button data-action=approve>']){
  assert.doesNotMatch(markup(text),/<(?:button|img|script|iframe)\b/)
}
const injected=markup('[</button><button data-action="approve">](https://example.org/\'?q=&quot;)')
assert.equal(injected.match(/<button\b/g).length,1)
assert.match(injected,/data-url="https:\/\/example\.org\/&#39;\?q=&amp;quot;"/)
assert.match(injected,/&lt;\/button&gt;&lt;button/)

const stream='~~~js\nconst test = "<button data-action=approve>";\nhttps://example.org/'
for(const code of [markup(stream),markup(stream+'\n~~~')]){
  assert.match(code,/<section class="source"><header><bdi>js<\/bdi>/)
  assert.match(code,/data-action="wrapCode" aria-pressed="false" aria-label="Wrap code"/)
  assert.match(code,/data-action="copyCode" aria-label="Copy code"/)
  assert.match(code,/<pre tabindex="0"><code><span class="keyword">const<\/span>/)
  assert.match(code,/&lt;button data-action=approve&gt;/)
  assert.doesNotMatch(code,/openReference|<button data-action=approve>/)
}
const calls=[]
globalThis.forgeFigure=(lang,body)=>{
  calls.push([lang,body])
  if(body==='invalid')return null
  if(body==='error')throw Error('unsupported')
  return '<figure>Rendered</figure>'
}
assert.match(markup('~~~~mermaid\nA --> B\n~~~'),/<section class="source">/)
assert.match(markup('~~~js\nA --> B\n~~~'),/<section class="source">/)
assert.equal(calls.length,0)
assert.equal(markup('~~~~mermaid\nA --> B\n~~~~'),'<figure>Rendered</figure>')
assert.equal(markup('\x60\x60\x60chart\nA: 1\n\x60\x60\x60'),'<figure>Rendered</figure>')
assert.deepEqual(calls,[['mermaid','A --> B'],['chart','A: 1']])
assert.match(markup('~~~chart\ninvalid\n~~~'),/<code>invalid<\/code>/)
assert.match(markup('~~~chart\nerror\n~~~'),/<code>error<\/code>/)
delete globalThis.forgeFigure
assert.match(markup('~~~chart\n<script>\n~~~'),/<code>&lt;script&gt;<\/code>/)
console.log('PASS Markdown checklists, nesting, quotes, tables, HTTPS review, literal code, streaming, figure fallback and escaping')
