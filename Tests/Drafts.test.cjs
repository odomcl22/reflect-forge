'use strict'
const assert=require('node:assert/strict')
require('../UI/agent.js')
const D=ForgeDrafts,sig=ForgeFeature.signature('scale(x)')
for(const text of ['{"tests":[{"arguments":[2],"expected":4},{"arguments":[0],"expected":0}]}',
 '[{"input":2,"output":4},{"input":0,"output":0}]','[[2,4],[0,0]]','[2,4]\n[0,0]',
 'assert scale(2) == 4\nassert scale(0) == 0'])
  assert.deepEqual(D.examples(text,sig).rows,[[[2],4],[[0],0]])
for(const text of ['[[2,4],[2,4]]','[{"args":[2],"expected":4,"tool":"run"},{"args":[0],"expected":0}]',
 'def scale(x): return x * 2\nassert scale(2)==4\nassert scale(0)==0','[[2,4],[4,6,8]]','[[2,4],[0,1]]\n[1,2]','x'.repeat(1601)])
  assert(!D.examples(text,sig).rows)
assert.match(D.examples('[{"arguments":[2,4],"expected":3},{"arguments":[4],"expected":4}]',sig).message,/exactly 1/)
assert.equal(D.field('{"operator":"+"}','operator'),'+')
assert(!D.field('{"expression":"x","extra":true}','expression'))
assert(D.limit(Error('Reached the draft time limit.')))
assert(!D.limit(Error('Stopped.')))
assert(!D.openChoice('Return 1 if the value is red or blue.'))
assert(!D.question('I will edit now.'))
function test(kind){
  const goal=kind==='ask'?'/feature Add scale(x). We are undecided whether to double it or triple it.':'/feature Add scale(x) to double the argument.'
  const requests=[],stages=[],edits=[],updates=[]
  function result(bad=false,original=false){
    const output='test_old (test_tools.Suite) ... ok\n'+(original?'':'test_forge_scale (test_forge_scale.FeatureTests) ... '+(bad?'FAIL\n======\nFAIL: test_forge_scale (test_forge_scale.FeatureTests)\nAssertionError: bad\n':'ok\n'))+
      '------\nRan '+(original?1:2)+' tests in 0.1s\n\n'+(bad?'FAILED (failures=1)':'OK')
    return {output,exitCode:+bad,strengthReady:true,projectDigest:'unchanged'}
  }
  const task=ReflectAgent.run({goal,history:[{role:'user',content:goal}],feature:true,mode:'Agent',folder:'Demo',check(){},limit:20,
    onProgress:p=>{if(p.phase==='recover')updates.push(p.text)},
    chat:async messages=>{
      requests.push(messages)
      if(kind==='ask')return 'Should the function double or triple its input?'
      if(requests.length===1)throw Error(kind==='cancel'?'Stopped.':'Reached the draft time limit.')
      if(requests.length===2)return '{"tests":[{"args":[2],"expected":4},{"args":[0],"expected":0}]}'
      if(requests.length===3)return '{"expression":"x * 2"}'
      return kind==='conflict'?'[2,3]\n[3,6]':'[3,6]\n[-1,-2]'
    },perform:async(name,args)=>{
      if(name==='list')return {entries:[{name:'tools.py'},{name:'test_tools.py'}]}
      if(name==='read')return {path:args.path,digest:'hash',content:'value = 10\n'}
      if(name==='propose'){edits.push(args);return {verified:true,applied:true,digest:'ok',path:args.path}}
      const f=args.feature
      stages.push(f.phase)
      if(f.phase==='baseline')return result(false,true)
      if(f.phase==='red')return result(true)
      if(f.phase==='green'){
        const variants=JSON.parse(f.variantCode)
        assert(variants.length===3&&variants.every(s=>s!==f.append))
        if(kind==='bad')return {...result(),variants:[]}
        return {...result(),variants:variants.map((_,i)=>result(i!==0||f.testText.includes('scale(3)')))}
      }
      return result()
    }})
  return {task,requests,stages,edits,updates}
}
;(async()=>{
  for(const [kind,error] of [['ask',/double or triple/],['cancel',/Stopped/],['bad',/Incomplete test strength/],['conflict',/conflict/]]){
    const t=test(kind)
    await assert.rejects(t.task,error)
    assert.equal(t.edits.length,0)
    if(['ask','cancel'].includes(kind))assert(!t.stages.length&&t.requests.length===1)
  }
  const t=test('good')
  assert.match(await t.task,/3 of 3/)
  assert.deepEqual(t.stages,['baseline','red','green','red','green','final'])
  assert(t.edits[1].content.includes('scale(3)')&&t.edits[1].content.includes('scale(2)'))
  assert.equal(t.requests.length,4)
  console.log('PASS strict draft normalization, limit recovery, unresolved choices, conflicting evidence, stronger cases and retest')
})().catch(e=>{console.error(e);process.exitCode=1})

const mixed='def scale(x): return x * 2\n# unrelated text\nassert scale(2) == 4\nassert scale(3) == 6 # note'
assert(!D.examples(mixed,sig).rows)
assert.equal(D.retryExamples(mixed,sig),'[[2,4],[3,6]]')
for(const bad of [mixed+'\nassert scale(2)==7',mixed.replace('scale(2)','other(2)'),mixed.replace('== 4','== f()'),mixed.replace('== 4','== 4; import os'),'x'.repeat(1601)+mixed])assert.equal(D.retryExamples(bad,sig),'')
assert.equal(D.question('Consider the import. Should missing values be skipped or rejected?'),'Should missing values be skipped or rejected?')
assert(!D.question('Use this? Should missing values be skipped or rejected?'))
console.log('PASS only bounded literal suggestions for retry, mixed code rejected, brief question introduction')
