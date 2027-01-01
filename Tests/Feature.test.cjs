'use strict'
const assert=require('node:assert/strict')
require('../UI/agent.js')
const F=ForgeFeature,sig=F.signature('Add units(value) to the library')
assert.equal(sig.name,'units')
assert.equal(F.signature('bad(x, x)'),undefined)
for(const evil of ['import os','value.__class__','eval(value)','process.exit(value)','value; require("fs")','open(value)','2 ** value'])
  assert.equal(F.expression(evil,sig,true),undefined)
assert.equal(F.expression('return value * 3',sig,true),'value * 3')
assert.equal(F.expression('Math.abs(value)',sig,false),'Math.abs(value)')
assert(!F.cases('[[[4],1],[[4],2]]',1))
assert(!F.cases('[[[4],1]]',1))
assert(!F.cases('{"tool":"run"}',1))
assert.deepEqual(F.cases('assert units("a") == "A"\nassert units(2) == True',1,sig),[[['a'],'A'],[[2],true]])
assert.deepEqual(F.cases("assert units('A') == 'a'\nassert units('B') == 'b'",1,sig),[[['A'],'a'],[['B'],'b']])
assert.deepEqual(F.cases('[3,9]\n[0,0]',1,sig),[[[3],9],[[0],0]])
assert.deepEqual(F.cases('[[4,2,6],[0,0,0]]',2),[[[4,2],6],[[0,0],0]])
for(const draft of ['assert units(2) == 4\nassert wrong(4) == 8','assert units(2) == 4\nassert units(2) == 4',
  'assert units(run()) == 3\nassert units(1) == 1','assert units("a") == 3\nopen("other")','[2,3]\n[2,4]'])
  assert(!F.cases(draft,1,sig))
function result(phase,node,problem){
  const plus=phase!=='baseline',red=phase==='red'||problem==='bad'
  const old=problem==='changed'?'different':'old'
  const n=plus?2:1
  const output=node?
    '✔ '+old+' (1ms)\n'+(plus?(red?'✖':'✔')+' forge_units (2ms)\n':'')+'ℹ tests '+n+'\nℹ pass '+(n-Number(red))+'\nℹ fail '+Number(red):
    old+' (test_app.A) ... ok\n'+(plus?'test_forge_units (test_forge_units.FeatureTests) ... '+(red?'FAIL\n========\nFAIL: test_forge_units (test_forge_units.FeatureTests)\n':'ok\n'):'')+'-----\nRan '+n+' test'+(plus?'s':'')+' in 0.2s\n\n'+(red?'FAILED (failures=1)':'OK')
  return {output,exitCode:+red,truncated:problem==='short'}
}
async function run(mode,node=false){
  const goal='/feature Add units(value) returning three times the input.'
  const calls=[],writes=[],states=[],prompts=[]
  const files=node?{'shop.js':'module.exports = {}','shop.test.js':'test'}:{'shop.py':'def other(): return 5\n','test_shop.py':'test'}
  const job=ReflectAgent.run({mode:'Agent',feature:true,goal,folder:'Demo',history:[{role:'user',content:goal}],check(){},
    featureCheckpoint:async c=>states.push(c.phase),
    chat:async messages=>{
      prompts.push(messages)
      if(mode==='limit'&&prompts.length===1)throw Error('Reached the response limit.')
      if(mode==='limit'&&prompts.length===2)return '[4,12]\n[0,0]'
      if(mode==='limit'&&prompts.length===3)throw Error('The model returned no visible answer.')
      if(prompts.length===1||mode==='invalid')return mode==='invalid'?'[]':'[[[4],12],[[0],0]]'
      return mode==='retry'&&prompts.length===2?'value + 3':'value * 3'
    },
    perform:async(name,args)=>{
      if(name==='list')return {entries:Object.keys(files).map(name=>({name}))}
      if(name==='read')return {path:args.path,content:files[args.path],digest:'before'}
      if(name==='run'){
        const {phase,testText,append}=args.feature
        if(phase!=='baseline')assert.equal(args.feature.projectDigest,'original')
        calls.push(phase)
        assert(testText.includes('units(4)'))
        if(mode==='decline'&&phase==='green')return {rejected:true}
        if(mode==='retry'&&phase==='green'&&append.includes('+ 3'))return result(phase,node,'bad')
        return {...result(phase,node,phase==='green'?mode:phase==='final'&&mode==='mismatch'?'changed':''),projectDigest:'original'}
      }
      assert.equal(name,'propose')
      if(!writes.length)assert.equal(args.replace,files[args.path]+args.replace.slice(args.expected.length))
      else assert(args.createOnly)
      writes.push(args)
      return {applied:true,verified:true,digest:'after',path:args.path}
    }})
  if(['decline','bad','invalid','changed','short','mismatch'].includes(mode)){
    await assert.rejects(job,/declined|examples|valid implementation|pass every|incomplete|Incomplete|reproduce/)
    assert.equal(writes.length,mode==='mismatch'?2:0)
  }else{
    assert.match(await job,/Verified/)
    assert.equal(writes.length,2)
    assert.deepEqual(states,['planned','baseline','red','green','applied','final'])
    assert.equal(prompts.length,mode==='limit'?4:mode==='retry'?3:2)
  }
}
;(async()=>{
  for(const node of [false,true])for(const mode of ['normal','limit','decline','invalid','bad','changed','short','mismatch','retry'])await run(mode,node)
  console.log('PASS test-first additions on Python and Node, rejected drafts, correction, permissions, identities and verification')
})().catch(e=>{console.error(e);process.exitCode=1})
