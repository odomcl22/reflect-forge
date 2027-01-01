'use strict'
// Reopen real feature checkpoint payloads after a JSON round trip. Use the
// production test-output parsers with deterministic in-memory tool replies.
const assert=require('node:assert/strict')
const {createHash}=require('node:crypto')
const path=require('node:path')
const draft=path.basename(__dirname)==='draft'
const ui=path.resolve(__dirname,draft?'../../../UI':'../UI')
require(path.join(ui,'agent.js'))
require(draft?'./interruption.js':'../UI/interruption.js')
const {capture,describe,resume}=globalThis.ForgeInterruption
const clone=o=>JSON.parse(JSON.stringify(o))
const digest=s=>createHash('sha256').update(s).digest('base64')
const model={label:'test',route:'["mock","test","","",""]'}

function report(node,phase){
  const missing=phase==='red',original=phase==='baseline',n=original?1:2
  const py='test_total (test_bill.TestBill) ... ok\n'+
    (original?'':'test_forge_triple (test_forge_triple.FeatureTests) ... '+(missing?'FAIL':'ok')+'\n')+
    '----------------------------------------------------------------------\n'+
    (missing?'FAIL: test_forge_triple (test_forge_triple.FeatureTests)\n':'')+
    'Ran '+n+' tests in 0.010s\n\n'+(missing?'FAILED (failures=1)':'OK')+'\n'
  const js='ok 1 - total\n'+(original?'':(missing?'not ':'')+'ok 2 - forge_triple\n')+
    '# tests '+n+'\n# pass '+(n-Number(missing))+'\n# fail '+Number(missing)+'\n'
  return {exitCode:Number(missing),output:node?js:py,truncated:false}
}

async function project(lang){
  const node=lang==='js',folder=lang==='tests'
  const source=node?'bill.js':'bill.py'
  const files={[source]:'// existing source controlled by user'}
  const rows=[{name:source},folder?{name:'tests',directory:true}:{name:node?'bill.test.js':'test_bill.py'}]
  const answers=['[[[2],6],[[0],0]]','amount * 3']
  const snapshots={}
  await ForgeFeature.run({
    goal:'/feature Add triple(amount) returning three times the amount.', budget:6000,remaining:()=>12,
    pause:reason=>{throw Error(reason)}, recover:()=>{}, newInput:()=>false,ask:async()=>answers.shift(),
    execute:async({name,args})=>{
      if(name==='list')return {entries:rows}
      if(name==='read')return {path:args.path,content:files[args.path],digest:digest(files[args.path])}
      if(name==='run')return report(node,args.feature.phase)
      if(name==='propose'){
        files[args.path]=args.replace||args.content
        return {applied:true,verified:true,path:args.path,digest:digest(files[args.path])}
      }
      throw Error(name)
    },
    featureCheckpoint:async data=>{
      const recovery=capture({...data,approval:true,key:'secret',sourceText:files[source]})
      assert(!JSON.stringify(recovery).includes('secret'))
      assert(!JSON.stringify(recovery).includes('existing source'))
      const paths=['applied','final'].includes(data.phase)?[source,data.plan.test]:[]
      const cp={version:1,feature:true,stats:{paths},node:null,mode:'Agent',model,recovery}
      snapshots[data.phase]=clone({cp,files})
    }
  })
  assert.deepEqual(Object.keys(snapshots),['planned','baseline','red','green','applied','final'])
  return phase=>{
    const {cp,files}=clone(snapshots[phase]),saved=cp.recovery
    const state={sameProject:true,allowed:true,model:{...model}}
    const actions=[]
    const io={
      userInitiated:true, current:()=>state,
      read:async file=>{actions.push('read:'+file);return {path:file,digest:files[file]&&digest(files[file])}},
      absent:async file=>{actions.push('absence:'+file);return !Object.hasOwn(files,file)},
      approve:async review=>{assert.equal(review.command,saved.command);actions.push('approval');return true},
      run:async args=>{
        actions.push('verify')
        assert.deepEqual(args,{command:saved.command,feature:{...saved.plan,phase:'final'},repairInputs:saved.inputs})
        return report(node,'final')
      }
    }
    return {cp,files,state,actions,io,saved}
  }
}

async function main(){
  for(const lang of ['py','tests','js']){
    const fresh=await project(lang)
    for(const phase of ['planned','baseline','red','green']){
      const {cp,actions,io,saved}=fresh(phase)
      assert.equal(describe(cp).action,'draft')
      assert.equal(actions.length,0)
      assert.deepEqual(Object.keys(saved.plan).filter(k=>k!=='projectDigest'),['source','test'])
      assert.deepEqual(await resume(cp,io),{action:'draft'})
      assert.deepEqual(actions,['read:'+saved.plan.source,'absence:'+saved.plan.test])
    }
    const {cp,files,actions,io,saved}=fresh('applied')
    const before=clone(files)
    assert.equal(describe(cp).action,'verify')
    assert.equal(actions.length,0)
    assert.deepEqual(await resume(cp,io),{action:'verify',passed:2,added:saved.added})
    assert.deepEqual(files,before)
    assert.deepEqual(actions.filter(k=>!k.startsWith('read:')),['approval','verify'])
    assert.equal(actions.filter(k=>k.startsWith('read:')).length,6)
    await assert.rejects(resume(cp,io),/already/)
    assert.equal(describe(fresh('final').cp).action,null)
    console.log('PASS',lang,'all six phases, pre-write draft, verified retest only, no replay')
  }
  const fresh=await project('py')
  const receipt=digest('all native project files, including the original tests')
  for(const phase of ['baseline','red','green','applied','final']){
    const {cp,io}=fresh(phase)
    cp.recovery.plan.projectDigest=receipt
    cp.recovery=clone(capture(cp.recovery))
    assert.equal(cp.recovery.plan.projectDigest,receipt)
    if(phase==='applied'){
      const run=io.run
      io.run=async args=>{
        assert.equal(args.feature.projectDigest,receipt)
        return run(args)
      }
      assert.equal((await resume(cp,io)).action,'verify')
    }
  }
  for(const malformed of ['',null,3,{},'a'.repeat(42)+'A','x'.repeat(43)+'=',receipt+'\n']){
    const {cp,io,actions}=fresh('applied')
    cp.recovery.plan.projectDigest=malformed
    assert.equal(describe(cp).action,null)
    await assert.rejects(resume(cp,io))
    assert.equal(actions.length,0)
  }
  const changed=fresh('applied')
  changed.cp.recovery.plan.projectDigest=receipt
  changed.io.approve=async()=>{changed.cp.recovery.plan.projectDigest=digest('replaced');return true}
  await assert.rejects(resume(changed.cp,changed.io),/changed/)
  assert(!changed.actions.includes('verify'))
  console.log('PASS optional full-project fingerprint retained, validated, checked for changes and sent to native final verification')
  for(const change of [
    c=>c.stats.paths.pop(), c=>c.inFlight='propose', c=>c.inFlight='run', c=>c.partial=true, c=>c.declined=true,
    c=>c.feature=false,c=>c.mode='Plan',c=>c.node=1,c=>delete c.model,c=>delete c.recovery,
    c=>c.recovery.phase='wroteOne', c=>c.recovery.command+=' && echo extra',
    c=>c.recovery.plan.source='../bill.py', c=>c.recovery.plan.test='test_bill.py',
    c=>delete c.recovery.inputs[c.recovery.plan.test],c=>c.recovery.inputs['../bill.py']=digest('outside'),
    c=>c.recovery.inputs['bill.py']='', c=>c.recovery.baseline.push(c.recovery.baseline[0]),
    c=>c.recovery.added='test_bill.TestBill.test_total',c=>c.recovery.plan.append='a'.repeat(17000),
    c=>c.recovery.plan.testText='\0', c=>c.recovery.v=9
  ]){
    const {cp,io,actions}=fresh('applied')
    change(cp)
    assert.equal(describe(cp).action,null)
    await assert.rejects(resume(cp,io))
    assert.deepEqual(actions,[])
  }
  for(const change of [
    s=>s.io.userInitiated=false,s=>s.state.sameProject=false,s=>s.state.allowed=false,
    s=>s.state.model.route='changed',s=>delete s.files[s.saved.plan.test],
    s=>s.files['bill.py']+='# user edit',s=>s.io.check=()=>false,
    s=>s.io.approve=async()=>false,
    s=>s.io.approve=async()=>{s.state.allowed=false;return true},
    s=>s.io.approve=async()=>{s.state.model.route='switched';return true},
    s=>s.io.approve=async()=>{s.files['bill.py']+='changed';return true},
    s=>s.io.approve=async()=>{s.state.sameProject=false;return true},
    s=>s.io.approve=async()=>{s.cp.recovery.plan.testText+='x';return true}
  ]){
    const s=fresh('applied')
    change(s)
    await assert.rejects(resume(s.cp,s.io))
    assert(!s.actions.includes('verify'))
  }
  for(const change of [
    s=>s.cp.stats.paths.push('bill.py'),s=>s.files[s.saved.plan.test]='unexpected',
    s=>s.io.absent=async()=>undefined,s=>s.files['bill.py']+='other',
    s=>s.io.absent=async()=>{s.state.allowed=false;return true}
  ]){
    const s=fresh('green')
    change(s)
    await assert.rejects(resume(s.cp,s.io))
    assert(!s.actions.includes('verify'))
  }
  console.log('PASS malformed or uncertain checkpoints, changed inputs, switched model or project, denial and cancellation')
  for(const change of [
    (s,r)=>r.output=r.output.replace('test_total','test_other'),
    (s,r)=>r.output=r.output.replace('test_forge_triple','test_forge_wrong'),
    (s,r)=>r.output='Ran 2 tests in 0.1s\nOK\n',
    (s,r)=>r.exitCode=1, (s,r)=>r.truncated=true, (s,r)=>r.error='runtime lost',
    (s,r)=>s.files['bill.py']+='concurrent edit', (s,r)=>s.state.allowed=false,
    ()=>{throw Error('lost result')}
  ]){
    const s=fresh('applied')
    let calls=0
    s.io.run=async()=>{calls++;const result=report(false,'final');change(s,result);return result}
    await assert.rejects(resume(s.cp,s.io))
    await assert.rejects(resume(s.cp,s.io))
    assert.equal(calls,1)
  }
  const s=fresh('applied')
  const interrupted=fresh('applied')
  interrupted.io.run=async (args,guard)=>{
    interrupted.state.allowed=false
    guard()
    assert.fail('Lost permission before action')
  }
  await assert.rejects(resume(interrupted.cp,interrupted.io),/permissions/)
  const pending=resume(s.cp,s.io)
  await assert.rejects(resume(s.cp,s.io),/already/)
  await pending
  assert.equal(s.actions.filter(x=>x==='verify').length,1)
  console.log('PASS exact passing case names, stale output, lost result, double click and post-test checks')
}
main().catch(error=>{console.error(error);process.exitCode=1})
