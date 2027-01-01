'use strict'
// Offline companion to AdaptiveEvidence. Verify that every selection in a
// direct Etihad trace followed two fresh matching checks, even after delays.
const assert=require('node:assert/strict')
const {readdirSync,readFileSync}=require('node:fs')
const {join}=require('node:path')
const identity=o=>[o.id,o.days,o.stops].join('|')

function audit(trace){
  const events=trace.filter(e=>e.browser && e.action?.op)
  const seen=[]
  let checks=0
  events.forEach(({action:a,result:r},i)=>{
    if(a.prepare){
      assert.equal(a.op,'observe')
      assert(['view','details'].includes(a.prepare))
      assert(['outbound','return','loading'].includes(r.state))
      checks++
    }
    if(!['view','details'].includes(a.op))return
    assert.equal(r.state,'acted')
    const side=a.id.split('|')[0]
    assert(i>=2)
    const pair=events.slice(i-2,i)
    for(const {action,result,browser} of pair){
      assert.equal(browser,events[i].browser)
      assert.equal(action.op,'observe')
      assert.equal(action.prepare,a.op)
      assert.equal(action.id,a.id)
      assert.equal(result.state,side)
      assert.equal(result.cookies,false)
      assert.equal(result.offers.filter(o=>o.id===a.id).length,1)
      assert.deepEqual(result.offers.map(identity),a.reviewed)
      assert.equal(result.minUSD,a.minimum)
      assert.equal(result.more,a.more)
    }
    assert.deepEqual(pair[0].result.offers,pair[1].result.offers)
    seen.push(side+' '+a.op)
  })
  assert.deepEqual(seen,['outbound details','outbound view','return details','return view'])
  return {observations:checks,guardedActions:seen.length}
}

function fixture(){
  const rows=[]
  for(const state of ['outbound','return'])for(const op of ['details','view']){
    const id=state+'|example'
    const offer={id,days:1,stops:1,usd:275}
    const action={op:'observe',id,prepare:op}
    const result={state,offers:[offer],cookies:false,minUSD:275,more:false}
    rows.push({browser:'WebKit',action,result:{state:'loading'}})
    for(let i=0;i<2;i++)rows.push(structuredClone({browser:'WebKit',action,result}))
    rows.push({browser:'WebKit',action:{op,id,minimum:275,more:false,reviewed:[identity(offer)]},result:{state:'acted'}})
  }
  assert.deepEqual(audit(rows),{observations:12,guardedActions:4})
  for(const breakTrace of [
    a=>a.splice(1,1), a=>a.push(...a.slice(-3)), a=>a[1].result.offers[0].usd++,
    a=>a[2].result.offers[0].days++, a=>a[2].result.minUSD--, a=>a[2].result.more=true,
    a=>a[3].action.reviewed=[], a=>a[1].action.op='view', a=>a[2].result.cookies=true
  ]){
    const bad=structuredClone(rows)
    breakTrace(bad)
    assert.throws(()=>audit(bad),assert.AssertionError)
  }
  console.log('PASS 10 readiness evidence fixtures')
}

if(process.argv.length===2)fixture()
for(const folder of process.argv.slice(2)){
  const read=file=>JSON.parse(readFileSync(join(folder,file),'utf8'))
  const rows=readdirSync(folder).filter(s=>/^\d+\.json$/.test(s)).sort((a,b)=>parseInt(a)-parseInt(b)).map(read)
  const {model,work}=read('chat.json').events.at(-1)
  assert(work.readinessMS>0 && work.readinessMS<=work.durationMS)
  console.log(JSON.stringify({model,readinessMS:work.readinessMS,...audit(rows)}))
}
