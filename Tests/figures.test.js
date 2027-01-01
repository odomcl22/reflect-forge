'use strict'
const assert=require('node:assert/strict')
require('../UI/figures.js')
const render=globalThis.forgeFigure
const flow=s=>render('mermaid',s)
const chart=data=>render('chart',JSON.stringify(data))
const count=(s,pattern)=>(s.match(pattern)||[]).length
function valid(html) {
  assert.match(html,/^<figure class="forgeFigure">/)
  assert.match(html,/tabindex="0" role="region" aria-label="[^"]+"/)
  assert.match(html,/<svg aria-hidden="true" focusable="false" viewBox="0 0 [0-9.]+ [0-9.]+"/)
  assert.match(html,/<details><summary>Source<\/summary><section class="source">/)
  assert.match(html,/<pre tabindex="0"><code>.+<\/code><\/pre>/s)
  assert.deepEqual(html.match(/data-action="[^"]*"/g),['data-action="wrapCode"','data-action="copyCode"'])
  assert.doesNotMatch(html,/<(?:script|iframe|foreignObject|image|a|use|style|link|img)\b|<[^>]+\s(?:on\w+|href|src|id)=|NaN|Infinity|undefined/i)
}

const body='flowchart TD\nA(Start) --> B{Ready?}\nB -->|Yes| C[Ship & verify]\nB -- No --> A'
const html=flow(body)
valid(html)
assert.match(html,/Nodes and connections/)
assert.match(html,/<strong>Ready\?<\/strong> \(decision\) leads to Yes → Ship &amp; verify, No → Start/)
assert.match(html,/A\(Start\) --&gt; B\{Ready\?\}/)
assert.equal(count(html,/class="arrow"/g),3)
assert.equal(count(html,/class="decision"/g),1)
assert.equal(count(html,/class="node"/g),2)
assert.equal(render('MERMAID',body),html)
valid(flow('graph TB; A-->A; X[Isolated]'))
valid(flow('graph LR\n%% A plain comment\nload-file["Load file"]-->run-->save\nload-file --> save'))
valid(flow('graph LR; __proto__-->constructor-->toString'))
for (const body of [
  '', 'graph TD', 'sequenceDiagram\nA->>B:Hi', 'graph RL;A-->B', 'graph TD;A-->B;click A "url"',
  '%%{ init: {} }%%\nflowchart TD\nA-->B', 'graph LR; style A color:red', 'graph TD;A[open',
  'graph LR; A-->B; B-->', 'graph LR; A-->B; B-->||C', 'graph TD; A[one]-->A[two]',
  'graph TD;A[<script>alert</script>]', 'graph TD; A-->|<img src=x>|B',
  'graph TD; A[hidden\u202e]', 'graph TD; A['+'x'.repeat(57)+']',
  'graph TD;'+Array.from({length:17},(_,i)=>'N'+i).join('-->'), 'graph TD;'+('A-->A;'.repeat(25))
]) assert.equal(flow(body),null,body)
assert.equal(render('svg','<svg/>'),null)
assert.equal(flow(null),null)
assert.equal(flow('graph TD; A'+' '.repeat(8192)),null)

const data={type:'bar',title:'Revenue',unit:'USD',labels:['Apr','May','Jun'],values:[12,-2,0]}
const bars=chart(data)
valid(bars)
assert.match(bars,/<figcaption>Revenue \(USD\)<\/figcaption>/)
assert.match(bars,/<th scope="row">May<\/th><td>-2<\/td>/)
assert.equal(count(bars,/class="bar"/g),3)
const rects=[...bars.matchAll(/class="bar" x="[\d.]+" y="([\d.]+)" width="[\d.]+" height="([\d.]+)"/g)]
assert.ok(Math.abs(+rects[0][1]+ +rects[0][2]-rects[1][1])<.02)
assert.equal(+rects[2][2],0)
for(const values of [[-1,-2,-3],[0,0,0],[1e-6,1e-6,2e-6],[3e10,6e11,1e12]]) {
  const line=chart({...data,type:'line',values})
  valid(line)
  assert.equal(count(line,/<circle /g),3)
  assert.equal(count(line,/class="series"/g),1)
}
const injection=chart({type:'bar',title:'"></figcaption><script>42</script>',labels:['</text><img src=x onerror="alert(1)">'],values:[2]})
valid(injection)
assert.match(injection,/&lt;\/text&gt;&lt;img/)
for(const patch of [{type:'pie'},{labels:[]},{values:[1]},{unit:2},{title:''},{values:[0,null,3]},
    {values:[-1e13,0,1]},{values:[2,'3',4]},{labels:['a','b',[]]},{onclick:'alert(1)'},
    {labels:Array(25).fill('a'),values:Array(25).fill(1)},{labels:['x'],values:[3],type:'line'}])
  assert.equal(chart({...data,...patch}),null)
for(const bad of ['{','null','{"type":"bar","labels":["x"],"values":[1e400]}','[]'])
  assert.equal(render('chart',bad),null)

require('../UI/markdown.js')
const {markup}=globalThis
assert.equal(markup('~~~mermaid\n'+body+'\n~~~'),html)
assert.equal(markup('~~~chart\n'+JSON.stringify(data)+'\n~~~'),bars)
for(const source of ['~~~mermaid\n'+body, '~~~mermaid\nflowchart TD; click A "https://evil.invalid"\n~~~',
                     '~~~chart\n{"title":"<img src=x>"}\n~~~']) {
  const result=markup(source)
  assert.match(result,/^<section class="source">/)
  assert.doesNotMatch(result,/<figure|<img|<a\b|data-action="openReference"/)
}
console.log('Forge figures passed graph, chart, accessibility, fallback and escaping checks')
