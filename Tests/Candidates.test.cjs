'use strict'
const a=require('node:assert/strict')
require('../UI/agent.js')
const {candidates,select}=ForgePythonRepair
const source='    return trips + extra',lines=candidates(source)
a.equal(lines.length,5)
a.deepEqual(candidates('    x = box(blue, red) # keep'),['    x = box(red, blue) # keep'])
a.equal(candidates('    return box(a, b, c)').length,5)
a.equal(candidates('    return box(a, b, b)').length,2)
for(const text of ['a ** b','a * b + c','f(a,b,c,d)','f(a(), b)','f(a, b)\n    run()'])
  a.deepEqual(candidates('    return '+text),[])
a.ok(candidates('    return (a // 20.) # unit').includes('    return (a * 20.) # unit'))
function test(state='0011'){
  const failures=state.split('0').length-1
  const rows=[...state].map((n,i)=>'test_'+i+' (test_plan.Travel) ... '+(+n?'ok':'FAIL'))
  const trace=failures?'========\nFAIL: test_0 (test_plan.Travel)\n File "/app/test_plan.py", line 2\nAssertionError: wrong count\n':''
  const footer=failures?'FAILED (failures='+failures+')':'OK'
  return {truncated:false,exitCode:+!!failures,output:rows.join('\n')+'\n'+trace+'--------\nRan 4 tests in 0.1s\n\n'+footer}
}
function fixture(){
  return {truncated:false,exitCode:0,baseline:test(),candidates:['1111','1101','1011','0000','0011'].map(test)}
}
const pick=batch=>select(test(),lines,batch,msg=>{throw Error(msg)})
a.equal(pick(fixture()).line,'    return trips - extra')
for(const [mutate,pattern] of [
  [b=>b.baseline=test('1001'),/reproduce/],
  [b=>b.candidates.pop(),/reproduce/],
  [b=>b.candidates[4].truncated=true,/incomplete/],
  [b=>b.candidates[2].output=b.candidates[2].output.replace('test_2','test_X'),/test list/],
  [b=>b.candidates[4]=test('1111'),/tied/],
  [b=>b.candidates.fill(test('1101')),/No candidate/],
  [b=>b.candidates.fill(test()),/No candidate/]
]){
  const batch=fixture();mutate(batch)
  a.throws(()=>pick(batch),pattern)
}
async function run(mode,expected){
  const goal='/repair Fix extra trip handling.'
  const files={'test_plan.py':'from travel import trips_left\nself.assertEqual(trips_left(7, 3), 4)','travel.py':'def trips_left(trips, extra):\n'+source+'\n'}
  const log=[],messages=[]
  let changed=false,update=false,last
  const job=ReflectAgent.run({goal,mode:'Agent',history:[{role:'user',content:goal}],repair:true,folder:'app',base:'/app',
    candidateVerification:true,check(){},limit:mode==='budget'?6:7,pendingUpdate:()=>update,
    onProgress:p=>{last=p;if(p.phase==='recover')messages.push(p.text)},
    chat:async()=>mode==='model'?'-':mode==='incorrect'?'*':'invalid',
    perform:async(name,args)=>{
      log.push(name)
      if(name==='list')return {entries:Object.keys(files).map(name=>({name}))}
      if(name==='read')return {path:args.path,digest:'current',content:files[args.path]}
      if(name==='run'&&args.candidates){
        a.deepEqual(args.candidates,{expected:files['travel.py'],path:'travel.py',find:source,lines})
        a.deepEqual(args.repairInputs,{'test_plan.py':'current','travel.py':'current'})
        if(mode==='decline')return {rejected:true}
        if(mode==='update')update=true
        if(mode==='stale')return {error:'Test source changed.'}
        return fixture()
      }
      if(name==='run')return changed?test(mode==='mismatch'?'1011':'1111'):test()
      a.equal(name,'propose')
      a.equal(args.replace,lines[0])
      if(mode==='deniedit')return {rejected:true}
      changed=true
      return {applied:true,path:args.path,verified:true,digest:'updated'}
    }})
  if(expected)await a.rejects(job,expected)
  else if(['decline','deniedit'].includes(mode))a.match(await job,/declined/)
  else{
    a.match(await job,/4\/4 tests passed/)
    a.match(messages.at(-1),mode==='model'?/model proposal/:/harness alternative/)
    a.equal(last.calls,['incorrect','model'].includes(mode)?1:2)
    a.deepEqual(log,['list','run','read','read','run','propose','run'])
  }
  if(!changed)a.equal(last.lastExit,1)
  if(expected)a.equal(changed,mode==='mismatch')
}
;(async()=>{
  for(const mode of ['model','incorrect','invalid','decline','deniedit'])await run(mode)
  await run('stale',/source changed/)
  await run('budget',/three remaining/)
  await run('update',/Instructions changed/)
  await run('mismatch',/project retest differed/)
  console.log('PASS candidate comparisons, source-only variants, tied scores, missing cases, regression, approval, budget, stale inputs and real retest')
})().catch(e=>{console.error(e);process.exitCode=1})
