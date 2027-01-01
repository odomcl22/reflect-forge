'use strict'
const assert=require('node:assert/strict')
const f=require('../UI/activity.js')
const data={url:'https://guide.invalid/',title:'Intro <script>',links:[{url:'https://docs.invalid/path?x=4&y=2',title:'A "link"'},{url:'https://docs.invalid/path?x=4&y=2'},{url:'data:fake'}]}
for(const value of ['javascript:alert(1)','file:///tmp/test','https://a:b@a.example','https://a.example/ hello','http://a.example/',null,'https://a.example/\u202e'])assert(!f.address(value))
assert.equal(f.collect('webSearch',data).length,1)
assert.deepEqual(f.collect('webRead',{...data,redirected:true}),[])
assert.deepEqual(f.collect('webAction',data),[])
assert.equal(f.collect('webRead',data)[0].kind,'read')
global.esc=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('"','&quot;')
global.icon=name=>'<i>'+name+'</i>'
global.entry=(e,i)=>'Message '+i
global.undoable=new Set()
const events=[{type:'user'},{type:'tool',kind:'webSearch',text:'Search',sources:f.collect('webSearch',data)},{type:'tool',kind:'webRead',text:'Read',sources:f.collect('webRead',data)},{type:'tool',kind:'run',text:'Command',command:'cat "<test>"',detail:'<script>',exitCode:0},{type:'assistant'}]
const html=f.transcript(events)
assert(html.includes('1 read · 1 found')&&html.includes('Message 4')&&html.includes('data-value="3"')&&!html.includes('<script>')&&!html.includes('<test>'))
assert(!f.transcript([{...events[2],fail:true}]).includes('sourceList'))
assert(!f.transcript([{...events[2],kind:'run'}]).includes('sourceList'))
assert(f.transcript([{...events[3],fail:true}]).includes('1 failed'))
console.log('Activity, command escaping and source provenance passed')
assert(html.includes('role="region" aria-label="Command output')&&html.includes('aria-label="Page read, Intro &lt;script>'))
assert(html.includes('aria-label="Search result, A &quot;link&quot;, docs.invalid. Review link"'))
assert(!f.transcript([{...events[2],kind:'webSearch'}]).includes('sourceList'))
assert(!f.transcript([{...events[1],kind:'webRead'}]).includes('sourceList'))
for(const [verification,outcome] of [['read','Read'],['fare','Verified']]){
  const event={...events[2],verified:true,verification}
  assert(f.transcript([event]).includes('<small>'+outcome+'</small>'))
  assert(!f.transcript([event]).includes('File matched'))
  assert(!f.transcript([{...event,fail:true}]).includes('<small>'+outcome+'</small>'))
  assert(!f.transcript([{...event,verified:false}]).includes('<small>'+outcome+'</small>'))
}
assert(f.transcript([{...events[3],verified:true}]).includes('<small>File matched</small>'))
global.diff=text=>'<pre>'+esc(text)+'</pre>'
const longDiff=f.transcript([{type:'tool',text:'Edit',diff:true,detail:'<script>'+('x'.repeat(12000))}])
assert(longDiff.includes('<pre tabindex="0" role="region" aria-label="Edit diff')&&!longDiff.includes('<script>'))
console.log('PASS named command and diff regions, keyboard access, and source origins with matched attribution')

// Use a controllable monotonic clock for approvals, two adjacent runs and a restart.
let now=0
const clock=f.begin(1,()=>now)
now=500;clock.wait(true)
now=1000;clock.wait(true)
now=8500;assert.deepEqual(clock.timing(),{durationMS:500,waitMS:8000})
clock.wait(false);clock.wait(false)
now+=168254
const first=structuredClone(events)
first[2].stages=['Reading <script>','Verified result']
first.push({type:'run',stats:{}})
clock.finish(first)
assert.deepEqual(first.at(-1).work,{durationMS:168754,waitMS:8000,span:5,outcome:'done'})
assert.deepEqual([0,5,59500,168754,2913000,3600000,3661000].map(f.duration),['0s','<1s','1m 0s','2m 49s','48m 33s','1h 0m 0s','1h 1m 1s'])
const saved=JSON.parse(JSON.stringify(first)),row=f.transcript(saved)
for(const label of ['Worked for 2m 49s','4 steps · 1 command','Waited 8s','data-row="work-1"','data-value="3"','Reading &lt;script>','Message 5'])assert(row.includes(label),label)
assert(!row.includes(' open>')&&!row.includes('<script>'))
assert(row.indexOf('Message 5')<row.indexOf('sourceList')&&row.indexOf('sourceList')<row.indexOf('Message 4'))
assert.equal(f.transcript(saved,null,false),f.transcript(saved.map(({work,...e})=>e)))
const second=[...saved,{type:'user'}],next=f.begin(second.length,()=>now)
let live=f.transcript(second,{clock:next,status:'Generating…'})
assert(live.includes('Thinking')&&live.includes('Worked for')&&!live.includes('data-row="now-7"'))
second.push({...events[3],fail:true},{type:'guidance',text:'Update'})
live=f.transcript(second,{clock:next,status:'Checking results',stages:['Clicked <img>']})
for(const label of ['data-row="now-7"','Checking results','Clicked &lt;img>','data-value="7"','Message 8'])assert(live.includes(label),label)
assert(!live.includes('<img>'))
second.push({type:'run',paused:true,retry:{}})
now+=4567;next.finish(second)
const resumed=f.transcript(second)
assert(resumed.includes('Paused after 5s')&&resumed.includes('1 failed')&&resumed.endsWith('Message 8Message 9'))
for(const [end,flags,label] of [[{type:'error'},{},'Incomplete'],[{type:'info'},{cancelled:true},'Stopped'],[{type:'assistant'},{declined:true},'Skipped'],[{type:'assistant',incomplete:true},{},'Incomplete']]){
  const items=[events[0],end]
  next.finish(items)
  assert(!end.work)
  const timer=f.begin(1,()=>now)
  now+=1111;timer.finish(items,flags)
  const markup=f.transcript(items)
  assert(markup.includes(label+' after 1s')&&markup.endsWith('Message 1')&&!markup.includes('<details'))
}
for(const bad of [{span:6},{span:-1},{span:1.1},{durationMS:Infinity},{durationMS:-1},{waitMS:'3'}]){
  const corrupt=structuredClone(saved)
  Object.assign(corrupt.at(-1).work,bad)
  assert.equal(f.transcript(corrupt),f.transcript(saved,null,false))
}
console.log('PASS active time, approval waits, grouped work, restart, source order, original controls, error visibility and legacy mode')

const desktop=[{type:'tool',kind:'live',text:'Completed 23 live steps',detail:'23 checks'}]
f.begin(0,()=>now).finish(desktop)
assert.match(f.transcript(desktop),/Completed 23 live steps.*<\/summary>/)
assert(!f.transcript(desktop).includes('· 1 step'))
global.btn=()=>'<button>Undo</button>'
undoable.add('edit')
assert.match(f.transcript([{type:'tool',id:'edit',text:'Changed one line',work:{durationMS:2100,span:1,waitMS:0}}]),/Undo available.*<\/summary>/)
console.log('PASS collapsed desktop summary and visible undo affordance')
const scoreRow=(detail,exitCode=1,command="'/tools/node' --test")=>f.transcript([{type:'tool',kind:'run',text:'Test',exitCode,command,fail:!!exitCode,detail}])
const footer='ℹ tests 6\nℹ pass 2\nℹ fail 4\nExit 1'
assert.match(scoreRow(footer),/2\/6 passed/)
assert.match(scoreRow('# tests 6\n# pass 6\n# fail 0\n',0,'node --test'),/6\/6 passed/)
for(const output of [scoreRow(footer,0),scoreRow(footer,1,'echo'),scoreRow(footer+'\n'+footer),scoreRow(footer.replace('pass 2','pass 1'))])assert(!output.includes('/6 passed'))
console.log('PASS test counts, skipped tests, conflicting command exits and malformed summaries')

const python='python3 -B -m unittest discover -s tests -v'
const pylog=[
  'test_left (test_wind.Wind) ... ok',
  'test_right (test_wind.Wind.test_right)',
  'Gusts should be positive ... FAIL',
  'test_calm (test_wind.Wind.test_calm) ... ERROR',
  '='.repeat(70),'FAIL: test_right (test_wind.Wind.test_right)','AssertionError: -1 != 1',
  '-'.repeat(70),'Ran 3 tests in 0.013s','','FAILED (failures=1, errors=1)'
].join('\n')
const cases=globalThis.ForgeUnittest.cases
assert.deepEqual([...cases(pylog,1)],[['test_wind.Wind.test_left',true],['test_wind.Wind.test_right',false],['test_wind.Wind.test_calm',false]])
assert.match(scoreRow(pylog+'\n\nExit 1',1,python),/1\/3 passed/)
const passed='test_peak (wind.Weather) ... ok\r\n-----\r\nRan 1 test in 0.001s\r\n\r\nOK\r\n'
for(const command of [python,'python3 -m unittest discover -v','python3 -B -m unittest discover -v']){
  assert.match(scoreRow(passed,0,command),/1\/1 passed/)
}
for(const bad of [
  pylog.replace('test_left (test_wind.Wind)','test_right (test_wind.Wind)'),
  pylog.replace('... ok','... skipped \'unavailable\''),
  pylog.replace('... ok','... expected failure'),
  pylog.replace('failures=1, errors=1','failures=2'),
  pylog.replace('errors=1','errors=1, skipped=1'),
  pylog.replace('Ran 3 tests','Ran 2 tests'),
  pylog.slice(pylog.indexOf('test_right')),
  pylog+'\n'+pylog,pylog+'\nExit 0',pylog+'\nExit 1 · Output truncated',
  pylog+'\n[truncated]',pylog.slice(0,-5)
]){
  assert.equal(cases(bad,1),undefined)
  assert.doesNotMatch(scoreRow(bad,1,python),/\d+\/\d+ passed/)
}
assert.doesNotMatch(scoreRow(pylog,0,python),/1\/3 passed/)
assert.doesNotMatch(scoreRow(passed,1,python),/1\/1 passed/)
assert.doesNotMatch(scoreRow(passed,0,python+' && echo ok'),/1\/1 passed/)
console.log('PASS Python unittest case identities, docstrings, outcomes, partial logs and command exits')

const verboseDoc=['Trying:', '    1 + 1', 'Expecting:', '    2','ok','Trying:', '    val = 1','Expecting nothing','ok',
  '1 items had no tests:', '    demo', '1 items passed all tests:', '   2 tests in demo.add',
  '2 tests in 2 items.', '2 passed and 0 failed.', 'Test passed.'].join('\n')
for(const [base,exit] of [[passed,0],[pylog,1]]){
  const result=cases(base,exit)
  for(const text of [base+'\n'+verboseDoc,verboseDoc+'\n'+base,base+'\n'+verboseDoc+'\nExit '+exit])
    assert.deepEqual(cases(text,exit),result)
  for(const text of [verboseDoc.replace('0 failed','1 failed'),verboseDoc.slice(0,-1),
      verboseDoc.replace('2 tests in demo','3 tests in demo'),verboseDoc.replace('ok','FAIL'),
      verboseDoc.replace('    2','test_extra (a.b) ... ok'), verboseDoc+'\nRan 1 test in 0s\nOK',
      verboseDoc+'\n[truncated]',verboseDoc+'\nExit '+(1-exit),'unexpected print']){
    assert.equal(cases(base+'\n'+text,exit),undefined)
  }
}
console.log('PASS complete verbose doctest alongside unittest, failed, malformed, duplicate and truncated reports')
