'use strict'
const test=require('node:assert/strict'),f=require('../UI/activity.js')
global.entry=e=>e.text
global.esc=s=>String(s).replaceAll('<','&lt;')
global.icon=name=>'<i>'+name+'</i>'
global.undoable=new Set()
let ms=0
const clock=f.begin(0,()=>ms)
const rows=[{wallMS:1250,loadMS:500,promptMS:320,generateMS:210,engineMS:1100,generatedTokens:12,debug:'<script>'},
  {wallMS:2030,loadMS:7,promptMS:1547,generateMS:250,promptTokens:10,endpoint:'private.local'}]
clock.record(rows,7250)
rows[0].wallMS=13
ms=5200;clock.wait(true);ms=8300;clock.wait(false)
ms+=7000
const transcript=[{type:'assistant',text:'Answer'}]
clock.finish(transcript)
const stored=JSON.stringify(transcript)
test(!stored.includes('<script>')&&!stored.includes('private.local'))
const html=f.transcript(JSON.parse(stored))
for(const item of ['Worked for 12s','Model time · 3.28 s','Other work · 8.92 s','7.25 s','Waited 3s','507 ms','1.87 s','460 ms','role="region"','scope="row"'])test(html.includes(item),item)
test(!html.includes(' open>'))
test(html.endsWith('Answer'))
test.equal(f.transcript(transcript,null,false),'Answer')
for(const invalid of [false,-1,null,'<img>',Infinity,99999999999]){
 const bad=f.begin(0,()=>ms)
 bad.record([{wallMS:invalid},null],invalid)
 test(!bad.timing().calls&&!bad.timing().readinessMS)
}
const sparse=f.begin(0,()=>ms)
sparse.record([{wallMS:12},{wallMS:70,failed:1,promptMS:11}])
ms+=200;sparse.finish(transcript)
const unknown=f.transcript(transcript)
test(unknown.includes('Failed')&&unknown.includes('—')&&unknown.includes('82 ms'))
test(!unknown.includes('<tfoot><tr><th scope="row">All</th><td>0'))
const resident=f.begin(0,()=>ms)
ms+=1000
resident.record([{wallMS:300,setupMS:1800,cachedTokens:0,cacheScope:'test-private-scope'},{wallMS:100,cachedTokens:54}])
const resumed=[{type:'assistant',text:'OK'}]
resident.finish(resumed)
const annotated=f.transcript(resumed)
for(const item of ['Resident model loaded in 1.80 s before this task','54 prompt tokens reused','Model time · 400 ms','Other work · 600 ms'])test(annotated.includes(item),item)
test(!JSON.stringify(resumed).includes('test-private-scope'))
test(!html.includes('prompt tokens reused')&&!html.includes('Resident model loaded'))
const capped=f.begin(0,()=>ms)
capped.record(Array(400).fill({wallMS:5}))
test.equal(capped.timing().calls.length,128)
console.log('PASS timing totals, counter allowlist, unreported phases, partial errors, approval waits and legacy mode')
